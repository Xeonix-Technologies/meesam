import { sql } from "drizzle-orm";
import { withAccount, withRole } from "@meesam/db";
import type { Locale } from "@meesam/i18n";
import { db } from "./db";
import { newToken, sha256, type Session } from "./session";
import { sendBackupConfirmMail } from "./mail";

/**
 * The backup e-mail address of a login (migration 0196; Founder rulings 11 Dec 2026): a second address used for
 * Meesam's notices and alerts only while the main address bounces, and only after its own confirmation link was
 * pressed. While the main address bounces, the reset link and the sign-in code go there too (option B).
 */
export interface MyBackup { backup_email: string | null; confirmed: boolean; bounced_at: string | null }

const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });

/** What Settings and the Dashboard show for the signed-in user. A failure shows nothing. */
export async function myBackup(s: Session): Promise<MyBackup> {
  try {
    const r = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT backup_email, confirmed, bounced_at FROM core.fn_backup_email_mine()`))) as unknown as MyBackup[];
    return r[0] ?? { backup_email: null, confirmed: false, bounced_at: null };
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "backup.mine", message: (e as Error).message }));
    return { backup_email: null, confirmed: false, bounced_at: null };
  }
}

/** Sets, changes or (with an empty value) takes away the signed-in user's backup address; a new one is sent its confirmation link. */
export async function setBackup(s: Session, email: string, locale: Locale): Promise<"set" | "removed" | "same" | "bad" | "sameAsMain" | "mail"> {
  const { token, hash } = newToken();
  let out: string;
  try {
    const r = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_backup_email_set(${email}, ${hash}) AS out`))) as unknown as Array<{ out: string }>;
    out = String(r[0]?.out ?? "");
  } catch (e) {
    const c = (e as Error & { cause?: { code?: string } }).cause ?? (e as { code?: string });
    if (c?.code === "23514") return "sameAsMain";
    if (c?.code === "22023") return "bad";
    throw e;
  }
  if (out !== "set") return out === "removed" ? "removed" : "same";
  try { await sendBackupConfirmMail(email.trim().toLowerCase(), locale, token, s.email); } catch { return "mail"; }
  return "set";
}

/** At sign-up: the backup address typed on the form, for a login just made; its confirmation link is sent. Never stops the sign-up. */
export async function initBackup(userId: string, email: string, main: string, locale: Locale): Promise<void> {
  try {
    const { token, hash } = newToken();
    const r = (await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT core.sp_backup_email_init(${userId}::uuid, ${email}, ${hash}) AS ok`))) as unknown as Array<{ ok: boolean }>;
    if (r[0]?.ok) await sendBackupConfirmMail(email.trim().toLowerCase(), locale, token, main);
  } catch (e) {
    console.error(JSON.stringify({ level: "warn", at: "backup.init", message: ((e as Error & { cause?: Error }).cause ?? (e as Error)).message }));
  }
}

/** The confirmation link of a backup address. */
export async function confirmBackup(token: string): Promise<boolean> {
  if (!token) return false;
  const r = (await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT core.sp_backup_email_confirm(${sha256(token)}) AS ok`))) as unknown as Array<{ ok: boolean }>;
  return Boolean(r[0]?.ok);
}

/**
 * "My main address works again": the mark comes off, and the e-mail service is asked to deliver to the address again
 * (it stops delivering to an address that bounced until told otherwise). If the address still fails, the next bounce
 * marks it again.
 */
export async function worksAgain(s: Session): Promise<void> {
  const r = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_email_works_again() AS id`))) as unknown as Array<{ id: string | number | null }>;
  const id = r[0]?.id;
  const token = process.env.EMAIL_PROVIDER_KEY;
  if (id == null || !token) return;
  try {
    await fetch(`https://api.postmarkapp.com/bounces/${encodeURIComponent(String(id))}/activate`, { method: "PUT", headers: { accept: "application/json", "content-type": "application/json", "X-Postmark-Server-Token": token } });
  } catch (e) {
    console.error(JSON.stringify({ level: "warn", at: "backup.activate", message: (e as Error).message }));
  }
}

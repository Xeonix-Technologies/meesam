import { sql } from "drizzle-orm";
import { withAccount, withRole } from "@meesam/db";
import type { Locale } from "@meesam/i18n";
import { db } from "./db";
import { newToken, sha256, type Session } from "./session";
import { verifyPassword } from "./password";
import { sendEmailChangeConfirmMail, sendEmailChangeNoticeMail } from "./mail";

/**
 * A user changes the main e-mail address of his own login (migration 0240; Founder, 14 Dec 2026: "Add it"). The new
 * address is used only after its own confirmation link; the old address is told when the change is asked for and when
 * it is made. An address another login has is not taken, and the page says so at the box (Founder ruling 21 Dec 2026).
 */
const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });

/** The address waiting for its link, for Account Settings. A failure shows nothing. */
export async function myEmailChange(s: Session): Promise<string | null> {
  try {
    const r = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_email_change_mine() AS e`))) as unknown as Array<{ e: string | null }>;
    return r[0]?.e ?? null;
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "emailChange.mine", message: (e as Error).message }));
    return null;
  }
}

export async function requestEmailChange(s: Session, email: string, password: string, locale: Locale): Promise<"sent" | "same" | "taken" | "bad" | "wrongPassword" | "mail"> {
  const h = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_my_password_hash() AS password_hash`))) as unknown as Array<{ password_hash: string | null }>;
  if (!(await verifyPassword(password, h[0]?.password_hash))) return "wrongPassword";
  const { token, hash } = newToken();
  let out: string;
  try {
    const r = (await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_email_change_request(${email}, ${hash}) AS out`))) as unknown as Array<{ out: string }>;
    out = String(r[0]?.out ?? "");
  } catch (e) {
    const c = (e as Error & { cause?: { code?: string } }).cause ?? (e as { code?: string });
    if (c?.code === "22023") return "bad";
    throw e;
  }
  if (out === "same") return "same";
  // Founder ruling 21 Dec 2026: an address another login has is refused on the page, at the box, before anything is sent
  if (out !== "sent") return "taken";
  const to = email.trim().toLowerCase();
  try {
    await sendEmailChangeNoticeMail(s.email, locale, "asked");
    await sendEmailChangeConfirmMail(to, locale, token, s.email);
  } catch { return "mail"; }
  return "sent";
}

/** The confirmation link of the new address: makes the change and tells the old address. */
export async function confirmEmailChange(token: string): Promise<boolean> {
  if (!token) return false;
  const r = (await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT old_email, new_email, locale FROM core.sp_email_change_confirm(${sha256(token)})`))) as unknown as Array<{ old_email: string; new_email: string; locale: string }>;
  const row = r[0];
  if (!row) return false;
  try { await sendEmailChangeNoticeMail(row.old_email, row.locale === "ar" ? "ar" : "en", "made"); }
  catch (e) { console.error(JSON.stringify({ level: "warn", at: "emailChange.notice", message: (e as Error).message })); }
  return true;
}

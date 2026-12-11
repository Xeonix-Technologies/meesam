import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { setBackup, worksAgain } from "@/lib/backup";
import { withinLimits } from "@/lib/auth";

export const runtime = "nodejs";

/** Settings → Backup e-mail (migration 0196): set, change or take away the address; or say the main address works again. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const back = `/${locale}/settings`;
  try {
    if (form.get("works_again")) {
      await worksAgain(auth.session);
      return go(req, back, { saved: "worksAgain" }, "backup");
    }
    const email = String(form.get("backup_email") ?? "").trim().slice(0, 254);
    // at most 5 confirmation e-mails an hour from one login
    if (email && !(await withinLimits([[`backup:user:${auth.session.userId}`, 5, 60]]))) return go(req, back, { error: "backupLimit", field: "backup_email" }, "backup");
    const out = await setBackup(auth.session, email, locale);
    if (out === "bad") return go(req, back, { error: "backupBad", field: "backup_email" }, "backup");
    if (out === "sameAsMain") return go(req, back, { error: "backupSame", field: "backup_email" }, "backup");
    if (out === "mail") return go(req, back, { error: "backupMail", field: "backup_email" }, "backup");
    return go(req, back, { saved: out === "removed" ? "backupRemoved" : out === "same" ? "backupSame" : "backupSet" }, "backup");
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "account.backup", message: ((e as Error & { cause?: Error }).cause ?? (e as Error)).message }));
    return go(req, back, { error: "generic" });
  }
}

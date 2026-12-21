import { isLocale } from "@meesam/i18n";
import { go, requireVerified } from "@/lib/guard";
import { requestEmailChange } from "@/lib/emailChange";
import { withinLimits } from "@/lib/auth";

export const runtime = "nodejs";

/** Account Settings → change the e-mail address of this login (migration 0240): asked with the current password; used after its own link. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const auth = await requireVerified(req, locale);
  if ("response" in auth) return auth.response;
  const back = `/${locale}/settings`;
  try {
    const email = String(form.get("new_email") ?? "").trim().slice(0, 254);
    const password = String(form.get("email_password") ?? "");
    if (!email) return go(req, back, { error: "required", field: "new_email" }, "email");
    if (!password) return go(req, back, { error: "required", field: "email_password" }, "email");
    // at most 5 tries an hour from one login: the password is checked here
    if (!(await withinLimits([[`emailchange:user:${auth.session.userId}`, 5, 60]]))) return go(req, back, { error: "emailLimit", field: "new_email" }, "email");
    const out = await requestEmailChange(auth.session, email, password, locale);
    if (out === "wrongPassword") return go(req, back, { error: "wrongCurrent", field: "email_password" }, "email");
    if (out === "bad") return go(req, back, { error: "backupBad", field: "new_email" }, "email");
    if (out === "taken") return go(req, back, { error: "emailTaken", field: "new_email" }, "email");
    if (out === "same") return go(req, back, { error: "emailSame", field: "new_email" }, "email");
    if (out === "mail") return go(req, back, { error: "emailMail", field: "new_email" }, "email");
    return go(req, back, { saved: "emailSent" }, "email");
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "account.email", message: ((e as Error & { cause?: Error }).cause ?? (e as Error)).message }));
    return go(req, back, { error: "generic" });
  }
}

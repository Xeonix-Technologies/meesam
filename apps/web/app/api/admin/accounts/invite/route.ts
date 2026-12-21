import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession, newToken } from "@/lib/session";
import { createSignupInvite, staffRoles, withdrawSignupInvite } from "@/lib/staff";
import { sendSignupInviteMail } from "@/lib/mail";

export const runtime = "nodejs";

/** How long an invitation's link works, in days: configuration (SIGNUP_INVITE_DAYS), 14 when unset. */
const days = (): number => { const n = Number.parseInt(process.env.SIGNUP_INVITE_DAYS ?? "", 10); return Number.isFinite(n) && n >= 1 && n <= 60 ? n : 14; };

/** System Admin → Accounts: invite an address to open an account while sign-up is closed, or withdraw a waiting invitation (migration 0245). System administrators only. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  if (!(await staffRoles(session)).includes("system_admin")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/admin`;
  const action = String(form.get("action") ?? "");
  try {
    if (action === "withdraw") {
      const id = String(form.get("invite_id") ?? "");
      if (!/^[0-9a-f-]{36}$/.test(id)) return go(req, back, { error: "generic" }, "invite");
      await withdrawSignupInvite(session, id);
      return go(req, back, { saved: "inviteWithdrawn" }, "invite");
    }
    const email = String(form.get("email") ?? "").trim().toLowerCase().slice(0, 254);
    const mailLocale = String(form.get("mail_locale") ?? "") === "ar" ? "ar" : "en";
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) return go(req, back, { error: "inviteEmail" }, "invite");
    const { token, hash } = newToken();
    try { await createSignupInvite(session, email, hash, days()); }
    catch (e) {
      const code = (e as { code?: string; cause?: { code?: string } }).cause?.code ?? (e as { code?: string }).code ?? "";
      if (code === "23505") return go(req, back, { error: "inviteExists" }, "invite");
      if (code === "22023") return go(req, back, { error: "inviteEmail" }, "invite");
      throw e;
    }
    try { await sendSignupInviteMail(email, mailLocale, token, days()); }
    catch (e) {
      console.error(JSON.stringify({ level: "error", at: "admin.invite.mail", message: (e as Error).message }));
      return go(req, back, { error: "inviteMail" }, "invite");
    }
    return go(req, back, { saved: "invited" }, "invite");
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "admin.invite", message: ((e as Error & { cause?: Error }).cause ?? (e as Error)).message }));
    return go(req, back, { error: "generic" }, "invite");
  }
}

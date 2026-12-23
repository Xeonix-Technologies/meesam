import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { closeAccount, reopenAccount, staffRoles } from "@/lib/staff";

export const runtime = "nodejs";

/**
 * System Admin → Accounts: close an account, or reopen one closed within the days of the rule (migration 0247;
 * Founder rulings 22 Dec 2026). System administrators only. Closing needs a written reason and a tick; staff see
 * the account, never its trademarks.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  if (!(await staffRoles(session)).includes("system_admin")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/admin`;
  const action = String(form.get("action") ?? "");
  const id = String(form.get("account_id") ?? "");
  if (!/^[0-9a-f-]{36}$/.test(id)) return go(req, back, { error: "closeWhich" }, "close");
  const code = (e: unknown) => (e as { cause?: { code?: string } }).cause?.code ?? (e as { code?: string }).code ?? "";
  try {
    if (action === "reopen") {
      try {
        const out = await reopenAccount(session, id);
        return go(req, back, out > 0 ? { saved: "reopenedLeft", n: String(out) } : { saved: "reopened" }, "closed");
      } catch (e) {
        if (code(e) === "23505") return go(req, back, { error: "reopenAddress" }, "closed");
        if (code(e) === "22023") return go(req, back, { error: "reopenLate" }, "closed");
        if (code(e) === "P0002") return go(req, back, { error: "reopenNot" }, "closed");
        throw e;
      }
    }
    const reason = String(form.get("reason") ?? "").trim().slice(0, 500);
    if (form.get("confirm_close") !== "on") return go(req, back, { error: "closeTick" }, "close");
    if (reason.length < 5) return go(req, back, { error: "closeReason" }, "close");
    try { await closeAccount(session, id, reason); }
    catch (e) {
      if (code(e) === "P0002") return go(req, back, { error: "closeWhich" }, "close");
      if (code(e) === "22023") return go(req, back, { error: "closeReason" }, "close");
      throw e;
    }
    return go(req, back, { saved: "closed" }, "closed");
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "admin.accounts.close", message: ((e as Error & { cause?: Error }).cause ?? (e as Error)).message }));
    return go(req, back, { error: "generic" }, "close");
  }
}

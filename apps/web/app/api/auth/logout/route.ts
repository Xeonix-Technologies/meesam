import { localeOf, redirectTo } from "@/lib/auth";
import { destroySession } from "@/lib/session";

export const runtime = "nodejs";

export async function POST(req: Request) {
  const form = await req.formData();
  await destroySession();
  // from "This link is for another account" on the reset page: back to the same reset link, now signed out (migration 0195)
  if (form.get("next") === "reset") {
    const token = String(form.get("token") ?? "").slice(0, 200);
    if (/^[A-Za-z0-9_-]+$/.test(token)) return redirectTo(req, `/${localeOf(form)}/reset-password`, { token });
  }
  return redirectTo(req, form.get("next") === "login" ? `/${localeOf(form)}/login` : `/${localeOf(form)}`);
}

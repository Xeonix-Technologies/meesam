import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { requestFilling, staffRoles } from "@/lib/staff";

export const runtime = "nodejs";

/** System Admin → Filling: ask the worker for a rehearsal of the one-time filling from staging, or for the filling itself. System administrators only. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  if (!(await staffRoles(session)).includes("system_admin")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/admin/filling`;
  const real = String(form.get("action") ?? "") === "run";
  if (real && form.get("confirm_fill") !== "on") return go(req, back, { error: "tick" });
  try {
    await requestFilling(session, real ? "run" : "rehearsal");
    return go(req, back, { saved: real ? "run" : "rehearsal" });
  } catch (e) {
    const err = e as Error & { cause?: { code?: string; message?: string } };
    const code = err.cause?.code;
    if (code === "55006") return go(req, back, { error: "busy" });
    if (code === "23505") return go(req, back, { error: "done" });
    if (code === "P0002") return go(req, back, { error: "rehearseFirst" });
    console.error(JSON.stringify({ level: "error", at: "admin.filling", message: err.cause?.message ?? err.message }));
    return go(req, back, { error: "generic" });
  }
}

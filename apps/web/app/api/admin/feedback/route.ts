import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { handleFeedback, staffRoles } from "@/lib/staff";

export const runtime = "nodejs";

/** System Admin → Feedback: set one message's state, kind and private note (Founder, 20 Dec 2026). System administrators only; the database checks it too. */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  if (!(await staffRoles(session)).includes("system_admin")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/admin/feedback`;
  // the filter the person was looking through is kept
  const keep: Record<string, string> = {};
  for (const k of ["state", "sort", "q"]) { const v = String(form.get(`keep_${k}`) ?? "").slice(0, 100); if (v) keep[k] = v; }
  const id = String(form.get("id") ?? "");
  const state = String(form.get("state") ?? "");
  const sort = String(form.get("sort") ?? "");
  const note = String(form.get("note") ?? "").slice(0, 2000);
  if (!/^[0-9a-f-]{36}$/.test(id) || !["new", "handling", "done"].includes(state) || !["", "fault", "wish", "question", "praise"].includes(sort)) return go(req, back, { ...keep, error: "generic" });
  try {
    await handleFeedback(session, id, state, sort, note);
    return go(req, back, { ...keep, saved: "1" });
  } catch {
    return go(req, back, { ...keep, error: "generic" });
  }
}

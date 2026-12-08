import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { setMarkEmail } from "@/lib/ops";
import { go } from "@/lib/guard";

export const runtime = "nodejs";

/**
 * Operations Console → Figures → Marks printed under one name: the e-mail of one printed mark, added or corrected
 * (migration 0178; Founder ruling 8 Dec 2026). The watch operations lead or a System Administrator only; the database
 * checks it again and logs the change. The registry's print is kept as printed beside it.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("system_admin")) return new NextResponse(null, { status: 404 });
  const raw = String(form.get("back") ?? "");
  const back = raw.startsWith(`/${locale}/ops/figures/marks?`) ? raw.replace(/[&?](saved|error)=[^&]*/g, "") : `/${locale}/ops/figures`;
  const join = back.includes("?") ? "&" : "?";
  const mark = String(form.get("mark") ?? "");
  const email = String(form.get("email") ?? "").trim().slice(0, 254);
  if (!/^[0-9a-f-]{36}$/.test(mark)) return go(req, `${back}${join}error=generic`);
  try {
    await setMarkEmail(session, mark, email);
    return go(req, `${back}${join}saved=markEmail`);
  } catch (e) {
    const c = (e as Error & { cause?: { code?: string; message?: string } }).cause;
    if (c?.code === "22023") return go(req, `${back}${join}error=email`);
    console.error(JSON.stringify({ level: "error", at: "ops.figures.markEmail", message: (c?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    return go(req, `${back}${join}error=generic`);
  }
}

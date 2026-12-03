import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { setAgentContact } from "@/lib/ops";
import { go } from "@/lib/guard";

export const runtime = "nodejs";

/**
 * Operations Console → Figures → Marks printed under one name: the contact details a person adds for that name
 * (migration 0141; Founder, 2 Dec 2026). The watch operations lead or a System Administrator only; the database
 * checks it again. Staff only; never shown to an account, and Meesam makes no contact from it.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  // back by the site's public address (behind Railway's proxy req.url is the container's own, which no browser can open)
  const to = (path: string) => go(req, path);
  if (!session) return to(`/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("system_admin")) return new NextResponse(null, { status: 404 });
  const code = String(form.get("registry") ?? "").trim().toUpperCase().slice(0, 4);
  const who = String(form.get("who") ?? "").slice(0, 600);
  // back to the page the form stood on: only a path of this page is taken
  const raw = String(form.get("back") ?? "");
  const back = raw.startsWith(`/${locale}/ops/figures/marks?`) ? raw.replace(/[&?](saved|error)=[^&]*/g, "") : `/${locale}/ops/figures?registry=${code}`;
  const data: Record<string, string> = {};
  for (const k of ["address", "phone", "email", "website", "person", "note"]) data[k] = String(form.get(k) ?? "").trim().slice(0, 1000);
  try {
    await setAgentContact(session, code, who, data);
    return to(`${back}&saved=contact`);
  } catch (e) {
    const c = (e as Error & { cause?: { code?: string; message?: string } }).cause;
    if (c?.code === "22023" && /e-mail/.test(c.message ?? "")) return to(`${back}&error=email`);
    console.error(JSON.stringify({ level: "error", at: "ops.figures.contact", message: (c?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    return to(`${back}&error=generic`);
  }
}

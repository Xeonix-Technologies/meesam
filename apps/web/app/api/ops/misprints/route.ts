import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { setPrintFix } from "@/lib/ops";

export const runtime = "nodejs";

/**
 * Operations Console → Reading → Words printed with a "?" (migration 0169): the watch operations lead or a System
 * Administrator types what the registry's print should read. The database checks the role again and records who
 * decided; the print itself is never changed.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("system_admin")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/ops/reading`;
  const id = String(form.get("id") ?? "");
  const reading = String(form.get("reading") ?? "").replace(/\s+/g, " ").trim().slice(0, 600);
  if (!/^[0-9a-f-]{36}$/.test(id) || !reading) return go(req, back, { error: "generic" }, "misprints");
  // still a "?" beside an Arabic letter: the word is not whole yet
  if (/[\u0621-\u064A\u0671-\u06D3][?\uFFFD]|[?\uFFFD][\u0621-\u064A\u0671-\u06D3]/.test(reading)) return go(req, back, { error: "misprintWhole" }, "misprints");
  try { await setPrintFix(session, id, reading); return go(req, back, { saved: "misprint" }, "misprints"); }
  catch (e) {
    console.error(JSON.stringify({ level: "error", at: "ops.misprints", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    const msg = (e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "";
    return go(req, back, { error: /one reading for each word/.test(msg) ? "misprintWords" : /whole reading/.test(msg) ? "misprintWhole" : "generic" }, "misprints");
  }
}

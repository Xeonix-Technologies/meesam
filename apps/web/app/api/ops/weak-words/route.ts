import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { setWeakWords } from "@/lib/ops";

export const runtime = "nodejs";

/**
 * Operations Console → Weak words (migration 0155): the watch operations lead or a System Administrator saves the list,
 * one word or phrase per line, English and Arabic apart. The database checks the role again, makes a new engine
 * version (never an edit of the old one) and logs who changed what.
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("system_admin")) return new NextResponse(null, { status: 404 });
  const back = `/${locale}/ops/weak-words`;
  const lines = (name: string) => String(form.get(name) ?? "").slice(0, 30_000).split(/\r?\n|[,،]/).map((l) => l.replace(/\s+/g, " ").trim()).filter(Boolean);
  const en = lines("en"), ar = lines("ar");
  const note = String(form.get("note") ?? "").trim().slice(0, 500);
  if (en.length > 300 || ar.length > 300) return go(req, back, { error: "many" });
  try { await setWeakWords(session, en, ar, note); return go(req, back, { saved: "saved" }); }
  catch (e) {
    console.error(JSON.stringify({ level: "error", at: "ops.weak_words", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
    return go(req, back, { error: "generic" });
  }
}

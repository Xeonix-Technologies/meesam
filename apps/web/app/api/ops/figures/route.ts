import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { loadRegisteredAgents, setAgentKind, setAgentKnown } from "@/lib/ops";

export const runtime = "nodejs";

/**
 * Operations Console → Figures: the registry's own list of registered agents, pasted by the watch operations lead (Founder, 1 Dec 2026).
 * One name per line. If a line carries more columns (a tab, as when two spreadsheet columns are pasted), only the first is taken:
 * the list's e-mail addresses are never stored (rule 13: no contact lists).
 */
export async function POST(req: Request) {
  const form = await req.formData();
  const localeRaw = String(form.get("locale") ?? "");
  const locale = isLocale(localeRaw) ? localeRaw : "en";
  const session = await getSession();
  if (!session) return go(req, `/${locale}/login`);
  const roles = await staffRoles(session);
  if (!roles.includes("watch_lead") && !roles.includes("system_admin")) return new NextResponse(null, { status: 404 });
  const code = String(form.get("registry") ?? "").trim().toUpperCase().slice(0, 4);
  const back = `/${locale}/ops/figures`;
  const star = String(form.get("star") ?? "").slice(0, 600), unstar = String(form.get("unstar") ?? "").slice(0, 600);
  if (star || unstar) {
    // the lead marks a name as an agent he knows although it is not on the registry's list, or takes the mark off (migration 0140)
    const list = String(form.get("list") ?? "") === "owner" ? "owner" : "agent";
    try { await setAgentKnown(session, code, star || unstar, !!star); return go(req, back, { registry: code, list: star ? "agent" : list, saved: "known" }, "agents"); }
    catch (e) {
      console.error(JSON.stringify({ level: "error", at: "ops.figures.known", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
      return go(req, back, { registry: code, list, error: "move" }, "agents");
    }
  }
  const move = String(form.get("move") ?? "").slice(0, 600);
  if (move) {
    // a name is moved to the agents or to the owners (migration 0136); the page comes back on the list the person was on
    const to = String(form.get("to") ?? "") === "owner" ? "owner" : "agent";
    const list = String(form.get("list") ?? "") === "owner" ? "owner" : "agent";
    try { await setAgentKind(session, code, move, to); return go(req, back, { registry: code, list, saved: "moved" }, "agents"); }
    catch (e) {
      console.error(JSON.stringify({ level: "error", at: "ops.figures.kind", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
      return go(req, back, { registry: code, list, error: "move" }, "agents");
    }
  }
  const names = [...new Set(String(form.get("names") ?? "").slice(0, 400_000).split(/\r?\n/)
    .map((l) => (l.split("\t")[0] ?? "").replace(/\s+/g, " ").trim())
    .filter((l) => l && !l.includes("@") && !/^(agent name|name|\u0627\u0633\u0645 \u0627\u0644\u0648\u0643\u064a\u0644)$/i.test(l)))].slice(0, 5000);
  if (!code || names.length === 0) return go(req, back, { registry: code, error: "noNames" });
  try {
    await loadRegisteredAgents(session, code, names);
    return go(req, back, { registry: code, saved: "list" });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "ops.figures.registered", message: ((e as Error).message ?? "").slice(0, 200) }));
    return go(req, back, { registry: code, error: "generic" });
  }
}

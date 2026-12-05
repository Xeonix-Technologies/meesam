import { NextResponse } from "next/server";
import { isLocale } from "@meesam/i18n";
import { go } from "@/lib/guard";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { decideNameGroups, joinAgentNames, keepNamesApart } from "@/lib/ops";

export const runtime = "nodejs";

/**
 * Operations Console → Figures → names printed in more than one way: a person's decisions on the groups shown
 * (Founder, 1 Dec 2026). "same" counts a group's names together, "apart" keeps them apart and stops asking, "later"
 * leaves the group as it is. The watch operations lead or a System Administrator only; the database checks it again.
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
  const asked = String(form.get("level") ?? "");
  const level = asked === "wording" || asked === "near" ? asked : "spelling";
  const back = `/${locale}/ops/figures/names`;
  if (String(form.get("action") ?? "") === "join") {
    // names the person knows to be one office, one per line, as printed (migration 0134)
    const names = [...new Set(String(form.get("names") ?? "").slice(0, 20_000).split(/\r?\n/).map((l) => l.replace(/^[\s*•·-]+/, "").replace(/\s+/g, " ").trim()).filter(Boolean))].slice(0, 40);
    if (names.length < 2) return go(req, back, { registry: code, level, error: "joinFew" });
    try {
      const n = await joinAgentNames(session, code, names);
      return go(req, back, { registry: code, level, joined: String(n) });
    } catch (e) {
      const c = (e as Error & { cause?: { code?: string; message?: string } }).cause;
      if (c?.code === "P0002") return go(req, back, { registry: code, level, error: "joinMissing" });
      if (c?.code === "22023") return go(req, back, { registry: code, level, error: "joinFew" });
      console.error(JSON.stringify({ level: "error", at: "ops.figures.names.join", message: (c?.message ?? (e as Error).message ?? "").slice(0, 200) }));
      return go(req, back, { registry: code, level, error: "generic" });
    }
  }
  const count = Math.min(200, Math.max(0, Number(form.get("count") ?? 0) || 0));
  if (level === "near") {
    // near names (migration 0135): "same" joins the cluster's names as printed; "different" keeps every pair of the cluster apart
    const list = (v: FormDataEntryValue | null): string[] => { try { const a: unknown = JSON.parse(String(v ?? "[]")); return Array.isArray(a) ? a.filter((x): x is string => typeof x === "string" && x.length > 0 && x.length <= 600).slice(0, 60) : []; } catch { return []; } };
    let done = 0;
    try {
      for (let i = 0; i < count; i++) {
        const d = String(form.get(`d${i}`) ?? ""), names = list(form.get(`n${i}`)), cores = list(form.get(`c${i}`));
        // every core of each line (a line can hold spellings already counted together); the line's own core when absent
        const lineCores = ((): string[][] => { try { const a: unknown = JSON.parse(String(form.get(`a${i}`) ?? "[]")); return Array.isArray(a) && a.length === cores.length
          ? a.map((x, k) => (Array.isArray(x) ? x.filter((y): y is string => typeof y === "string" && y.length > 0 && y.length <= 600).slice(0, 20) : [cores[k]!])) : cores.map((c) => [c]); } catch { return cores.map((c) => [c]); } })();
        if (d === "same" && names.length > 1) {
          // the ticked names are one office; a name whose tick was taken off is another one, kept apart from each ticked name
          const on = names.map((_, k) => form.get(`p${i}_${k}`) !== null);
          const same = names.filter((_, k) => on[k]);
          if (same.length < 2) continue;
          // a cluster whose names are already on one line is refused by the database as "not two names": nothing to do
          try { done += await joinAgentNames(session, code, same); } catch (e) { if ((e as Error & { cause?: { code?: string } }).cause?.code !== "22023") throw e; }
          const inCores = new Set(lineCores.filter((_, k) => on[k]).flat()), pairs: [string, string][] = [];
          lineCores.forEach((cs, k) => { if (!on[k]) for (const c of cs) if (c && !inCores.has(c)) for (const s of inCores) if (s) pairs.push([c, s]); });
          if (pairs.length > 0 && cores.length === names.length) { await keepNamesApart(session, code, pairs.slice(0, 2000)); done += names.length - same.length; }
        } else if (d === "apart" && cores.length > 1) {
          const pairs: [string, string][] = [];
          for (let x = 0; x < lineCores.length; x++) for (let y = x + 1; y < lineCores.length; y++) for (const a of lineCores[x]!) for (const b of lineCores[y]!) if (a && b && a !== b) pairs.push([a, b]);
          await keepNamesApart(session, code, pairs.slice(0, 2000));
          done += cores.length;
        }
      }
      return go(req, back, { registry: code, level, saved: String(done) });
    } catch (e) {
      console.error(JSON.stringify({ level: "error", at: "ops.figures.names.near", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 200) }));
      return go(req, back, { registry: code, level, error: "generic" });
    }
  }
  const same: string[] = [], apart: string[] = [];
  for (let i = 0; i < count; i++) {
    const key = String(form.get(`k${i}`) ?? "").slice(0, 600), d = String(form.get(`d${i}`) ?? "");
    if (!key) continue;
    if (d === "same") same.push(key); else if (d === "apart") apart.push(key);
  }
  try {
    const n = same.length + apart.length > 0 ? await decideNameGroups(session, code, level, same, apart) : 0;
    return go(req, back, { registry: code, level, saved: String(n) });
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "ops.figures.names", message: ((e as Error).message ?? "").slice(0, 200) }));
    return go(req, back, { registry: code, level, error: "generic" });
  }
}

import { coreOf, pairKey } from "@/lib/agentNames";

/**
 * New client names that are nearly the same as a client the agency already has, or as another new name of the same
 * file (Founder rulings 21 Dec 2026, plan row 146: "A. Ask"). Pure functions. Two names are near when, once folded,
 *   - they differ only in the words of the company form (Co, LLC, ذ.م.م), or
 *   - one is the other with a single word more (at least two words in common), or
 *   - they are eight letters or more and differ by one letter.
 * Each new name gets one question at most, and a question is only ever a question: the agency answers "the same
 * client" or "a different client", and a name it does not answer is added as a new client. A pair the agency already
 * said is different is not asked about again.
 */
export interface NearSide { name: string; key: string; fold: string | null; rows?: number }
export interface ClientQuestion { name: string; other: string; /** the other name is a client already in the list (else it is new in this file too) */ mine: boolean; why: "form" | "word" | "letter" }

const near1 = (a: string[], b: string[]): boolean => {
  if (a.length === b.length) {
    let diff = 0;
    for (let k = 0; k < a.length; k++) if (a[k] !== b[k] && ++diff > 1) return false;
    return diff === 1;
  }
  if (Math.abs(a.length - b.length) !== 1) return false;
  const [sh, lo] = a.length < b.length ? [a, b] : [b, a];
  let k = 0;
  while (k < sh.length && sh[k] === lo[k]) k++;
  while (k < sh.length && sh[k] === lo[k + 1]) k++;
  return k === sh.length;
};

interface Target { name: string; key: string; mine: boolean; tokens: string[]; core: string; letters: string[] }

export function clientQuestions(fresh: NearSide[], mine: NearSide[], formWords: ReadonlySet<string>, apart: ReadonlySet<string>, limit = 20): { list: ClientQuestion[]; more: number } {
  const prep = (x: NearSide, isMine: boolean): Target | null => {
    if (!x.fold) return null;
    const { tokens, core } = coreOf(x.fold, formWords);
    return core ? { name: x.name, key: x.key, mine: isMine, tokens, core, letters: [...core] } : null;
  };
  const targets: Target[] = [];
  const byCore = new Map<string, Target[]>();
  const byLess = new Map<string, Target[]>();   // a target with one of its words taken out
  const push = (m: Map<string, Target[]>, k: string, t: Target) => { const l = m.get(k); if (l) l.push(t); else m.set(k, [t]); };
  const lessOf = (t: Target) => (t.tokens.length >= 3 ? t.tokens.map((_, i) => t.tokens.filter((_, x) => x !== i).join("")) : []);
  const register = (t: Target) => { targets.push(t); push(byCore, t.core, t); for (const l of lessOf(t)) if (l !== t.core) push(byLess, l, t); };
  for (const m of mine) { const t = prep(m, true); if (t) register(t); }

  const ok = (f: Target, t: Target | undefined): t is Target => Boolean(t) && t!.key !== f.key && !apart.has(pairKey(f.key, t!.key));
  const out: ClientQuestion[] = [];
  let budget = 3_000_000;   // letter-by-letter comparisons, so that a very long file stays quick
  const order = [...fresh].sort((a, b) => (b.rows ?? 0) - (a.rows ?? 0) || a.name.localeCompare(b.name));
  for (const x of order) {
    const f = prep(x, false);
    if (!f) continue;
    let hit: Target | undefined; let why: ClientQuestion["why"] = "form";
    hit = (byCore.get(f.core) ?? []).find((t) => ok(f, t));
    if (!hit) {
      why = "word";
      hit = (byLess.get(f.core) ?? []).find((t) => ok(f, t));                                    // the other has one word more
      if (!hit) for (const l of lessOf(f)) { hit = l !== f.core ? (byCore.get(l) ?? []).find((t) => ok(f, t)) : undefined; if (hit) break; }   // this one has one word more
    }
    if (!hit && f.letters.length >= 8 && budget > 0) {
      why = "letter";
      for (const t of targets) {
        if (Math.abs(t.letters.length - f.letters.length) > 1) continue;
        budget -= f.letters.length;
        if (near1(f.letters, t.letters) && ok(f, t)) { hit = t; break; }
        if (budget <= 0) break;
      }
    }
    if (hit) out.push({ name: x.name, other: hit.name, mine: hit.mine, why });
    else register(f);   // a name with a question of its own is not offered as the other side of another
  }
  return { list: out.slice(0, limit), more: Math.max(0, out.length - limit) };
}

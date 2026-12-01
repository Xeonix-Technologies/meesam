/**
 * Agent names that are nearly the same (Founder, 1 Dec 2026: one agency printed four ways; "do this checking again for
 * the whole list to avoid any duplications"). Pure functions: the console gives every printed name of a registry and
 * gets back the clusters that look like one office and are not counted on one line yet. Two names are near when,
 * once their company words are left out,
 *   - they are the same letters, or
 *   - they differ by one letter (one more, one less, one other, or two neighbours swapped), or
 *   - one is the other with a single word more.
 * A cluster is only ever a proposal: a person decides (rule 13; nothing is merged by itself).
 */
export interface NearName { agent_key: string; name: string; marks: number; counts_as: string; fold: string }
export interface NearCluster { cores: string[]; marks: number; names: { name: string; marks: number; /** the name without its company words: what a "different" decision is kept by */ core: string }[] }

const SEP = "\u0001";
export const pairKey = (a: string, b: string) => (a < b ? a + SEP + b : b + SEP + a);

/** A folded name without its company words and without single letters: its words, and those words written together. */
export function coreOf(fold: string, formWords: ReadonlySet<string>): { tokens: string[]; core: string } {
  const tokens = fold.split(" ").filter((w) => [...w].length > 1 && !formWords.has(w));
  return { tokens, core: tokens.join("") || fold.replace(/ /g, "") };
}

export function nearClusters(rows: NearName[], formWords: ReadonlySet<string>, apart: ReadonlySet<string>): NearCluster[] {
  const byCore = new Map<string, { tokens: string[]; rows: NearName[] }>();
  for (const r of rows) {
    if (!r.fold) continue;
    const { tokens, core } = coreOf(r.fold, formWords);
    if (!core) continue;
    const e = byCore.get(core) ?? { tokens, rows: [] };
    e.rows.push(r);
    byCore.set(core, e);
  }
  const cores = [...byCore.keys()];
  const at = new Map(cores.map((c, i) => [c, i]));
  const parent = cores.map((_, i) => i);
  const find = (i: number): number => { let r = i; while (parent[r] !== r) r = parent[r]!; while (parent[i] !== r) { const nx = parent[i]!; parent[i] = r; i = nx; } return r; };
  const link = (i: number, j: number) => { if (i === j || apart.has(pairKey(cores[i]!, cores[j]!))) return; const a = find(i), b = find(j); if (a !== b) parent[a] = b; };

  // one word more or less (at least three words in common)
  for (const [core, e] of byCore) {
    if (e.tokens.length < 4) continue;
    for (let k = 0; k < e.tokens.length; k++) {
      const less = e.tokens.filter((_, x) => x !== k).join("");
      const j = at.get(less);
      if (j !== undefined && less !== core) link(at.get(core)!, j);
    }
  }
  // one letter more, less or other, or two neighbouring letters swapped: two names are linked when taking one letter
  // out of each (or out of one of them) leaves the same letters. Every name is looked at once, so a long list stays quick.
  const seen = new Map<string, number>();
  const meet = (k: string, i: number) => { const j = seen.get(k); if (j === undefined) seen.set(k, i); else link(i, j); };
  cores.forEach((c, i) => {
    const l = [...c];
    if (l.length < 8) return;
    meet(c, i);
    for (let k = 0; k < l.length; k++) { if (k > 0 && l[k] === l[k - 1]) continue; meet(l.slice(0, k).join("") + l.slice(k + 1).join(""), i); }
  });
  const groups = new Map<number, string[]>();
  cores.forEach((c, i) => { const r = find(i); const g = groups.get(r) ?? []; g.push(c); groups.set(r, g); });
  const out: NearCluster[] = [];
  for (const g of groups.values()) {
    const members = g.flatMap((c) => byCore.get(c)!.rows.map((r) => ({ ...r, core: c })));
    if (new Set(members.map((m) => m.counts_as)).size < 2) continue;   // already counted on one line, or a single name
    members.sort((a, b) => b.marks - a.marks || a.name.localeCompare(b.name));
    out.push({ cores: g.sort(), marks: members.reduce((a, m) => a + m.marks, 0), names: members.map((m) => ({ name: m.name, marks: m.marks, core: m.core })) });
  }
  return out.sort((a, b) => b.marks - a.marks || (a.names[0]?.name ?? "").localeCompare(b.names[0]?.name ?? ""));
}

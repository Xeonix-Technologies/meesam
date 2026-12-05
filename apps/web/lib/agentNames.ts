/**
 * Agent names that are nearly the same (Founder, 1 Dec 2026: one agency printed four ways; "do this checking again for
 * the whole list to avoid any duplications"). Pure functions: the console gives every printed name of a registry and
 * gets back the clusters that look like one office and are not counted on one line yet. Two names are near when,
 * once their company words are left out,
 *   - they are the same letters, or
 *   - they differ by one letter (one more, one less, one other, or two neighbours swapped), or
 *   - one is the other with a single word more, or
 *   - they have the same P.O. box and their first words are the same or one letter apart (Founder, 1 Dec 2026: "the
 *     address in both are the same, this is one way to link"). A box alone links nothing: many companies share one;
 *     the same holds for the whole address, or
 *   - they have the same telephone or the same e-mail (Founder, 2 Dec 2026), whatever their wording: this is how an
 *     Arabic and an English name of one company meet. A telephone or e-mail used by many names (a consultant who
 *     files for others under their names) links nothing.
 * A cluster is only ever a proposal: a person decides (rule 13; nothing is merged by itself).
 */
export interface NearName { agent_key: string; name: string; marks: number; counts_as: string; fold: string; /** the P.O. box of a name that filed for itself (0137) */ box?: string | null;
  /** fingerprints of the telephone, the e-mail and the whole address printed for a name that filed for itself (0138): never the values themselves */ phone?: string | null; email?: string | null; addr?: string | null }
export type NearSign = "box" | "phone" | "email" | "address";
/** One line of a cluster: the printed names already counted together (by an earlier decision), shown once (Founder, 5 Dec 2026: "same name repeated"). */
export interface NearLine { name: string; marks: number; /** the name without its company words: what a "different" decision is kept by */ core: string; /** every core of the line's spellings */ cores: string[];
  box: string | null; /** the key the line is counted under, for "see its marks" */ key: string; /** the line's other printed spellings */ also: { name: string; marks: number }[] }
export interface NearCluster { cores: string[]; marks: number; names: NearLine[];
  /** the signs at least two names of the cluster have in common */ shared: NearSign[] }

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
  // one letter more, less or other, or two neighbouring letters swapped. Every name is looked at once, so a long list
  // stays quick: a name and each of its "one letter taken out" forms leave a fingerprint (two numbers worked out from
  // the letters, no text is built, so that tens of thousands of names fit in memory); two names with a fingerprint
  // in common are then compared letter by letter before they are linked.
  const letters = cores.map((c) => [...c]);
  const near1 = (a: string[], b: string[]): boolean => {
    if (a.length === b.length) {
      let first = -1, second = -1;
      for (let k = 0; k < a.length; k++) if (a[k] !== b[k]) { if (first < 0) first = k; else if (second < 0) second = k; else return false; }
      return second < 0 || (second === first + 1 && a[first] === b[second] && a[second] === b[first]);
    }
    if (Math.abs(a.length - b.length) !== 1) return false;
    const [sh, lo] = a.length < b.length ? [a, b] : [b, a];
    let k = 0;
    while (k < sh.length && sh[k] === lo[k]) k++;
    while (k < sh.length && sh[k] === lo[k + 1]) k++;
    return k === sh.length;
  };
  const seen = new Map<number, number>();
  const meet = (h1: number, h2: number, i: number) => {
    const key = (h1 >>> 0) * 2097152 + ((h2 >>> 0) & 0x1fffff);
    const j = seen.get(key);
    if (j === undefined) seen.set(key, i); else if (j !== i && find(i) !== find(j) && near1(letters[i]!, letters[j]!)) link(i, j);
  };
  const B1 = 1000003, B2 = 16777619;
  letters.forEach((l, i) => {
    const n = l.length;
    if (n < 8) return;
    const code = l.map((ch) => ch.codePointAt(0) ?? 0);
    // the value of the letters before a place, and of the letters from a place on, for two bases
    const p1 = new Int32Array(n + 1), p2 = new Int32Array(n + 1), s1 = new Int32Array(n + 2), s2 = new Int32Array(n + 2), w1 = new Int32Array(n + 1), w2 = new Int32Array(n + 1);
    w1[0] = 1; w2[0] = 1;
    for (let k = 0; k < n; k++) { p1[k + 1] = (Math.imul(p1[k]!, B1) + code[k]!) | 0; p2[k + 1] = (Math.imul(p2[k]!, B2) + code[k]!) | 0; w1[k + 1] = Math.imul(w1[k]!, B1); w2[k + 1] = Math.imul(w2[k]!, B2); }
    for (let k = n - 1; k >= 0; k--) { s1[k] = (Math.imul(code[k]!, w1[n - 1 - k]!) + s1[k + 1]!) | 0; s2[k] = (Math.imul(code[k]!, w2[n - 1 - k]!) + s2[k + 1]!) | 0; }
    meet(p1[n]!, p2[n]!, i);
    for (let k = 0; k < n; k++) {
      if (k > 0 && l[k] === l[k - 1]) continue;
      meet((Math.imul(p1[k]!, w1[n - 1 - k]!) + s1[k + 1]!) | 0, (Math.imul(p2[k]!, w2[n - 1 - k]!) + s2[k + 1]!) | 0, i);
    }
  });
  seen.clear();
  // the same P.O. box, and first words that are the same or one letter apart. A box used by many names (a business
  // centre, a free zone) says nothing, so it is left out.
  const boxes = new Map<string, number[]>();
  cores.forEach((c, i) => { for (const b of new Set(byCore.get(c)!.rows.map((r) => r.box).filter((x): x is string => !!x))) { const l = boxes.get(b) ?? []; l.push(i); boxes.set(b, l); } });
  // the same word; or one of them is the other with one letter more; or, for words of five letters and more, one letter changed
  const firstNear = (a: string, b: string) => {
    if (a === b) return true;
    const x = [...a], y = [...b];
    if (Math.min(x.length, y.length) < 3 || Math.abs(x.length - y.length) > 1) return false;
    const less = (l: string[]) => l.map((_, k) => l.slice(0, k).join("") + l.slice(k + 1).join(""));
    if (x.length !== y.length) return (x.length > y.length ? less(x).includes(b) : less(y).includes(a));
    return x.length >= 5 && x.filter((c, k) => c !== y[k]).length === 1;
  };
  const sameAddr = new Map<string, number[]>(), sameContact = new Map<string, number[]>();
  cores.forEach((c, i) => {
    const rows = byCore.get(c)!.rows;
    const put = (m: Map<string, number[]>, k: string) => { const l = m.get(k) ?? []; if (!l.includes(i)) l.push(i); m.set(k, l); };
    for (const r of rows) { if (r.addr) put(sameAddr, r.addr); if (r.phone) put(sameContact, "p" + r.phone); if (r.email) put(sameContact, "e" + r.email); }
  });
  for (const m of [boxes, sameAddr]) for (const l of m.values()) {
    if (l.length < 2 || l.length > 25) continue;
    for (let x = 0; x < l.length; x++) for (let y = x + 1; y < l.length; y++) {
      const i = l[x]!, j = l[y]!;
      const fa = byCore.get(cores[i]!)!.tokens[0], fb = byCore.get(cores[j]!)!.tokens[0];
      if (fa && fb && firstNear(fa, fb)) link(i, j);
    }
  }
  // the same telephone or e-mail: the names need not look alike; one used by more than five names is not a company's own
  for (const l of sameContact.values()) {
    if (l.length < 2 || l.length > 5) continue;
    for (let x = 1; x < l.length; x++) link(l[0]!, l[x]!);
  }
  const groups = new Map<number, string[]>();
  cores.forEach((c, i) => { const r = find(i); const g = groups.get(r) ?? []; g.push(c); groups.set(r, g); });
  const out: NearCluster[] = [];
  for (const g of groups.values()) {
    const members = g.flatMap((c) => byCore.get(c)!.rows.map((r) => ({ ...r, core: c })));
    if (new Set(members.map((m) => m.counts_as)).size < 2) continue;   // already counted on one line, or a single name
    // the printed names an earlier decision already counts together are one line, under the spelling printed most often
    const byLine = new Map<string, typeof members>();
    for (const m of members) { const l = byLine.get(m.counts_as) ?? []; l.push(m); byLine.set(m.counts_as, l); }
    const lines: (NearLine & { first: string })[] = [...byLine.entries()].map(([key, l]) => {
      l.sort((a, b) => b.marks - a.marks || a.name.localeCompare(b.name));
      const top = l[0]!;
      return { name: top.name, marks: l.reduce((a, m) => a + m.marks, 0), core: top.core, cores: [...new Set(l.map((m) => m.core))], key,
        box: top.box ?? l.find((m) => m.box)?.box ?? null, also: l.slice(1).map((m) => ({ name: m.name, marks: m.marks })),
        first: byCore.get(top.core)?.tokens[0] ?? top.core };
    });
    // names that look alike sit next to each other: by their first word, the word with most marks first
    const firstMarks = new Map<string, number>();
    for (const l of lines) firstMarks.set(l.first, (firstMarks.get(l.first) ?? 0) + l.marks);
    lines.sort((a, b) => (firstMarks.get(b.first)! - firstMarks.get(a.first)!) || a.first.localeCompare(b.first) || b.marks - a.marks || a.name.localeCompare(b.name));
    out.push({ cores: g.sort(), marks: members.reduce((a, m) => a + m.marks, 0), names: lines.map(({ first: _f, ...l }) => l),
      shared: (["box", "phone", "email", "address"] as const).filter((k) => {
        const v = members.map((m) => (k === "address" ? m.addr : m[k])).filter((x): x is string => !!x);
        return new Set(v).size < v.length;
      }) });
  }
  return out.sort((a, b) => b.marks - a.marks || (a.names[0]?.name ?? "").localeCompare(b.names[0]?.name ?? ""));
}

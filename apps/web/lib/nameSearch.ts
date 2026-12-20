/**
 * Finding a name printed in Arabic by typing it in Latin letters (Founder, 15 Dec 2026: typing his agent's name in
 * English on "Agents in the bulletins" found nothing, typing it in Arabic found it; wanted for the pilot).
 *
 * Most agents' names in the UAE bulletins are English names written in Arabic letters («رويال براند كوربوريشن»), so
 * both spellings are reduced to the consonants they share ("rlbrndkrbrshn") and compared word by word; the few
 * ordinary words that are translated rather than spelled out («مكتب», «الملكية الفكرية») are matched through a short
 * list. It proposes names to a person, who still chooses one and confirms it; it never ties anything by itself.
 * Plain functions with no imports: the page runs them in the browser on the names it already holds.
 */

const AR: Record<string, string> = {
  "ب": "b", "پ": "b", "ت": "t", "ث": "t", "ط": "t", "ج": "g", "غ": "g", "گ": "g", "ح": "", "ه": "", "ة": "", "خ": "k", "ق": "k", "ك": "k",
  "د": "d", "ذ": "d", "ض": "d", "ر": "r", "ز": "z", "ظ": "z", "س": "s", "ص": "s", "ش": "sh", "چ": "sh", "ف": "f", "ڤ": "f", "ل": "l", "م": "m", "ن": "n",
};
const squeeze = (s: string) => s.replace(/(.)\1+/g, "$1");

/** The consonants of one Arabic word, in Latin letters; the article and the joined "و", "لل", "بال" are left out. */
export function arabicKey(word: string): string {
  const w = word.replace(/[\u064B-\u0652\u0640]/g, "").replace(/^(وال|بال|كال|فال|لل|ال)/, "");
  let out = "";
  for (const ch of w) out += AR[ch] ?? "";
  return squeeze(out);
}

/** The consonants of one word typed in Latin letters, written the way an Arabic spelling of it would keep them. */
export function latinKey(word: string): string {
  let w = word.toLowerCase().replace(/[^a-z]/g, "");
  w = w.replace(/tion|sion/g, "shn").replace(/ph/g, "f").replace(/ch|sch/g, "sh").replace(/ck/g, "k").replace(/kh|gh/g, (m) => (m === "kh" ? "k" : "g")).replace(/th/g, "t").replace(/x/g, "ks").replace(/qu/g, "k");
  w = w.replace(/c(?=[eiy])/g, "s").replace(/c/g, "k").replace(/q/g, "k").replace(/p/g, "b").replace(/v/g, "f").replace(/j/g, "g");
  return squeeze(w.replace(/sh/g, "S").replace(/[aeiouywh]/g, "").replace(/S/g, "sh"));
}

/** Ordinary words that the bulletins translate and do not spell out. English word, then the Arabic words it may stand for. */
const WORDS: Record<string, string[]> = {
  office: ["مكتب"], bureau: ["مكتب"], intellectual: ["فكرية", "فكريه"], property: ["ملكية", "ملكيه"], ip: ["ملكية", "فكرية"], trademark: ["علامات", "علامة"], trademarks: ["علامات"],
  marks: ["علامات"], patent: ["براءات", "براءة"], patents: ["براءات"], law: ["محاماة", "قانونية", "قانون"], legal: ["قانونية", "محاماة"], lawyers: ["محامون", "محاماة"],
  advocates: ["محامون", "محاماة"], attorneys: ["محامون", "محاماة"], consultants: ["استشارات", "مستشارون"], consultancy: ["استشارات"], consulting: ["استشارات"],
  group: ["مجموعة"], company: ["شركة"], firm: ["مكتب", "شركة"], international: ["دولية", "عالمية"], global: ["عالمية"], services: ["خدمات"], agency: ["وكالة"],
  agents: ["وكلاء"], registration: ["تسجيل"], business: ["أعمال", "اعمال"], commercial: ["تجارية"], gulf: ["خليج"], emirates: ["إمارات", "امارات"], middle: ["أوسط", "اوسط"], east: ["شرق"],
};
/** Words that say a company's form, or nothing: never asked of the name. */
const SKIP = new Set(["llc", "l", "c", "co", "ltd", "limited", "fz", "fze", "fzco", "fzc", "plc", "inc", "the", "and", "for", "of", "in", "est", "establishment", "sole"]);

const near = (a: string, b: string): boolean => {
  if (a === b) return true;
  if (Math.min(a.length, b.length) >= 3 && (b.startsWith(a) || a.startsWith(b)) && Math.abs(a.length - b.length) <= 2) return true;
  if (a.length < 4 || Math.abs(a.length - b.length) > 1) return false;
  // one letter more, less or different
  let i = 0, j = 0, miss = 0;
  while (i < a.length && j < b.length) {
    if (a[i] === b[j]) { i++; j++; continue; }
    if (++miss > 1) return false;
    if (a.length > b.length) i++; else if (b.length > a.length) j++; else { i++; j++; }
  }
  return miss + (a.length - i) + (b.length - j) <= 1;
};

/**
 * The names, best first, that the words typed in Latin letters may stand for. Every typed word that says something
 * must be found in the name, spelled out or translated; a name that carries fewer other words comes first.
 */
export function namesLike<T extends { name: string }>(typed: string, names: T[], limit = 8): T[] {
  const asked = typed.toLowerCase().split(/[^a-z]+/).filter((w) => w.length > 1 && !SKIP.has(w));
  if (asked.length === 0) return [];
  const scored: Array<{ x: T; hits: number; extra: number }> = [];
  for (const x of names) {
    const words = x.name.split(/[\s\-–،,.()\/&]+/).filter(Boolean);
    const plain = words.map((w) => w.replace(/[\u064B-\u0652\u0640]/g, "").replace(/^(وال|بال|لل|ال|و(?=ال))/, ""));
    const keys = words.map(arabicKey).filter((k) => k.length > 0);
    const used = new Set<number>();
    let all = true, hits = 0;
    for (const w of asked) {
      const said = WORDS[w];
      if (said && plain.some((p) => said.some((s) => p === s || p.endsWith(s)))) { hits++; continue; }
      const k = latinKey(w);
      if (k.length < 2) continue;
      const at = keys.findIndex((q, i) => !used.has(i) && near(k, q));
      if (at >= 0) { used.add(at); hits++; continue; }
      // an ordinary word ("company", "office") that this name neither translates nor spells out is not held against it
      if (!said) { all = false; break; }
    }
    if (all && hits > 0) scored.push({ x, hits, extra: words.length });
  }
  return scored.sort((a, b) => b.hits - a.hits || a.extra - b.extra).slice(0, limit).map((s) => s.x);
}

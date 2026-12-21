/**
 * Do the goods and services a registry published say something else than the record's own? (Founder, 14 Dec 2026:
 * "With the note"; plan row 126.) An advisory comparison only (rules 6 and 13): the record is never changed. Two texts
 * are the same when their letters and digits are, whatever their spaces, punctuation, letter case, Arabic marks and
 * the Arabic letters written two ways. Nothing is said when either side is empty, or when the registry's print carries
 * a "?" inside an Arabic word: that is a misprint, and the misprint note speaks of it.
 */
const fold = (s: string) => s.toLowerCase()
  .replace(/[\u064B-\u0655\u0640]/g, "")
  .replace(/[\u0623\u0625\u0622\u0671]/g, "\u0627").replace(/\u0649/g, "\u064A").replace(/\u0629/g, "\u0647").replace(/\u0624/g, "\u0648").replace(/\u0626/g, "\u064A")
  .replace(/[^\p{L}\p{N}]+/gu, "");

export function goodsDiffer(recordGoods: string, publishedGoods: string | null | undefined): boolean {
  const a = fold(recordGoods ?? ""), b = fold(publishedGoods ?? "");
  if (!a || !b) return false;
  if (/[\u0621-\u064A][?\uFFFD]|[?\uFFFD][\u0621-\u064A]/.test(publishedGoods ?? "")) return false;
  return a !== b;
}

/** The items of each side the other does not have, for the comparison on the Mark and classes tab. Items are cut at
 * the Arabic and Latin semicolons and at line ends, and compared the way goodsDiffer compares whole texts. */
export function goodsDiff(recordGoods: string, publishedGoods: string): { onlyPublished: string[]; onlyRecord: string[] } {
  const cut = (x: string) => x.split(/[;\u061B\n]+/).map((i) => i.trim().replace(/[.\u06D4]+$/, "").trim()).filter(Boolean);
  const a = cut(recordGoods ?? ""), b = cut(publishedGoods ?? "");
  const fa = new Set(a.map(fold)), fb = new Set(b.map(fold));
  return { onlyPublished: b.filter((i) => fold(i) && !fa.has(fold(i))), onlyRecord: a.filter((i) => fold(i) && !fb.has(fold(i))) };
}

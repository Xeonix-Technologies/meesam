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

/** A label that only names the class in front of an item ("للفئة : 35 -", "Class 35:") is not goods: it is left out
 * of the comparison, never out of the record (Founder's Oro Selekt, 21 Dec 2026: the label was the only difference). */
const CLASS_LABEL = /^\s*(?:\u0644?\u0644\u0641\u0626\u0629|\u0627\u0644\u0641\u0626\u0629|\u0641\u0626\u0629|class)\s*:?\s*\d{1,2}\s*[-\u2013\u2014:]\s*/i;
const items = (x: string) => x.split(/[;\u061B\n]+/).map((i) => i.replace(CLASS_LABEL, "").trim().replace(/[.\u06D4]+$/, "").trim()).filter(Boolean);

export function goodsDiffer(recordGoods: string, publishedGoods: string | null | undefined): boolean {
  const a = fold(items(recordGoods ?? "").join(";")), b = fold(items(publishedGoods ?? "").join(";"));
  if (!a || !b) return false;
  if (/[\u0621-\u064A][?\uFFFD]|[?\uFFFD][\u0621-\u064A]/.test(publishedGoods ?? "")) return false;
  return a !== b;
}

/** The items of each side the other does not have, for the comparison on the Mark and classes tab. Items are cut at
 * the Arabic and Latin semicolons and at line ends, and compared the way goodsDiffer compares whole texts. */
export function goodsDiff(recordGoods: string, publishedGoods: string): { onlyPublished: string[]; onlyRecord: string[] } {
  const a = items(recordGoods ?? ""), b = items(publishedGoods ?? "");
  const fa = new Set(a.map(fold)), fb = new Set(b.map(fold));
  return { onlyPublished: b.filter((i) => fold(i) && !fa.has(fold(i))), onlyRecord: a.filter((i) => fold(i) && !fb.has(fold(i))) };
}

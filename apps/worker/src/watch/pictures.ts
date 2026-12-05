/** Which image of a page is a mark's picture (see mark-pictures.ts). Pure: a listing in, the choice out. */
export interface PictureRule { min?: number; not?: Array<[number, number]> }

/**
 * per page, the number (within this listing) and size of the image that is the mark's picture.
 * Page decorations are never a mark (Founder, 5 Dec 2026: the ministry's heading was taken for marks): an image that
 * the file uses on three pages or more (the same object) is the page's, not a notice's. A heading put into the file again
 * on each page is caught after the cut by its picture (watch.fn_page_images_sweep, migration 0161), since a size rule
 * would also drop real marks where a bulletin prints every mark at one size. The office's emblem sizes named in the
 * source's settings (`not`) stay excluded too.
 */
export function picturesIn(listing: string, rule: PictureRule): Map<number, { num: number; w: number; h: number }> {
  const min = rule.min ?? 24;
  const not = new Set((rule.not ?? []).map(([w, h]) => `${w}x${h}`));
  const rows: Array<{ page: number; num: number; w: number; h: number; obj: string }> = [];
  for (const line of listing.split("\n").slice(2)) {
    const c = line.trim().split(/\s+/);
    if (c.length < 5 || c[2] !== "image") continue;
    const page = Number(c[0]); const num = Number(c[1]); const w = Number(c[3]); const h = Number(c[4]);
    if (!Number.isFinite(page) || !Number.isFinite(num) || !Number.isFinite(w) || !Number.isFinite(h)) continue;
    rows.push({ page, num, w, h, obj: c.length >= 12 ? `${c[10]}/${c[11]}` : "" });
  }
  const pagesOf = (key: (r: (typeof rows)[number]) => string) => {
    const m = new Map<string, Set<number>>();
    for (const r of rows) { const k = key(r); if (!k) continue; if (!m.has(k)) m.set(k, new Set()); m.get(k)!.add(r.page); }
    return m;
  };
  const byObj = pagesOf((r) => r.obj);
  const best = new Map<number, { num: number; w: number; h: number }>();
  for (const r of rows) {
    if (r.w < min || r.h < min || not.has(`${r.w}x${r.h}`)) continue;
    if (r.obj && (byObj.get(r.obj)?.size ?? 0) >= 3) continue;                                  // one image shown on many pages
    const b = best.get(r.page);
    if (!b || r.w * r.h > b.w * b.h) best.set(r.page, { num: r.num, w: r.w, h: r.h });
  }
  return best;
}

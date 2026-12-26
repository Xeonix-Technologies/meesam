/** Which image of a page is a mark's picture (see mark-pictures.ts). Pure: a listing in, the choice out. */
/**
 * `by: "position"` (a form whose notices share their pages, MoET's since 7 Dec 2026): a notice's picture is the image that
 * stands between the notice's first and last line, the one nearest the line of the field `at` ("mark" when not named); an
 * image the file uses for several notices (one applicant's logo on each of its marks) is then a mark's picture like any other.
 */
export interface PictureRule { min?: number; not?: Array<[number, number]>; by?: "position"; at?: string }

export interface PlacedImage { page: number; num: number; w: number; h: number; y: number }
type Place = { page: number; y: number };
const before = (a: Place, b: Place) => a.page < b.page || (a.page === b.page && a.y <= b.y);

/**
 * The image that is a notice's picture, by where it stands. Pure. `images` carry the middle of each image as page and height
 * down the page; `at` is the notice's own places (Entry.at). An image above the notice's first line or below its last is not
 * its own (the picture of the notice before or after it on the same page, a heading, a closing stamp).
 */
export function pictureAt(images: PlacedImage[], at: Record<string, Place> | undefined, rule: PictureRule): PlacedImage | null {
  const from = at?._start; const to = at?._end;
  if (!from || !to) return null;
  const min = rule.min ?? 24;
  const not = new Set((rule.not ?? []).map(([w, h]) => `${w}x${h}`));
  const inside = images.filter((i) => i.w >= min && i.h >= min && !not.has(`${i.w}x${i.h}`) && before(from, i) && before(i, { page: to.page, y: to.y + 0.03 }));
  if (inside.length === 0) return null;
  const line = at?.[rule.at ?? "mark"];
  if (!line) return inside.length === 1 ? inside[0]! : null;   // several images and no line to go by: nothing is guessed
  const far = (i: PlacedImage) => Math.abs(i.page - line.page) * 10 + Math.abs(i.y - line.y);
  return [...inside].sort((a, b) => far(a) - far(b))[0]!;
}

/** Where each image of a file's pages stands, from pdftohtml's XML listing (page, top, height in the page's own units). Pure. */
export function placesIn(xml: string): Map<number, number[]> {
  const out = new Map<number, number[]>();
  let page = 0; let height = 0;
  for (const m of xml.matchAll(/<page number="(\d+)"[^>]*?height="([\d.]+)"|<image top="(-?[\d.]+)"[^>]*?height="([\d.]+)"/g)) {
    if (m[1]) { page = Number(m[1]); height = Number(m[2]); if (!out.has(page)) out.set(page, []); continue; }
    if (!page || !height) continue;
    out.get(page)!.push((Number(m[3]) + Number(m[4]) / 2) / height);
  }
  return out;
}

/** The images of a listing (pdfimages -list), in the file's order, with their page and size. Pure. */
export function imagesIn(listing: string): Array<{ page: number; num: number; w: number; h: number }> {
  const rows: Array<{ page: number; num: number; w: number; h: number }> = [];
  for (const line of listing.split("\n").slice(2)) {
    const c = line.trim().split(/\s+/);
    if (c.length < 5 || c[2] !== "image") continue;
    const page = Number(c[0]); const num = Number(c[1]); const w = Number(c[3]); const h = Number(c[4]);
    if ([page, num, w, h].every(Number.isFinite)) rows.push({ page, num, w, h });
  }
  return rows;
}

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

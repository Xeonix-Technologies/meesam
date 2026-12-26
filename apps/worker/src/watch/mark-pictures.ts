import { mkdir, readdir, readFile, rm } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { sql } from "drizzle-orm";
import { putObject, vaultConfig, withRole, type Db, type Job } from "@meesam/db";
import { bringIssueAll } from "./read.js";
import { capture } from "./read-codes.js";
import { imagesIn, pictureAt, picturesIn, placesIn, type PictureRule, type PlacedImage } from "./pictures.js";
import { formsOf, markOf, type Entry, type FormSpec, type LabelsSpec } from "./labels.js";
import { PairsReader } from "./pairs.js";
import { words } from "./read-labels.js";

/**
 * The picture of each published mark, cut out of the issue and kept beside it (Founder, 24 Nov 2026: first step
 * toward comparing marks as pictures). A bulletin made with a word processor holds each mark's picture as an image
 * of its own inside the file; it is taken out as it is (pdfimages), never redrawn from the page.
 *
 * Which image on a notice's pages is the mark: the largest one that is at least `min` pixels wide and high
 * and is not one of the office's own images (its emblem), whose sizes the source's settings name
 * (fetch_spec.read.picture, data). A notice without such an image keeps no picture, and nothing is guessed.
 * The job is safe to run again: only marks that have no picture yet are looked at, verified or not.
 *
 * A form may carry a rule of its own (`forms[].picture`), used for its marks in place of the source's. With
 * `by: "position"` (MoET's form since 7 Dec 2026, whose notices share their pages and whose file uses one image for
 * every mark of an applicant that files the same logo) the picture is the image that stands inside the notice, found
 * from where the notice's lines and each image stand on the page (26 Dec 2026).
 */
type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

const CHUNK = 100;

export async function runMarkPictures(conn: Db, job: Job, log: Log): Promise<void> {
  const issueId = String((job.payload as { issue_id?: string }).issue_id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(issueId)) return;
  const q = <T>(query: ReturnType<typeof sql>) => withRole(conn, "meesam_worker", async (tx) => (await tx.execute(query)) as unknown as T[]);
  const issue = (await q<{ object_key: string | null; container: string | null; rule: PictureRule | null; read: LabelsSpec | null }>(sql`
    SELECT i.object_key, i.container, s.fetch_spec -> 'read' -> 'picture' AS rule, s.fetch_spec -> 'read' AS read
      FROM watch.publication_issue i JOIN watch.publication_source s ON s.id = i.source_id WHERE i.id = ${issueId}::uuid`))[0];
  if (!issue?.object_key || !issue.rule) return;
  const placed = new Map<string, FormSpec & { picture: PictureRule }>();
  for (const f of issue.read ? formsOf(issue.read) : []) {
    const rule = (f as FormSpec & { picture?: PictureRule }).picture;
    if (rule?.by === "position" && f.layout === "pairs" && f.kind === "marks") placed.set(f.key, { ...f, picture: rule });
  }
  const marks = await q<{ id: string; page: number; page_to: number | null; file: string | null; part: string | null; no: string | null }>(sql`
    SELECT m.id, m.application_no AS no, (m.extraction ->> 'page')::int AS page, CASE WHEN m.extraction ->> 'page_to' ~ '^[0-9]+$' THEN (m.extraction ->> 'page_to')::int END AS page_to,
           m.extraction ->> 'file' AS file, m.extraction ->> 'part' AS part
      FROM watch.published_mark m
     WHERE m.issue_id = ${issueId}::uuid AND m.extraction ->> 'page' ~ '^[0-9]+$' AND m.extraction ->> 'read_by' = 'labels' AND NOT (m.extraction ? 'image_key')
       AND COALESCE((m.extraction #>> '{image_rejected,times}')::int, 0) < 2 ORDER BY 4, 2`);   // refused twice as a page picture: none (0161)
  // the vectors follow the pictures, also for pictures cut out earlier (the picture service may have been switched on since)
  const queueEmbed = () => q(sql`SELECT platform.enqueue_job('watch.mark_embed', jsonb_build_object('issue_id', ${issueId}::uuid), now(), ${`watch.mark_embed:${issueId}:${job.id}`})`);
  if (marks.length === 0) { await queueEmbed(); return; }
  const dir = path.join(os.tmpdir(), `meesam-pictures-${issueId}`);
  await rm(dir, { recursive: true, force: true });
  await mkdir(dir, { recursive: true });
  let done = 0; let none = 0;
  try {
    const files = await bringIssueAll(dir, issue.object_key, issue.container);
    const bucket = vaultConfig("PUBLICATIONS");
    const base = issue.object_key.replace(/\.[A-Za-z0-9]+$/, "");
    for (const pdf of files) {
      const all = marks.filter((m) => (m.file ? m.file === path.basename(pdf) : files.length === 1));
      // the marks of a form whose pictures are found by where they stand
      for (const f of placed.values()) {
        const theirs = all.filter((m) => m.part === f.key && m.no);
        if (theirs.length === 0) continue;
        const got = await byPosition(pdf, f, theirs, dir, async (m, file, w, h, page, num) => {
          const key = `${base}.marks/${f.key}-p${page}-${num}.png`;
          await putObject(bucket, key, await readFile(file), "image/png");
          await q(sql`SELECT watch.fn_mark_picture_set(${issueId}::uuid, ${m.id}::uuid, ${key}, ${w}::int, ${h}::int)`);
        }, (page, message) => log("error", "mark_pictures.one", { issue: issueId, page, message }));
        done += got.done; none += got.none;
        log("info", "mark_pictures.placed", { issue: issueId, form: f.key, marks: theirs.length, stored: got.done, without_picture: got.none });
      }
      const mine = all.filter((m) => !(m.part && placed.has(m.part)));
      if (mine.length === 0) continue;
      const last = Math.max(...mine.map((m) => m.page_to ?? m.page));
      // the pictures of each stretch of pages, then the marks whose notice begins in it
      const found = new Map<number, { file: string; w: number; h: number }>();
      for (let a = 1; a <= last; a += CHUNK) {
        const b = Math.min(last, a + CHUNK - 1);
        if (!mine.some((m) => (m.page_to ?? m.page) >= a && m.page <= b)) continue;
        const list = await capture("pdfimages", ["-list", "-f", String(a), "-l", String(b), pdf], 20 * 60 * 1000);
        if (list.code === 127) throw new Error("pdfimages is not installed in this service");
        if (list.code !== 0) throw new Error(`the images of pages ${a} to ${b} could not be listed (pdfimages ended with code ${list.code})`);
        const want = picturesIn(list.out, issue.rule);
        if (want.size === 0) continue;
        const out = path.join(dir, `cut-${a}`);
        await mkdir(out, { recursive: true });
        const cut = await capture("pdfimages", ["-png", "-p", "-f", String(a), "-l", String(b), pdf, path.join(out, "x")], 30 * 60 * 1000);
        if (cut.code !== 0) throw new Error(`the images of pages ${a} to ${b} could not be taken out (pdfimages ended with code ${cut.code})`);
        const byNum = new Map<number, string>();
        for (const name of await readdir(out)) { const m = /-(\d+)\.png$/.exec(name); if (m) byNum.set(Number(m[1]), path.join(out, name)); }
        for (const [page, p] of want) { const f = byNum.get(p.num); if (f) found.set(page, { file: f, w: p.w, h: p.h }); }
        for (const m of mine) {
          if (m.page < a || m.page > b) continue;
          // the picture stands on the notice's first page; a notice that runs on may carry it on a later one in this stretch
          let pic: { file: string; w: number; h: number } | undefined; let at = m.page;
          for (let p = m.page; p <= Math.min(b, m.page_to ?? m.page) && !pic; p++) { pic = found.get(p); at = p; }
          if (!pic) { none += 1; continue; }
          try {
            const key = `${base}.marks/${m.part && /^[a-z0-9_]{1,40}$/.test(m.part) ? `${m.part}-` : ""}p${at}.png`;
            await putObject(bucket, key, await readFile(pic.file), "image/png");
            await q(sql`SELECT watch.fn_mark_picture_set(${issueId}::uuid, ${m.id}::uuid, ${key}, ${pic.w}::int, ${pic.h}::int)`);
            done += 1;
          } catch (e) {
            log("error", "mark_pictures.one", { issue: issueId, page: m.page, message: (e as Error).message.slice(0, 300) });
          }
        }
        found.clear();
        await rm(out, { recursive: true, force: true });
      }
    }
    log("info", "mark_pictures.done", { issue: issueId, marks: marks.length, stored: done, without_picture: none });
    await queueEmbed();
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

type PlacedMark = { id: string; page: number; page_to: number | null; no: string | null };

/**
 * The pictures of one file's marks of a form read by position. The file is read again as the reader reads it, only to learn
 * where each notice begins and ends; a notice is tied to its mark by its number (and by its page where the file prints a
 * number twice). A page where the two listings of its images disagree gives no picture either.
 */
async function byPosition(pdf: string, f: FormSpec & { picture: PictureRule }, marks: PlacedMark[], dir: string,
  keep: (m: PlacedMark, file: string, w: number, h: number, page: number, num: number) => Promise<void>,
  failed: (page: number, message: string) => void): Promise<{ done: number; none: number }> {
  const last = Math.max(...marks.map((m) => m.page_to ?? m.page));
  const reader = new PairsReader(f);
  const entries: Entry[] = [];
  // `from`: the first page of the stretch an image was listed in; an image's number counts from that page, so it is taken out of the same stretch
  const images: Array<PlacedImage & { from: number }> = [];
  for (let a = 1; a <= last; a += CHUNK) {
    const b = Math.min(last, a + CHUNK - 1);
    (await words(pdf, a, b)).forEach((p, i) => entries.push(...reader.feed(p, a + i)));
    const list = await capture("pdfimages", ["-list", "-f", String(a), "-l", String(b), pdf], 20 * 60 * 1000);
    if (list.code === 127) throw new Error("pdfimages is not installed in this service");
    if (list.code !== 0) throw new Error(`the images of pages ${a} to ${b} could not be listed (pdfimages ended with code ${list.code})`);
    const out = path.join(dir, `place-${a}`);
    await mkdir(out, { recursive: true });
    const where = await capture("pdftohtml", ["-xml", "-zoom", "1", "-nodrm", "-f", String(a), "-l", String(b), pdf, path.join(out, "x")], 30 * 60 * 1000);
    if (where.code === 127) throw new Error("pdftohtml is not installed in this service");
    if (where.code !== 0) throw new Error(`the places of the images of pages ${a} to ${b} could not be read (pdftohtml ended with code ${where.code})`);
    const places = placesIn(await readFile(path.join(out, "x.xml"), "utf8"));
    await rm(out, { recursive: true, force: true });
    const listed = imagesIn(list.out);
    for (const [page, ys] of places) {
      const here = listed.filter((i) => i.page === page);
      if (here.length !== ys.length) continue;   // the two listings disagree on this page: none of its images is placed
      here.forEach((i, k) => images.push({ ...i, y: ys[k]!, from: a }));
    }
  }
  entries.push(...reader.end_());
  const at = new Map<string, Entry[]>();
  for (const e of entries) { const no = markOf(e, f, "").application_no; if (no) at.set(no, [...(at.get(no) ?? []), e]); }
  const want = new Map<string, PlacedImage & { from: number }>();
  let none = 0;
  for (const m of marks) {
    // a number the file prints twice (issue 371 prints one on two pages): the notice that begins on the mark's own page
    const same = at.get(m.no!) ?? [];
    const e = same.length === 1 ? same[0] : same.find((x) => x.page === m.page);
    const pic = pictureAt(images, e?.at, f.picture) as (PlacedImage & { from: number }) | null;
    if (pic) want.set(m.id, pic); else none += 1;
  }
  let done = 0;
  const stretches = [...new Set([...want.values()].map((p) => p.from))].sort((x, y) => x - y);
  for (const a of stretches) {
    const b = Math.min(last, a + CHUNK - 1);
    const out = path.join(dir, `cut-${a}`);
    await mkdir(out, { recursive: true });
    // the same stretch as the listing, so that each image keeps the number the listing gave it
    const cut = await capture("pdfimages", ["-png", "-p", "-f", String(a), "-l", String(b), pdf, path.join(out, "x")], 30 * 60 * 1000);
    if (cut.code !== 0) throw new Error(`the images of pages ${a} to ${b} could not be taken out (pdfimages ended with code ${cut.code})`);
    const byNum = new Map<number, string>();
    for (const name of await readdir(out)) { const m = /-(\d+)\.png$/.exec(name); if (m) byNum.set(Number(m[1]), path.join(out, name)); }
    for (const m of marks) {
      const pic = want.get(m.id);
      if (!pic || pic.from !== a) continue;
      const file = byNum.get(pic.num);
      if (!file) { none += 1; continue; }
      try { await keep(m, file, pic.w, pic.h, pic.page, pic.num); done += 1; } catch (e) { failed(pic.page, (e as Error).message.slice(0, 300)); }
    }
    await rm(out, { recursive: true, force: true });
  }
  return { done, none };
}

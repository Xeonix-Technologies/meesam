import { createReadStream, createWriteStream, existsSync } from "node:fs";
import { mkdir, readdir, readFile, rm, writeFile } from "node:fs/promises";
import { join, extname, basename } from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { stat } from "node:fs/promises";
import { sql } from "drizzle-orm";
import { getObject, putObject, vaultConfig, withRole, type Db, type Job } from "@meesam/db";
import { parseCsv } from "./bench.js";

/**
 * The picture test bench (migration 0153; Founder, 4 Dec 2026). The Brazilian set's pictures (CMAD on Zenodo, imgs.rar,
 * CC BY 4.0) are fetched, matched to the pairs by their process numbers, stored in the publications bucket under
 * bench/cmad/, and given their vectors by Meesam's own picture service (EMBEDDINGS_URL), as a trademark's picture is.
 * Steps, each a short job of its own so that alerts and mail are never kept waiting (background priority):
 *   load   — download and unpack once into the worker's temporary folder, list the pairs and pictures to store;
 *   upload — store a slice of the pictures, then the next slice; at the end the pairs take their pictures;
 *   embed  — the picture service gives a slice of pictures their vectors, then the next slice.
 * A redeploy in the middle loses the temporary folder: the next upload step starts the load again.
 */
type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

const RECORD = "https://zenodo.org/api/records/10608109";
const UA = { "user-agent": "Meesam-watch/1.0 (+https://meesam.ae)" };
const DIR = "/tmp/bench-cmad";
const UPLOAD_SLICE = 1500;
const EMBED_SLICE = 100;
const TYPES: Record<string, string> = { ".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif", ".bmp": "image/bmp", ".webp": "image/webp", ".tif": "image/tiff", ".tiff": "image/tiff" };

interface Manifest { pairs: Array<{ ref: string; a: { en?: string }; b: { en?: string }; a_proc: string; b_proc: string }>; images: Record<string, string>; files: number; note?: string }

function run(cmd: string, args: string[], cwd: string): Promise<void> {
  return new Promise((ok, fail) => {
    const p = spawn(cmd, args, { cwd, stdio: ["ignore", "ignore", "pipe"] });
    let err = "";
    p.stderr.on("data", (d) => { err += String(d); });
    p.on("error", fail);
    p.on("close", (code) => (code === 0 ? ok() : fail(new Error(`${cmd} exited ${code}: ${err.slice(0, 300)}`))));
  });
}

async function walk(dir: string, out: string[], depth = 0): Promise<void> {
  for (const e of await readdir(dir, { withFileTypes: true })) {
    const p = join(dir, e.name);
    if (e.isFile()) out.push(p);
    else if (e.isDirectory() && depth < 5) await walk(p, out, depth + 1);
  }
}

/** The process number a picture's file name carries (its longest run of digits), or null. */
export function procOf(file: string): string | null {
  const runs = basename(file, extname(file)).match(/\d{5,}/g);
  return runs ? runs.sort((x, y) => y.length - x.length)[0]!.replace(/^0+(?=\d)/, "") : null;
}

/** Every row as a pair by its two process numbers, with or without wording (the columns found by their headings). */
export function cmadAllPairs(rows: string[][]): { pairs: Manifest["pairs"]; detail: string } {
  const head = (rows[0] ?? []).map((h) => h.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").trim());
  const at = (test: (h: string) => boolean) => head.map((h, i) => (test(h) ? i : -1)).filter((i) => i >= 0);
  const names = at((h) => /\b(nome|name|marca|mark)\b/.test(h) && !/natur|apresent|present/.test(h));
  const procs = at((h) => /process/.test(h));
  if (procs.length < 2) return { pairs: [], detail: `headings not recognised: ${head.join(" | ").slice(0, 600)}` };
  const pairs: Manifest["pairs"] = [];
  for (const r of rows.slice(1)) {
    // the pair's name keeps the numbers as printed (as the words' load, bench.ts); the pictures are matched without leading zeros
    const plRaw = (r[procs[0]!] ?? "").trim(), peRaw = (r[procs[1]!] ?? "").trim();
    const pl = plRaw.replace(/^0+(?=\d)/, ""), pe = peRaw.replace(/^0+(?=\d)/, "");
    if (!pl || !pe) continue;
    const later = names[0] !== undefined ? (r[names[0]] ?? "").trim().slice(0, 200) : "";
    const earlier = names[1] !== undefined ? (r[names[1]] ?? "").trim().slice(0, 200) : "";
    pairs.push({ ref: `${peRaw}/${plRaw}`.slice(0, 120), a: earlier ? { en: earlier } : {}, b: later ? { en: later } : {}, a_proc: pe, b_proc: pl });
  }
  return { pairs, detail: `${pairs.length} pairs` };
}

const keyOf = (proc: string, file: string) => `bench/cmad/${proc}${extname(file).toLowerCase() || ".png"}`;

/** A file's md5, read as a stream (the archive is about 240 MB). */
async function md5Of(file: string): Promise<string> {
  const h = createHash("md5");
  await pipeline(createReadStream(file), h);
  return h.digest("hex");
}

/** How many pictures a folder holds once unpacked. */
async function countPictures(dir: string): Promise<number> {
  if (!existsSync(dir)) return 0;
  const all: string[] = [];
  await walk(dir, all);
  return all.filter((f) => TYPES[extname(f).toLowerCase()]).length;
}

export async function runBenchPictures(conn: Db, job: Job, log: Log): Promise<void> {
  const p = job.payload as unknown as { set?: string; step?: string; offset?: number };
  if (p.set !== "cmad") return;
  const step = p.step ?? "load";
  const q = <T>(query: ReturnType<typeof sql>) => withRole(conn, "meesam_worker", async (tx) => (await tx.execute(query)) as unknown as T[]);
  const note = (status: "done" | "failed", added: number, seen: number, detail: string) =>
    q(sql`SELECT watch.fn_bench_import_log('cmad', ${status}, ${added}::int, ${seen}::int, ${`pictures: ${detail}`.slice(0, 1000)})`);
  const next = (payload: Record<string, unknown>) =>
    q(sql`SELECT platform.enqueue_job('watch.bench_pictures', ${JSON.stringify({ set: "cmad", ...payload })}::jsonb, now(), ${`watch.bench_pictures:cmad:${String(payload.step)}:${String(payload.offset ?? 0)}:${Date.now()}`}, 200::smallint)`);
  const manifestPath = join(DIR, "manifest.json");

  if (step === "load") {
    await rm(DIR, { recursive: true, force: true });
    await mkdir(DIR, { recursive: true });
    try {
      const rec = await fetch(RECORD, { headers: UA, signal: AbortSignal.timeout(60_000) });
      if (!rec.ok) throw new Error(`Zenodo record: ${rec.status}`);
      const files = ((await rec.json()) as { files?: Array<{ key?: string; size?: number; checksum?: string; links?: { self?: string; content?: string } }> }).files ?? [];
      const csv = files.find((f) => /\.csv$/i.test(f.key ?? "")), arc = files.find((f) => /\.(rar|zip|7z|tar|tgz|gz)$/i.test(f.key ?? ""));
      if (!csv || !arc) throw new Error(`the record's files are not a CSV and an archive: ${files.map((f) => f.key).join(", ").slice(0, 200)}`);
      // each file is checked against the size and md5 Zenodo gives for it, and downloaded again (up to three times) when it
      // arrived short or altered: an archive cut off in transit is what makes the unpacker fail on file after file
      for (const f of [csv, arc]) {
        const dest = join(DIR, String(f.key).replace(/[^\w.-]/g, "_"));
        const want = /^md5:([0-9a-f]{32})$/i.exec(f.checksum ?? "")?.[1]?.toLowerCase();
        let why = "";
        for (let attempt = 1; attempt <= 3; attempt++) {
          const res = await fetch(String(f.links?.content ?? f.links?.self), { headers: UA, signal: AbortSignal.timeout(45 * 60 * 1000) });
          if (res.status >= 500 && attempt < 3) { why = `Zenodo answered ${res.status} for ${f.key}`; await new Promise((r) => setTimeout(r, 30_000 * attempt)); continue; }   // Zenodo busy: wait and ask again
          if (!res.ok || !res.body) throw new Error(`Zenodo file ${f.key}: ${res.status}`);
          await pipeline(Readable.fromWeb(res.body as import("node:stream/web").ReadableStream), createWriteStream(dest));
          const size = (await stat(dest)).size;
          why = typeof f.size === "number" && size !== f.size ? `${f.key} arrived with ${size} of ${f.size} bytes`
            : want && (await md5Of(dest)) !== want ? `${f.key} arrived altered (its checksum does not match Zenodo's)` : "";
          if (!why) break;
          log("info", "bench_pictures.download_retry", { file: f.key, attempt, why });
        }
        if (why) throw new Error(`${why}, three times; Zenodo may be slow today, press the button again later`);
      }
      // unar first; if it cannot open every picture, bsdtar (libarchive) is tried too, and the fuller result is kept
      const arcPath = join(DIR, String(arc.key).replace(/[^\w.-]/g, "_"));
      let unpackNote = "";
      try { await run("unar", ["-q", "-o", join(DIR, "x"), arcPath], DIR); }
      catch (e) {
        const first = (e as Error).message.slice(0, 160);
        await mkdir(join(DIR, "y"), { recursive: true });
        try { await run("bsdtar", ["-xf", arcPath, "-C", join(DIR, "y")], DIR); } catch (e2) { log("info", "bench_pictures.bsdtar_failed", { message: (e2 as Error).message.slice(0, 200) }); }
        const [nx, ny] = [await countPictures(join(DIR, "x")), await countPictures(join(DIR, "y"))];
        if (ny > nx) { await rm(join(DIR, "x"), { recursive: true, force: true }); await run("mv", [join(DIR, "y"), join(DIR, "x")], DIR); }
        const kept = Math.max(nx, ny);
        if (kept === 0) throw new Error(`neither unpacker could open the archive (${first})`);
        unpackNote = `; some pictures could not be unpacked (${first})`;
        log("info", "bench_pictures.unpack_partial", { unar: nx, bsdtar: ny });
      }
      const all: string[] = [];
      await walk(join(DIR, "x"), all);
      const images: Record<string, string> = {};
      for (const f of all) {
        if (!TYPES[extname(f).toLowerCase()]) continue;
        const proc = procOf(f);
        if (proc && !images[proc]) images[proc] = f;
      }
      const raw = await readFile(join(DIR, String(csv.key).replace(/[^\w.-]/g, "_")));
      const text = raw.toString("utf8").includes("�") ? raw.toString("latin1") : raw.toString("utf8");
      const { pairs, detail } = cmadAllPairs(parseCsv(text));
      const withPics = pairs.filter((x) => images[x.a_proc] && images[x.b_proc]);
      if (withPics.length === 0) {
        const sample = all.slice(0, 5).map((f) => basename(f)).join(", ");
        await note("failed", 0, pairs.length, `no pair's two pictures found (${Object.keys(images).length} pictures by number; ${detail}; files such as ${sample})${unpackNote}`);
        return;
      }
      const used: Record<string, string> = {};
      for (const x of withPics) { used[x.a_proc] = images[x.a_proc]!; used[x.b_proc] = images[x.b_proc]!; }
      await writeFile(manifestPath, JSON.stringify({ pairs: withPics, images: used, files: all.length, note: unpackNote } satisfies Manifest));
      log("info", "bench_pictures.loaded", { pairs: withPics.length, pictures: Object.keys(used).length, files: all.length });
      await next({ step: "upload", offset: 0 });
    } catch (e) {
      await note("failed", 0, 0, (e as Error).message.slice(0, 900));
      log("error", "bench_pictures.load_failed", { message: (e as Error).message.slice(0, 300) });
    }
    return;
  }

  if (step === "upload") {
    if (!existsSync(manifestPath)) { await next({ step: "load" }); return; }   // the temporary folder was lost (a redeploy)
    const m = JSON.parse(await readFile(manifestPath, "utf8")) as Manifest;
    const procs = Object.keys(m.images).sort();
    const from = Number(p.offset ?? 0);
    const slice = procs.slice(from, from + UPLOAD_SLICE);
    const bucket = vaultConfig("PUBLICATIONS");
    const keys: string[] = [];
    for (const proc of slice) {
      const file = m.images[proc]!;
      if (!existsSync(file)) { await next({ step: "load" }); return; }
      await putObject(bucket, keyOf(proc, file), await readFile(file), TYPES[extname(file).toLowerCase()] ?? "application/octet-stream");
      keys.push(keyOf(proc, file));
    }
    await q(sql`SELECT watch.fn_bench_image_add(ARRAY(SELECT jsonb_array_elements_text(${JSON.stringify(keys)}::jsonb)))`);
    if (from + UPLOAD_SLICE < procs.length) { await next({ step: "upload", offset: from + UPLOAD_SLICE }); return; }
    // every picture stored: the pairs take their pictures (and the pairs with pictures only come in)
    let changed = 0;
    for (let i = 0; i < m.pairs.length; i += 1000) {
      const rows = m.pairs.slice(i, i + 1000).map((x) => ({ ref: x.ref, a: x.a, b: x.b, a_image_key: keyOf(x.a_proc, m.images[x.a_proc]!), b_image_key: keyOf(x.b_proc, m.images[x.b_proc]!),
        note: "INPI (Brazil) decision, CMAD" }));
      const r = await q<{ n: number }>(sql`SELECT watch.fn_bench_import_rows('cmad', ${JSON.stringify(rows)}::jsonb) AS n`);
      changed += Number(r[0]?.n ?? 0);
    }
    await note("done", changed, m.pairs.length, `${procs.length} pictures stored for ${m.pairs.length} pairs; their vectors follow${m.note ?? ""}`);
    await rm(DIR, { recursive: true, force: true }).catch(() => undefined);
    await next({ step: "embed" });
    return;
  }

  if (step === "embed") {
    const base = (process.env.EMBEDDINGS_URL ?? "").trim().replace(/\/+$/, "");
    if (!/^https?:\/\/[^\s/]+/.test(base)) { await note("failed", 0, 0, "EMBEDDINGS_URL is not set on the worker service"); return; }
    const health = await fetch(`${base}/health`, { signal: AbortSignal.timeout(20_000) })
      .then((r) => r.json() as Promise<{ models_loaded?: boolean; models?: string[]; error?: string | null }>)
      .catch((e: Error) => ({ models_loaded: false, models: [] as string[], error: e.message }));
    if (!health.models_loaded) throw new Error(`the picture service is not ready: ${String(health.error ?? "its model is not loaded yet").slice(0, 200)}`);
    const dino = (health.models ?? []).includes("dinov3");
    const rows = await q<{ key: string; need_siglip: boolean; need_dino: boolean }>(sql`SELECT * FROM watch.fn_bench_images_pending(${dino}::boolean, ${EMBED_SLICE + 1}::int)`);
    if (rows.length === 0) { await note("done", 0, 0, "every picture has its vectors; press Score all pairs now"); return; }
    const bucket = vaultConfig("PUBLICATIONS");
    for (const r of rows.slice(0, EMBED_SLICE)) {
      const obj = await getObject(bucket, r.key);
      const payload64 = obj.body.toString("base64");
      for (const model of [r.need_siglip ? "siglip2" : null, r.need_dino ? "dinov3" : null]) {
        if (!model) continue;
        const res = await fetch(`${base}/embed`, { method: "POST", headers: { "content-type": "application/json" }, signal: AbortSignal.timeout(120_000),
          body: JSON.stringify({ kind: "image", model, payload: payload64 }) });
        if (res.status === 422) { await q(sql`SELECT watch.fn_bench_image_set(${r.key}, ${model}, NULL, NULL, NULL, ${(await res.text()).slice(0, 200)})`); break; }
        if (!res.ok) throw new Error(`the picture service answered ${res.status}: ${(await res.text()).slice(0, 200)}`);
        const v = (await res.json()) as { dim: number; vector: number[]; engine: string; phash: string | null };
        if (v.dim !== 768 || !Array.isArray(v.vector) || v.vector.length !== 768 || !v.vector.every((x) => Number.isFinite(x))) throw new Error("the picture service returned a vector of another shape");
        await q(sql`SELECT watch.fn_bench_image_set(${r.key}, ${model}, ${`[${v.vector.join(",")}]`}, ${v.engine}, ${v.phash}, NULL)`);
      }
    }
    if (rows.length > EMBED_SLICE) await next({ step: "embed" });
    else await note("done", 0, 0, "every picture has its vectors; press Score all pairs now");
  }
}

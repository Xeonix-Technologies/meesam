import { spawn } from "node:child_process";
import { createWriteStream } from "node:fs";
import { mkdtemp, readdir, readFile, rm, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { sql } from "drizzle-orm";
import { withRole, type Db, type Job } from "@meesam/db";

/**
 * The watch's test bench (migration 0146): staff only; nothing here raises an alert or touches a trademark.
 *  - watch.bench_run: every pair scored by the watch's own word engine with the settings in force (in the database).
 *  - watch.bench_import: a public set of decided conflicts loaded as pairs that should alert. The first set is the
 *    Brazilian "Conflicting Marks Archive Dataset" (CMAD; INPI decisions; Zenodo record 10608109, CC BY 4.0, credited on
 *    the console page). Words only in this version; the pictures stay for the picture bench.
 */
type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

const CMAD_RECORD = "https://zenodo.org/api/records/10608109";
const UA = { "user-agent": "Meesam-watch/1.0 (+https://meesam.ae)" };

export async function runBenchRun(conn: Db, job: Job, log: Log): Promise<void> {
  const id = String((job.payload as { id?: string }).id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(id)) return;
  try {
    const r = await withRole(conn, "meesam_worker", async (tx) => (await tx.execute(sql`SELECT watch.fn_bench_run_do(${id}::uuid) AS s`)) as unknown as Array<{ s: unknown }>);
    log("info", "bench_run.done", { id, summary: r[0]?.s ?? null });
  } catch (e) {
    await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT watch.fn_bench_run_fail(${id}::uuid, ${(e as Error).message.slice(0, 500)})`));
    log("error", "bench_run.failed", { id, message: (e as Error).message.slice(0, 300) });
  }
}

/** A semicolon (or comma) separated file, with quoted fields. */
export function parseCsv(text: string): string[][] {
  const first = text.slice(0, text.indexOf("\n") > 0 ? text.indexOf("\n") : text.length);
  const sep = (first.match(/;/g)?.length ?? 0) >= (first.match(/,/g)?.length ?? 0) ? ";" : ",";
  const rows: string[][] = [];
  let row: string[] = [], cell = "", q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i]!;
    if (q) {
      if (c === '"') { if (text[i + 1] === '"') { cell += '"'; i++; } else q = false; } else cell += c;
    } else if (c === '"') q = true;
    else if (c === sep) { row.push(cell); cell = ""; }
    else if (c === "\n" || c === "\r") {
      if (c === "\r" && text[i + 1] === "\n") i++;
      row.push(cell); cell = "";
      if (row.some((x) => x.trim() !== "")) rows.push(row);
      row = [];
    } else cell += c;
  }
  row.push(cell);
  if (row.some((x) => x.trim() !== "")) rows.push(row);
  return rows;
}

/** Nice classes written in a cell ("NCL(11) 43", "43; 35"), without the edition number. */
export function classesOf(cell: string | undefined): string[] {
  const s = String(cell ?? "").replace(/NCL\s*\(\s*\d+\s*\)/gi, " ").replace(/\b(edi[cç][aã]o|edition)\s*\d+/gi, " ");
  return [...new Set((s.match(/\b\d{1,2}\b/g) ?? []).filter((n) => Number(n) >= 1 && Number(n) <= 45))];
}

/**
 * The CMAD rows as bench pairs. Each row holds the rejected mark and the registered one it conflicted with, eight
 * columns each (process number, name, status, presentation, nature, Nice, Vienna, application date): the first group
 * is the rejected (later) mark, the second the registered (earlier) one. The columns are found by their headings.
 */
export function cmadPairs(rows: string[][]): { pairs: Array<Record<string, unknown>>; detail: string } {
  const head = (rows[0] ?? []).map((h) => h.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").trim());
  const at = (test: (h: string) => boolean) => head.map((h, i) => (test(h) ? i : -1)).filter((i) => i >= 0);
  const names = at((h) => /\b(nome|name|marca|mark)\b/.test(h) && !/natur|apresent|present/.test(h));
  const procs = at((h) => /process/.test(h));
  const nice = at((h) => /nice|ncl/.test(h));
  if (names.length < 2 || procs.length < 2) return { pairs: [], detail: `headings not recognised: ${head.join(" | ").slice(0, 600)}` };
  const pairs: Array<Record<string, unknown>> = [];
  for (const r of rows.slice(1)) {
    const later = (r[names[0]!] ?? "").trim(), earlier = (r[names[1]!] ?? "").trim();
    const pl = (r[procs[0]!] ?? "").trim(), pe = (r[procs[1]!] ?? "").trim();
    if (!later || !earlier || !pl || !pe) continue;
    pairs.push({ ref: `${pe}/${pl}`.slice(0, 120), a: { en: earlier.slice(0, 200) }, b: { en: later.slice(0, 200) },
      a_classes: nice[1] !== undefined ? classesOf(r[nice[1]]) : [], b_classes: nice[0] !== undefined ? classesOf(r[nice[0]]) : [],
      note: "INPI (Brazil) decision, CMAD" });
  }
  return { pairs, detail: `columns: names ${names.slice(0, 2).join(",")}, process ${procs.slice(0, 2).join(",")}, nice ${nice.slice(0, 2).join(",")}` };
}

function run(cmd: string, args: string[], cwd: string): Promise<void> {
  return new Promise((ok, fail) => {
    const p = spawn(cmd, args, { cwd, stdio: ["ignore", "ignore", "pipe"] });
    let err = "";
    p.stderr.on("data", (d) => { err += String(d); });
    p.on("error", fail);
    p.on("close", (code) => (code === 0 ? ok() : fail(new Error(`${cmd} exited ${code}: ${err.slice(0, 300)}`))));
  });
}

async function findCsv(dir: string, depth = 0): Promise<string | null> {
  for (const e of await readdir(dir, { withFileTypes: true })) {
    const p = join(dir, e.name);
    if (e.isFile() && /\.csv$/i.test(e.name)) return p;
    if (e.isDirectory() && depth < 4) { const f = await findCsv(p, depth + 1); if (f) return f; }
  }
  return null;
}

const decode = (b: Buffer) => { const u = b.toString("utf8"); return (u.match(/�/g)?.length ?? 0) > 20 ? b.toString("latin1") : u; };

export async function runBenchImport(conn: Db, job: Job, log: Log): Promise<void> {
  const set = String((job.payload as { set?: string }).set ?? "");
  if (set !== "cmad") return;
  const note = (status: "done" | "failed", added: number, seen: number, detail: string) =>
    withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT watch.fn_bench_import_log(${set}, ${status}, ${added}::int, ${seen}::int, ${detail})`));
  const dir = await mkdtemp(join(tmpdir(), "bench-"));
  try {
    const rec = await fetch(CMAD_RECORD, { headers: UA, signal: AbortSignal.timeout(60_000) });
    if (!rec.ok) throw new Error(`Zenodo record: ${rec.status}`);
    const files = ((await rec.json()) as { files?: Array<{ key?: string; size?: number; links?: { self?: string; content?: string } }> }).files ?? [];
    const csv = files.find((f) => /\.csv$/i.test(f.key ?? ""));
    const zip = files.find((f) => /\.(zip|rar|7z|tar|tgz|gz)$/i.test(f.key ?? ""));
    const pick = csv ?? zip;
    const url = pick?.links?.content ?? pick?.links?.self;
    if (!pick || !url) throw new Error(`no CSV or archive among the record's files: ${files.map((f) => f.key).join(", ").slice(0, 300)}`);
    const res = await fetch(url, { headers: UA, signal: AbortSignal.timeout(30 * 60 * 1000) });
    if (!res.ok || !res.body) throw new Error(`Zenodo file ${pick.key}: ${res.status}`);
    const local = join(dir, String(pick.key).replace(/[^\w.-]/g, "_"));
    await pipeline(Readable.fromWeb(res.body as import("node:stream/web").ReadableStream), createWriteStream(local));
    let csvPath: string | null = local;
    if (!csv) {
      await run("unar", ["-q", "-o", join(dir, "x"), local], dir);
      csvPath = await findCsv(join(dir, "x"));
      if (!csvPath) throw new Error("the archive holds no CSV file");
    }
    log("info", "bench_import.file", { set, file: pick.key, bytes: (await stat(csvPath)).size });
    const rows = parseCsv(decode(await readFile(csvPath)));
    const { pairs, detail } = cmadPairs(rows);
    if (pairs.length === 0) { await note("failed", 0, Math.max(0, rows.length - 1), detail); return; }
    let added = 0;
    for (let i = 0; i < pairs.length; i += 1000) {
      const r = await withRole(conn, "meesam_worker", async (tx) => (await tx.execute(sql`SELECT watch.fn_bench_import_rows(${set}, ${JSON.stringify(pairs.slice(i, i + 1000))}::jsonb) AS n`)) as unknown as Array<{ n: number }>);
      added += Number(r[0]?.n ?? 0);
    }
    await note("done", added, rows.length - 1, `${pick.key}; ${detail}`);
    log("info", "bench_import.done", { set, added, rows: rows.length - 1 });
  } catch (e) {
    await note("failed", 0, 0, (e as Error).message.slice(0, 900));
    log("error", "bench_import.failed", { set, message: (e as Error).message.slice(0, 300) });
  } finally {
    await rm(dir, { recursive: true, force: true }).catch(() => undefined);
  }
}

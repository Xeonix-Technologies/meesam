import { spawn } from "node:child_process";
import { createReadStream, createWriteStream } from "node:fs";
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
  if (set === "ttab") return runTtabStep(conn, job, log);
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

// ---- The US Trademark Trial and Appeal Board's decisions (migration 0148; USPTO bulk data, public domain) ----

/**
 * Which cases count (Founder, 4 Dec 2026, from USPTO's annual file): oppositions and cancellations the board sustained (or
 * granted) after a trial, that is with the defendant's own evidence or briefs, an oral hearing or a submission for final
 * decision in the history, and no default, withdrawal, settlement or abandonment. Dismissed cases are not used: many set
 * identical marks against each other and were lost on priority or the goods. The file's own wordings, read 4 Dec 2026:
 * "BOARD'S DECISION: SUSTAINED", "BD DECISION: OPP SUSTAINED", "BD DECISION: CAN GRANTED", "BOARD'S DECISION: GRANTED".
 */
const TTAB_ALERT = /DECISION:.*(SUSTAINED|GRANTED)/;
const TTAB_MERITS = /SUBMITTED (FOR (FINAL )?DECISION|ON BRIEF)|FINAL DECISION|MAIN BRIEF|ORAL HEARING|\bD TESTIMONY|TESTIMONY FOR DEFENDANT|\bD NOTICE OF RELIANCE|DEFENDANT'?S NOTICE OF RELIANCE|D'?S? (TRIAL )?BRIEF|BRIEF FOR (DEFENDANT|APPLICANT|RESPONDENT)|SUMMARY JUDGMENT/;
const TTAB_PROCEDURAL = /W\/ ?O PREJ|WITHOUT PREJ|FAILURE TO|MOOT|WITHDRAW|SETTLE|ABANDON|DEFAULT|SURRENDER|NO ANSWER/;
/** Oppositions and cancellations: the two kinds of case that set one mark against another. */
const TTAB_KINDS = new Set(["OPP", "CAN"]);

const tag = (xml: string, name: string) => xml.match(new RegExp(`<${name}>([\\s\\S]*?)</${name}>`))?.[1]?.trim() ?? "";
const tags = (xml: string, name: string) => [...xml.matchAll(new RegExp(`<${name}>([\\s\\S]*?)</${name}>`, "g"))].map((m) => m[1]!.trim());
const unxml = (x: string) => x.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/\s+/g, " ").trim();

/**
 * One board case as a bench pair, or null. The plaintiff's mark (role P…) is the earlier mark, the defendant's (role D…)
 * the later one; the answer is the board's decision on the merits; a case with no such decision (default, withdrawal,
 * settlement) gives no pair. `seen` collects the history lines that speak of a decision, to show what the file says.
 */
export function ttabPair(entry: string, seen?: Set<string>): Record<string, unknown> | null {
  const head = entry.split("<party-information>")[0] ?? "";
  const kind = tag(head, "type-code").toUpperCase();
  const number = tag(head, "number");
  if (!number || !TTAB_KINDS.has(kind)) return null;
  const history = tags(entry, "history-text").map((h) => unxml(h).toUpperCase());
  if (seen && seen.size < 15) for (const h of history) if (/DECISION/.test(h) && seen.size < 15) seen.add(h.slice(0, 80));
  const decisions = history.filter((h) => /DECISION:/.test(h) && /(SUSTAINED|GRANTED|DISMISSED|DENIED)/.test(h));
  const won = decisions.some((h) => TTAB_ALERT.test(h));
  // sustained after a trial only (see above); a default anywhere in the case, or a procedural decision, is left out
  if (!won || decisions.some((h) => /(DISMISSED|DENIED)/.test(h)) || TTAB_PROCEDURAL.test(decisions.join(" | ")) || /DEFAULT/.test(history.join(" | ")) || !TTAB_MERITS.test(history.join(" | "))) return null;
  const mark = (role: string) => {
    for (const p of tags(entry, "party")) {
      if (!tag(p, "role-code").toUpperCase().startsWith(role)) continue;
      const m = tags(p, "mark-text").map(unxml).find((x) => x.length > 0);
      if (m) return m.slice(0, 200);
    }
    return "";
  };
  const a = mark("P"), b = mark("D");
  if (!a || !b) return null;
  const year = tag(head, "filing-date").slice(0, 4);
  return { ref: number.slice(0, 120), a: { en: a }, b: { en: b }, expected: "alert",
    note: `US TTAB ${kind === "OPP" ? "opposition" : "cancellation"} ${number}${year ? ` (${year})` : ""}, sustained after trial` };
}

const ODP = "https://api.uspto.gov/api/v1/datasets/products";
/** Which product holds the board's data: configuration first, then the names USPTO has used. */
const TTAB_PRODUCTS = () => (process.env.USPTO_TTAB_PRODUCT ? [process.env.USPTO_TTAB_PRODUCT] : ["TTABYR", "TRTYRAG", "TTABTDXF"]);

interface TtabPayload { set: "ttab"; files?: Array<{ name: string; uri: string }>; total?: number; added?: number; pairs?: number }

async function ttabFiles(key: string): Promise<{ product: string; files: Array<{ name: string; uri: string }> } | { error: string }> {
  const tried: string[] = [];
  for (const id of TTAB_PRODUCTS()) {
    const res = await fetch(`${ODP}/${encodeURIComponent(id)}?includeFiles=true`, { headers: { ...UA, "x-api-key": key }, signal: AbortSignal.timeout(60_000) });
    tried.push(`${id}: ${res.status}`);
    if (res.status === 401 || res.status === 403) return { error: `USPTO refused the key (USPTO_API_KEY): ${res.status}` };
    if (!res.ok) continue;
    const body = (await res.json()) as { bulkDataProductBag?: Array<{ productFileBag?: { fileDataBag?: Array<{ fileName?: string; fileDownloadURI?: string; fileDataToDate?: string }> } }> };
    const bag = body.bulkDataProductBag?.[0]?.productFileBag?.fileDataBag ?? [];
    const files = bag.filter((f) => f.fileDownloadURI && /\.(zip|xml)$/i.test(f.fileName ?? f.fileDownloadURI))
      .map((f) => ({ name: String(f.fileName ?? f.fileDownloadURI!.split("/").pop()), uri: f.fileDownloadURI! }));
    if (files.length > 0) {
      // a daily product has thousands of files: the newest ones only (configuration, USPTO_TTAB_MAX_FILES)
      const max = Number(process.env.USPTO_TTAB_MAX_FILES ?? 60);
      return { product: id, files: files.length > max ? files.slice(-max) : files };
    }
  }
  return { error: `no TTAB product with files found (${tried.join(", ")})` };
}

async function runTtabStep(conn: Db, job: Job, log: Log): Promise<void> {
  const p = job.payload as unknown as TtabPayload;
  const note = (status: "done" | "failed", added: number, seen: number, detail: string) =>
    withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT watch.fn_bench_import_log('ttab', ${status}, ${added}::int, ${seen}::int, ${detail})`));
  const key = process.env.USPTO_API_KEY;
  if (!key) { await note("failed", 0, 0, "USPTO_API_KEY is not set on the worker service"); return; }
  let files = p.files;
  if (!files) {
    const r = await ttabFiles(key);
    if ("error" in r) { await note("failed", 0, 0, r.error); return; }
    files = r.files;
    log("info", "bench_import.ttab.files", { product: r.product, files: files.length });
  }
  const [file, ...rest] = files;
  let added = Number(p.added ?? 0), pairs = Number(p.pairs ?? 0);
  if (file) {
    const dir = await mkdtemp(join(tmpdir(), "ttab-"));
    const seen = new Set<string>();
    try {
      const res = await fetch(file.uri, { headers: { ...UA, "x-api-key": key }, signal: AbortSignal.timeout(30 * 60 * 1000) });
      if (!res.ok || !res.body) throw new Error(`USPTO file ${file.name}: ${res.status}`);
      const local = join(dir, file.name.replace(/[^\w.-]/g, "_"));
      await pipeline(Readable.fromWeb(res.body as import("node:stream/web").ReadableStream), createWriteStream(local));
      const xmls: string[] = [];
      if (/\.xml$/i.test(local)) xmls.push(local);
      else {
        await run("unar", ["-q", "-o", join(dir, "x"), local], dir);
        const walk = async (d: string, depth: number): Promise<void> => {
          for (const e of await readdir(d, { withFileTypes: true })) {
            const q = join(d, e.name);
            if (e.isFile() && /\.xml$/i.test(e.name)) xmls.push(q);
            else if (e.isDirectory() && depth < 4) await walk(q, depth + 1);
          }
        };
        await walk(join(dir, "x"), 0);
      }
      let batch: Array<Record<string, unknown>> = [];
      const flush = async () => {
        if (batch.length === 0) return;
        const r = await withRole(conn, "meesam_worker", async (tx) => (await tx.execute(sql`SELECT watch.fn_bench_import_rows('ttab', ${JSON.stringify(batch)}::jsonb) AS n`)) as unknown as Array<{ n: number }>);
        added += Number(r[0]?.n ?? 0);
        batch = [];
      };
      for (const x of xmls) {
        // read the file in pieces, case by case, so that a large year never sits in memory whole
        let buf = "";
        for await (const chunk of createReadStream(x, { encoding: "utf8", highWaterMark: 1 << 20 })) {
          buf += chunk;
          let end: number;
          while ((end = buf.indexOf("</proceeding-entry>")) >= 0) {
            const one = ttabPair(buf.slice(0, end), seen);
            buf = buf.slice(end + 19);
            if (one) { pairs += 1; batch.push(one); if (batch.length >= 1000) await flush(); }
          }
        }
      }
      await flush();
      log("info", "bench_import.ttab.file", { file: file.name, pairs, added, decisions: [...seen].slice(0, 5) });
      // the last file, and not one decided case read: say what the files call their decisions, so that the reader can be fitted
      if (rest.length === 0 && pairs === 0) { await note("failed", 0, 0, `no decided case read; the history lines say, for example: ${[...seen].join(" | ") || "(none with DECISION)"}`.slice(0, 1000)); return; }
    } catch (e) {
      await note("failed", added, pairs, `${file.name}: ${(e as Error).message}`.slice(0, 900));
      log("error", "bench_import.ttab.failed", { file: file.name, message: (e as Error).message.slice(0, 300) });
      return;
    } finally {
      await rm(dir, { recursive: true, force: true }).catch(() => undefined);
    }
  }
  if (rest.length > 0) {
    const next: TtabPayload = { set: "ttab", files: rest, total: p.total ?? files.length, added, pairs };
    await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT platform.enqueue_job('watch.bench_import', ${JSON.stringify(next)}::jsonb, now(), ${`watch.bench_import:ttab:${rest.length}:${Date.now()}`})`));
    return;
  }
  await note("done", added, pairs, `US TTAB: ${p.total ?? files.length} files; ${pairs} decided cases read as pairs`);
}

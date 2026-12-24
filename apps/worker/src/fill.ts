import postgres from "postgres";
import { sql } from "drizzle-orm";
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { mkdtemp, rm, stat } from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { bucketConfig, getObjectFile, hasObject, putObjectFile, vaultConfig, type Db, type Job, type VaultConfig } from "@meesam/db";

/**
 * The one-time filling of production from staging (Founder rulings 22 and 23 Dec 2026; docs/production-filling-review.md).
 *
 * What registries published and the staff's reference work cross; every account, trademark, client, document, alert
 * and answer stays where it is. The job reads staging (a read-only link, FILL_SOURCE_DATABASE_URL, and staging's
 * publications bucket, FILL_SOURCE_PUBLICATIONS_*) and writes here. It is started by a System Administrator
 * (platform.fn_fill_request), first as a rehearsal: everything is done inside one transaction that is then undone,
 * and the counts are kept in platform.filling_run for the Founder to read. Nothing is removed and nothing that is
 * already here is changed: every row is added only where no row of the same identity exists.
 *
 * What to change in a row is asked of this database's own catalogue when the job runs, never listed by hand:
 *   - a column that points at a staff login gets the login named in the request (the Founder's: "my name");
 *   - a column that points at a registry or a source is translated (their identifiers differ between the two sides;
 *     a registry is the same by its code, a source by its registry and stream);
 *   - a column that points at a table that crosses: the row comes only if what it points at came;
 *   - a column that points at anything else (an account, a trademark record…) is left empty.
 */

type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

/** The tables that cross, parents first. `only`: a condition on staging's rows beyond the registry. */
const PLAN: Array<{ table: string; only?: string }> = [
  { table: "publication_issue", only: "t.source_id IN (SELECT s.id FROM watch.publication_source s WHERE s.registry_id = $1)" },
  { table: "read_run", only: "t.issue_id IN (SELECT i.id FROM watch.publication_issue i JOIN watch.publication_source s ON s.id = i.source_id WHERE s.registry_id = $1)" },
  { table: "read_part", only: "t.run_id IN (SELECT r.id FROM watch.read_run r JOIN watch.publication_issue i ON i.id = r.issue_id JOIN watch.publication_source s ON s.id = i.source_id WHERE s.registry_id = $1)" },
  { table: "published_mark" },
  { table: "published_notice" },
  { table: "page_image" },
  { table: "print_word" },
  { table: "print_vocab" },
  // a reading in use because its holder confirmed it, or because an account's certificate bears it out, rests on an account: it stays
  { table: "print_fix", only: "(t.source IS NULL OR t.source IN ('bulletin', 'list', 'person'))" },
  { table: "mark_email" },
  { table: "mark_email_change" },
  { table: "agent_form_word" },
  { table: "agent_name_decision" },
  { table: "agent_name_apart" },
  { table: "agent_name_kind" },
  { table: "agent_known" },
  { table: "agent_contact" },
  { table: "registered_agent" },
  { table: "engine_config" },
  { table: "threshold" },
  { table: "weak_words_change" },
  { table: "word_equiv" },
  { table: "bench_import" },
  { table: "bench_pair" },
  { table: "bench_image" },
  { table: "bench_meaning_run" },
  { table: "bench_meaning" },
  { table: "bench_run" },
  { table: "bench_result" },
  { table: "bench_names_run" },
  { table: "bench_names_result" },
  { table: "eval_pair" },
  { table: "label_pair" },
];
const FILE_COLUMN = /^(key|.*(object|image|page|picture|file|document|normalised)_key)$/;
/** File keys kept inside a jsonb column: a published mark's own picture and its cut page (migrations 0068, 0089). */
const JSON_FILE_KEYS: Record<string, Array<[string, string]>> = { published_mark: [["extraction", "image_key"], ["extraction", "page_key"]] };
const BATCH = 200;
const q = (s: string) => `"${s.replace(/"/g, '""')}"`;

interface Fk { cols: string[]; refSchema: string; refTable: string; refCols: string[]; nullable: boolean }
interface TableReport { table: string; read: number; added: number; already_here_or_left_out: number; changed: string[]; files: string[] }

class Undo extends Error {}

export async function runFill(db: Db, job: Job, log: Log): Promise<void> {
  const runId = String((job.payload as { run_id?: string }).run_id ?? "");
  const head = (await db.execute(sql`SELECT mode, requested_by, registry_code FROM platform.filling_run WHERE id = ${runId}::uuid AND finished_at IS NULL`)) as unknown as Array<{ mode: string; requested_by: string; registry_code: string }>;
  if (!head[0]) return;
  const { mode, requested_by: by, registry_code: code } = head[0];
  const rehearsal = mode !== "run";
  if (!/^[0-9a-f-]{36}$/i.test(by) || !/^[A-Z]{2}$/.test(code)) return;
  const report: { tables: TableReport[]; files?: { named: number; copied: number; here: number; missing: number }; notes: string[] } = { tables: [], notes: [] };
  const finish = async (ok: boolean, error: string | null) => {
    await db.execute(sql`UPDATE platform.filling_run SET finished_at = now(), ok = ${ok}, error = ${error}, report = ${JSON.stringify(report)}::jsonb WHERE id = ${runId}::uuid`);
  };
  // staging's database: either one link, or its parts (the password is then the only secret to carry across)
  const url = process.env.FILL_SOURCE_DATABASE_URL;
  const host = process.env.FILL_SOURCE_PGHOST; const password = process.env.FILL_SOURCE_PGPASSWORD;
  if (!url && !(host && password)) { await finish(false, "the link to staging's database is not set on the worker (FILL_SOURCE_PGHOST and FILL_SOURCE_PGPASSWORD, or FILL_SOURCE_DATABASE_URL)"); return; }
  // over a public address the link is encrypted; inside one environment's private network it need not be
  const inside = /\.railway\.internal([:/]|$)/.test(url ?? host ?? "");
  const opts = { max: 2, prepare: false, onnotice: () => {}, ssl: inside ? false : ("require" as const), connection: { default_transaction_read_only: "on" } as never };
  const src = url ? postgres(url, opts)
    : postgres({ ...opts, host: host!, port: Number(process.env.FILL_SOURCE_PGPORT ?? 5432), user: process.env.FILL_SOURCE_PGUSER ?? "postgres", password: password!, database: process.env.FILL_SOURCE_PGDATABASE ?? "railway" });
  try {
    // the two sides must be at the same migration: a column one side lacks would arrive empty
    const mine = (await db.execute(sql`SELECT max(name) AS name FROM platform.schema_migration`)) as unknown as Array<{ name: string }>;
    const theirs = await src.unsafe(`SELECT max(name) AS name FROM platform.schema_migration`);
    if (mine[0]?.name !== theirs[0]?.name) { await finish(false, `the two sides are not at the same migration: here ${mine[0]?.name}, staging ${theirs[0]?.name}`); return; }
    // an environment is never filled from itself: a rehearsal against itself is a test of the reading, the run is refused
    const idHere = (await db.execute(sql`SELECT (SELECT system_identifier::text FROM pg_control_system()) || '/' || current_database() AS id`)) as unknown as Array<{ id: string }>;
    const idThere = await src.unsafe(`SELECT (SELECT system_identifier::text FROM pg_control_system()) || '/' || current_database() AS id`);
    const itself = idHere[0]?.id === idThere[0]?.id;
    if (itself && !rehearsal) { await finish(false, "the source is this same database: an environment is not filled from itself"); return; }
    if (itself) report.notes.push("the source is this same database: this rehearsal tests the reading only");
    const srcReg = await src.unsafe(`SELECT id FROM registry.registry WHERE code = $1`, [code]);
    if (!srcReg[0]) { await finish(false, `staging has no registry ${code}`); return; }
    const srcRegistry = String(srcReg[0].id);

    // files first when it is for real: a row is of no use without its file. A rehearsal only counts them.
    const files = await fileKeys(src, srcRegistry);
    report.files = { named: files.size, copied: 0, here: 0, missing: 0 };
    if (files.size) {
      let from: VaultConfig; let to: VaultConfig;
      try { from = bucketConfig("FILL_SOURCE_PUBLICATIONS"); to = vaultConfig("PUBLICATIONS"); } catch (e) { await finish(false, (e as Error).message); return; }
      const keys = [...files];
      if (rehearsal) {
        // a sample is looked for on both sides, to prove the two storages answer
        for (const k of keys.slice(0, 5)) { if (await hasObject(from, k)) { if (await hasObject(to, k)) report.files.here += 1; } else report.files.missing += 1; }
        report.notes.push(`files: a sample of ${Math.min(5, keys.length)} was looked for; a rehearsal copies none`);
      } else {
        let i = 0;
        const absent: string[] = [];
        const one = async () => {
          for (;;) {
            const k = keys[i++]; if (k === undefined) return;
            try {
              if (await hasObject(to, k)) { report.files!.here += 1; continue; }
              await copyFile(from, to, k);
              report.files!.copied += 1;
            } catch (e) {
              // a file staging's own storage does not hold cannot be brought: it is named and does not stop the filling;
              // a file that is there and would not copy does
              let there = true;
              try { there = await hasObject(from, k); } catch { there = true; }
              if (there) { report.files!.missing += 1; } else { absent.push(k); }
              log("error", "fill.file", { key: k, there, message: (e as Error).message });
            }
            if ((report.files!.copied + report.files!.here) % 500 === 0) await db.execute(sql`UPDATE platform.filling_run SET report = ${JSON.stringify(report)}::jsonb WHERE id = ${runId}::uuid`);
          }
        };
        await Promise.all(Array.from({ length: 12 }, () => one()));
        if (absent.length) report.notes.push(`${absent.length} file(s) named on staging are not in staging's own storage and could not be brought: ${absent.slice(0, 5).join(", ")}${absent.length > 5 ? " …" : ""}`);
        if (report.files.missing > 0) { await finish(false, `${report.files.missing} files could not be copied; nothing was added to the database`); return; }
      }
    }

    try {
      await db.transaction(async (tx) => {
        const run = (text: string) => tx.execute(sql.raw(text)) as unknown as Promise<Array<Record<string, unknown>> & { count?: number }>;
        // the filling adds rows as they are: no trigger tells an account, queues a comparison or rewrites a value
        await run(`SET LOCAL session_replication_role = replica`);
        await run(`CREATE TEMP TABLE _map_registry (src uuid PRIMARY KEY, dst uuid NOT NULL) ON COMMIT DROP`);
        await run(`CREATE TEMP TABLE _map_source (src uuid PRIMARY KEY, dst uuid NOT NULL) ON COMMIT DROP`);
        await run(`CREATE TEMP TABLE _map_pair (src uuid PRIMARY KEY, dst uuid NOT NULL) ON COMMIT DROP`);
        const regs = await src.unsafe(`SELECT id, code FROM registry.registry`);
        await tx.execute(sql`INSERT INTO _map_registry SELECT (j ->> 'id')::uuid, g.id FROM jsonb_array_elements(${JSON.stringify(regs)}::jsonb) j JOIN registry.registry g ON g.code = j ->> 'code'`);
        const srcs = await src.unsafe(`SELECT s.id, g.code, s.stream::text AS stream FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id`);
        await tx.execute(sql`INSERT INTO _map_source SELECT (j ->> 'id')::uuid, s.id FROM jsonb_array_elements(${JSON.stringify(srcs)}::jsonb) j
                               JOIN registry.registry g ON g.code = j ->> 'code' JOIN watch.publication_source s ON s.registry_id = g.id AND s.stream::text = j ->> 'stream'`);
        await tx.execute(sql`SELECT watch.ensure_published_mark_partitions(g.id, 1) FROM registry.registry g WHERE g.code = ${code}`);
        const planned = new Set(PLAN.map((p) => p.table));
        let levelsVersion: number | null = null;

        for (const p of PLAN) {
          const rep: TableReport = { table: p.table, read: 0, added: 0, already_here_or_left_out: 0, changed: [], files: [] };
          report.tables.push(rep);
          const cols = await run(`SELECT a.attname AS name, a.attnotnull AS notnull, a.attgenerated <> '' AS generated, a.attidentity <> '' AS identity,
                                         pg_get_serial_sequence('watch.${p.table}', a.attname) AS seq
                                    FROM pg_attribute a WHERE a.attrelid = 'watch.${p.table}'::regclass AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum`);
          if (!cols.length) { report.notes.push(`${p.table}: not in this database`); continue; }
          const srcCols = new Set((await src.unsafe(`SELECT a.attname AS name FROM pg_attribute a WHERE a.attrelid = 'watch.${p.table}'::regclass AND a.attnum > 0 AND NOT a.attisdropped`)).map((c) => String(c.name)));
          const notNull = new Set(cols.filter((c) => c.notnull).map((c) => String(c.name)));
          const fks = (await run(`SELECT (SELECT array_agg(a.attname::text ORDER BY k.ord) FROM unnest(c.conkey) WITH ORDINALITY k(n, ord) JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k.n) AS cols,
                                         n.nspname AS ref_schema, r.relname AS ref_table,
                                         (SELECT array_agg(a.attname::text ORDER BY k.ord) FROM unnest(c.confkey) WITH ORDINALITY k(n, ord) JOIN pg_attribute a ON a.attrelid = c.confrelid AND a.attnum = k.n) AS ref_cols
                                    FROM pg_constraint c JOIN pg_class r ON r.oid = c.confrelid JOIN pg_namespace n ON n.oid = r.relnamespace
                                   WHERE c.contype = 'f' AND c.conrelid = 'watch.${p.table}'::regclass`)).map((f): Fk => {
            const fc = f.cols as string[];
            return { cols: fc, refSchema: String(f.ref_schema), refTable: String(f.ref_table), refCols: f.ref_cols as string[], nullable: fc.every((c) => !notNull.has(c)) };
          });
          await run(`DROP TABLE IF EXISTS _f`);
          await run(`CREATE TEMP TABLE _f ON COMMIT DROP AS TABLE watch.${q(p.table)} WITH NO DATA`);

          // the steps that fit each batch to this side, worked out once per table
          const steps: string[] = [];
          const translated = new Set<string>();
          for (const [col, map] of [["registry_id", "_map_registry"], ["source_id", "_map_source"]] as const) {
            if (cols.some((c) => c.name === col)) { steps.push(`UPDATE _f SET ${q(col)} = m.dst FROM ${map} m WHERE _f.${q(col)} = m.src`); translated.add(col); rep.changed.push(`${col}: translated`); }
          }
          for (const f of fks) {
            const one = f.cols.length === 1 ? f.cols[0]! : null;
            const ref = `${f.refSchema}.${f.refTable}`;
            const there = `NOT EXISTS (SELECT 1 FROM ${q(f.refSchema)}.${q(f.refTable)} r WHERE ${f.cols.map((c, i) => `r.${q(f.refCols[i]!)} = _f.${q(c)}`).join(" AND ")})`;
            const filled = f.cols.map((c) => `_f.${q(c)} IS NOT NULL`).join(" AND ");
            if (one && ref === "core.app_user") { steps.push(`UPDATE _f SET ${q(one)} = '${by}'::uuid WHERE ${q(one)} IS NOT NULL`); rep.changed.push(`${one}: the login that brought it in`); continue; }
            if (one && (ref === "registry.registry" || ref === "watch.publication_source") && !translated.has(one)) {
              steps.push(`UPDATE _f SET ${q(one)} = m.dst FROM ${ref === "registry.registry" ? "_map_registry" : "_map_source"} m WHERE _f.${q(one)} = m.src`);
              translated.add(one); rep.changed.push(`${one}: translated`);
            }
            // a bench pair this side already holds under another identifier (the public sets come by migration on both sides): what points at it follows it
            if (one && ref === "watch.bench_pair") { steps.push(`UPDATE _f SET ${q(one)} = m.dst FROM _map_pair m WHERE _f.${q(one)} = m.src`); rep.changed.push(`${one}: translated`); }
            if (f.refSchema === "watch" && f.refTable === p.table) continue;   // a row that points at another row of its own table
            const crosses = (f.refSchema === "watch" && (planned.has(f.refTable) || f.refTable === "publication_source")) || f.refSchema === "registry";
            if (crosses || !f.nullable) {
              steps.push(`DELETE FROM _f WHERE ${filled} AND ${there}`);
              if (!crosses) rep.changed.push(`${f.cols.join(", ")}: a row that needs ${ref} is left out`);
            } else {
              steps.push(`UPDATE _f SET ${f.cols.map((c) => `${q(c)} = NULL`).join(", ")} WHERE ${filled} AND ${there}`);
              rep.changed.push(`${f.cols.join(", ")}: kept where ${ref} has it here, else left empty`);
            }
          }
          // the first list of weak words is written by a migration on both sides: its line is not added a second time
          if (p.table === "weak_words_change") {
            // the migration's own line is the oldest on both sides; a later change was made on a staff page and belongs to the levels just added
            steps.push(`DELETE FROM _f WHERE changed_by IS NULL AND EXISTS (SELECT 1 FROM watch.weak_words_change w WHERE w.changed_by IS NULL)`);
            if (levelsVersion !== null) steps.push(`UPDATE _f SET version = ${levelsVersion}`);
            else steps.push(`DELETE FROM _f WHERE NOT EXISTS (SELECT 1 FROM watch.engine_config c WHERE c.version = _f.version)`);
          }
          const insertable = cols.filter((c) => !c.generated && srcCols.has(String(c.name))).map((c) => q(String(c.name))).join(", ");
          const overriding = cols.some((c) => c.identity) ? " OVERRIDING SYSTEM VALUE" : "";
          rep.files = [...cols.filter((c) => FILE_COLUMN.test(String(c.name))).map((c) => String(c.name)), ...(JSON_FILE_KEYS[p.table] ?? []).map(([c, k]) => `${c}.${k}`)];

          const hasRegistry = srcCols.has("registry_id");
          const where = [hasRegistry ? `(t.registry_id = $1 OR t.registry_id IS NULL)` : null, p.only ?? null].filter(Boolean).join(" AND ");
          const uses = where.includes("$1");
          const cursor = src.unsafe(`SELECT to_jsonb(t)::text AS j FROM watch.${q(p.table)} t ${where ? `WHERE ${where}` : ""}`, uses ? [srcRegistry] : []).cursor(BATCH);
          for await (const rows of cursor) {
            rep.read += rows.length;
            await run(`TRUNCATE _f`);
            await tx.execute(sql`INSERT INTO _f SELECT * FROM jsonb_populate_recordset(NULL::_f, ${`[${rows.map((r) => String(r.j)).join(",")}]`}::jsonb)`);
            for (const s of steps) await run(s);
            const res = await run(`INSERT INTO watch.${q(p.table)} (${insertable})${overriding} SELECT ${insertable} FROM _f ON CONFLICT DO NOTHING`);
            rep.added += Number(res.count ?? 0);
          }
          rep.already_here_or_left_out = rep.read - rep.added;
          if (p.table === "bench_pair") {
            const pairs = await src.unsafe(`SELECT id, source, ref FROM watch.bench_pair WHERE ref IS NOT NULL`);
            for (let i = 0; i < pairs.length; i += 5000) {
              await tx.execute(sql`INSERT INTO _map_pair SELECT (j ->> 'id')::uuid, b.id FROM jsonb_array_elements(${JSON.stringify(pairs.slice(i, i + 5000))}::jsonb) j
                                     JOIN watch.bench_pair b ON b.source = j ->> 'source' AND b.ref = j ->> 'ref' WHERE b.id <> (j ->> 'id')::uuid ON CONFLICT DO NOTHING`);
            }
          }
          if (p.table === "engine_config") {
            // The levels in force cross. Versions are numbered apart on the two sides (a change made on a staff page takes
            // the next number there, a migration the next number here), so a number says nothing: the contents are compared,
            // and where they differ staging's levels in force become a new version here.
            const there = await src.unsafe(`SELECT version, engine, rules::text AS rules, md5(rules::text) AS h FROM watch.engine_config ORDER BY version DESC LIMIT 1`);
            const here = await run(`SELECT version, md5(rules::text) AS h FROM watch.engine_config ORDER BY version DESC LIMIT 1`);
            if (there[0] && there[0].h !== here[0]?.h) {
              const made = (await tx.execute(sql`INSERT INTO watch.engine_config (version, engine, rules)
                 SELECT COALESCE(max(version), 0) + 1, ${String(there[0].engine)}, ${String(there[0].rules)}::jsonb FROM watch.engine_config RETURNING version`)) as unknown as Array<{ version: number }>;
              levelsVersion = Number(made[0]?.version);
              rep.added += 1;
              report.notes.push(`levels in force: they differed (here version ${String(here[0]?.version)}, staging version ${String(there[0].version)}); staging's are added here as version ${levelsVersion}`);
            } else {
              report.notes.push(`levels in force: the same on both sides (version ${String(here[0]?.version)})`);
            }
          }
          await db.execute(sql`UPDATE platform.filling_run SET report = ${JSON.stringify(report)}::jsonb WHERE id = ${runId}::uuid`);
          log("info", "fill.table", { table: p.table, read: rep.read, added: rep.added, rehearsal });
        }
        if (rehearsal) throw new Undo();
      });
    } catch (e) {
      if (!(e instanceof Undo)) throw e;
      report.notes.push("rehearsal: everything above was undone; nothing was added");
    }
    await finish(true, null);
  } catch (e) {
    const err = e as Error & { cause?: { message?: string } };
    log("error", "fill.failed", { message: err.cause?.message ?? err.message });
    await finish(false, (err.cause?.message ?? err.message).slice(0, 600));
  } finally {
    await src.end({ timeout: 5 }).catch(() => undefined);
  }
}

const TYPES: Record<string, string> = { pdf: "application/pdf", png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", webp: "image/webp", gif: "image/gif", zip: "application/zip", json: "application/json", txt: "text/plain", xml: "application/xml", html: "text/html" };

/** One file from staging's bucket to this one, through a file on disk: a bulletin can be hundreds of megabytes and is never held in memory. */
async function copyFile(from: VaultConfig, to: VaultConfig, key: string): Promise<void> {
  const dir = await mkdtemp(path.join(os.tmpdir(), "fill-"));
  const file = path.join(dir, "f");
  try {
    await getObjectFile(from, key, file);
    const size = (await stat(file)).size;
    const hash = createHash("sha256");
    await new Promise<void>((resolve, reject) => { const r = createReadStream(file); r.on("data", (c) => hash.update(c)); r.on("end", () => resolve()); r.on("error", reject); });
    await putObjectFile(to, key, file, size, hash.digest("hex"), TYPES[key.split(".").pop()?.toLowerCase() ?? ""] ?? "application/octet-stream");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

/** Every storage key the rows that cross name, read from staging. */
async function fileKeys(src: ReturnType<typeof postgres>, srcRegistry: string): Promise<Set<string>> {
  const keys = new Set<string>();
  for (const p of PLAN) {
    const cols = await src.unsafe(`SELECT a.attname AS name FROM pg_attribute a JOIN pg_type y ON y.oid = a.atttypid
                                    WHERE a.attrelid = to_regclass('watch.${p.table}') AND a.attnum > 0 AND NOT a.attisdropped AND y.typname = 'text'`);
    const all = new Set((await src.unsafe(`SELECT a.attname AS name FROM pg_attribute a WHERE a.attrelid = to_regclass('watch.${p.table}') AND a.attnum > 0 AND NOT a.attisdropped`)).map((c) => String(c.name)));
    const where = [all.has("registry_id") ? `(t.registry_id = $1 OR t.registry_id IS NULL)` : null, p.only ?? null].filter(Boolean).join(" AND ");
    for (const c of cols) {
      const name = String(c.name);
      if (!FILE_COLUMN.test(name)) continue;
      const rows = await src.unsafe(`SELECT DISTINCT t.${q(name)} AS k FROM watch.${q(p.table)} t WHERE t.${q(name)} IS NOT NULL ${where ? `AND ${where}` : ""}`, where.includes("$1") ? [srcRegistry] : []);
      for (const r of rows) keys.add(String(r.k));
    }
    for (const [col, key] of JSON_FILE_KEYS[p.table] ?? []) {
      if (!all.has(col)) continue;
      const rows = await src.unsafe(`SELECT DISTINCT t.${q(col)} ->> '${key}' AS k FROM watch.${q(p.table)} t WHERE t.${q(col)} ->> '${key}' IS NOT NULL ${where ? `AND ${where}` : ""}`, where.includes("$1") ? [srcRegistry] : []);
      for (const r of rows) keys.add(String(r.k));
    }
  }
  return keys;
}

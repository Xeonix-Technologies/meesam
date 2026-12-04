import { sql } from "drizzle-orm";
import { withRole, type Db, type Job } from "@meesam/db";

type Log = (level: "info" | "error", msg: string, extra?: Record<string, unknown>) => void;

const SLICE = 200;

/**
 * The Arabic–Latin test (migration 0157; Founder, 4 Dec 2026: "measure and let me know"). The database makes the pairs
 * from UAE marks printed in both scripts and scores them with the watch's own matching; this job asks the picture
 * service's trial names endpoint (arabnamer) for its score of each pair, then the database sums up both. Staff only.
 */
export async function runBenchNames(conn: Db, job: Job, log: Log): Promise<void> {
  const run = String((job.payload as unknown as { run?: string }).run ?? "");
  if (!/^[0-9a-f-]{36}$/.test(run)) return;
  const q = <T>(query: ReturnType<typeof sql>) => withRole(conn, "meesam_worker", async (tx) => (await tx.execute(query)) as unknown as T[]);
  const end = (engine: string | null, error: string | null) => q(sql`SELECT watch.fn_bench_names_end(${run}::uuid, ${engine}, ${error})`);
  try {
    const n = Number((await q<{ n: number }>(sql`SELECT watch.fn_bench_names_pairs(${run}::uuid, 'AE', 1500) AS n`))[0]?.n ?? 0);
    if (n === 0) { await end(null, "no UAE marks printed in both scripts were found"); return; }
    const base = (process.env.EMBEDDINGS_URL ?? "").trim().replace(/\/+$/, "");
    if (!/^https?:\/\/[^\s/]+/.test(base)) { await end(null, "EMBEDDINGS_URL is not set on the worker service"); return; }
    const rows = await q<{ seq: number; latin: string; arabic: string }>(sql`SELECT seq, latin, arabic FROM watch.bench_names_result WHERE run_id = ${run}::uuid ORDER BY seq`);
    let engine = "arabnamer";
    for (let i = 0; i < rows.length; i += SLICE) {
      const part = rows.slice(i, i + SLICE);
      const res = await fetch(`${base}/names`, { method: "POST", headers: { "content-type": "application/json" }, signal: AbortSignal.timeout(300_000),
        body: JSON.stringify({ pairs: part.map((r) => ({ latin: r.latin.slice(0, 200), arabic: r.arabic.slice(0, 200) })) }) });
      if (!res.ok) { await end(null, `the picture service answered ${res.status}: ${(await res.text()).slice(0, 300)}`); return; }
      const body = (await res.json()) as { engine?: string; scores?: Array<{ arabic_guess: string | null; score: number | null }> };
      engine = body.engine ?? engine;
      const scores = (body.scores ?? []).map((s, k) => ({ seq: part[k]!.seq, score: s.score, guess: s.arabic_guess }));
      await q(sql`SELECT watch.fn_bench_names_set(${run}::uuid, ${JSON.stringify(scores)}::jsonb)`);
    }
    await end(engine, null);
    log("info", "bench_names.done", { run, pairs: n });
  } catch (e) {
    const m = (e as Error & { cause?: Error }).cause?.message ?? (e as Error).message;
    await end(null, m.slice(0, 400)).catch(() => undefined);
    log("error", "bench_names.failed", { run, message: m.slice(0, 300) });
  }
}

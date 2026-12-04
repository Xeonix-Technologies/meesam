import { sql } from "drizzle-orm";
import { withRole, type Db, type Job } from "@meesam/db";
import { ask, parseMeanings } from "./meaning.js";

type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

const SLICE_MS = 4 * 60 * 1000;

/**
 * The meaning test's reading (migration 0158): the AI reader gives the meanings of the Test bench's wordings (the US
 * translation pairs), the same question as the watch's own meaning reader. Started only by the watch operations lead,
 * for the number of pairs he chose; tokens counted, stopped at the ceiling. A scoring then reports meaning beside words.
 */
export async function runBenchMeaning(conn: Db, job: Job, log: Log): Promise<void> {
  const p = job.payload as unknown as { id?: string; step?: number };
  const id = String(p.id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(id)) return;
  const step = Number(p.step ?? 0);
  const q = <T>(query: ReturnType<typeof sql>) => withRole(conn, "meesam_worker", async (tx) => (await tx.execute(query)) as unknown as T[]);
  const run = (await q<{ status: string; model: string }>(sql`SELECT status, model FROM watch.bench_meaning_run WHERE id = ${id}::uuid`))[0];
  if (!run || !["queued", "reading"].includes(run.status)) return;
  const end = async (status: "done" | "failed" | "stopped", error: string | null) => {
    await q(sql`SELECT watch.fn_bench_meaning_end(${id}::uuid, ${status}, ${error})`);
    log(status === "done" ? "info" : "error", `bench_meaning.${status}`, { id, error });
  };
  const key = process.env.AI_PROVIDER_KEY;
  if (!key) return end("failed", "AI_PROVIDER_KEY is not set on the worker service");
  const started = Date.now();
  let unanswered = 0;
  try {
    while (Date.now() - started < SLICE_MS) {
      const next = await q<{ wording: string }>(sql`SELECT * FROM watch.fn_bench_meaning_next(${id}::uuid, 25::int)`);
      if (next.length === 0) {
        const st = (await q<{ status: string }>(sql`SELECT status FROM watch.bench_meaning_run WHERE id = ${id}::uuid`))[0]?.status;
        return end(st === "stopped" ? "stopped" : "done", null);
      }
      const answer = await ask(key, run.model, next.map((x) => x.wording));
      const read = parseMeanings(answer.text, next.length);
      let given = 0;
      for (let k = 0; k < next.length; k++) {
        const w = read[k];
        if (w === undefined) continue;
        given += 1;
        await q(sql`SELECT watch.fn_bench_meaning_set(${id}::uuid, ${next[k]!.wording}, ${JSON.stringify({ en: w.en, ar: w.ar })}::jsonb)`);
      }
      const go = (await q<{ go: boolean }>(sql`SELECT watch.fn_bench_meaning_tokens(${id}::uuid, ${answer.inputTokens}::int, ${answer.outputTokens}::int) AS go`))[0]?.go;
      if (!go) {
        const st = (await q<{ status: string }>(sql`SELECT status FROM watch.bench_meaning_run WHERE id = ${id}::uuid`))[0]?.status;
        return end("stopped", st === "stopped" ? null : "the reading reached its size ceiling (token_cap)");
      }
      unanswered = given === 0 ? unanswered + 1 : 0;
      if (unanswered >= 2) return end("failed", "the AI reader's answers named none of the wordings sent");
    }
  } catch (e) {
    const err = e as Error & { status?: number; credit?: boolean };
    if (err.status === 401 || err.status === 404 || err.credit) return end("failed", err.message.slice(0, 500));
    log("error", "bench_meaning.slice", { id, step, message: err.message.slice(0, 300) });
    throw e;
  }
  await q(sql`SELECT platform.enqueue_job('watch.bench_meaning', ${JSON.stringify({ id, step: step + 1 })}::jsonb, now(), ${`watch.bench_meaning:${id}:${step + 1}`}, 200::smallint)`);
}

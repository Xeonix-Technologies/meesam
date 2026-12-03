import { sql } from "drizzle-orm";
import { getObject, vaultConfig, withRole, type Db, type Job } from "@meesam/db";

/**
 * The vectors of a trademark's own picture (migration 0143; Founder, 3 Dec 2026: pictures are compared for alerts).
 * The image the account gave for its mark is read from the vault, sent to the embeddings service inside the
 * project's private network (EMBEDDINGS_URL) and its vectors are kept beside the record (core.record_image); the
 * picture itself goes nowhere else. When a trademark's vectors are in, it is compared with the published pictures
 * of its watched registries. Queued when a record's image is set; a job with no record works through every image
 * still waiting, a round at a time.
 *
 * Without EMBEDDINGS_URL the job does nothing and says so: an environment without the picture service is not an error.
 */
type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

const BATCH = 100;

export async function runRecordEmbed(conn: Db, job: Job, log: Log): Promise<void> {
  const payload = job.payload as { record_id?: string; round?: number };
  const recordId = /^[0-9a-f-]{36}$/.test(String(payload.record_id ?? "")) ? String(payload.record_id) : null;
  const base = (process.env.EMBEDDINGS_URL ?? "").trim().replace(/\/+$/, "");
  if (!/^https?:\/\/[^\s/]+/.test(base)) { log("info", "record_embed.off", { record: recordId, reason: "EMBEDDINGS_URL is not set" }); return; }
  const q = <T>(query: ReturnType<typeof sql>) => withRole(conn, "meesam_worker", async (tx) => (await tx.execute(query)) as unknown as T[]);
  const health = await fetch(`${base}/health`, { signal: AbortSignal.timeout(20_000) })
    .then((r) => r.json() as Promise<{ models_loaded?: boolean; models?: string[]; error?: string | null }>)
    .catch((e: Error) => ({ models_loaded: false, models: [] as string[], error: e.message }));
  if (!health.models_loaded) throw new Error(`the picture service is not ready: ${String(health.error ?? "its model is not loaded yet").slice(0, 200)}`);
  const dino = (health.models ?? []).includes("dinov3");
  const rows = await q<{ record_id: string; document_id: string; object_key: string; need_siglip: boolean; need_dino: boolean }>(sql`
    SELECT record_id, document_id, object_key, need_siglip, need_dino FROM core.fn_record_images_pending(${dino}::boolean, ${BATCH + 1}::int, ${recordId}::uuid)`);
  if (rows.length === 0) return;
  const bucket = vaultConfig();
  let done = 0; let failed = 0; let alerts = 0; const started = Date.now();
  for (const r of rows.slice(0, BATCH)) {
    try {
      const obj = await getObject(bucket, r.object_key);
      const payload64 = obj.body.toString("base64");
      let unopened = false;
      for (const model of [r.need_siglip ? "siglip2" : null, r.need_dino ? "dinov3" : null]) {
        if (!model || unopened) continue;
        const res = await fetch(`${base}/embed`, {
          method: "POST", headers: { "content-type": "application/json" }, signal: AbortSignal.timeout(120_000),
          body: JSON.stringify({ kind: "image", model, payload: payload64 }),
        });
        if (res.status === 422) {
          // a file the service cannot open as a picture is noted and not asked again (a new image is a new document)
          await q(sql`SELECT core.fn_record_image_failed(${r.document_id}::uuid, ${(await res.text()).slice(0, 200)})`);
          unopened = true; continue;
        }
        if (!res.ok) throw new Error(`the picture service answered ${res.status}: ${(await res.text()).slice(0, 200)}`);
        const v = (await res.json()) as { dim: number; vector: number[]; engine: string; phash: string | null };
        if (v.dim !== 768 || !Array.isArray(v.vector) || v.vector.length !== 768 || !v.vector.every((x) => Number.isFinite(x))) throw new Error("the picture service returned a vector of another shape");
        await q(sql`SELECT core.fn_record_image_set(${r.document_id}::uuid, ${model}, ${`[${v.vector.join(",")}]`}, ${v.engine}, ${v.phash})`);
      }
      if (unopened) { failed += 1; continue; }
      done += 1;
      // the trademark against the pictures already published in its watched registries
      const n = await q<{ n: number }>(sql`SELECT watch.fn_compare_pictures(NULL, ${r.record_id}::uuid) AS n`);
      alerts += Number(n[0]?.n ?? 0);
    } catch (e) {
      log("error", "record_embed.stopped", { record: r.record_id, stored: done, message: (e as Error).message.slice(0, 300) });
      throw e;
    }
  }
  log("info", "record_embed.done", { record: recordId, models: dino ? "siglip2, dinov3" : "siglip2", stored: done, not_opened: failed, alerts, seconds: Math.round((Date.now() - started) / 1000), more: rows.length > BATCH });
  if (rows.length > BATCH && !recordId) {
    const round = Number(payload.round ?? 0) + 1;
    await q(sql`SELECT platform.enqueue_job('core.record_embed', jsonb_build_object('round', ${round}::int), now(), ${`core.record_embed:all:${job.id}:${round}`})`);
  }
}

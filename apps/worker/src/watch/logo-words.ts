import { sql } from "drizzle-orm";
import { getObject, vaultConfig, withRole, type Db, type Job } from "@meesam/db";

/**
 * The words inside the published pictures (migration 0144; Founder, 3 Dec 2026: "words inside a logo: yes, with the
 * AI reader"; its cost is reported on one issue before it runs on any other). A run is started by the watch
 * operations lead in the Operations Console, never by itself. The pictures cut out of the bulletin are sent to the
 * AI reader a few at a time; what it reads is kept beside the published mark (never in place of the wording the
 * registry printed) and, when the run ends, compared as words with the wording of the watched trademarks.
 *
 * The work is done in slices of a few minutes, each queuing the next, so other jobs are never kept waiting. Every
 * request's tokens are counted on the run; the run stops itself at its size ceiling (token_cap), when the provider
 * refuses the key or the account has no credit, and when the lead stops it. What was read before a stop is still compared.
 */
type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

/** How long one slice works before it queues the next. */
const SLICE_MS = 4 * 60 * 1000;
/** The provider takes an image of up to 5 MB; a larger picture is not sent and is noted. */
const MAX_BYTES = 4_500_000;

const SYSTEM = `You read the wording printed inside trademark pictures (logos) for a trademark watch service. You copy what is written; you never describe, guess, translate or complete it.`;

const question = (n: number) => `The ${n} attached pictures are trademark pictures from an official gazette, numbered 1 to ${n} in the order given.
For each picture, copy the words and letters that are written in it.
Return one JSON object and nothing else:
{"pictures": [ {"n": <number of the picture>, "latin": "<the wording in Latin letters, as written, or null>", "arabic": "<the wording in Arabic letters, as written, or null>"} ]}
Rules:
- One entry for every picture, in order.
- Copy only what is legibly written in the picture. Do not translate, transliterate or describe shapes.
- Leave out words that only describe goods or form (for example "LLC", "trading", "since 1990"), slogans longer than five words, and single decorative letters you cannot read with confidence.
- Words in other scripts are left out. A picture with no wording gets null for both.`;

interface Ask { text: string; inputTokens: number; outputTokens: number }

async function ask(key: string, model: string, images: Array<{ data: string; type: string }>): Promise<Ask> {
  const content: unknown[] = [];
  images.forEach((im, k) => {
    content.push({ type: "text", text: `Picture ${k + 1}:` });
    content.push({ type: "image", source: { type: "base64", media_type: im.type, data: im.data } });
  });
  content.push({ type: "text", text: question(images.length) });
  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "content-type": "application/json", "x-api-key": key, "anthropic-version": "2023-06-01" },
    body: JSON.stringify({ model, max_tokens: 2000, system: SYSTEM, messages: [{ role: "user", content }] }),
    signal: AbortSignal.timeout(5 * 60 * 1000),
  });
  if (!res.ok) {
    const text = await res.text().catch(() => "");
    const credit = res.status === 400 && /credit balance/i.test(text);
    const why = res.status === 401 ? "The AI provider did not accept the key in AI_PROVIDER_KEY. "
      : credit ? "The AI provider account has no credit. "
      : res.status === 404 ? "The AI provider does not know this model name. "
      : res.status === 429 ? "The AI provider's rate limit was reached. " : "";
    throw Object.assign(new Error(`${why}AI reader: ${res.status} ${text.slice(0, 300)}`), { status: res.status, credit });
  }
  const json = (await res.json()) as { content?: Array<{ type: string; text?: string }>; usage?: { input_tokens?: number; output_tokens?: number } };
  return {
    text: (json.content ?? []).filter((c) => c.type === "text").map((c) => c.text ?? "").join("\n"),
    inputTokens: Number(json.usage?.input_tokens ?? 0), outputTokens: Number(json.usage?.output_tokens ?? 0),
  };
}

/** The reader's answer, picture by picture (1-based); a picture the answer does not name gets nothing. */
export function parseAnswer(text: string, n: number): Array<{ en: string | null; ar: string | null } | null> {
  const out: Array<{ en: string | null; ar: string | null } | null> = Array.from({ length: n }, () => null);
  const m = text.match(/\{[\s\S]*\}/);
  if (!m) return out;
  let data: unknown;
  try { data = JSON.parse(m[0]); } catch { return out; }
  const list = (data as { pictures?: unknown }).pictures;
  if (!Array.isArray(list)) return out;
  const clean = (v: unknown) => (typeof v === "string" && v.trim() && !/^(null|none|n\/a)$/i.test(v.trim()) ? v.trim().slice(0, 200) : null);
  for (const e of list as Array<Record<string, unknown>>) {
    const k = Number(e?.n);
    if (!Number.isInteger(k) || k < 1 || k > n) continue;
    out[k - 1] = { en: clean(e.latin), ar: clean(e.arabic) };
  }
  return out;
}

const typeOf = (key: string) => (/\.jpe?g$/i.test(key) ? "image/jpeg" : /\.webp$/i.test(key) ? "image/webp" : /\.gif$/i.test(key) ? "image/gif" : "image/png");

export async function runLogoRun(conn: Db, job: Job, log: Log): Promise<void> {
  const payload = job.payload as { id?: string; step?: number };
  const id = String(payload.id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(id)) return;
  const step = Number(payload.step ?? 0);
  const q = <T>(query: ReturnType<typeof sql>) => withRole(conn, "meesam_worker", async (tx) => (await tx.execute(query)) as unknown as T[]);
  const run = (await q<{ status: string; model: string }>(sql`SELECT status, model FROM watch.logo_run WHERE id = ${id}::uuid`))[0];
  if (!run || !["queued", "reading"].includes(run.status)) return;
  const end = async (status: "done" | "failed" | "stopped", error: string | null) => {
    const n = await q<{ n: number }>(sql`SELECT watch.fn_logo_run_end(${id}::uuid, ${status}, ${error}) AS n`);
    log(status === "done" ? "info" : "error", `logo_run.${status}`, { id, error, alerts: Number(n[0]?.n ?? 0) });
  };
  const key = process.env.AI_PROVIDER_KEY;
  if (!key) return end("failed", "AI_PROVIDER_KEY is not set on the worker service");
  const per = Number((await q<{ n: string | null }>(sql`SELECT rules #>> '{logo_words,per_request}' AS n FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1`))[0]?.n ?? 8) || 8;
  const bucket = vaultConfig("PUBLICATIONS");
  const started = Date.now();
  try {
    while (Date.now() - started < SLICE_MS) {
      const next = await q<{ mark_id: string; image_key: string }>(sql`SELECT * FROM watch.fn_logo_run_next(${id}::uuid, ${per}::int)`);
      if (next.length === 0) {
        // nothing left, or the lead stopped the run
        const st = (await q<{ status: string }>(sql`SELECT status FROM watch.logo_run WHERE id = ${id}::uuid`))[0]?.status;
        return end(st === "stopped" ? "stopped" : "done", null);
      }
      const sent: Array<{ mark: string; data: string; type: string }> = [];
      for (const x of next) {
        try {
          const obj = await getObject(bucket, x.image_key);
          if (obj.body.length > MAX_BYTES) { await q(sql`SELECT watch.fn_logo_words_set(${id}::uuid, ${x.mark_id}::uuid, '{}'::jsonb, 'too_large')`); continue; }
          sent.push({ mark: x.mark_id, data: obj.body.toString("base64"), type: typeOf(x.image_key) });
        } catch (e) {
          if (/failed: 404/.test((e as Error).message)) { await q(sql`SELECT watch.fn_logo_words_set(${id}::uuid, ${x.mark_id}::uuid, '{}'::jsonb, 'not_found')`); continue; }
          throw e;
        }
      }
      if (sent.length === 0) continue;
      const answer = await ask(key, run.model, sent);
      const read = parseAnswer(answer.text, sent.length);
      for (let k = 0; k < sent.length; k++) {
        const w = read[k];
        await q(sql`SELECT watch.fn_logo_words_set(${id}::uuid, ${sent[k]!.mark}::uuid, ${JSON.stringify({ en: w?.en ?? null, ar: w?.ar ?? null })}::jsonb, NULL)`);
      }
      const go = (await q<{ go: boolean }>(sql`SELECT watch.fn_logo_run_tokens(${id}::uuid, ${answer.inputTokens}::int, ${answer.outputTokens}::int) AS go`))[0]?.go;
      if (!go) {
        const st = (await q<{ status: string }>(sql`SELECT status FROM watch.logo_run WHERE id = ${id}::uuid`))[0]?.status;
        return end("stopped", st === "stopped" ? null : "the run reached its size ceiling (token_cap)");
      }
    }
  } catch (e) {
    const err = e as Error & { status?: number; credit?: boolean };
    // a refusal of the key, of the model or of the account stops the run; anything else is tried again by the queue
    if (err.status === 401 || err.status === 404 || err.credit) return end("failed", err.message.slice(0, 500));
    log("error", "logo_run.slice", { id, step, message: err.message.slice(0, 300) });
    throw e;
  }
  await q(sql`SELECT platform.enqueue_job('watch.logo_run', ${JSON.stringify({ id, step: step + 1 })}::jsonb, now(), ${`watch.logo_run:${id}:${step + 1}`})`);
}

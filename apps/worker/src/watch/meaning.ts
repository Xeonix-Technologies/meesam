import { sql } from "drizzle-orm";
import { withRole, type Db, type Job } from "@meesam/db";

/**
 * Likeness of meaning (migration 0149; Founder agreed 4 Dec 2026): the AI reader gives the dictionary meaning of each
 * wording, in English and Arabic, or none where it is invented or a name. A run is started by the watch operations lead,
 * on one issue (the issue's accepted marks and the watched trademarks of its registry); it works in slices like the
 * reading of the words inside pictures, counts its tokens, stops itself at its ceiling, and compares when it ends.
 */
type Log = (level: "info" | "error", at: string, extra?: Record<string, unknown>) => void;

const SLICE_MS = 4 * 60 * 1000;

const SYSTEM = `You give the dictionary meaning of trademark wordings for a trademark watch service. You never guess a meaning for an invented word or a personal or family name.`;

const question = (items: string[]) => `Below are ${items.length} trademark wordings, numbered.
For each, give its meaning in plain English and in Arabic, as a dictionary would: the thing or idea the words name, in one to four words (for example SURYA → "sun" / "شمس"; AL NAJM → "the star" / "النجم"; LION KING → "lion king" / "ملك الأسود").
Rules:
- A wording already in English gets its English words as they are, and their Arabic translation; a wording in Arabic gets its English translation and its Arabic words as they are.
- An invented word, a personal or family name, a place name used only as a name, or letters and numbers: null for both.
- Leave out company forms and descriptions of the goods (LLC, trading, restaurant, foods).
Return one JSON object and nothing else:
{"items": [ {"n": <number>, "en": "<meaning in English or null>", "ar": "<meaning in Arabic or null>"} ]}

${items.map((w, k) => `${k + 1}. ${w}`).join("\n")}`;

export interface Ask { text: string; inputTokens: number; outputTokens: number }

export async function ask(key: string, model: string, items: string[]): Promise<Ask> {
  const res = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "content-type": "application/json", "x-api-key": key, "anthropic-version": "2023-06-01" },
    body: JSON.stringify({ model, max_tokens: 8000, system: SYSTEM, messages: [{ role: "user", content: question(items) }] }),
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

/** The reader's answer, item by item (1-based); an item the answer does not name gets nothing (read again next slice). */
export function parseMeanings(text: string, n: number): Array<{ en: string | null; ar: string | null } | undefined> {
  const out: Array<{ en: string | null; ar: string | null } | undefined> = Array.from({ length: n }, () => undefined);
  const clean = (v: unknown) => (typeof v === "string" && v.trim() && !/^(null|none|n\/a)$/i.test(v.trim()) ? v.trim().slice(0, 200) : null);
  const m = text.match(/\{[\s\S]*\}/);
  let list: unknown = null;
  if (m) { try { list = (JSON.parse(m[0]) as { items?: unknown }).items; } catch { list = null; } }
  if (!Array.isArray(list)) {
    // an answer cut off at its length limit is not whole JSON: keep each item that arrived complete
    list = [];
    for (const one of text.matchAll(/\{\s*"n"\s*:\s*\d+[^{}]*\}/g)) {
      try { (list as unknown[]).push(JSON.parse(one[0])); } catch { /* a broken item is asked again */ }
    }
  }
  for (const e of list as Array<Record<string, unknown>>) {
    const k = Number(e?.n);
    if (!Number.isInteger(k) || k < 1 || k > n) continue;
    out[k - 1] = { en: clean(e.en), ar: clean(e.ar) };
  }
  return out;
}

/** One wording as the reader sees it: both scripts where the mark has both. */
const shown = (w: { en?: string; ar?: string } | null) => [w?.en, w?.ar].filter((x) => x && x.trim()).join(" / ").slice(0, 200);

export async function runMeaningRun(conn: Db, job: Job, log: Log): Promise<void> {
  const payload = job.payload as { id?: string; step?: number };
  const id = String(payload.id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(id)) return;
  const step = Number(payload.step ?? 0);
  const q = <T>(query: ReturnType<typeof sql>) => withRole(conn, "meesam_worker", async (tx) => (await tx.execute(query)) as unknown as T[]);
  const run = (await q<{ status: string; model: string }>(sql`SELECT status, model FROM watch.meaning_run WHERE id = ${id}::uuid`))[0];
  if (!run || !["queued", "reading"].includes(run.status)) return;
  const end = async (status: "done" | "failed" | "stopped", error: string | null) => {
    const n = await q<{ n: number }>(sql`SELECT watch.fn_meaning_run_end(${id}::uuid, ${status}, ${error}) AS n`);
    log(status === "done" ? "info" : "error", `meaning_run.${status}`, { id, error, alerts: Number(n[0]?.n ?? 0) });
  };
  const key = process.env.AI_PROVIDER_KEY;
  if (!key) return end("failed", "AI_PROVIDER_KEY is not set on the worker service");
  const per = Number((await q<{ n: string | null }>(sql`SELECT rules #>> '{meaning,per_request}' AS n FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1`))[0]?.n ?? 40) || 40;
  const started = Date.now();
  let unanswered = 0;
  try {
    while (Date.now() - started < SLICE_MS) {
      const next = await q<{ kind: string; id: string; wording: { en?: string; ar?: string } | null }>(sql`SELECT * FROM watch.fn_meaning_run_next(${id}::uuid, ${per}::int)`);
      if (next.length === 0) {
        const st = (await q<{ status: string }>(sql`SELECT status FROM watch.meaning_run WHERE id = ${id}::uuid`))[0]?.status;
        return end(st === "stopped" ? "stopped" : "done", null);
      }
      const answer = await ask(key, run.model, next.map((x) => shown(x.wording) || "-"));
      const read = parseMeanings(answer.text, next.length);
      let given = 0;
      for (let k = 0; k < next.length; k++) {
        const w = read[k];
        if (w === undefined) continue;
        given += 1;
        await q(sql`SELECT watch.fn_meaning_set(${id}::uuid, ${next[k]!.kind}, ${next[k]!.id}::uuid, ${JSON.stringify({ en: w.en, ar: w.ar })}::jsonb)`);
      }
      const go = (await q<{ go: boolean }>(sql`SELECT watch.fn_meaning_run_tokens(${id}::uuid, ${answer.inputTokens}::int, ${answer.outputTokens}::int) AS go`))[0]?.go;
      if (!go) {
        const st = (await q<{ status: string }>(sql`SELECT status FROM watch.meaning_run WHERE id = ${id}::uuid`))[0]?.status;
        return end("stopped", st === "stopped" ? null : "the run reached its size ceiling (token_cap)");
      }
      // an answer that names none of its items twice running would ask the same items for ever
      unanswered = given === 0 ? unanswered + 1 : 0;
      if (unanswered >= 2) return end("failed", "the AI reader's answers named none of the wordings sent");
    }
  } catch (e) {
    const err = e as Error & { status?: number; credit?: boolean };
    if (err.status === 401 || err.status === 404 || err.credit) return end("failed", err.message.slice(0, 500));
    log("error", "meaning_run.slice", { id, step, message: err.message.slice(0, 300) });
    throw e;
  }
  await q(sql`SELECT platform.enqueue_job('watch.meaning_run', ${JSON.stringify({ id, step: step + 1 })}::jsonb, now(), ${`watch.meaning_run:${id}:${step + 1}`})`);
}

import { sql } from "drizzle-orm";
import { createHash } from "node:crypto";
import { contentTypeOf, deleteObject, getObject, issueKey, putObject, shapeProblem, vaultConfig, withRole } from "@meesam/db";
import type { I18nText } from "@meesam/db";
import { db } from "./db";
import { nearClusters, pairKey, type NearCluster, type NearName } from "./agentNames";
import type { Session } from "./session";

/**
 * Watch Operations Console (MSM-PRD-02 Section 9A), first part: the fetch stage. Read as meesam_staff; the
 * actions go through database functions that check the watch operations lead role and are audited.
 * No page here reads or edits a customer's trademark data, and none takes a file from a person (rule 7).
 */
const rows = <T>(r: unknown) => r as unknown as T[];
const read = <T>(q: ReturnType<typeof sql>) => withRole(db(), "meesam_staff", async (tx) => rows<T>(await tx.execute(q)));
const act = (s: Session, q: ReturnType<typeof sql>) => withRole(db(), "meesam_staff", async (tx) => {
  await tx.execute(sql`SELECT set_config('meesam.user_id', ${s.userId}, true)`);
  await tx.execute(q);
});

export type FetcherState = "off" | "noLocation" | "inside" | "manual" | "paused" | "failing" | "running";
export interface OpsSource {
  id: string; code: string; registry_name: I18nText; stream: string; format: string; cadence: string; active: boolean; paused: boolean; pause_note: string | null;
  fetch_spec: Record<string, unknown>; failures: number; last_polled_at: string | null; last_success_at: string | null; next_poll_at: string | null;
  issues: number; incident: boolean; profile_verified: boolean; window_days: number | null;
  manual_intake: boolean; manual_reason: string | null; manual_due_on: string | null; manual_due: boolean; shown_to_accounts: boolean; shown_basis: string | null;
  frequency: string | null; weekday: number | null; local_time: string | null; timezone: string | null; expected_next: string | null; last_release: string | null; days_late: number | null;
}
export function fetcherState(s: OpsSource): FetcherState {
  if (!s.active) return "off";
  if (typeof s.fetch_spec.inside === "string") return "inside";
  if (s.manual_intake) return "manual";
  if (typeof s.fetch_spec.url !== "string") return "noLocation";
  if (s.paused) return "paused";
  if (s.incident || s.failures >= 3) return "failing";
  return "running";
}

export const listSources = () => read<OpsSource>(sql`
  SELECT s.id, g.code, g.name AS registry_name, s.stream::text, s.format::text, s.cadence, s.active, s.paused, s.pause_note, s.fetch_spec, s.failures,
         s.last_polled_at, s.last_success_at, s.next_poll_at,
         (SELECT count(*)::int FROM watch.publication_issue i WHERE i.source_id = s.id AND i.object_key IS NOT NULL) AS issues,
         EXISTS (SELECT 1 FROM watch.fetch_incident x WHERE x.source_id = s.id AND x.closed_at IS NULL) AS incident,
         COALESCE(p.verified, false) AS profile_verified, w.days AS window_days,
         s.shown_to_accounts, s.shown_basis,
         s.manual_intake, s.manual_reason, watch.fn_manual_due_on(s.id)::text AS manual_due_on, COALESCE(watch.fn_manual_due_on(s.id) <= current_date, false) AS manual_due,
         c.frequency::text, c.weekday, c.local_time::text, COALESCE(c.timezone, w.timezone) AS timezone, c.expected_next::text,
         (SELECT max(i.published_on)::text FROM watch.publication_issue i WHERE i.source_id = s.id AND i.object_key IS NOT NULL) AS last_release,
         CASE WHEN c.expected_next < current_date THEN current_date - c.expected_next END AS days_late
    FROM watch.publication_source s
    JOIN registry.registry g ON g.id = s.registry_id
    LEFT JOIN LATERAL registry.fn_current_profile(s.registry_id) p ON true
    LEFT JOIN LATERAL watch.fn_source_window(s.id) w ON true
    LEFT JOIN watch.publication_schedule c ON c.source_id = s.id
   ORDER BY s.active DESC, g.launch_wave NULLS LAST, g.code, s.stream`);

export interface OpsIssue {
  id: string; code: string; stream: string; issue_no: string; title: string | null; published_on: string | null; fetched_at: string | null; container: string | null;
  size_bytes: string | null; checksum: string | null; fetch_status: string; stored: boolean; window_end: string | null; days_left: number | null; attempts: number; source_url: string | null;
  intake: string; added_by_name: string | null; readable: boolean; has_layout: boolean; by_codes: boolean; shown: boolean; hidden: boolean;
}
export const listIssues = () => read<OpsIssue>(sql`
  SELECT i.id, g.code, s.stream::text, i.issue_no, i.title, i.published_on::text, i.fetched_at, i.container, i.size_bytes::text,
         left(encode(i.sha256, 'hex'), 12) AS checksum, i.fetch_status::text, i.object_key IS NOT NULL AS stored,
         -- the day the issue itself prints comes first, and no day where its form prints one that was not read (migration 0256)
         d.until::text AS window_end, d.until - current_date AS days_left,
         (SELECT count(*)::int FROM watch.fetch_run r WHERE r.issue_id = i.id) AS attempts, i.source_url,
         i.intake, (SELECT u.name FROM core.app_user u WHERE u.id = i.added_by) AS added_by_name,
         (s.shown_to_accounts AND s.active) AS shown, i.hidden_from_accounts AS hidden,
         -- stored and dated: it can be read (in full where the registry's layout is entered; otherwise a few pages at a time)
         (i.object_key IS NOT NULL AND i.published_on IS NOT NULL) AS readable,
         COALESCE(s.fetch_spec -> 'read' ?| ARRAY['entry_start', 'entry_marker'], false) OR COALESCE(s.fetch_spec -> 'read' ->> 'method', '') IN ('codes', 'labels') AS has_layout,
         -- read from the file's own text by its printed codes, without the AI reader (migration 0081)
         COALESCE(s.fetch_spec -> 'read' ->> 'method', '') IN ('codes', 'labels') AS by_codes
    FROM watch.publication_issue i
    JOIN watch.publication_source s ON s.id = i.source_id
    JOIN registry.registry g ON g.id = s.registry_id
    LEFT JOIN LATERAL watch.fn_source_window(s.id) w ON true
    LEFT JOIN LATERAL (SELECT CASE WHEN watch.fn_printed_oppose_until(s.registry_id, i.published_on) IS NOT NULL THEN watch.fn_printed_oppose_until(s.registry_id, i.published_on)
                                   WHEN watch.fn_prints_oppose_until(s.registry_id, i.published_on) THEN NULL
                                   ELSE i.published_on + w.days END AS until) d ON true
   ORDER BY COALESCE(i.published_on, i.created_at::date) DESC, i.created_at DESC LIMIT 200`);

export interface OpsIncident {
  id: string; code: string; stream: string; opened_at: string; closed_at: string | null; closed_by_name: string | null; close_note: string | null;
  detail: { step?: string; error?: string; failures?: number; issue_no?: string | null }; earliest_window_end: string | null; days_left: number | null;
}
export const listIncidents = () => read<OpsIncident>(sql`
  SELECT x.id, g.code, s.stream::text, x.opened_at, x.closed_at, u.name AS closed_by_name, x.close_note, x.detail,
         x.earliest_window_end::text, x.earliest_window_end - current_date AS days_left
    FROM watch.fetch_incident x
    JOIN watch.publication_source s ON s.id = x.source_id
    JOIN registry.registry g ON g.id = s.registry_id
    LEFT JOIN core.app_user u ON u.id = x.closed_by
   ORDER BY (x.closed_at IS NULL) DESC, x.opened_at DESC LIMIT 100`);

export interface OpsRun { id: string; code: string; stream: string; started_at: string; outcome: string | null; attempt: number; detail: { issue_no?: string | null; step?: string; error?: string; bytes?: number; duplicate?: boolean; listed?: number; manual?: boolean; by?: string; listing?: boolean; total?: number; links?: Array<{ text: string; before: string; url: string }> } }
export const listRuns = () => read<OpsRun>(sql`
  SELECT r.id, g.code, s.stream::text, r.started_at, r.outcome::text, r.attempt, r.detail
    FROM watch.fetch_run r
    JOIN watch.publication_source s ON s.id = r.source_id
    JOIN registry.registry g ON g.id = s.registry_id
   ORDER BY r.started_at DESC LIMIT 100`);

/** Re-use register (Founder ruling R8, 21 Nov 2026; migration 0060): one row per registry that has a publication source. */
export interface OpsReuse {
  registry_id: string; code: string; registry_name: I18nText; terms: string | null; terms_url: string | null; read_on: string | null;
  may_store: boolean | null; may_show: boolean | null; may_derive: boolean | null; may_train: boolean | null; may_contact: boolean | null;
  note: string | null; updated_by_name: string | null; updated_at: string | null; sources_on: number;
}
export const listReuse = () => read<OpsReuse>(sql`
  SELECT g.id AS registry_id, g.code, g.name AS registry_name, r.terms, r.terms_url, r.read_on::text,
         r.may_store, r.may_show, r.may_derive, r.may_train, r.may_contact, r.note,
         (SELECT u.name FROM core.app_user u WHERE u.id = r.updated_by) AS updated_by_name, r.updated_at,
         (SELECT count(*)::int FROM watch.publication_source s WHERE s.registry_id = g.id AND s.active) AS sources_on
    FROM registry.registry g
    LEFT JOIN watch.reuse_register r ON r.registry_id = g.id
   WHERE EXISTS (SELECT 1 FROM watch.publication_source s WHERE s.registry_id = g.id)
   ORDER BY (r.registry_id IS NULL), g.launch_wave NULLS LAST, g.code`);
export const setReuse = (s: Session, registryId: string, v: { terms: string; url: string; readOn: string | null; store: boolean | null; show: boolean | null; derive: boolean | null; train: boolean | null; contact: boolean | null; note: string }) =>
  act(s, sql`SELECT watch.fn_reuse_set(${registryId}::uuid, ${v.terms}, ${v.url}, ${v.readOn}::date, ${v.store}::boolean, ${v.show}::boolean, ${v.derive}::boolean, ${v.train}::boolean, ${v.contact}::boolean, ${v.note})`);

/** Data quality (Founder ruling R8; Data Management and Use 5.6): per source, what was expected, fetched, read and verified. */
export interface OpsQuality {
  id: string; code: string; stream: string; active: boolean; manual_intake: boolean; days_late: number | null; last_release: string | null;
  stored: number; to_read: number; failed_30d: number; runs_30d: number; open_incident: boolean; marks: number; to_verify: number;
}
export const listQuality = () => read<OpsQuality>(sql`
  SELECT s.id, g.code, s.stream::text, s.active, s.manual_intake,
         CASE WHEN c.expected_next < current_date THEN current_date - c.expected_next END AS days_late,
         (SELECT max(i.published_on)::text FROM watch.publication_issue i WHERE i.source_id = s.id AND i.object_key IS NOT NULL) AS last_release,
         (SELECT count(*)::int FROM watch.publication_issue i WHERE i.source_id = s.id AND i.object_key IS NOT NULL) AS stored,
         (SELECT count(*)::int FROM watch.publication_issue i WHERE i.source_id = s.id AND i.object_key IS NOT NULL
             AND NOT EXISTS (SELECT 1 FROM watch.published_mark m WHERE m.issue_id = i.id)) AS to_read,
         (SELECT count(*)::int FROM watch.fetch_run r WHERE r.source_id = s.id AND r.outcome = 'failed' AND r.started_at > now() - interval '30 days') AS failed_30d,
         (SELECT count(*)::int FROM watch.fetch_run r WHERE r.source_id = s.id AND r.started_at > now() - interval '30 days') AS runs_30d,
         EXISTS (SELECT 1 FROM watch.fetch_incident x WHERE x.source_id = s.id AND x.closed_at IS NULL) AS open_incident,
         (SELECT count(*)::int FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id WHERE i.source_id = s.id) AS marks,
         (SELECT count(*)::int FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id WHERE i.source_id = s.id AND m.verify_state = 'ai_extracted') AS to_verify
    FROM watch.publication_source s
    JOIN registry.registry g ON g.id = s.registry_id
    LEFT JOIN watch.publication_schedule c ON c.source_id = s.id
   WHERE s.active AND NOT (s.fetch_spec ? 'inside')
   ORDER BY g.launch_wave NULLS LAST, g.code, s.stream`);

/** Reading tests (plan item A1, first step; migration 0064): a few pages of a stored issue through the AI reader. */
export const READ_MODELS = ["claude-sonnet-5-5", "claude-haiku-5-5"] as const;
/** Languages a reading test may translate into (codes are data; names come from the browser's own language names). */
export const READ_LANGS = ["en", "fr", "tr", "zh", "es", "de", "ru", "hi", "ur", "fa"] as const;
export interface ReadMark {
  page?: number; printed_page?: string | number | null; pages?: number; continues?: boolean; application_no?: string | null; registration_no?: string | null; filing_date?: string | null; mark_text_ar?: string | null; mark_text_en?: string | null;
  mark_type?: string | null; has_image?: boolean; image_description?: string | null; classes?: number[]; goods?: string | null;
  applicant_name?: string | null; applicant_country?: string | null; agent_name?: string | null; agent_city?: string | null; confidence?: number;
  applicant_name_t?: string | null; agent_name_t?: string | null; goods_t?: string | null; mark_meaning_t?: string | null;
}
export interface OpsReadTest {
  id: string; code: string; stream: string; issue_no: string; first_page: number; pages: number; model: string; status: string; auto_start: boolean; translate_to: string | null; created_at: string;
  file_name: string | null; page_count: number | null; input_tokens: number | null; output_tokens: number | null; seconds: number | null;
  result: { page_kind?: string; language?: string; marks?: ReadMark[]; notes?: string | null; start?: string } | null; error: string | null; requested_by_name: string | null;
}
export const listReadTests = () => read<OpsReadTest>(sql`
  SELECT t.id, g.code, s.stream::text, i.issue_no, t.first_page, t.pages, t.model, t.auto_start, t.translate_to,
         -- a test with no outcome after an hour was interrupted (the worker restarted in the middle)
         CASE WHEN t.status IN ('queued', 'running') AND t.created_at < now() - interval '1 hour' THEN 'failed' ELSE t.status END AS status,
         t.created_at, t.file_name, t.page_count, t.input_tokens, t.output_tokens,
         extract(epoch FROM t.finished_at - t.started_at)::int AS seconds, t.result,
         CASE WHEN t.status IN ('queued', 'running') AND t.created_at < now() - interval '1 hour' THEN 'Interrupted before it finished' ELSE t.error END AS error,
         (SELECT u.name FROM core.app_user u WHERE u.id = t.requested_by) AS requested_by_name
    FROM watch.read_test t
    JOIN watch.publication_issue i ON i.id = t.issue_id
    JOIN watch.publication_source s ON s.id = i.source_id
    JOIN registry.registry g ON g.id = s.registry_id
   ORDER BY t.created_at DESC LIMIT 20`);
export const requestReadTest = (s: Session, issueId: string, firstPage: number, pages: number, model: string, translateTo: string | null) =>
  act(s, sql`SELECT watch.fn_read_test_request(${issueId}::uuid, ${firstPage}::int, ${pages}::int, ${model}, ${translateTo})`);

/** Reading a whole issue (plan item A1; migration 0067): every mark is stored waiting for verification; the outcome compares it with the registry's index. */
export interface ReadOutcome {
  index_read?: boolean; index_rows?: number; marks?: number; without_number?: number; entry_pages?: number | null;
  missing?: Array<{ no: string; class: number | null; page: string | null }>; not_in_index?: Array<{ no: string; page: string | null }>;
  class_differs?: Array<{ no: string; index: number; read: number[] }>; pages_not_read?: Array<{ from: number; to: number; kind: string; why: string | null }>;
}
export interface OpsReadRun {
  id: string; code: string; stream: string; issue_no: string; model: string; status: string; created_at: string; file_name: string | null;
  page_count: number | null; first_page: number | null; entries_found: number | null; from_page: number | null; to_page: number | null; parts_total: number; parts_done: number; parts_failed: number; marks: number;
  input_tokens: string; output_tokens: string; seconds: number | null; outcome: ReadOutcome | null; error: string | null; requested_by_name: string | null;
}
const RUN_COLUMNS = sql`
  u.id, g.code, s.stream::text, i.issue_no, u.model,
  -- a run that has not moved for half an hour is not moving (the worker lost it); the lead can stop it and start again
  CASE WHEN u.status IN ('queued', 'reading') AND u.updated_at < now() - interval '30 minutes' THEN 'stalled' ELSE u.status END AS status,
  u.created_at, u.file_name, u.page_count, u.first_page, u.entries_found, u.from_page, u.to_page, u.parts_total,
  (SELECT count(*)::int FROM watch.read_part p WHERE p.run_id = u.id AND p.status = 'done') AS parts_done,
  (SELECT count(*)::int FROM watch.read_part p WHERE p.run_id = u.id AND p.status = 'failed') AS parts_failed,
  (SELECT count(*)::int FROM watch.published_mark m WHERE m.issue_id = u.issue_id AND COALESCE(m.extraction ->> 'seen_run', m.extraction ->> 'run_id') = u.id::text) AS marks,
  u.input_tokens::text, u.output_tokens::text, extract(epoch FROM COALESCE(u.finished_at, now()) - u.started_at)::int AS seconds, u.outcome, u.error,
  (SELECT x.name FROM core.app_user x WHERE x.id = u.requested_by) AS requested_by_name`;
const RUN_FROM = sql`watch.read_run u JOIN watch.publication_issue i ON i.id = u.issue_id JOIN watch.publication_source s ON s.id = i.source_id JOIN registry.registry g ON g.id = s.registry_id`;
export const listReadRuns = () => read<OpsReadRun>(sql`SELECT ${RUN_COLUMNS} FROM ${RUN_FROM} ORDER BY u.created_at DESC LIMIT 12`);
export const getReadRun = async (id: string) => (await read<OpsReadRun>(sql`SELECT ${RUN_COLUMNS} FROM ${RUN_FROM} WHERE u.id = ${id}::uuid`))[0] ?? null;
export interface OpsRunMark extends ReadMark { verify_state: string }
/** The marks a run stored, in the order of the issue's pages, each as the reader gave it. */
export const listRunMarks = (id: string) => read<OpsRunMark>(sql`
  SELECT (m.extraction ->> 'page')::int AS page, m.extraction ->> 'printed_page' AS printed_page, (m.extraction ->> 'pages')::int AS pages,
         m.application_no, m.extraction ->> 'registration_no' AS registration_no, m.extraction ->> 'filing_date' AS filing_date,
         m.mark_text ->> 'ar' AS mark_text_ar, m.mark_text ->> 'en' AS mark_text_en, m.extraction ->> 'mark_type' AS mark_type,
         COALESCE((m.extraction ->> 'has_image')::boolean, false) AS has_image, m.extraction ->> 'image_description' AS image_description,
         m.classes::int[] AS classes, m.extraction ->> 'goods' AS goods, m.applicant_name, m.applicant_country, m.agent_name, m.extraction ->> 'agent_city' AS agent_city,
         (m.extraction ->> 'confidence')::float8 AS confidence, m.verify_state::text
    FROM watch.read_run u JOIN watch.published_mark m ON m.issue_id = u.issue_id AND COALESCE(m.extraction ->> 'seen_run', m.extraction ->> 'run_id') = u.id::text
   WHERE u.id = ${id}::uuid
   ORDER BY (m.extraction ->> 'page')::int NULLS LAST, m.application_no LIMIT 1000`);
export const requestReadRun = (s: Session, issueId: string, model: string, fromPage: number | null = null, toPage: number | null = null) =>
  act(s, sql`SELECT watch.fn_read_run_request(${issueId}::uuid, ${model}, NULL, ${fromPage}::int, ${toPage}::int)`);
export const stopReadRun = (s: Session, runId: string) => act(s, sql`SELECT watch.fn_read_run_stop(${runId}::uuid)`);

/** The reviewer's queue (plan item A2; migration 0068): marks read by the AI reader, waiting for a person to confirm or correct them. */
export interface OpsVerifyIssue {
  issue_id: string; code: string; stream: string; issue_no: string; published_on: string | null; total: number; waiting: number; corrected: number;
  /** read by rules, complete and in the office's own list: accepted without a person (migration 0082) */
  accepted: number;
  /** what comparing the verified marks produced (migration 0070): counts only */
  compared: number; matches: number; alerts: number; held: number; own: number; waiting_jobs: number;
  /** matches too weak to alert, listed on the trademark's page only; watched trademarks in this registry, all accounts together; whether "show" is confirmed (migration 0081) */
  low: number; watched: number; may_show: boolean;
}
/**
 * The issues of the Verify marks list. Two reads, each timed (the page took 26 s on staging, 18 Dec 2026): first the
 * hundred issues with their counts, made from the indexes of migration 0225 without opening any mark's extraction;
 * then what comparing produced, asked only for those hundred. A slow part says so in the log.
 */
export async function listVerifyIssues(): Promise<OpsVerifyIssue[]> {
  const t0 = Date.now();
  type Counted = Pick<OpsVerifyIssue, "issue_id" | "code" | "stream" | "issue_no" | "published_on" | "total" | "waiting" | "accepted" | "corrected">;
  const picked = await read<Counted>(sql`
    WITH w AS (
      SELECT m.issue_id, count(*)::int AS total, (count(*) FILTER (WHERE m.verify_state = 'ai_extracted'))::int AS waiting
        FROM watch.published_mark m GROUP BY m.issue_id
    ), pick AS (
      SELECT i.id AS issue_id, g.code, s.stream::text AS stream, i.issue_no, i.published_on, w.total, w.waiting
        FROM w
        JOIN watch.publication_issue i ON i.id = w.issue_id
        JOIN watch.publication_source s ON s.id = i.source_id
        JOIN registry.registry g ON g.id = s.registry_id
       ORDER BY w.waiting = 0, i.published_on DESC NULLS LAST LIMIT 100
    )
    SELECT p.issue_id, p.code, p.stream, p.issue_no, p.published_on::text AS published_on, p.total, p.waiting, a.n AS accepted, c.n AS corrected
      FROM pick p,
           LATERAL (SELECT count(*)::int AS n FROM watch.published_mark m
                     WHERE m.issue_id = p.issue_id AND m.verify_state = 'waived' AND (m.extraction ->> 'accepted') = 'rules') a,
           LATERAL (SELECT count(*)::int AS n FROM watch.published_mark m
                     WHERE m.issue_id = p.issue_id AND m.verify_state = 'human_verified' AND jsonb_array_length(COALESCE(m.extraction -> 'corrected', '[]'::jsonb)) > 0) c
     ORDER BY p.waiting = 0, p.published_on DESC NULLS LAST`);
  const t1 = Date.now();
  type Summary = Pick<OpsVerifyIssue, "issue_id" | "compared" | "matches" | "alerts" | "held" | "own" | "waiting_jobs" | "low" | "watched" | "may_show">;
  const sums = picked.length ? await read<Summary>(sql`
    SELECT c.issue_id, c.compared, c.matches, c.alerts, c.held, c.own, c.waiting_jobs, c.low, c.watched, COALESCE(c.may_show, false) AS may_show
      FROM watch.fn_issues_compare_summary(string_to_array(${picked.map((p) => p.issue_id).join(",")}, ',')::uuid[]) c`) : [];
  const t2 = Date.now();
  if (t2 - t0 > 1500) console.log(`verify.timing total=${t2 - t0} counts=${t1 - t0} compared=${t2 - t1} issues=${picked.length}`);
  const by = new Map(sums.map((x) => [x.issue_id, x]));
  const none = { compared: 0, matches: 0, alerts: 0, held: 0, own: 0, waiting_jobs: 0, low: 0, watched: 0, may_show: false };
  return picked.map((p) => ({ ...p, ...(by.get(p.issue_id) ?? none) })) as OpsVerifyIssue[];
}
/** The waiting marks of an issue, in the order of its pages. */
export const listWaitingMarks = (issueId: string) => read<{ id: string }>(sql`
  SELECT m.id FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.verify_state = 'ai_extracted'
   ORDER BY COALESCE(m.extraction ->> 'part', ''), (CASE WHEN m.extraction ->> 'page' ~ '^[0-9]+$' THEN (m.extraction ->> 'page')::int END) NULLS LAST, m.application_no, m.id LIMIT 20000`);
/** A waiting mark found by its number as printed (spaces, slashes and dashes do not matter). */
export const findWaitingMark = async (issueId: string, no: string) => (await read<{ id: string }>(sql`
  SELECT m.id FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.verify_state = 'ai_extracted' AND core.fn_number_key(m.application_no) = core.fn_number_key(${no}) LIMIT 1`))[0]?.id ?? null;
/** Whether a number is in the issue at all, for telling "already verified" from "not in this issue". */
export const markNumberInIssue = async (issueId: string, no: string) => (await read<{ n: number }>(sql`
  SELECT count(*)::int AS n FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND core.fn_number_key(m.application_no) = core.fn_number_key(${no})`))[0]?.n ?? 0;
export interface OpsVerifyMark {
  id: string; code: string; stream: string; issue_no: string; verify_state: string; page: number | null; printed_page: string | null; application_no: string | null; filing_date: string | null;
  mark_text_ar: string | null; mark_text_en: string | null; mark_type: string | null; has_image: boolean; image_description: string | null; classes: number[]; goods: string | null;
  applicant_name: string | null; applicant_country: string | null; applicant_address: string | null; agent_name: string | null; agent_city: string | null; confidence: number | null;
  has_page: boolean; page_from: number | null; page_to: number | null; total: number; waiting: number;
  /** how it was read ("codes" or "labels": from the file's own text by rules), and what else the entry states */
  read_by: string | null; file: string | null; international_no: string | null; figure_codes: string | null; read_notes: string | null;
  /** the translation into the page's language, when one was made (migration 0080); `pending` while it is being made */
  t: Partial<Record<"applicant_name" | "applicant_address" | "agent_name" | "agent_city" | "goods" | "image_description" | "source_language", string>> | null; t_pending: boolean;
}
export const getVerifyMark = async (issueId: string, markId: string, lang: string) => (await read<OpsVerifyMark>(sql`
  SELECT m.id, g.code, s.stream::text, i.issue_no, m.verify_state::text, CASE WHEN m.extraction ->> 'page' ~ '^[0-9]+$' THEN (m.extraction ->> 'page')::int END AS page, m.extraction ->> 'printed_page' AS printed_page,
         m.application_no, m.extraction ->> 'filing_date' AS filing_date, m.mark_text ->> 'ar' AS mark_text_ar, m.mark_text ->> 'en' AS mark_text_en, m.extraction ->> 'mark_type' AS mark_type,
         COALESCE(m.extraction ->> 'has_image' = 'true', false) AS has_image, m.extraction ->> 'image_description' AS image_description, m.classes::int[] AS classes, m.extraction ->> 'goods' AS goods,
         m.applicant_name, m.applicant_country, m.extraction ->> 'applicant_address' AS applicant_address, m.agent_name, m.extraction ->> 'agent_city' AS agent_city,
         CASE WHEN jsonb_typeof(m.extraction -> 'confidence') = 'number' THEN (m.extraction ->> 'confidence')::float8 END AS confidence,
         -- a translation made under the earlier rules (names written as they sound) is not shown; it is made again
         CASE WHEN m.extraction -> 't' -> ${lang} ->> 'rules' IN ('2', '3') THEN m.extraction -> 't' -> ${lang} END AS t,
         EXISTS (SELECT 1 FROM platform.job j WHERE j.kind = 'watch.translate' AND j.status IN ('queued', 'running') AND j.payload ->> 'mark_id' = m.id::text AND j.payload ->> 'lang' = ${lang}) AS t_pending,
         m.extraction ->> 'read_by' AS read_by, m.extraction ->> 'file' AS file, m.extraction ->> 'international_no' AS international_no, m.extraction ->> 'figure_codes' AS figure_codes, m.extraction ->> 'notes' AS read_notes,
         m.extraction ? 'page_key' AS has_page, (m.extraction ->> 'page_from')::int AS page_from, (m.extraction ->> 'page_to')::int AS page_to,
         (SELECT count(*)::int FROM watch.published_mark x WHERE x.issue_id = m.issue_id) AS total,
         (SELECT count(*)::int FROM watch.published_mark x WHERE x.issue_id = m.issue_id AND x.verify_state = 'ai_extracted') AS waiting
    FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id JOIN watch.publication_source s ON s.id = i.source_id JOIN registry.registry g ON g.id = s.registry_id
   WHERE m.issue_id = ${issueId}::uuid AND m.id = ${markId}::uuid`))[0] ?? null;
/** Where the mark's own page(s), cut out of the issue, are kept in the publications bucket. */
export const getMarkPageKey = async (issueId: string, markId: string) => (await read<{ page_key: string | null }>(sql`
  SELECT m.extraction ->> 'page_key' AS page_key FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.id = ${markId}::uuid`))[0]?.page_key ?? null;
export const verifyMark = (s: Session, issueId: string, markId: string, fix: Record<string, unknown>) => act(s, sql`SELECT watch.fn_mark_verify(${issueId}::uuid, ${markId}::uuid, ${JSON.stringify(fix)}::jsonb)`);
/** What arrives a little after a mark is opened: its translation and its page(s). Asked again by the page until both are there. */
export interface MarkAux { t: OpsVerifyMark["t"]; t_pending: boolean; has_page: boolean; page_pending: boolean }
export const getMarkAux = async (issueId: string, markId: string, lang: string) => (await read<MarkAux>(sql`
  SELECT CASE WHEN m.extraction -> 't' -> ${lang} ->> 'rules' IN ('2', '3') THEN m.extraction -> 't' -> ${lang} END AS t,
         EXISTS (SELECT 1 FROM platform.job j WHERE j.kind = 'watch.translate' AND j.status IN ('queued', 'running') AND j.payload ->> 'mark_id' = m.id::text AND j.payload ->> 'lang' = ${lang}) AS t_pending,
         m.extraction ? 'page_key' AS has_page,
         EXISTS (SELECT 1 FROM platform.job j WHERE j.kind = 'watch.mark_pages' AND j.status IN ('queued', 'running') AND j.payload ->> 'issue_id' = m.issue_id::text) AS page_pending
    FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.id = ${markId}::uuid`))[0] ?? null;
export const requestMarkPages = (s: Session, issueId: string, markId: string) => act(s, sql`SELECT watch.fn_mark_pages_request(${issueId}::uuid, ${markId}::uuid)`);
/** The lead accepts every waiting mark of an issue as read, in one step (0133): not checked by a person, and each mark says so. */
export const acceptIssueWaiting = async (s: Session, issueId: string): Promise<{ accepted: number; left: number }> => {
  const accepted = (await readAs<{ n: number }>(s, sql`SELECT watch.fn_issue_accept_waiting(${issueId}::uuid) AS n`))[0]?.n ?? 0;
  // what still waits is a mark with no number: nothing can be matched to it, so it is never accepted this way
  const left = (await read<{ n: number }>(sql`SELECT count(*)::int AS n FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.verify_state = 'ai_extracted'`))[0]?.n ?? 0;
  return { accepted, left };
};
export const compareIssueAgain = (s: Session, issueId: string) => act(s, sql`SELECT watch.fn_issue_compare_again(${issueId}::uuid)`);
export const requestTranslation = (s: Session, issueId: string, markId: string, lang: string) => act(s, sql`SELECT watch.fn_translation_request(${issueId}::uuid, ${markId}::uuid, ${lang})`);
export const rejectMark = (s: Session, issueId: string, markId: string, reason: string) => act(s, sql`SELECT watch.fn_mark_reject(${issueId}::uuid, ${markId}::uuid, ${reason})`);

export const pauseSource = (s: Session, id: string, paused: boolean, note: string) => act(s, sql`SELECT watch.fn_source_pause(${id}::uuid, ${paused}, ${note || null})`);
export const pollSourceNow = (s: Session, id: string) => act(s, sql`SELECT watch.fn_source_poll_now(${id}::uuid)`);
export const closeIncident = (s: Session, id: string, note: string) => act(s, sql`SELECT watch.fn_incident_close(${id}::uuid, ${note || null})`);
export const confirmReuse = (s: Session, id: string, basis: string) => act(s, sql`SELECT watch.fn_source_confirm_reuse(${id}::uuid, ${basis})`);
/** The lead switches a source's publications on or off for signed-in accounts, with the basis stated (migration 0100). */
export const setShown = (s: Session, id: string, on: boolean, basis: string) => act(s, sql`SELECT watch.fn_source_show(${id}::uuid, ${on}, ${basis || null})`);
/** The lead leaves one issue out of the Publications page accounts see, or puts it back (migration 0101). */
/** The lead corrects the number and date of an issue added by hand, before anything is read from it (migration 0250). */
export const correctIssue = (s: Session, id: string, issueNo: string, publishedOn: string) => act(s, sql`SELECT watch.fn_issue_correct(${id}::uuid, ${issueNo}, ${publishedOn}::date)`);
export const setIssueHidden = (s: Session, id: string, hidden: boolean) => act(s, sql`SELECT watch.fn_issue_hide(${id}::uuid, ${hidden})`);
/** The lead names the relay a source is fetched through (a short name; empty takes it away) — migration 0102. */
export const setVia = (s: Session, id: string, via: string) => act(s, sql`SELECT watch.fn_source_via(${id}::uuid, ${via})`);
export const setManual = (s: Session, id: string, on: boolean, reason: string) => act(s, sql`SELECT watch.fn_source_manual(${id}::uuid, ${on}, ${reason || null})`);

/** The largest publication a person may add by hand. Fetched files are streamed and may be larger; this one passes through the web service's memory. */
export const MAX_MANUAL_BYTES = 120 * 1024 * 1024;
export type ManualProblem = "notManual" | "shape" | "tooLarge" | "duplicate" | "date" | "required" | "bucket" | "generic";

/**
 * Temporary collection by hand (Founder ruling 19 Nov 2026): a file the watch operations lead downloaded from the
 * registry is checked exactly like a fetched one, stored once in the publications bucket and entered in the inbox.
 * The database refuses it unless the source is switched to "by hand" and the caller is the lead.
 */
export async function addManualIssue(s: Session, sourceId: string, issueNo: string, publishedOn: string, fileName: string, body: Buffer): Promise<{ ok: true; again?: boolean } | { ok: false; problem: ManualProblem; detail?: string }> {
  const src = (await read<{ code: string; stream: string; container: string; min_bytes: number | null; manual_intake: boolean }>(sql`
    SELECT g.code, s.stream::text, COALESCE(s.fetch_spec ->> 'container', 'pdf') AS container, (s.fetch_spec ->> 'min_bytes')::int AS min_bytes, s.manual_intake
      FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE s.id = ${sourceId}::uuid AND s.active`))[0];
  if (!src || !src.manual_intake) return { ok: false, problem: "notManual" };
  if (!issueNo.trim() || !/^\d{4}-\d{2}-\d{2}$/.test(publishedOn)) return { ok: false, problem: "required" };
  if (body.length > MAX_MANUAL_BYTES) return { ok: false, problem: "tooLarge" };
  // Where the registry publishes an archive (the UAE bulletin is a .rar holding several PDFs), the lead may add the
  // bulletin's PDF taken out of that archive: it is checked as a PDF and recorded as one. The minimum size of the
  // archive does not apply to one part of it; the ordinary minimum for an issue does.
  // RULING NEEDED: confirm that the temporary collection by hand may take the PDF from inside the registry's archive.
  const isPdf = body.length >= 4 && body[0] === 0x25 && body[1] === 0x50 && body[2] === 0x44 && body[3] === 0x46;
  if (src.container !== "pdf" && isPdf) src.container = "pdf", src.min_bytes = null;
  // A registry that publishes an archive may change the archive's kind: since MoET's new system (7 Dec 2026) the UAE
  // bulletin arrives as a .zip of a few megabytes where it was a .rar of 25. An archive source therefore takes either
  // archive, recorded as what it is; the reader opens both the same way. The old archive's minimum size was the old
  // file's and does not apply to the other kind; the ordinary minimum for an issue does. (Founder, 17 Dec 2026: the
  // first file of the new system was refused as "not what this registry publishes".)
  const isZip = body.length >= 4 && body[0] === 0x50 && body[1] === 0x4b && body[2] === 0x03 && body[3] === 0x04;
  const isRar = body.length >= 6 && body[0] === 0x52 && body[1] === 0x61 && body[2] === 0x72 && body[3] === 0x21;
  if (src.container === "rar" && isZip) src.container = "zip", src.min_bytes = null;
  else if (src.container === "zip" && isRar) src.container = "rar", src.min_bytes = null;
  const problem = shapeProblem(body.subarray(0, 8), body.length, publishedOn, { container: src.container, min_bytes: src.min_bytes ?? undefined });
  if (problem) return { ok: false, problem: /future/.test(problem) ? "date" : "shape", detail: problem };
  let bucket;
  try { bucket = vaultConfig("PUBLICATIONS"); } catch { return { ok: false, problem: "bucket" }; }
  const sha = createHash("sha256").update(body).digest("hex");
  const key = issueKey(src.code, src.stream, issueNo.trim(), sha, src.container);
  // The very same file again (seen 5 Dec 2026 with UAE issue 355): until now the file was stored first and removed when
  // the record was refused as a duplicate, which removed the held issue's own file, and its reading then failed with
  // "404". Now a file an issue already holds is never removed: for the same issue of the same source it is stored again
  // under the issue's own key (which also puts back a file lost that way); for any other issue it is refused untouched.
  const same = (await read<{ issue_no: string; here: boolean; object_key: string | null }>(sql`
    SELECT i.issue_no, (i.source_id = ${sourceId}::uuid) AS here, i.object_key FROM watch.publication_issue i WHERE i.sha256 = decode(${sha}, 'hex') LIMIT 1`))[0];
  if (same) {
    if (!same.here || same.issue_no !== issueNo.trim()) return { ok: false, problem: "duplicate" };
    await putObject(bucket, same.object_key ?? key, body, contentTypeOf(src.container));
    return { ok: true, again: true };
  }
  await putObject(bucket, key, body, contentTypeOf(src.container));
  try {
    await act(s, sql`SELECT watch.fn_manual_add(${sourceId}::uuid, ${issueNo.trim()}, ${publishedOn}::date, ${key}, decode(${sha}, 'hex'), ${body.length}::bigint, ${src.container}, ${fileName.slice(0, 200)})`);
    return { ok: true };
  } catch (e) {
    // the record was refused: the file must not stay behind without one, unless an issue holds that very key
    const kept = (await read<{ n: number }>(sql`SELECT count(*)::int AS n FROM watch.publication_issue WHERE object_key = ${key}`).catch(() => [{ n: 1 }]))[0]?.n ?? 1;
    if (kept === 0) await deleteObject(bucket, key).catch(() => undefined);
    const err = e as Error & { cause?: { code?: string; message?: string } };
    const code = err.cause?.code;
    if (code === "23505") return { ok: false, problem: "duplicate" };
    if (code === "22008") return { ok: false, problem: "date" };
    if (code === "42501") return { ok: false, problem: "notManual" };
    console.error(JSON.stringify({ level: "error", at: "ops.manual", message: err.cause?.message ?? err.message }));
    return { ok: false, problem: "generic" };
  }
}

/**
 * A past issue from the lead (Founder rulings 29 Nov 2026; migration 0118): the console packs the issue's PDFs into
 * one zip archive; it is checked as an archive, stored once in the publications bucket and entered as a past issue,
 * whose reading is asked for at once. The database refuses anyone but the lead and any date that is not past.
 */
export async function addPastIssue(s: Session, sourceId: string, issueNo: string, publishedOn: string, fileName: string, body: Buffer): Promise<{ ok: true; completed?: boolean; already?: boolean } | { ok: false; problem: "shape" | "tooLarge" | "duplicate" | "date" | "notAllowed" | "bucket" | "storage" | "generic"; detail?: string }> {
  const no = issueNo.trim();
  const src = (await read<{ code: string; stream: string; held: boolean }>(sql`
    SELECT g.code, s.stream::text, EXISTS (SELECT 1 FROM watch.publication_issue i WHERE i.source_id = s.id AND i.issue_no = ${no} AND i.object_key IS NOT NULL) AS held
      FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE s.id = ${sourceId}::uuid AND s.active`))[0];
  if (!src) return { ok: false, problem: "notAllowed" };
  if (body.length > MAX_MANUAL_BYTES) return { ok: false, problem: "tooLarge" };
  if (shapeProblem(body.subarray(0, 8), body.length, publishedOn, { container: "zip" })) return { ok: false, problem: "shape" };
  let bucket;
  try { bucket = vaultConfig("PUBLICATIONS"); } catch { return { ok: false, problem: "bucket" }; }
  const sha = createHash("sha256").update(body).digest("hex");
  // the very same files again: nothing is sent to storage and nothing is touched there. (Until 29 Nov 2026 the file was
  // stored first and removed on any refusal, which removed the held issue's own file when the same files came twice.)
  const same = (await read<{ issue_no: string; here: boolean }>(sql`
    SELECT i.issue_no, (i.source_id = ${sourceId}::uuid) AS here FROM watch.publication_issue i WHERE i.sha256 = decode(${sha}, 'hex')`))[0];
  if (same) return same.here && same.issue_no === no ? { ok: true, already: true } : { ok: false, problem: "duplicate", detail: same.issue_no };
  const key = issueKey(src.code, src.stream, no, sha, "zip");
  try { await putObject(bucket, key, body, contentTypeOf("zip")); }
  catch (e) {
    console.error(JSON.stringify({ level: "error", at: "ops.past.store", message: (e as Error).message }));
    return { ok: false, problem: "storage", detail: (e as Error).message.slice(0, 200) };
  }
  try {
    // an issue Meesam already holds is completed with the full set (Founder ruling 29 Nov 2026; migrations 0119, 0120): its
    // earlier file is kept in the log, it is read again, and it stays what it was, current or past
    if (src.held) {
      await act(s, sql`SELECT watch.fn_issue_complete(${sourceId}::uuid, ${no}, ${key}, decode(${sha}, 'hex'), ${body.length}::bigint, 'zip', ${fileName.slice(0, 200)})`);
      return { ok: true, completed: true };
    }
    await act(s, sql`SELECT watch.fn_past_issue_add(${sourceId}::uuid, ${no}, ${publishedOn}::date, ${key}, decode(${sha}, 'hex'), ${body.length}::bigint, 'zip', ${fileName.slice(0, 200)})`);
    return { ok: true };
  } catch (e) {
    const err = e as Error & { cause?: { code?: string; message?: string } };
    const code = err.cause?.code;
    // held by another request in the meantime: the file in storage may be the held one, so it is left alone
    if (code === "23505") return { ok: false, problem: "duplicate" };
    await deleteObject(bucket, key).catch(() => undefined);
    if (code === "22008") return { ok: false, problem: "date" };
    if (code === "42501") return { ok: false, problem: "notAllowed" };
    const message = err.cause?.message ?? err.message;
    console.error(JSON.stringify({ level: "error", at: "ops.past", code, message }));
    // the console is for staff: the reason is shown to the lead as the database gave it, so that it can be put right
    return { ok: false, problem: "generic", detail: `${code ?? ""} ${message}`.trim().slice(0, 300) };
  }
}

// ---- Figures: what the bulletins Meesam has read add up to (Founder, 29 Nov 2026: "who are top agents? how many marks per month?
// local marks or international?"). For Meesam's own use, on the staff console only: nothing here is a contact list, a search
// or a page an account sees (rule 13), and a registry is counted only where the re-use register allows deriving from its data.

export interface FigureRegistry { code: string; marks: number }
export interface FigureMonth { month: string; issues: number; national: number; international: number }
export interface FigureAgent { key: string; name: string; marks: number; national: number; international: number; first: string; last: string;
  /** the name, or one of the spellings counted with it, is on the registry's own list of registered agents (0131) */ registered: boolean;
  /** how many printed spellings are counted on this line (0132) */ spellings: number;
  /** marks on which the applicant is this same name: an owner who filed for itself (0136) */ own: number;
  /** the list it is shown in, and whether a person placed it there (0136) */ kind: "agent" | "owner"; placed: boolean;
  /** marked by hand as an agent the lead knows, although not on the registry's list (0140) */ known: boolean;
  /** marks per year of publication, e.g. { "2026": 41 } */ years: Record<string, number> }
export interface RegisteredAgents { total: number; loaded_at: string | null; seen: number; unseen: string[] }
export interface FigureCountry { country: string | null; marks: number }
export interface FigurePart { part: string; notices: number }
export interface Figures { months: FigureMonth[]; agents: FigureAgent[]; unnamed: number; agentNames: number; countries: FigureCountry[]; parts: FigurePart[]; waiting: number; registered: RegisteredAgents }
const DERIVE = sql`EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = g.id AND u.may_derive IS TRUE)`;
/** The registries whose published marks may be counted, with how many Meesam holds. */
export const listFigureRegistries = () => read<FigureRegistry>(sql`
  SELECT g.code::text, count(*)::int AS marks FROM watch.figures_mark m JOIN registry.registry g ON g.id = m.registry_id
   WHERE ${DERIVE} GROUP BY g.code ORDER BY count(*) DESC`);
/** When Meesam last counted the published marks for the Figures page (0227). */
export const figuresCountedAt = async () => (await read<{ at: string }>(sql`SELECT counted_at::text AS at FROM watch.figures_state`))[0]?.at ?? null;
/** One registry's figures: marks per month of publication, the agents named most often, the applicants' countries, and the notices by kind. */
export async function getFigures(code: string, top = 40): Promise<Figures> {
  // an agent's name is counted as printed, whatever its spacing or letter case; the spelling shown is the one printed most often
  // names a person has approved as one office are counted under one key (0132): the printed key, then its 'spelling' and 'wording' decisions
  // counted from Meesam's narrow copy of the published marks (0227), not from the marks themselves: the page opened in 17 s
  const marks = sql`SELECT m.issue_id, m.publication_date, m.agent_name, m.applicant_name, m.applicant_country, m.verify_state, m.intl, m.raw_fold, m.own,
                           m.raw_key, COALESCE(d2.counts_as, d1.counts_as, m.raw_key) AS agent_key
                      FROM watch.figures_mark m JOIN registry.registry g ON g.id = m.registry_id
                      LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = m.registry_id AND d1.level = 'spelling' AND d1.agent_key = m.raw_key
                      LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = m.registry_id AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, m.raw_key)
                     WHERE g.code = ${code} AND ${DERIVE}`;
  // the registry's own list of registered agents (0131): a printed name is on it when the two fold to the same key
  const listed = sql`SELECT a.name, a.name_key, a.loaded_at FROM watch.registered_agent a JOIN registry.registry g ON g.id = a.registry_id WHERE g.code = ${code}`;
  const [months, agents, counts, countries, parts, perYear, reg, placed, knownRows] = await Promise.all([
    read<FigureMonth>(sql`SELECT to_char(x.publication_date, 'YYYY-MM') AS month, count(DISTINCT x.issue_id)::int AS issues,
        (count(*) FILTER (WHERE x.intl IS NOT TRUE))::int AS national, (count(*) FILTER (WHERE x.intl))::int AS international
      FROM (${marks}) x GROUP BY 1 ORDER BY 1`),
    read<Omit<FigureAgent, "years" | "kind" | "placed" | "known">>(sql`SELECT x.agent_key AS key, mode() WITHIN GROUP (ORDER BY btrim(x.agent_name)) AS name, count(*)::int AS marks,
        COALESCE(bool_or(x.raw_fold IN (SELECT l.name_key FROM (${listed}) l)), false) AS registered, count(DISTINCT x.raw_key)::int AS spellings,
        (count(*) FILTER (WHERE x.own))::int AS own,
        (count(*) FILTER (WHERE x.intl IS NOT TRUE))::int AS national, (count(*) FILTER (WHERE x.intl))::int AS international,
        min(x.publication_date)::text AS first, max(x.publication_date)::text AS last
      FROM (${marks}) x WHERE x.agent_key IS NOT NULL GROUP BY x.agent_key ORDER BY count(*) DESC, 1 LIMIT ${top}::int`),
    read<{ unnamed: number; names: number; waiting: number }>(sql`SELECT (count(*) FILTER (WHERE x.agent_key IS NULL))::int AS unnamed, count(DISTINCT x.agent_key)::int AS names,
        (count(*) FILTER (WHERE x.verify_state = 'ai_extracted'))::int AS waiting FROM (${marks}) x`),
    read<FigureCountry>(sql`SELECT x.applicant_country::text AS country, count(*)::int AS marks FROM (${marks}) x GROUP BY 1 ORDER BY count(*) DESC LIMIT 15`),
    read<FigurePart>(sql`SELECT t.part, count(*)::int AS notices FROM watch.published_notice t JOIN registry.registry g ON g.id = t.registry_id
      WHERE g.code = ${code} AND ${DERIVE} GROUP BY t.part ORDER BY count(*) DESC`),
    read<{ key: string; y: string; c: number }>(sql`SELECT x.agent_key AS key, to_char(x.publication_date, 'YYYY') AS y, count(*)::int AS c FROM (${marks}) x WHERE x.agent_key IS NOT NULL GROUP BY 1, 2`),
    read<{ total: number; loaded_at: string | null; unseen: string[] | null }>(sql`
      WITH k AS (SELECT DISTINCT x.raw_fold AS k FROM (${marks}) x WHERE x.raw_key IS NOT NULL)
      SELECT count(*)::int AS total, max(l.loaded_at)::text AS loaded_at,
             array_agg(l.name ORDER BY l.name) FILTER (WHERE l.name_key NOT IN (SELECT k.k FROM k WHERE k.k IS NOT NULL)) AS unseen
        FROM (${listed}) l`),
    read<{ key: string; kind: "agent" | "owner" }>(sql`SELECT k.agent_key AS key, k.kind FROM watch.agent_name_kind k JOIN registry.registry g ON g.id = k.registry_id WHERE g.code = ${code}`),
    read<{ key: string }>(sql`SELECT k.agent_key AS key FROM watch.agent_known k JOIN registry.registry g ON g.id = k.registry_id WHERE g.code = ${code}`),
  ]);
  const years = new Map<string, Record<string, number>>();
  for (const r of perYear) { const o = years.get(r.key) ?? {}; o[r.y] = r.c; years.set(r.key, o); }
  const total = reg[0]?.total ?? 0, unseen = reg[0]?.unseen ?? [];
  // agent or owner (0136): where a person placed the name; otherwise a registered agent, or a name that files for other applicants,
  // is an agent, and a name that is the applicant of most of its own marks is an owner who filed for itself
  const where = new Map(placed.map((p) => [p.key, p.kind]));
  // a name the lead marked by hand as a known agent (0140) is an agent like a registered one, with its own star
  const known = new Set(knownRows.map((k) => k.key));
  const kindOf = (a: { key: string; registered: boolean; own: number; marks: number }): "agent" | "owner" => where.get(a.key) ?? (a.registered || known.has(a.key) ? "agent" : a.own * 2 > a.marks ? "owner" : "agent");
  return { months, agents: agents.map((a) => ({ ...a, years: years.get(a.key) ?? {}, kind: kindOf(a), placed: where.has(a.key), known: known.has(a.key) })), unnamed: counts[0]?.unnamed ?? 0, agentNames: counts[0]?.names ?? 0, waiting: counts[0]?.waiting ?? 0, countries, parts,
           registered: { total, loaded_at: reg[0]?.loaded_at ?? null, seen: total - unseen.length, unseen } };
}

// ---- Names printed in more than one way (0132; Founder, 1 Dec 2026: "show me which need to be merged before you do and I will approve it").
// Meesam proposes groups; the watch operations lead or a System Administrator decides each one. Nothing is merged by itself.

export type NameLevel = "spelling" | "wording";
export interface NameProposal { group_key: string; agent_key: string; name: string; marks: number; decided: boolean; group_marks: number }
export interface NameGroup { key: string; marks: number; names: { name: string; marks: number; decided: boolean }[] }
const readAs = <T>(s: Session, q: ReturnType<typeof sql>) => withRole(db(), "meesam_staff", async (tx) => {
  await tx.execute(sql`SELECT set_config('meesam.user_id', ${s.userId}, true)`);
  return rows<T>(await tx.execute(q));
});
/** The proposed groups of one level, the largest first. */
export async function listNameGroups(s: Session, code: string, level: NameLevel): Promise<NameGroup[]> {
  const list = await readAs<NameProposal>(s, sql`SELECT p.group_key, p.agent_key, p.name, p.marks, p.decided, p.group_marks FROM watch.fn_agent_name_proposals(${code}, ${level}) p
    ORDER BY p.group_marks DESC, p.group_key, p.marks DESC, p.name`);
  const groups = new Map<string, NameGroup>();
  for (const r of list) { const g = groups.get(r.group_key) ?? { key: r.group_key, marks: r.group_marks, names: [] }; g.names.push({ name: r.name, marks: r.marks, decided: r.decided }); groups.set(r.group_key, g); }
  return [...groups.values()];
}
/** A person's decisions: the groups counted together, and the groups kept apart. Returns how many names were decided. */
export const decideNameGroups = async (s: Session, code: string, level: NameLevel, same: string[], apart: string[]) => (await readAs<{ n: number }>(s, sql`
  SELECT watch.fn_agent_names_decide(${code}, ${level}, ARRAY(SELECT jsonb_array_elements_text(${JSON.stringify(same)}::jsonb)), ARRAY(SELECT jsonb_array_elements_text(${JSON.stringify(apart)}::jsonb))) AS n`))[0]?.n ?? 0;

/** The marks a registry printed under one agent name: by the key a Figures line is counted under, or by one printed name. The latest first. */
export interface AgentNameMark { id: string; issue_id: string; code: string; issue_no: string; published_on: string | null; application_no: string | null; mark: string | null; applicant_name: string | null; agent_name: string; page: string | null }
const PAGE_OF_MARKS = 100;
/** One page of them, with how many there are in all. `q` narrows to the marks of this name whose number, wording or applicant holds it. */
export async function listAgentNameMarks(code: string, key: string | null, name: string | null, q: string, page: number): Promise<{ total: number; per: number; marks: AgentNameMark[] }> {
  const like = q ? `%${q.replace(/[\\%_]/g, (c) => "\\" + c)}%` : null;
  const from = sql`FROM watch.published_mark m JOIN registry.registry g ON g.id = m.registry_id JOIN watch.publication_issue i ON i.id = m.issue_id
    LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = m.registry_id AND d1.level = 'spelling' AND d1.agent_key = watch.fn_agent_key(m.agent_name)
    LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = m.registry_id AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, watch.fn_agent_key(m.agent_name))
   WHERE g.code = ${code} AND ${DERIVE} AND watch.fn_agent_key(m.agent_name) IS NOT NULL
     AND CASE WHEN ${key}::text IS NOT NULL THEN COALESCE(d2.counts_as, d1.counts_as, watch.fn_agent_key(m.agent_name)) = ${key}::text
              ELSE watch.fn_agent_key(m.agent_name) = watch.fn_agent_key(${name}::text) END
     AND (${like}::text IS NULL OR m.application_no ILIKE ${like}::text OR m.mark_text ->> 'ar' ILIKE ${like}::text OR m.mark_text ->> 'en' ILIKE ${like}::text OR m.applicant_name ILIKE ${like}::text)`;
  const [count, marks] = await Promise.all([
    read<{ n: number }>(sql`SELECT count(*)::int AS n ${from}`),
    read<AgentNameMark>(sql`SELECT m.id, m.issue_id, g.code::text, i.issue_no::text, m.publication_date::text AS published_on, m.application_no,
         COALESCE(NULLIF(btrim(m.mark_text ->> 'ar'), ''), NULLIF(btrim(m.mark_text ->> 'en'), '')) AS mark, m.applicant_name, btrim(m.agent_name) AS agent_name,
         CASE WHEN m.extraction ->> 'page' ~ '^[0-9]+$' THEN m.extraction ->> 'page' END AS page
       ${from} ORDER BY m.publication_date DESC, m.application_no LIMIT ${PAGE_OF_MARKS} OFFSET ${Math.max(0, page - 1) * PAGE_OF_MARKS}`),
  ]);
  return { total: count[0]?.n ?? 0, per: PAGE_OF_MARKS, marks };
}

/** The contact details of a printed name (0141): what the bulletins print for a name that filed for itself, and what a person added. The lead and System Administrators only. */
export interface AgentContact { key: string; printed: { marks: number; address: string | null; box: string | null; phone: string | null; email: string | null };
  added: { address?: string | null; phone?: string | null; email?: string | null; website?: string | null; person?: string | null; note?: string | null; updated_at?: string | null } }
export const getAgentContact = async (s: Session, code: string, name: string) => (await readAs<{ c: AgentContact }>(s, sql`SELECT watch.fn_agent_contact(${code}, ${name}) AS c`))[0]?.c ?? null;
/** The e-mail printed with one mark, and its correction (migration 0178): the lead and System Administrators only. */
export interface MarkEmail { printed?: string | null; corrected?: string | null; corrected_at?: string | null }
export const getMarkEmail = async (s: Session, markId: string) => (await readAs<{ e: MarkEmail }>(s, sql`SELECT watch.fn_mark_email(${markId}::uuid) AS e`))[0]?.e ?? null;
export const setMarkEmail = (s: Session, markId: string, email: string) => act(s, sql`SELECT watch.fn_mark_email_set(${markId}::uuid, ${email})`);
export const setAgentContact = (s: Session, code: string, name: string, data: Record<string, string>) => act(s, sql`SELECT watch.fn_agent_contact_set(${code}, ${name}, ${JSON.stringify(data)}::jsonb)`);

/** The lead marks a name as an agent he knows, or takes the mark off (0140). */
export const setAgentKnown = (s: Session, code: string, key: string, on: boolean) => act(s, sql`SELECT watch.fn_agent_known_set(${code}, ${key}, ${on})`);

/** A person moves a name to the agents or to the owners of the Figures page (0136). */
export const setAgentKind = (s: Session, code: string, key: string, kind: "agent" | "owner") => act(s, sql`SELECT watch.fn_agent_kind_set(${code}, ${key}, ${kind})`);

/** Names that are nearly the same, across the whole list (0135): worked out here from every printed name; pairs decided "different" are left out. */
export async function listNearNames(s: Session, code: string): Promise<NearCluster[]> {
  const [names, words, apart] = await Promise.all([
    readAs<NearName>(s, sql`SELECT x.agent_key, x.name, x.marks, x.counts_as, x.fold, x.box, x.phone, x.email, x.addr FROM watch.fn_agent_names_all(${code}) x`),
    read<{ word: string }>(sql`SELECT f.word FROM watch.agent_form_word f`),
    read<{ a: string; b: string }>(sql`SELECT p.core_a AS a, p.core_b AS b FROM watch.agent_name_apart p JOIN registry.registry g ON g.id = p.registry_id WHERE g.code = ${code}`),
  ]);
  return nearClusters(names, new Set(words.map((w) => w.word)), new Set(apart.map((p) => pairKey(p.a, p.b))));
}
/** Pairs of names a person has decided are different offices: not proposed again. */
export const keepNamesApart = (s: Session, code: string, pairs: [string, string][]) => act(s, sql`SELECT watch.fn_agent_names_apart(${code}, ${JSON.stringify(pairs)}::jsonb)`);

/** Names a person knows to be one office, as printed (0134): counted on one line from now on. Returns how many names are on that line's group. */
export const joinAgentNames = async (s: Session, code: string, names: string[]) => (await readAs<{ n: number }>(s, sql`
  SELECT watch.fn_agent_names_join(${code}, ARRAY(SELECT jsonb_array_elements_text(${JSON.stringify(names)}::jsonb))) AS n`))[0]?.n ?? 0;

/** The registry's list of registered agents is replaced by these names (the watch lead or a System Administrator; names only, never an e-mail address). */
export const loadRegisteredAgents = (s: Session, code: string, names: string[]) => act(s, sql`SELECT watch.fn_registered_agents_load(${code}, ARRAY(SELECT jsonb_array_elements_text(${JSON.stringify(names)}::jsonb)))`);

// ---- One number, wherever Meesam holds it (Founder, 30 Nov 2026: "I have one of my marks in publication 353, I couldn't see it
// when I entered the application number"). A staff view for the cause: was the number read, in which issue, and is it verified?
// An account's look-up shows verified marks only; this shows the waiting ones too. One exact number, never a search (rule 13).

export interface FoundNumber { kind: "mark" | "notice"; code: string; issue_no: string; published_on: string; state: string | null; part: string | null; mark: string | null; page: string | null; picture: boolean }
export const findPublishedNumber = (no: string) => read<FoundNumber>(sql`
  SELECT 'mark' AS kind, g.code::text, i.issue_no::text, m.publication_date::text AS published_on, m.verify_state::text AS state, m.extraction ->> 'part' AS part,
         COALESCE(NULLIF(btrim(m.mark_text ->> 'en'), ''), NULLIF(btrim(m.mark_text ->> 'ar'), '')) AS mark, m.extraction ->> 'page' AS page, (m.extraction ? 'image_key') AS picture
    FROM watch.published_mark m JOIN registry.registry g ON g.id = m.registry_id JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE core.fn_number_key(${no}) IS NOT NULL AND core.fn_number_key(m.application_no) = core.fn_number_key(${no})
  UNION ALL
  SELECT 'notice', g.code::text, i.issue_no::text, t.publication_date::text, NULL, t.part, NULL, t.source ->> 'page', false
    FROM watch.published_notice t JOIN registry.registry g ON g.id = t.registry_id JOIN watch.publication_issue i ON i.id = t.issue_id
   WHERE core.fn_number_key(${no}) IS NOT NULL AND core.fn_number_key(t.application_no) = core.fn_number_key(${no})
   ORDER BY published_on DESC LIMIT 40`);

/**
 * Staff only: the published marks whose wording holds these words, whatever the issue (Founder, 7 Dec 2026: "since we
 * have all marks of the bulletins, how can I search by mark, not number?"). For the watch operations lead and System
 * Administrators, to see how and where a mark was printed; spaces and signs between the letters do not matter ("Oro - Selekt"). Never offered to an account, never public (rule 13).
 */
export interface FoundWording { code: string; issue_no: string; published_on: string; application_no: string | null; mark_en: string | null; mark_ar: string | null; classes: number[] | null;
  applicant: string | null; state: string; page: string | null }
export const findPublishedWording = (words: string) => read<FoundWording>(sql`
  WITH q AS (SELECT NULLIF(watch.fn_normalise_latin(${words}), '') AS en, NULLIF(watch.fn_normalise_arabic(${words}), '') AS ar)
  SELECT g.code::text, i.issue_no::text, m.publication_date::text AS published_on, m.application_no, NULLIF(btrim(m.mark_text ->> 'en'), '') AS mark_en, NULLIF(btrim(m.mark_text ->> 'ar'), '') AS mark_ar,
         m.classes::int[] AS classes, m.applicant_name AS applicant, m.verify_state::text AS state, m.extraction ->> 'page' AS page
    FROM q, watch.published_mark m JOIN registry.registry g ON g.id = m.registry_id JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE (char_length(q.en) >= 2 AND replace(m.mark_text_norm ->> 'en', ' ', '') LIKE '%' || replace(q.en, ' ', '') || '%')
      OR (char_length(q.ar) >= 2 AND replace(m.mark_text_norm ->> 'ar', ' ', '') LIKE '%' || replace(q.ar, ' ', '') || '%')
   ORDER BY m.publication_date DESC, m.application_no LIMIT 80`);

/**
 * A "?" the registry printed inside an Arabic word (Founder rulings 7 Dec 2026; migration 0169): the ones Meesam could
 * not read by rule or from the same word in the issue wait here for the watch operations lead or a System
 * Administrator to type the word; the ones read are listed after them and can be corrected. The print is never rewritten.
 */
export interface OpsPrintFix { id: string; code: string; issue_no: string; application_no: string | null; page: string | null; field: string; printed: string; reading: string;
  how: string | null; state: string; source: string | null; said: string | null; by_name: string | null; issue_id: string; mark_id: string; waiting: number; /** what a certificate of this number reads, where it differs from the reading held (migration 0191) */ certificate_says: string | null; /** how many holders said the reading is right */ agreed: number }
/** `rule` "lamalef": the names and wordings whose "?" after an alef was read as a lam-alef (0242), so that a person can
 * hold one against its printed page (Founder, 21 Dec 2026: "B"). A view only. */
export const listPrintFixes = (digits = "", all = false, goods = false, rule = "") => read<OpsPrintFix>(sql`
  SELECT f.id, g.code::text, i.issue_no::text, m.application_no, m.extraction ->> 'page' AS page, f.field, f.printed, f.reading, f.how, f.state, f.source, f.certificate_says,
         (SELECT string_agg(COALESCE(a.note, ''), ' · ') FROM watch.print_fix_answer a WHERE a.fix_id = f.id AND a.answer = 'not_right') AS said,
         (SELECT count(*)::int FROM watch.print_fix_answer a WHERE a.fix_id = f.id AND a.answer = 'right') AS agreed,
         (SELECT u.name FROM core.app_user u WHERE u.id = f.decided_by_user_id) AS by_name,
         m.issue_id, m.id AS mark_id, (count(*) FILTER (WHERE f.state = 'waiting') OVER ())::int AS waiting
    FROM watch.print_fix f JOIN watch.published_mark m ON m.id = f.mark_id JOIN registry.registry g ON g.id = m.registry_id JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE CASE WHEN ${digits} <> '' THEN regexp_replace(COALESCE(m.application_no, ''), '[^0-9]', '', 'g') = ${digits}
              WHEN ${rule} = 'lamalef' THEN f.field <> 'goods' AND f.reading IS NOT NULL AND EXISTS (
                SELECT 1 FROM regexp_matches(f.printed, '([ء-يٱ-ۓ]*ا[?�][ء-يٱ-ۓ]+)', 'g') AS x(w)
                 WHERE position(regexp_replace(x.w[1], 'ا[?�]', 'الا') IN f.reading) > 0 OR position(regexp_replace(x.w[1], 'ا[?�]', 'الأ') IN f.reading) > 0
                    OR position(regexp_replace(x.w[1], 'ا[?�]', 'الإ') IN f.reading) > 0 OR position(regexp_replace(x.w[1], 'ا[?�]', 'الآ') IN f.reading) > 0)
              ELSE ${all} OR (f.state = 'waiting' AND (f.field = 'goods') = ${goods}) END      -- the list is of what waits; the read ones on request
   ORDER BY (f.state = 'waiting') DESC, f.created_at DESC, f.id LIMIT 60`);
/**
 * What a looser rule would accept for goods (migration 0182; Founder, 10 Dec 2026): the proposed goods lines, each
 * item printed with a "?" as printed and as read, whether it is an item of a list (the rule in force) and whether
 * every word of it is a word of a list (the looser rule). A view only: nothing is accepted or changed.
 */
export interface OpsGoodsTrialItem { printed: string; reads: string; item: boolean; words: boolean; missing: string[] }
export interface OpsGoodsTrial { id: string; code: string; issue_no: string; application_no: string | null; page: string | null; issue_id: string; mark_id: string; items: OpsGoodsTrialItem[] }
export const listGoodsTrial = (s: Session) => readAs<OpsGoodsTrial>(s, sql`
  SELECT f.id, g.code::text, i.issue_no::text, m.application_no, m.extraction ->> 'page' AS page, m.issue_id, m.id AS mark_id,
         watch.fn_print_goods_trial(f.mark_id, f.printed, f.reading) AS items
    FROM watch.print_fix f JOIN watch.published_mark m ON m.id = f.mark_id JOIN registry.registry g ON g.id = m.registry_id JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE f.field = 'goods' AND f.state = 'proposed'
   ORDER BY f.created_at DESC, f.id LIMIT 200`);
/** How many lines were read, and how (rule, same word, Latin spelling, a word read before, a person), and how many wait. */
export const countPrintFixes = () => read<{ state: string; how: string | null; source: string | null; goods: boolean; n: number }>(sql`
  SELECT f.state, f.how, f.source, (f.field = 'goods') AS goods, count(*)::int AS n FROM watch.print_fix f JOIN watch.published_mark m ON m.id = f.mark_id GROUP BY 1, 2, 3, 4`);
export const setPrintFix = (s: Session, id: string, reading: string) => act(s, sql`SELECT watch.fn_print_fix_set(${id}::uuid, ${reading})`);

// ---- Pictures: look-alikes (a staff view for judging the picture fingerprints; nothing here raises an alert) ----

export interface OpsPictureIssue { issue_id: string; code: string; stream: string; issue_no: string; published_on: string | null; total: number; pictures: number; siglip: number; dino: number }
/** The issues that hold marks, with how many have a picture and each model's fingerprint. */
export const listPictureIssues = () => read<OpsPictureIssue>(sql`
  SELECT i.id AS issue_id, g.code, s.stream::text, i.issue_no, i.published_on::text, count(*)::int AS total,
         (count(*) FILTER (WHERE m.extraction ? 'image_key'))::int AS pictures,
         (count(*) FILTER (WHERE m.siglip_embedding IS NOT NULL))::int AS siglip,
         (count(*) FILTER (WHERE m.dino_embedding IS NOT NULL))::int AS dino
    FROM watch.published_mark m
    JOIN watch.publication_issue i ON i.id = m.issue_id
    JOIN watch.publication_source s ON s.id = i.source_id
    JOIN registry.registry g ON g.id = s.registry_id
   GROUP BY i.id, g.code, s.stream, i.issue_no, i.published_on
  HAVING count(*) FILTER (WHERE m.extraction ? 'image_key') > 0
   ORDER BY i.published_on DESC NULLS LAST, i.issue_no DESC`);

export interface OpsPictureMark {
  id: string; application_no: string | null; mark_ar: string | null; mark_en: string | null; classes: number[]; applicant_name: string | null;
  part: string | null; has_siglip: boolean; has_dino: boolean; same_picture: number; mark_kind: string | null; description: string | null;
}
const PICTURE_COLS = sql`m.id, m.application_no, m.mark_text ->> 'ar' AS mark_ar, m.mark_text ->> 'en' AS mark_en, m.classes, m.applicant_name, m.extraction ->> 'part' AS part, m.mark_kind, m.extraction #>> '{other,description}' AS description,
  m.siglip_embedding IS NOT NULL AS has_siglip, m.dino_embedding IS NOT NULL AS has_dino,
  (SELECT count(*)::int FROM watch.published_mark o WHERE o.issue_id = m.issue_id AND o.id <> m.id AND o.extraction ->> 'image_phash' = m.extraction ->> 'image_phash') AS same_picture`;
/** One mark of the issue that has a picture: the one asked for by id or by number, another one at random, or the first. */
export const getPictureMark = async (issueId: string, by: { id?: string; no?: string; random?: boolean; kind?: string }) => (await read<OpsPictureMark>(
  by.id ? sql`SELECT ${PICTURE_COLS} FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.id = ${by.id}::uuid AND m.extraction ? 'image_key'`
  : by.no ? sql`SELECT ${PICTURE_COLS} FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.extraction ? 'image_key'
       AND core.fn_number_key(m.application_no) = core.fn_number_key(${by.no}) ORDER BY m.id LIMIT 1`
  : by.random ? sql`SELECT ${PICTURE_COLS} FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.extraction ? 'image_key' AND m.siglip_embedding IS NOT NULL AND (${by.kind ?? null}::text IS NULL OR m.mark_kind = ${by.kind ?? null}) ORDER BY random() LIMIT 1`
  : sql`SELECT ${PICTURE_COLS} FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.extraction ? 'image_key'
       ORDER BY (m.siglip_embedding IS NULL), COALESCE(m.extraction ->> 'part', ''), (CASE WHEN m.extraction ->> 'page' ~ '^[0-9]+$' THEN (m.extraction ->> 'page')::int END) NULLS LAST, m.id LIMIT 1`))[0] ?? null;

export interface OpsLookalike {
  id: string; application_no: string | null; mark_ar: string | null; mark_en: string | null; classes: number[]; applicant_name: string | null;
  siglip: number | null; dino: number | null; rank_siglip: number | null; rank_dino: number | null;
}
/**
 * The marks of the same issue whose pictures stand nearest to one mark's picture: the first `n` by each model, each
 * with both models' closeness (0 to 100; 100 is the same direction, as the models see the two pictures).
 * A notice that carries the very same picture (the same mark in another class) is left out and counted apart.
 * The query is the database function watch.fn_mark_lookalikes (migration 0092), so it is tested with real vectors.
 */
export const listLookalikes = (issueId: string, markId: string, n = 10) => read<OpsLookalike>(sql`
  SELECT id, application_no, mark_ar, mark_en, classes, applicant_name, siglip, dino, rank_siglip, rank_dino FROM watch.fn_mark_lookalikes(${issueId}::uuid, ${markId}::uuid, ${n}::int)`);
/** Where a mark's picture, cut out of the issue, is kept in the publications bucket. */
export const getMarkPictureKey = async (issueId: string, markId: string) => (await read<{ k: string | null }>(sql`
  SELECT m.extraction ->> 'image_key' AS k FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.id = ${markId}::uuid`))[0]?.k ?? null;
/** For each model, how many marks of the issue have their nearest other picture in each step of ten (migration 0093). Asked for on demand: it compares every mark with every other. */
export const getPictureSpread = (issueId: string) => read<{ model: string; step: number; marks: number }>(sql`
  SELECT model, step, marks FROM watch.fn_issue_picture_spread(${issueId}::uuid) ORDER BY model, step DESC`);
/** A picture's two fingerprints as the picture service gave them, with the name of the engine that made each. */
export interface PictureProbe { siglip: string | null; siglipEngine: string | null; dino: string | null; dinoEngine: string | null }
/** One picture given by staff against every picture of an issue: the first `n` by each model (migration 0094). */
export const probeIssuePictures = (issueId: string, p: PictureProbe, n = 10) => read<OpsLookalike>(sql`
  SELECT id, application_no, mark_ar, mark_en, classes, applicant_name, siglip, dino, rank_siglip, rank_dino
    FROM watch.fn_issue_picture_probe(${issueId}::uuid, ${p.siglip}, ${p.siglipEngine}, ${p.dino}, ${p.dinoEngine}, ${n}::int)`);
/** For the same picture: how many pictures of the issue stand in each step of ten of closeness to it. */
export const probeIssueSpread = (issueId: string, p: PictureProbe) => read<{ model: string; step: number; marks: number }>(sql`
  SELECT model, step, marks FROM watch.fn_issue_picture_probe_spread(${issueId}::uuid, ${p.siglip}, ${p.siglipEngine}, ${p.dino}, ${p.dinoEngine})`);
/** The marks of an issue named by id, for showing a result that travelled in the page's address. */
export const listPictureMarksByIds = (issueId: string, ids: string[]) => read<{ id: string; application_no: string | null; mark_ar: string | null; mark_en: string | null; classes: number[]; applicant_name: string | null; mark_kind: string | null }>(sql`
  SELECT m.id, m.application_no, m.mark_text ->> 'ar' AS mark_ar, m.mark_text ->> 'en' AS mark_en, m.classes, m.applicant_name, m.mark_kind
    FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.extraction ? 'image_key' AND m.id = ANY(string_to_array(${ids.join(",")}, ',')::uuid[])`);
/** For the same picture: its usual level against the issue and the spread of the figures, per model (migration 0095). */
export const probeIssueLevel = (issueId: string, p: PictureProbe) => read<{ model: string; pictures: number; level: number; spread: number }>(sql`
  SELECT model, pictures, level, spread FROM watch.fn_issue_picture_probe_level(${issueId}::uuid, ${p.siglip}, ${p.siglipEngine}, ${p.dino}, ${p.dinoEngine})`);

export interface MailIntake { id: string; received_at: string; sender: string; subject: string | null; file_name: string; bytes: string; object_key: string }
/** Files received by e-mail that wait for the lead's decision (migration 0096; a trial on staging, Founder 26 Nov 2026). */
export const listMailIntake = () => read<MailIntake>(sql`
  SELECT id, received_at::text, sender, subject, file_name, bytes::text, object_key FROM watch.mail_intake WHERE state = 'waiting' ORDER BY received_at DESC LIMIT 100`);
const waitingMail = async (id: string) => (await read<MailIntake>(sql`
  SELECT id, received_at::text, sender, subject, file_name, bytes::text, object_key FROM watch.mail_intake WHERE id = ${id}::uuid AND state = 'waiting'`))[0] ?? null;
/**
 * The lead adds a waiting file to a source collected by hand. It goes through addManualIssue, so it is checked,
 * stored and recorded exactly like a file the lead added by hand; only then is the waiting copy removed.
 */
export async function addFromMail(s: Session, id: string, sourceId: string, issueNo: string, publishedOn: string): Promise<{ ok: true } | { ok: false; problem: ManualProblem }> {
  const row = await waitingMail(id);
  if (!row) return { ok: false, problem: "generic" };
  let bucket;
  try { bucket = vaultConfig("PUBLICATIONS"); } catch { return { ok: false, problem: "bucket" }; }
  let body: Buffer;
  try { body = (await getObject(bucket, row.object_key)).body; } catch { return { ok: false, problem: "bucket" }; }
  const result = await addManualIssue(s, sourceId, issueNo, publishedOn, row.file_name, body);
  if (!result.ok) return { ok: false, problem: result.problem };
  try {
    await act(s, sql`SELECT watch.fn_mail_intake_decide(${id}::uuid, 'added', ${issueNo.trim()})`);
    await deleteObject(bucket, row.object_key).catch(() => undefined);
  } catch (e) { console.error(JSON.stringify({ level: "error", at: "ops.mail.add", message: (e as Error).message.slice(0, 300) })); }
  return { ok: true };
}
/** The lead discards a waiting file: the decision is recorded, then the waiting copy is removed. */
export async function discardMail(s: Session, id: string): Promise<boolean> {
  const row = await waitingMail(id);
  if (!row) return false;
  try { await act(s, sql`SELECT watch.fn_mail_intake_decide(${id}::uuid, 'discarded')`); } catch { return false; }
  try { await deleteObject(vaultConfig("PUBLICATIONS"), row.object_key); } catch { /* the record stands; the copy can be removed later */ }
  return true;
}

/** The kinds of mark (Founder ruling 26 Nov 2026; migration 0097): the Founder's four, each linked to the standard kind. Labels are data. */
export const listMarkKinds = () => read<{ code: string; standard: string; label: I18nText }>(sql`SELECT code, standard::text, label FROM core.mark_kind ORDER BY sort`);
/** How many marks with a picture an issue has of each kind (a mark without a kind is counted under null). */
export const listIssueKinds = (issueId: string) => read<{ kind: string | null; marks: number }>(sql`
  SELECT m.mark_kind AS kind, count(*)::int AS marks FROM watch.published_mark m WHERE m.issue_id = ${issueId}::uuid AND m.extraction ? 'image_key' GROUP BY 1`);
/** The level and spread of a picture against the marks of the kinds named only (migration 0098). */
export const probeIssueLevelKind = (issueId: string, p: PictureProbe, kinds: string[]) => read<{ model: string; pictures: number; level: number; spread: number }>(sql`
  SELECT model, pictures, level, spread FROM watch.fn_issue_picture_probe_level_kind(${issueId}::uuid, ${p.siglip}, ${p.siglipEngine}, ${p.dino}, ${p.dinoEngine}, string_to_array(${kinds.join(",")}, ','))`);

// ---- Pictures: the words inside them, read by the AI reader (migration 0144; Founder, 3 Dec 2026) ----

export interface OpsLogoRun {
  id: string; issue_id: string; code: string; issue_no: string; published_on: string | null; model: string; only_unworded: boolean; status: string;
  pictures_total: number; pictures_read: number; words_found: number; skipped: number; requests: number; input_tokens: number; output_tokens: number;
  alerts: number | null; error: string | null; started_at: string | null; finished_at: string | null; seconds: number | null; created_at: string;
}
export const listLogoRuns = () => read<OpsLogoRun>(sql`
  SELECT r.id, r.issue_id, g.code, i.issue_no, i.published_on::text, r.model, r.only_unworded, r.status, r.pictures_total, r.pictures_read, r.words_found, r.skipped,
         r.requests, r.input_tokens::float8 AS input_tokens, r.output_tokens::float8 AS output_tokens, r.alerts, r.error, r.started_at::text, r.finished_at::text,
         CASE WHEN r.started_at IS NOT NULL THEN round(extract(epoch FROM COALESCE(r.finished_at, now()) - r.started_at))::int END AS seconds, r.created_at::text
    FROM watch.logo_run r JOIN watch.publication_issue i ON i.id = r.issue_id JOIN watch.publication_source s ON s.id = i.source_id JOIN registry.registry g ON g.id = s.registry_id
   ORDER BY r.created_at DESC LIMIT 12`);
/** Whether runs on further issues are open (the Founder's word, a new engine setting), and the issue read first. */
export async function logoGate(): Promise<{ on: boolean; wider: boolean; first_issue: string | null }> {
  const r = await read<{ on: boolean; wider: boolean; first_issue: string | null }>(sql`
    SELECT COALESCE(c.rules #>> '{logo_words,on}', 'false') = 'true' AS on, COALESCE(c.rules #>> '{logo_words,wider}', 'false') = 'true' AS wider,
           (SELECT r.issue_id::text FROM watch.logo_run r WHERE r.status <> 'failed' OR r.pictures_read > 0 ORDER BY r.created_at LIMIT 1) AS first_issue
      FROM watch.engine_config c WHERE c.effective_from <= current_date ORDER BY c.version DESC LIMIT 1`);
  return r[0] ?? { on: false, wider: false, first_issue: null };
}
export const requestLogoRun = (s: Session, issueId: string, model: string, onlyUnworded: boolean) =>
  act(s, sql`SELECT watch.fn_logo_run_request(${issueId}::uuid, ${model}, ${onlyUnworded})`);
export const stopLogoRun = (s: Session, runId: string) => act(s, sql`SELECT watch.fn_logo_run_stop(${runId}::uuid)`);

/**
 * The provider's prices, as configuration (AI_PRICES_USD_PER_MTOK, e.g. {"claude-haiku-5-5": {"in": 1, "out": 5}}: US dollars per
 * million input and output tokens, copied from the provider's price page). Without it a run shows its tokens and no money figure.
 */
export function logoPrice(model: string): { in: number; out: number } | null {
  try {
    const all = JSON.parse(process.env.AI_PRICES_USD_PER_MTOK ?? "{}") as Record<string, { in?: unknown; out?: unknown }>;
    const p = all[model];
    const i = Number(p?.in), o = Number(p?.out);
    return Number.isFinite(i) && Number.isFinite(o) && i >= 0 && o >= 0 ? { in: i, out: o } : null;
  } catch { return null; }
}

// ---- The watch's test bench (migration 0146): pairs with their expected answer, scored by the watch's own engine ----

export interface OpsBenchRun { id: string; config: number | null; status: string; pairs: number; summary: Record<string, Record<string, number>> | null; error: string | null; created_at: string; finished_at: string | null }
export interface OpsBenchPair { id: string; source: string; a_text: { en?: string; ar?: string }; b_text: { en?: string; ar?: string }; expected: string; note: string | null; band: string | null; score: number | null }
export interface OpsBenchImport { source: string; status: string; added: number; rows_seen: number; detail: string | null; created_at: string }
export const listBenchRuns = () => read<OpsBenchRun>(sql`
  SELECT id, config, status, pairs, summary, error, created_at::text, finished_at::text FROM watch.bench_run ORDER BY created_at DESC LIMIT 5`);
export const benchCounts = () => read<{ source: string; expected: string; n: number }>(sql`
  SELECT source, expected, count(*)::int AS n FROM watch.bench_pair GROUP BY source, expected ORDER BY source, expected`);
export const listBenchImports = () => read<OpsBenchImport>(sql`
  SELECT source, status, added, rows_seen, detail, created_at::text FROM watch.bench_import ORDER BY created_at DESC LIMIT 6`);
/** The lead's own pairs, and the pairs whose answer the last scoring missed (to learn from), with that scoring's band. */
export const listBenchPairs = (runId: string | null) => read<OpsBenchPair>(sql`
  WITH r AS (SELECT pair_id, band, score::float8 AS score FROM watch.bench_result WHERE run_id = ${runId}::uuid)
  (SELECT p.id, p.source, p.a_text, p.b_text, p.expected, p.note, r.band, r.score FROM watch.bench_pair p LEFT JOIN r ON r.pair_id = p.id
    WHERE p.source = 'lead' ORDER BY p.created_at DESC LIMIT 40)
  UNION ALL
  (SELECT p.id, p.source, p.a_text, p.b_text, p.expected, p.note, r.band, r.score FROM watch.bench_pair p JOIN r ON r.pair_id = p.id
    WHERE p.source <> 'lead' AND ((p.expected = 'alert' AND r.band NOT IN ('very_high', 'high', 'medium')) OR (p.expected = 'no_alert' AND r.band IN ('very_high', 'high', 'medium')))
    ORDER BY r.score DESC LIMIT 25)`);
export const addBenchPair = (s: Session, a: { en: string; ar: string }, b: { en: string; ar: string }, expected: string, note: string) =>
  act(s, sql`SELECT watch.fn_bench_add(${JSON.stringify(a)}::jsonb, ${JSON.stringify(b)}::jsonb, ${expected}, ${note})`);
export const removeBenchPair = (s: Session, id: string) => act(s, sql`SELECT watch.fn_bench_remove(${id}::uuid)`);
export const requestBenchRun = (s: Session) => act(s, sql`SELECT watch.fn_bench_run_request()`);
export const requestBenchImport = (s: Session, set: string) => act(s, sql`SELECT watch.fn_bench_import_request(${set})`);

// ---- Likeness of meaning, read by the AI reader (migration 0149; Founder agreed 4 Dec 2026) ----

export interface OpsMeaningRun {
  id: string; issue_id: string; code: string; issue_no: string; published_on: string | null; model: string; status: string;
  items_total: number; items_read: number; meanings: number; requests: number; input_tokens: number; output_tokens: number;
  alerts: number | null; error: string | null; started_at: string | null; seconds: number | null;
}
export const listMeaningRuns = () => read<OpsMeaningRun>(sql`
  SELECT r.id, r.issue_id, g.code, i.issue_no, i.published_on::text, r.model, r.status, r.items_total, r.items_read, r.meanings,
         r.requests, r.input_tokens::float8 AS input_tokens, r.output_tokens::float8 AS output_tokens, r.alerts, r.error, r.started_at::text,
         CASE WHEN r.started_at IS NOT NULL THEN round(extract(epoch FROM COALESCE(r.finished_at, now()) - r.started_at))::int END AS seconds
    FROM watch.meaning_run r JOIN watch.publication_issue i ON i.id = r.issue_id JOIN watch.publication_source s ON s.id = i.source_id JOIN registry.registry g ON g.id = s.registry_id
   ORDER BY r.created_at DESC LIMIT 12`);
export async function meaningGate(): Promise<{ on: boolean; wider: boolean; weight: number; first_issue: string | null }> {
  const r = await read<{ on: boolean; wider: boolean; weight: number; first_issue: string | null }>(sql`
    SELECT COALESCE(c.rules #>> '{meaning,on}', 'false') = 'true' AS on, COALESCE(c.rules #>> '{meaning,wider}', 'false') = 'true' AS wider,
           COALESCE((c.rules #>> '{meaning,weight}')::float8, 0.75) AS weight,
           (SELECT r.issue_id::text FROM watch.meaning_run r WHERE r.status <> 'failed' OR r.items_read > 0 ORDER BY r.created_at LIMIT 1) AS first_issue
      FROM watch.engine_config c WHERE c.effective_from <= current_date ORDER BY c.version DESC LIMIT 1`);
  return r[0] ?? { on: false, wider: false, weight: 0.75, first_issue: null };
}
/** Issues with accepted marks that carry wording, newest first: what a reading of meanings may be asked for. */
export const listWordedIssues = () => read<{ issue_id: string; code: string; issue_no: string; published_on: string | null; marks: number }>(sql`
  SELECT i.id AS issue_id, g.code, i.issue_no, i.published_on::text, count(*)::int AS marks
    FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id JOIN watch.publication_source s ON s.id = i.source_id JOIN registry.registry g ON g.id = s.registry_id
   WHERE m.verify_state <> 'ai_extracted' AND m.mark_text_norm IS NOT NULL AND m.mark_text_norm <> '{}'::jsonb
   GROUP BY i.id, g.code, i.issue_no, i.published_on ORDER BY i.published_on DESC NULLS LAST LIMIT 60`);
export const requestMeaningRun = (s: Session, issueId: string, model: string) => act(s, sql`SELECT watch.fn_meaning_run_request(${issueId}::uuid, ${model})`);
export const stopMeaningRun = (s: Session, runId: string) => act(s, sql`SELECT watch.fn_meaning_run_stop(${runId}::uuid)`);

// ---- The picture test bench (migration 0153) ----
export const benchImagesState = async () => (await read<{ held: number; ready: number; failed: number; working: boolean; step: string | null; last_error: string | null }>(sql`SELECT * FROM watch.fn_bench_images_state()`))[0] ?? { held: 0, ready: 0, failed: 0, working: false, step: null, last_error: null };
export const requestBenchPictures = (s: Session) => act(s, sql`SELECT watch.fn_bench_pictures_request('cmad')`);

/* ── Class headings (migration 0241): a registry's own wording approved as one part of an edition's official heading ── */
export interface HeadingRendering { id: string; class_number: number; edition: string; part_no: number; wording: string; approved_note: string; approved_by: string | null; created_at: string; part: Record<string, string> | null }
export const headingRenderings = (code: string) => read<HeadingRendering>(sql`
  SELECT id, class_number, edition, part_no, wording, approved_note, approved_by, created_at::text, part FROM watch.fn_heading_renderings(${code})`);
export const headingEditions = () => read<{ edition: string; classes: number[] }>(sql`SELECT edition, classes FROM watch.fn_heading_editions()`);
export const headingParts = (edition: string, cls: number) => read<{ part_no: number; part: Record<string, string> | null }>(sql`SELECT part_no, part FROM watch.fn_heading_parts(${edition}, ${cls}::int)`);
export const setHeadingRendering = (s: Session, code: string, cls: number, edition: string, part: number, wording: string, note: string) =>
  act(s, sql`SELECT watch.fn_heading_rendering_set(${code}, ${cls}::int, ${edition}, ${part}::int, ${wording}, ${note})`);
export const removeHeadingRendering = (s: Session, id: string) => act(s, sql`SELECT watch.fn_heading_rendering_remove(${id}::uuid)`);

/* ── Weak words (migration 0155; list approved by the Founder 4 Dec 2026): a setting changed only as a new engine version ── */
export async function weakWords(): Promise<{ version: number; en: string[]; ar: string[] }> {
  const r = await read<{ version: number; en: string[] | null; ar: string[] | null }>(sql`
    SELECT c.version, ARRAY(SELECT jsonb_array_elements_text(COALESCE(c.rules #> '{weak_words,en}', '[]'))) AS en,
           ARRAY(SELECT jsonb_array_elements_text(COALESCE(c.rules #> '{weak_words,ar}', '[]'))) AS ar
      FROM watch.engine_config c WHERE c.effective_from <= current_date ORDER BY c.version DESC LIMIT 1`);
  const x = r[0];
  return { version: x?.version ?? 0, en: x?.en ?? [], ar: x?.ar ?? [] };
}
export interface WeakWordsChange { version: number; changed_at: string; by_name: string | null; added_en: string[]; removed_en: string[]; added_ar: string[]; removed_ar: string[]; note: string | null }
export const listWeakWordsChanges = () => read<WeakWordsChange>(sql`
  SELECT w.version, w.changed_at::text, (SELECT u.name FROM core.app_user u WHERE u.id = w.changed_by) AS by_name,
         w.added_en, w.removed_en, w.added_ar, w.removed_ar, w.note
    FROM watch.weak_words_change w ORDER BY w.changed_at DESC LIMIT 20`);
export const setWeakWords = (s: Session, en: string[], ar: string[], note: string) =>
  act(s, sql`SELECT watch.fn_weak_words_set(ARRAY(SELECT jsonb_array_elements_text(${JSON.stringify(en)}::jsonb)), ARRAY(SELECT jsonb_array_elements_text(${JSON.stringify(ar)}::jsonb)), ${note})`);

/* ── The Arabic–Latin test (migration 0157; trial of arabnamer beside the watch's own matching) ── */
export const requestBenchNames = (s: Session) => act(s, sql`SELECT watch.fn_bench_names_request()`);
export interface BenchNamesRun { id: string; status: string; engine: string | null; pairs: number; summary: Record<string, number> | null; error: string | null; created_at: string; finished_at: string | null }
export const lastBenchNames = async () => (await read<BenchNamesRun>(sql`
  SELECT id, status, engine, pairs, summary, error, created_at::text, finished_at::text FROM watch.bench_names_run ORDER BY created_at DESC LIMIT 1`))[0] ?? null;

/* ── The meaning test (migration 0158): the AI reader gives the bench's wordings their meanings, started by the lead ── */
export const requestBenchMeaning = (s: Session, model: string, pairs: number) => act(s, sql`SELECT watch.fn_bench_meaning_request(${model}, ${pairs}::int)`);
export const stopBenchMeaning = (s: Session, id: string) => act(s, sql`SELECT watch.fn_bench_meaning_stop(${id}::uuid)`);
export interface BenchMeaningRun { id: string; status: string; model: string; pairs: number; items_total: number; items_read: number; requests: number; input_tokens: number; output_tokens: number; error: string | null; created_at: string; finished_at: string | null }
export const lastBenchMeaning = async () => (await read<BenchMeaningRun>(sql`
  SELECT id, status, model, pairs, items_total, items_read, requests, input_tokens::float8 AS input_tokens, output_tokens::float8 AS output_tokens, error, created_at::text, finished_at::text
    FROM watch.bench_meaning_run ORDER BY created_at DESC LIMIT 1`))[0] ?? null;

/** The Arabic–Latin test at several cut-offs (the watch 0–1, arabnamer 0–100), and marks both missed, for the Founder's ruling. */
export const benchNamesCuts = (runId: string) => read<{ who: string; cut: number; caught: number; wrong: number; should: number; should_not: number }>(sql`
  WITH c(who, cut) AS (VALUES ('ours', 0.4), ('ours', 0.5), ('ours', 0.6), ('ours', 0.7), ('ours', 0.8), ('theirs', 60), ('theirs', 70), ('theirs', 80), ('theirs', 85), ('theirs', 90))
  SELECT c.who, c.cut::float8 AS cut,
         count(*) FILTER (WHERE r.expected = 'alert' AND (CASE c.who WHEN 'ours' THEN r.ours ELSE r.theirs END) >= c.cut)::int AS caught,
         count(*) FILTER (WHERE r.expected = 'no_alert' AND (CASE c.who WHEN 'ours' THEN r.ours ELSE r.theirs END) >= c.cut)::int AS wrong,
         count(*) FILTER (WHERE r.expected = 'alert')::int AS should, count(*) FILTER (WHERE r.expected = 'no_alert')::int AS should_not
    FROM c CROSS JOIN watch.bench_names_result r WHERE r.run_id = ${runId}::uuid GROUP BY c.who, c.cut ORDER BY c.who, c.cut`);
export const benchNamesMissed = (runId: string) => read<{ latin: string; arabic: string; guess: string | null; ours: number; theirs: number | null }>(sql`
  SELECT latin, arabic, guess, ours::float8 AS ours, theirs::float8 AS theirs FROM watch.bench_names_result
   WHERE run_id = ${runId}::uuid AND expected = 'alert' AND ours < 0.6 AND COALESCE(theirs, 0) < 85
   ORDER BY md5(latin || arabic) LIMIT 20`);

/* ── UAE pairs judged by the watch team (migration 0160) ── */
export const LABEL_KINDS = ["words", "picture", "meaning", "bilingual"] as const;
export type LabelKind = (typeof LABEL_KINDS)[number];
export const labelCounts = (registry: string) => read<{ kind: string; answer: string | null; n: number }>(sql`
  SELECT l.kind, l.answer, count(*)::int AS n FROM watch.label_pair l JOIN registry.registry g ON g.id = l.registry_id
   WHERE g.code = ${registry} GROUP BY l.kind, l.answer`);
export interface LabelPair { id: string; kind: string; a_text: { en?: string; ar?: string }; b_text: { en?: string; ar?: string }; engine: Record<string, unknown>;
  a_mark_id: string; b_mark_id: string; a_issue: string | null; b_issue: string | null; a_no: string | null; b_no: string | null; a_pic: boolean; b_pic: boolean; a_classes: number[] | null; b_classes: number[] | null }
export const nextLabelPair = async (registry: string, kind: string) => (await read<LabelPair>(sql`
  SELECT l.id, l.kind, l.a_text, l.b_text, l.engine, l.a_mark_id, l.b_mark_id, a.issue_id::text AS a_issue, b.issue_id::text AS b_issue,
         a.application_no AS a_no, b.application_no AS b_no, (a.extraction ? 'image_key') AS a_pic, (b.extraction ? 'image_key') AS b_pic,
         a.classes::int[] AS a_classes, b.classes::int[] AS b_classes
    FROM watch.label_pair l JOIN registry.registry g ON g.id = l.registry_id
    LEFT JOIN watch.published_mark a ON a.id = l.a_mark_id LEFT JOIN watch.published_mark b ON b.id = l.b_mark_id
   WHERE g.code = ${registry} AND l.kind = ${kind} AND l.answer IS NULL ORDER BY l.created_at, l.id LIMIT 1`))[0] ?? null;
export const listWordEquiv = (registry: string) => read<{ latin: string; arabic: string; marks: number; decided: string | null }>(sql`
  SELECT e.latin, e.arabic, e.marks, e.decided FROM watch.word_equiv e JOIN registry.registry g ON g.id = e.registry_id
   WHERE g.code = ${registry} AND e.decided IS NULL ORDER BY e.marks DESC, e.latin LIMIT 25`);
export const wordEquivCounts = (registry: string) => read<{ decided: string | null; n: number }>(sql`
  SELECT e.decided, count(*)::int AS n FROM watch.word_equiv e JOIN registry.registry g ON g.id = e.registry_id WHERE g.code = ${registry} GROUP BY e.decided`);
export const frequentWords = (registry: string) => read<{ script: string; word: string; marks: number }>(sql`SELECT * FROM watch.fn_frequent_words(${registry}, 60)`);
export const drawLabels = (s: Session, registry: string, kind: string) => act(s, sql`SELECT watch.fn_label_draw(${registry}, ${kind}, 50)`);
export const answerLabel = (s: Session, id: string, answer: string) => act(s, sql`SELECT watch.fn_label_answer(${id}::uuid, ${answer})`);
export const harvestWordEquiv = (s: Session, registry: string) => act(s, sql`SELECT watch.fn_word_equiv_harvest(${registry})`);
export const decideWordEquiv = (s: Session, registry: string, latin: string, arabic: string, decided: string) =>
  act(s, sql`SELECT watch.fn_word_equiv_decide(${registry}, ${latin}, ${arabic}, ${decided})`);

/** how many of a registry's accepted marks have a meaning read by the AI reader (the Meaning pairs are drawn from them) */
export const marksWithMeaning = async (registry: string) => Number((await read<{ n: number }>(sql`
  SELECT count(*)::int AS n FROM watch.published_mark m JOIN registry.registry g ON g.id = m.registry_id
   WHERE g.code = ${registry} AND m.verify_state <> 'ai_extracted' AND m.extraction -> 'meaning' ->> 'en' IS NOT NULL`))[0]?.n ?? 0);

import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import type { I18nText } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";

/**
 * Watch alerts of the signed-in account (MSM-PRD-02 Section 8; migration 0069). An alert belongs to one account and
 * one registry; row-level security shows an account its own alerts and only the published marks behind them.
 */
const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });

export interface Reason { code: "same_text" | "similar_text" | "contained" | "sounds_alike" | "sounds_alike_cross" | "shared_first_word" | "shared_word"; script?: "en" | "ar"; score?: number; word?: string }
export interface AlertRow {
  id: string; band: "very_high" | "high" | "medium" | "low"; status: "new" | "reviewing" | "dismissed" | "relevant" | "actioned"; dismiss_reason: string | null; created_at: string;
  deadline: string | null; days_left: number | null; deadline_by_hand: boolean; /** the day is the one the registry printed in the issue itself (migration 0256) */ deadline_printed: boolean; record_id: string; registry_code: string; /** the registry where the trademark itself is filed */ home_code: string | null;
  mark_text: I18nText | null; number: string | null; record_classes: number[];
  pub_text: I18nText | null; pub_no: string | null; pub_classes: number[]; /** the registry printed the class label and left it blank */ pub_classes_blank: boolean; applicant_name: string | null; applicant_country: string | null; agent_name: string | null;
  published_on: string; issue_no: string; /** found in an issue loaded as history (migration 0118): Very high only, never e-mailed */ past: boolean; score: number; goods: string | null; /** the goods item by item in the official list's wording of the language asked for (migration 0190); t is null where the item is in no list */ goods_official: GoodsItem[] | null;
  /** translation into the reader's language, beside the registry's own text (migration 0080) */
  /** what the comparison of the two pictures found (migration 0143); null where the pictures were not matched */
  picture: { band: "very_high" | "high" | "medium"; siglip?: number; dino?: number; same?: boolean } | null;
  /** what the words read inside the published picture matched (migration 0144); null where none were read or compared */
  logo: { band: "very_high" | "high" | "medium" | "low"; score: number; words: { en?: string; ar?: string } } | null;
  /** a likeness of meaning (migration 0149): the meanings read for the published mark and for yours */
  meaning: { band: "very_high" | "high" | "medium" | "low"; score: number; how: "both" | "yours" | "theirs"; theirs: { en?: string; ar?: string } | null; yours: { en?: string; ar?: string } | null } | null;
  /** the registry printed a picture for the published mark, and it may be shown */ pub_image: boolean; /** the document that is the trademark's own image */ own_image: string | null;
  t: Partial<Record<"applicant_name" | "agent_name" | "goods", string>> | null; class_kind: "same" | "different" | "related" | "outside"; class_overlap: number[]; reasons: Reason[];
}

export const ALERT_VIEWS = ["open", "new", "all"] as const;
export type AlertView = (typeof ALERT_VIEWS)[number];
/** One item of published goods and services: p as published, t the official list's wording in the language asked for (null: in no list), no its basic number. */
export type GoodsItem = { p: string; t: string | null; no: string | null };
/** The languages WIPO's list of goods and services is held in (registry.nice_term), beside the registry's own. */
export const GOODS_LANGS = ["en", "fr", "es", "de", "ja"] as const;
export const DISMISS_REASONS = ["not_similar", "different_goods", "same_owner", "coexistence", "other"] as const;

export async function listAlerts(s: Session, view: AlertView, recordId?: string, sameClassOnly = false, lang = "en", goodsLang?: string): Promise<AlertRow[]> {
  const gl = goodsLang && (GOODS_LANGS as readonly string[]).includes(goodsLang) ? goodsLang : null;
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT a.id, a.risk_band::text AS band, a.status::text, a.dismiss_reason, a.created_at, a.opposition_deadline::text AS deadline,
           -- days remaining count to the end of the last day in the registry's own time zone
           CASE WHEN a.opposition_deadline IS NOT NULL THEN a.opposition_deadline - (now() AT TIME ZONE COALESCE(p.rules #>> '{calendar,timezone}', 'UTC'))::date END AS days_left,
           a.deadline_entered_by IS NOT NULL AS deadline_by_hand, (a.deadline_entered_by IS NULL AND a.opposition_deadline IS NOT NULL AND a.opposition_deadline = watch.fn_printed_oppose_until(a.registry_id, m.publication_date)) AS deadline_printed, a.record_id, g.code AS registry_code, (SELECT x.code FROM registry.registry x WHERE x.id = r.registry_id) AS home_code,
           r.mark_text, COALESCE(r.registration_no, r.application_no) AS number, COALESCE(c.explanation -> 'record_classes', '[]'::jsonb) AS record_classes,
           m.mark_text AS pub_text, m.application_no AS pub_no, m.classes::int[] AS pub_classes, COALESCE(m.extraction -> 'not_printed' ? 'classes', false) AS pub_classes_blank, m.applicant_name, m.applicant_country, m.agent_name,
           m.publication_date::text AS published_on, i.issue_no, i.past, c.score::float8 AS score, c.explanation ->> 'class' AS class_kind, c.class_overlap::int[] AS class_overlap,
           COALESCE(c.explanation -> 'reasons', '[]'::jsonb) AS reasons, c.picture, c.logo, c.meaning, (m.extraction ? 'image_key') AS pub_image,
           (SELECT d.id FROM core.document d WHERE d.id = r.mark_image_doc_id AND d.removed_at IS NULL AND d.content_type LIKE 'image/%') AS own_image, m.extraction ->> 'goods' AS goods, CASE WHEN ${gl}::text IS NULL THEN NULL ELSE watch.fn_goods_official(COALESCE(m.goods_read, m.extraction ->> 'goods'), m.classes::int[], ${gl}::text) END AS goods_official, CASE WHEN m.extraction -> 't' -> ${lang} ->> 'rules' = '2' THEN m.extraction -> 't' -> ${lang} END AS t
      FROM watch.alert a
      JOIN watch.candidate c ON c.id = a.candidate_id
      JOIN watch.published_mark m ON m.id = c.published_mark_id AND m.registry_id = a.registry_id
      JOIN watch.publication_issue i ON i.id = m.issue_id
      JOIN core.record r ON r.id = a.record_id
      JOIN registry.registry g ON g.id = a.registry_id
      LEFT JOIN LATERAL registry.fn_current_profile(a.registry_id) p ON true
     WHERE (${view} = 'all' OR (${view} = 'new' AND a.status = 'new') OR (${view} = 'open' AND a.status IN ('new', 'reviewing')))
       AND (${recordId ?? null}::uuid IS NULL OR a.record_id = ${recordId ?? null}::uuid)
       AND (NOT ${sameClassOnly} OR c.explanation ->> 'class' = 'same')
     -- new first, then the same class before different classes (the class is information, ruling of 22 Nov 2026), then the stronger band
     ORDER BY (a.status = 'new') DESC, (c.explanation ->> 'class' = 'same') DESC, a.risk_band, a.opposition_deadline NULLS LAST, a.created_at DESC
     LIMIT 300`));
  return r as unknown as AlertRow[];
}

/** The published picture behind one of the account's own alerts (migration 0143): the key of its file, or null. */
export async function alertPublishedPicture(s: Session, alertId: string): Promise<string | null> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT published_key FROM watch.fn_alert_pictures(${alertId}::uuid)`));
  return (r as unknown as Array<{ published_key: string | null }>)[0]?.published_key ?? null;
}

export async function countNewAlerts(s: Session): Promise<number> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT count(*)::int AS n FROM watch.alert WHERE status = 'new'`));
  return Number((r as unknown as Array<{ n: number }>)[0]?.n ?? 0);
}

export async function setAlert(s: Session, id: string, status: string, reason: string | null, deadline: string | null): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT watch.fn_alert_set(${id}::uuid, ${status}, ${reason}, ${deadline}::date)`));
}

/** Watch scope of one trademark (MSM-PRD-02 Section 7; migration 0070): the registries it is watched in, and those Meesam reads that could be added. */
export interface WatchRegistry { registry_id: string; code: string; name: I18nText; kind: "filed" | "watch_only" | null }
export interface RecordWatch { watched: boolean; alerts: number; open: number; watch_only_price: number | null; registries: WatchRegistry[] }
export async function recordWatch(s: Session, recordId: string): Promise<RecordWatch> {
  return withAccount(db(), ctx(s), async (tx) => {
    const head = (await tx.execute(sql`
      SELECT COALESCE(core.fn_record_watched(${recordId}::uuid), false) AS watched,
             (SELECT count(*)::int FROM watch.alert a WHERE a.record_id = ${recordId}::uuid) AS alerts,
             (SELECT count(*)::int FROM watch.alert a WHERE a.record_id = ${recordId}::uuid AND a.status IN ('new', 'reviewing')) AS open,
             (core.fn_price_list_rules() ->> 'watch_only')::float8 AS watch_only_price`)) as unknown as Array<{ watched: boolean; alerts: number; open: number; watch_only_price: number | null }>;
    const registries = (await tx.execute(sql`
      SELECT g.id AS registry_id, g.code, g.name, sc.kind::text AS kind
        FROM registry.registry g
        LEFT JOIN core.record_registry_scope sc ON sc.registry_id = g.id AND sc.record_id = ${recordId}::uuid
       WHERE sc.id IS NOT NULL OR EXISTS (SELECT 1 FROM watch.publication_source ps WHERE ps.registry_id = g.id AND ps.active)
       ORDER BY (sc.kind = 'filed') DESC NULLS LAST, (sc.id IS NOT NULL) DESC, g.launch_wave NULLS LAST, g.code`)) as unknown as WatchRegistry[];
    return { watched: Boolean(head[0]?.watched), alerts: Number(head[0]?.alerts ?? 0), open: Number(head[0]?.open ?? 0), watch_only_price: head[0]?.watch_only_price ?? null, registries };
  });
}
export async function setWatchRegistry(s: Session, recordId: string, registryId: string, on: boolean): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_record_watch_set(${recordId}::uuid, ${registryId}::uuid, ${on})`));
}

/** Publications of the registries this account watches that are still under review (PRD Section 8.5; migration 0073): counts only. */
export interface PendingIssue { registry_code: string; issue_no: string; published_on: string | null; marks: number; waiting: number }
export async function pendingIssues(s: Session): Promise<PendingIssue[]> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT registry_code, issue_no, published_on::text, marks, waiting FROM watch.fn_pending_issues()`));
  return r as unknown as PendingIssue[];
}

/** Low matches of one trademark (40 to 59): listed on its page, never an alert (ruling of 22 Nov 2026; migration 0079). */
export interface OtherMatch { registry_code: string; issue_no: string; published_on: string; pub_text: I18nText | null; pub_no: string | null; pub_classes: number[]; applicant_name: string | null; score: number; class_kind: string; reasons: Reason[] }
export async function otherMatches(s: Session, recordId: string): Promise<OtherMatch[]> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT registry_code, issue_no, published_on::text, pub_text, pub_no, pub_classes::int[] AS pub_classes, applicant_name, score::float8 AS score, class_kind, reasons
      FROM watch.fn_other_matches(${recordId}::uuid)`));
  return r as unknown as OtherMatch[];
}

/** What a registry's bulletin said about this trademark, for the account that is looking (migration 0116): shown beside the record, never written to it. */
export interface RecordNews { id: string; part: string; publication_date: string; issue_no: string | null; registry_code: string; fields: Record<string, unknown>; file: string | null; page: number | null }
export async function recordNews(s: Session, recordId: string): Promise<RecordNews[]> {
  const r = await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT id, part, publication_date::text, issue_no, registry_code, fields, file, page FROM core.fn_record_news(${recordId}::uuid)`));
  return r as unknown as RecordNews[];
}

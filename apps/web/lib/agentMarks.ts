import { sql } from "drizzle-orm";
import { withAccount, withRole } from "@meesam/db";
import type { I18nText } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";
import { MAX_IMPORT_ROWS, stageFile } from "./importer";

/**
 * An agency's own marks in the bulletins (Founder, 30 Nov 2026; migration 0129): the marks a registry printed under a
 * name that staff tied to the agency's account, and that the account does not hold yet. It is there to remind the agency
 * of them and to let it add them. Not a search: an agency sees its own only, and cannot tie a name itself (rule 13).
 * Adding goes through the bulk import the agency already has, so the same checks, duplicates and number rules apply.
 */
const rows = <T = Record<string, unknown>>(r: unknown) => r as unknown as T[];

export interface AgentMark {
  mark_id: string; registry_code: string; application_no: string; mark_text_ar: string | null; mark_text_en: string | null; classes: number[] | null;
  publication_date: string; issue_no: string; applicant: string | null; filing_date: string | null; goods: string | null; agent_name: string;
}

export async function listAgentMarks(s: Session): Promise<AgentMark[]> {
  if (s.accountKind !== "agency_office") return [];
  return rows<AgentMark>(await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
    SELECT mark_id, registry_code, application_no, mark_text_ar, mark_text_en, classes::int[] AS classes, publication_date::text, issue_no, applicant, filing_date::text, goods, agent_name
      FROM watch.fn_agent_marks() ORDER BY publication_date DESC, application_no LIMIT ${MAX_IMPORT_ROWS}::int`)));
}

/** How many of the agency's marks in the bulletins are not in its account yet (the reminder on the Dashboard). */
export async function countAgentMarks(s: Session): Promise<number> {
  if (s.accountKind !== "agency_office") return 0;
  try {
    return rows<{ n: number }>(await withAccount(db(), { accountId: s.accountId, userId: s.userId }, async (tx) => { await tx.execute(sql`SET LOCAL statement_timeout = 4000`); return tx.execute(sql`SELECT count(*)::int AS n FROM watch.fn_agent_marks()`); }))[0]?.n ?? 0;
  } catch (e) {
    console.error(`agentMarks.count failed: ${String(((e as { cause?: { message?: string } }).cause?.message) ?? (e as Error).message).slice(0, 160)}`);
    return 0;
  }
}

const q = (v: string) => (/[",\r\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v);

/**
 * The chosen marks (or all of them) become a staged import file in Meesam's own column names: the applicant as printed in the
 * Client column, the stage "published", the dates the bulletin gives. Returns the batch to review, as after an upload.
 */
export async function stageAgentMarks(s: Session, ids: string[] | "all"): Promise<{ id: string } | { error: "none" | "empty" | "tooMany" | "noHeader" }> {
  const all = await listAgentMarks(s);
  const chosen = ids === "all" ? all : all.filter((m) => ids.includes(m.mark_id));
  if (chosen.length === 0) return { error: "none" };
  // the Client column: one name for one client however the bulletins spell it, and a reading in use in place of a "?" (migration 0235)
  const client = new Map(rows<{ mark_id: string; client: string | null }>(await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
    SELECT mark_id, client FROM watch.fn_agent_marks_client()`))).map((c) => [c.mark_id, c.client]));
  const head = ["Client", "Registry", "Mark (English)", "Mark (Arabic)", "Classes", "Goods and services", "Stage", "Application number", "Filing date", "Publication date"];
  const lines = chosen.map((m) => [client.get(m.mark_id) ?? m.applicant ?? "", m.registry_code, m.mark_text_en ?? "", m.mark_text_ar ?? "", (m.classes ?? []).join(", "), (m.goods ?? "").replace(/\s+/g, " "), "published",
    m.application_no, m.filing_date ?? "", m.publication_date].map(q).join(","));
  return stageFile(s, `bulletins-${new Date().toISOString().slice(0, 10)}.csv`, `${head.join(",")}\r\n${lines.join("\r\n")}\r\n`);
}

// ---- staff: tying an agency account to a name as the bulletin prints it ----

export interface AgentLink { id: string; account_id: string; account: I18nText; registry_code: string; agent_name: string; marks: number; created_at: string }
const staff = <T>(q2: ReturnType<typeof sql>) => withRole(db(), "meesam_staff", async (tx) => rows<T>(await tx.execute(q2)));
const staffAs = (by: Session, q2: ReturnType<typeof sql>) => withRole(db(), "meesam_staff", async (tx) => {
  await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
  await tx.execute(q2);
});

export const listAgentLinks = () => staff<AgentLink>(sql`
  SELECT l.id, l.account_id, a.name AS account, g.code::text AS registry_code, l.agent_name, l.created_at::text,
         (SELECT count(*)::int FROM watch.published_mark m WHERE m.registry_id = l.registry_id AND m.agent_name IS NOT NULL AND watch.fn_agent_key(m.agent_name) = l.agent_key) AS marks
    FROM watch.agent_link l JOIN platform.v_admin_account a ON a.id = l.account_id JOIN registry.registry g ON g.id = l.registry_id
   WHERE l.removed_at IS NULL ORDER BY a.name ->> 'en', l.agent_name`);

/**
 * The names a registry's bulletins print most often that no account is tied to yet, to choose from. Each carries the name it
 * is counted under on Figures (`grp`: the same for the names a person approved as one office) and its name without the
 * company-form words (`core`: the same for names that only look like one office), so that the page can offer the other
 * printed names of the office being tied (Founder, 15 Dec 2026: one office still printed under several names). `decided`
 * says a person has ruled on the name, so that two names ruled to be apart are not offered to each other.
 */
export const listFreeAgentNames = (code: string) => staff<{ name: string; marks: number; grp: string; core: string | null; decided: boolean }>(sql`
  SELECT x.name, x.marks, COALESCE(d2.counts_as, d1.counts_as, x.k) AS grp, watch.fn_agent_core(x.k) AS core, (d1.agent_key IS NOT NULL OR d2.agent_key IS NOT NULL) AS decided
    FROM (SELECT m.registry_id, watch.fn_agent_key(m.agent_name) AS k, mode() WITHIN GROUP (ORDER BY btrim(m.agent_name)) AS name, count(*)::int AS marks
            FROM watch.published_mark m JOIN registry.registry g ON g.id = m.registry_id
           WHERE g.code = ${code} AND m.agent_name IS NOT NULL AND watch.fn_agent_key(m.agent_name) IS NOT NULL
             AND NOT EXISTS (SELECT 1 FROM watch.agent_link l WHERE l.registry_id = m.registry_id AND l.agent_key = watch.fn_agent_key(m.agent_name) AND l.removed_at IS NULL)
           GROUP BY m.registry_id, watch.fn_agent_key(m.agent_name) ORDER BY count(*) DESC LIMIT 3000) x
    LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = x.registry_id AND d1.level = 'spelling' AND d1.agent_key = x.k
    LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = x.registry_id AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, x.k)
   ORDER BY x.marks DESC`);

export const listAgentRegistries = () => staff<{ code: string }>(sql`
  SELECT DISTINCT g.code::text AS code FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id
   WHERE EXISTS (SELECT 1 FROM watch.publication_issue i WHERE i.source_id = s.id) ORDER BY 1`);

export const addAgentLink = (by: Session, accountId: string, code: string, name: string) =>
  staffAs(by, sql`SELECT watch.fn_agent_link_add(${accountId}::uuid, ${code}, ${name})`);
export const removeAgentLink = (by: Session, id: string) => staffAs(by, sql`SELECT watch.fn_agent_link_remove(${id}::uuid)`);

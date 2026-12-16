import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";
import { MAX_IMPORT_ROWS, autoMap, fieldsFor, stageFile, validateBatch } from "./importer";

/**
 * The other applications of the same mark (Founder rulings 7 Dec 2026; migration 0165): the numbers a registry printed
 * with the same applicant and the same wording as a number the account already holds, and that the account does not
 * hold yet. Owners and agencies. Not a search: it starts from the account's own numbers and never shows another
 * applicant's marks (rule 13). One number at one registry is one record: adding goes through the bulk import, so each
 * comes in as its own trademark, not active, with the same checks. "Not mine" hides a number for good.
 */
const rows = <T = Record<string, unknown>>(r: unknown) => r as unknown as T[];
const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });

export interface SameMark {
  record_id: string; mark_id: string; registry_code: string; application_no: string; mark_text_ar: string | null; mark_text_en: string | null; classes: number[] | null;
  publication_date: string; issue_no: string; applicant: string | null; filing_date: string | null; goods: string | null; applicant_read: string | null;
}

/** All of the account's, or those of one trademark. */
export async function listSameMarks(s: Session, recordId?: string): Promise<SameMark[]> {
  return rows<SameMark>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT record_id, mark_id, registry_code, application_no, mark_text_ar, mark_text_en, classes::int[] AS classes, publication_date::text, issue_no, applicant, filing_date::text, goods, applicant_read
      FROM watch.fn_same_mark_others(${recordId ?? null}::uuid) ORDER BY publication_date DESC, application_no LIMIT ${MAX_IMPORT_ROWS}::int`)));
}

/** How many there are (the Dashboard note, and the line on a trademark's page). A failure shows nothing, never an error page. */
export async function countSameMarks(s: Session, recordId?: string): Promise<number> {
  try {
    return rows<{ n: number }>(await withAccount(db(), ctx(s), async (tx) => { await tx.execute(sql`SET LOCAL statement_timeout = 4000`); return tx.execute(sql`SELECT count(*)::int AS n FROM watch.fn_same_mark_others(${recordId ?? null}::uuid)`); }))[0]?.n ?? 0;
  } catch (e) {
    console.error(`sameMark.count failed: ${String(((e as { cause?: { message?: string } }).cause?.message) ?? (e as Error).message).slice(0, 160)}`);
    return 0;
  }
}

const q = (v: string) => (/[",\r\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v);

/** The ticked ones become a staged import file, to review and load as usual; an agency's get the applicant as printed as the client. */
export async function stageSameMarks(s: Session, ids: string[]): Promise<{ id: string } | { error: "none" | "empty" | "tooMany" | "noHeader" }> {
  const chosen = (await listSameMarks(s)).filter((m) => ids.includes(m.mark_id));
  if (chosen.length === 0) return { error: "none" };
  const agency = s.accountKind === "agency_office";
  const head = [...(agency ? ["Client"] : []), "Registry", "Mark (English)", "Mark (Arabic)", "Classes", "Goods and services", "Stage", "Application number", "Filing date", "Publication date"];
  const lines = chosen.map((m) => [...(agency ? [m.applicant ?? ""] : []), m.registry_code, m.mark_text_en ?? "", m.mark_text_ar ?? "", (m.classes ?? []).join(", "), (m.goods ?? "").replace(/\s+/g, " "), "published",
    m.application_no, m.filing_date ?? "", m.publication_date].map(q).join(","));
  const staged = await stageFile(s, `same-mark-${new Date().toISOString().slice(0, 10)}.csv`, `${head.join(",")}\r\n${lines.join("\r\n")}\r\n`);
  // Meesam wrote this file itself, so it knows its columns: the matching step is not asked of the user and the rows are
  // checked at once (Founder, 13 Dec 2026, on the pages rule "no step that asks what Meesam can work out itself")
  if ("id" in staged) await validateBatch(s, staged.id, autoMap(head, fieldsFor(s))).catch(() => false);
  return staged;
}

/** "Not mine": the number leaves this account's list for good. */
export async function dismissSameMark(s: Session, markId: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT watch.fn_same_mark_dismiss(${markId}::uuid)`));
}

import { sql } from "drizzle-orm";
import { withAccount } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";

/**
 * A "?" the registry printed inside an Arabic word (Founder rulings 7 Dec 2026; migration 0169). Meesam keeps its
 * reading beside the print and never rewrites the print (rule 13). The owner or agency holding the number is shown
 * both and says whether the reading is right; "not right" sends it back to the watch operations lead and the reading
 * is no longer used.
 */
const rows = <T = Record<string, unknown>>(r: unknown) => r as unknown as T[];
const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });

export interface PrintFix { fix_id: string; field: "applicant" | "agent" | "wording"; printed: string; reading: string; issue_no: string; publication_date: string; answer: "right" | "not_right" | null }

/** The misprints in the registry's print of one trademark, with Meesam's reading. A failure shows nothing, never an error page. */
export async function listPrintFixes(s: Session, recordId: string): Promise<PrintFix[]> {
  try {
    return rows<PrintFix>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
      SELECT fix_id, field, printed, reading, issue_no, publication_date::text, answer FROM watch.fn_record_print_fixes(${recordId}::uuid)`)));
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "printFix.list", message: (e as Error).message }));
    return [];
  }
}

export async function answerPrintFix(s: Session, recordId: string, fixId: string, answer: "right" | "not_right", note: string): Promise<void> {
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT watch.fn_print_fix_answer(${recordId}::uuid, ${fixId}::uuid, ${answer}, ${note})`));
}

/**
 * The e-mail the registry printed with this trademark (migration 0178; Founder ruling 8 Dec 2026): given only when it
 * is the e-mail the account was created with; any other e-mail is never sent to the page. A failure shows nothing.
 */
export async function recordMarkEmail(s: Session, recordId: string): Promise<string | null> {
  try {
    return rows<{ e: string | null }>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT watch.fn_record_mark_email(${recordId}::uuid) AS e`)))[0]?.e ?? null;
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "markEmail.record", message: (e as Error).message }));
    return null;
  }
}

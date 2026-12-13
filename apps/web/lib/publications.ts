import { sql } from "drizzle-orm";
import { withAccount, withRole } from "@meesam/db";
import type { I18nText } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";

/**
 * Publications shown to signed-in accounts (Founder, 26 Nov 2026; narrowed by his ruling of 12 Dec 2026, migration
 * 0206). Only a source the watch operations lead has switched on; an account sees the issues still open to opposition
 * and any older issue that concerns it (its own trademark printed, one of its alerts, a notice about its trademark),
 * and for what concerns it the file and the page. The registry's file itself is not handed out. Not a search.
 */
export interface IssueItem { kind: "own" | "alert" | "notice"; mark: string | null; notice: string | null; no: string | null; en: string | null; ar: string | null; part: string | null; file: string | null; page: string | null }
export interface AccountIssue {
  id: string; registry_code: string; registry_name: I18nText; issue_no: string; published_on: string | null;
  oppose_until: string | null; is_current: boolean; location: string | null; items: IssueItem[];
}
const rows = <T>(r: unknown) => r as unknown as T[];
export const listAccountIssues = async (s: Session) => rows<AccountIssue>(await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
  SELECT id, registry_code, registry_name, issue_no, published_on::text, oppose_until::text, is_current, location, items FROM watch.fn_account_issues()`)));
/** Whether the Publications item is in the menu: some source is switched on for accounts. */
export const anySharedIssue = async () => rows<{ any: boolean }>(await withRole(db(), "meesam_app", (tx) => tx.execute(sql`
  SELECT EXISTS (SELECT 1 FROM watch.fn_shared_issues()) AS any`)))[0]?.any ?? false;
/** The cut page(s) of a mark on the account's own list: its key in the publications bucket, null while the worker cuts it; throws when the mark is not on the list. */
export const accountMarkPage = async (s: Session, markId: string) => rows<{ key: string | null }>(await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
  SELECT watch.fn_account_mark_page(${markId}::uuid) AS key`)))[0]?.key ?? null;
/** The same for a notice about one of the account's trademarks (migration 0208). */
export const accountNoticePage = async (s: Session, noticeId: string) => rows<{ key: string | null }>(await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
  SELECT watch.fn_account_notice_page(${noticeId}::uuid) AS key`)))[0]?.key ?? null;

/** The page(s) a registry printed this trademark on, for its Documents tab (migration 0212; Founder, 13 Dec 2026). Each opens the cut page Meesam already keeps. */
export async function recordPublicationPages(s: Session, recordId: string): Promise<Array<{ mark_id: string; issue_no: string | null; published_on: string | null; page: string | null }>> {
  const r = await withAccount(db(), { accountId: s.accountId, userId: s.userId }, (tx) => tx.execute(sql`
    SELECT mark_id, issue_no, published_on::text AS published_on, page FROM watch.fn_record_publication_pages(${recordId}::uuid)`));
  return r as unknown as Array<{ mark_id: string; issue_no: string | null; published_on: string | null; page: string | null }>;
}

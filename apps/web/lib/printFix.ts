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

export interface PrintFix { fix_id: string; field: "applicant" | "agent" | "wording"; printed: string; reading: string; issue_no: string; publication_date: string; answer: "right" | "not_right" | null; /** the reading is already in use, a source bears it out (migration 0233) */ in_use: boolean }

/** The misprints in the registry's print of one trademark, with Meesam's reading. A failure shows nothing, never an error page. */
export async function listPrintFixes(s: Session, recordId: string): Promise<PrintFix[]> {
  try {
    return rows<PrintFix>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
      SELECT x.fix_id, x.field, x.printed, x.reading, x.issue_no, x.publication_date::text, x.answer,
             (x.fix_id IN (SELECT u FROM watch.fn_record_print_fixes_in_use(${recordId}::uuid) u)) AS in_use
        FROM watch.fn_record_print_fixes(${recordId}::uuid) x`)));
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

/**
 * A trademark's goods and services as the registry published them, and, when a language is asked for, each item in
 * the official list's own wording of that language (migration 0190; Founder, 10 Dec 2026: "using the official list,
 * not our translation"). An item that is in no list comes back as published. A failure shows nothing.
 */
export async function recordPublishedGoods(s: Session, recordId: string, lang: string | null): Promise<{ goods: string; issue_no: string | null; published_on: string | null; items: { p: string; t: string | null; no: string | null }[] | null } | null> {
  try {
    const l = lang && /^[a-z]{2}$/.test(lang) ? lang : null;
    return rows<{ g: { goods: string; issue_no: string | null; published_on: string | null; items: { p: string; t: string | null; no: string | null }[] | null } | null }>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT watch.fn_record_published_goods(${recordId}::uuid, ${l}::text) AS g`)))[0]?.g ?? null;
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "goods.official", message: (e as Error).message }));
    return null;
  }
}

/**
 * A record's own goods, class by class, in the official list's wording of a language (migration 0190's
 * watch.fn_goods_official; "using the official list, not our translation"). Keyed by the class row's id; a class
 * with no goods, or a failure, gives nothing.
 */
export async function ownGoodsOfficial(s: Session, classes: Array<{ id: string; number: number; goods: string }>, lang: string): Promise<Record<string, { p: string; t: string | null; no: string | null }[]>> {
  const out: Record<string, { p: string; t: string | null; no: string | null }[]> = {};
  if (!/^[a-z]{2}$/.test(lang)) return out;
  try {
    for (const c of classes.filter((x) => x.goods.trim()).slice(0, 45)) {
      const r = rows<{ g: { p: string; t: string | null; no: string | null }[] | null }>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT watch.fn_goods_official(${c.goods}, ARRAY[${c.number}]::integer[], ${lang}) AS g`)))[0]?.g;
      if (Array.isArray(r)) out[c.id] = r;
    }
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "goods.official.own", message: (e as Error).message }));
  }
  return out;
}

/** The headings of some classes as issued in a language (migration 0202), keyed by class number. A failure gives none. */
export async function classHeadings(s: Session, numbers: number[], lang: string): Promise<Record<number, string>> {
  const out: Record<number, string> = {};
  if (!/^[a-z]{2}$/.test(lang) || !numbers.length) return out;
  try {
    for (const n of [...new Set(numbers)].filter((x) => x >= 1 && x <= 45)) {
      const h = rows<{ h: string | null }>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT registry.fn_class_heading(${n}::integer, ${lang}::text) AS h`)))[0]?.h;
      if (h) out[n] = h;
    }
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "goods.heading", message: (e as Error).message }));
  }
  return out;
}

/** The line naming the source of the wording shown for a language: WIPO for its own three, else the office whose list it is (migration 0210). */
export async function goodsSource(s: Session, lang: string): Promise<string | null> {
  if (!/^[a-z]{2}$/.test(lang)) return null;
  try {
    return rows<{ s: string | null }>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT registry.fn_nice_source(${lang}::text) AS s`)))[0]?.s ?? null;
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "goods.source", message: (e as Error).message }));
    return null;
  }
}

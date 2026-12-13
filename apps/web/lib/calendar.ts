import { sql } from "drizzle-orm";
import { withAccount, withRole } from "@meesam/db";
import { translator, pickText, type Locale } from "@meesam/i18n";
import { db } from "./db";
import { newToken, sha256, type Session } from "./session";
import { timerLabel } from "./timers";

/**
 * Calendar feed (System Description 4.11 "Calendar"; migration 0036). Dates are all-day events on the
 * registry's own local date, so one deadline reads the same in Dubai, Washington or London; the note
 * on each event names the registry's time zone and the 23:59 cut-off.
 */
const ctx = (s: Session) => ({ accountId: s.accountId, userId: s.userId });
const rows = <T = Record<string, unknown>>(r: unknown) => r as unknown as T[];

export interface CalEvent { timer_id: string; record_id: string; timer_type: string; due_date: string | Date; timezone: string; mark_text: Record<string, string> | null; number: string | null; registry_code: string; updated_at?: string | Date | null }

/** Switches the feed on (or replaces its link) and returns the secret for the link; only its hash is stored. */
export async function resetFeed(s: Session): Promise<string> {
  const { token, hash } = newToken();
  await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_calendar_feed_set(${hash})`));
  return token;
}
export const feedOff = (s: Session) => withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_calendar_feed_off()`));
export async function feedStatus(s: Session): Promise<{ created_at: string | null; last_read_at: string | null }> {
  const r = rows<{ created_at: string | null; last_read_at: string | null }>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT created_at, last_read_at FROM core.fn_calendar_feed_status()`)))[0];
  return { created_at: r?.created_at ?? null, last_read_at: r?.last_read_at ?? null };
}
/** The feed by its secret; null when the secret is unknown or the user is no longer entitled. */
export async function feedEvents(token: string): Promise<{ locale: Locale; accountId: string; events: CalEvent[] } | null> {
  const list = rows<CalEvent & { locale: string; account_id: string; timer_id: string | null }>(
    await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT * FROM core.fn_calendar_events(${sha256(token)})`)));
  if (list.length === 0) return null;
  return { locale: list[0]!.locale === "ar" ? "ar" : "en", accountId: list[0]!.account_id, events: list.filter((e) => e.timer_id) };
}
/** One open deadline of a trademark this account can see (row-level security decides). */
export async function timerEvent(s: Session, timerId: string): Promise<CalEvent | null> {
  return rows<CalEvent>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT t.id AS timer_id, t.record_id, t.timer_type, t.due_date, COALESCE(p.rules -> 'calendar' ->> 'timezone', 'UTC') AS timezone,
           r.mark_text, COALESCE(r.registration_no, r.application_no) AS number, g.code AS registry_code, t.updated_at
      FROM core.timer t JOIN core.record r ON r.id = t.record_id JOIN registry.registry g ON g.id = r.registry_id
      LEFT JOIN registry.registry_profile p ON p.registry_id = r.registry_id
     WHERE t.id = ${timerId}::uuid AND t.due_date IS NOT NULL`)))[0] ?? null;
}

/** Every open dated line of one trademark's "Next dates", reminders included, for one calendar file (Founder, 13 Dec 2026: "why not add all at once to avoid missing dates"). */
export async function recordEvents(s: Session, recordId: string): Promise<CalEvent[]> {
  return rows<CalEvent>(await withAccount(db(), ctx(s), (tx) => tx.execute(sql`
    SELECT t.id AS timer_id, t.record_id, t.timer_type, t.due_date, COALESCE(p.rules -> 'calendar' ->> 'timezone', 'UTC') AS timezone,
           r.mark_text, COALESCE(r.registration_no, r.application_no) AS number, g.code AS registry_code, t.updated_at
      FROM core.timer t JOIN core.record r ON r.id = t.record_id JOIN registry.registry g ON g.id = r.registry_id
      LEFT JOIN registry.registry_profile p ON p.registry_id = r.registry_id
     WHERE t.record_id = ${recordId}::uuid AND t.state = 'open' AND t.due_date IS NOT NULL
     ORDER BY t.due_date`)));
}

/** The calendars a login can choose on Account Settings (migration 0211; Founder, 13 Dec 2026). */
export const CALENDAR_KINDS = ["google", "apple", "outlook_com", "office365", "other"] as const;
export type CalendarKind = (typeof CALENDAR_KINDS)[number];
export const isCalendarKind = (v: unknown): v is CalendarKind => typeof v === "string" && (CALENDAR_KINDS as readonly string[]).includes(v);
export interface CalendarMine { kind: CalendarKind | null; created_at: string | null; last_read_at: string | null; stale: boolean }
/** A feed is taken as not being read when the calendar has not asked for it for this many days (after it was made, or after its last reading). */
const FEED_FIRST_READ_DAYS = 2;
const FEED_QUIET_DAYS = 7;
/** The login's own calendar: which one it chose, whether its feed is on and when a calendar last read it. Meesam knows nothing else about the calendar. */
export async function calendarMine(s: Session): Promise<CalendarMine> {
  const r = rows<{ kind: string | null; created_at: string | Date | null; last_read_at: string | Date | null }>(
    await withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT kind, created_at, last_read_at FROM core.fn_calendar_mine()`)))[0];
  const iso = (v: string | Date | null | undefined) => (v ? new Date(v).toISOString() : null);
  const created = iso(r?.created_at), read = iso(r?.last_read_at);
  const age = (v: string) => (Date.now() - new Date(v).getTime()) / 86400000;
  const stale = !!created && (read ? age(read) > FEED_QUIET_DAYS : age(created) > FEED_FIRST_READ_DAYS);
  return { kind: isCalendarKind(r?.kind) ? r!.kind as CalendarKind : null, created_at: created, last_read_at: read, stale };
}
export const setCalendarKind = (s: Session, kind: CalendarKind) => withAccount(db(), ctx(s), (tx) => tx.execute(sql`SELECT core.fn_calendar_kind_set(${kind})`));

/** Where the feed link is handed to the chosen calendar. Google and Outlook on the web take it on a page of their own; the others open the calendar program of the device. */
export function feedAddUrl(kind: CalendarKind | null, url: string): string {
  const webcal = url.replace(/^https?:/, "webcal:");
  if (kind === "google") return `https://calendar.google.com/calendar/render?cid=${encodeURIComponent(webcal)}`;
  if (kind === "outlook_com") return `https://outlook.live.com/calendar/0/addfromweb?url=${encodeURIComponent(url)}&name=Meesam`;
  if (kind === "office365") return `https://outlook.office.com/calendar/0/addfromweb?url=${encodeURIComponent(url)}&name=Meesam`;
  return webcal;
}
/** One date as the chosen calendar's own new-event page, already filled in; null where the calendar has no such page (then it is a file). */
export function eventAddUrl(kind: CalendarKind | null | undefined, e: CalEvent, locale: Locale, base: string): string | null {
  if (kind !== "google" && kind !== "outlook_com" && kind !== "office365") return null;
  const t = translator(locale);
  const start = ymd(e.due_date);
  const next = ymd(new Date(Date.UTC(Number(start.slice(0, 4)), Number(start.slice(4, 6)) - 1, Number(start.slice(6, 8)) + 1)));
  const dash = (v: string) => `${v.slice(0, 4)}-${v.slice(4, 6)}-${v.slice(6, 8)}`;
  const title = `${timerLabel(t, e.timer_type)} — ${pickText(e.mark_text, locale) || e.number || "—"} (${e.registry_code}${e.number ? ` ${e.number}` : ""})`;
  const body = `${t("calendar.note", { timezone: e.timezone })}\n${t("calendar.check")}\n${base}/${locale}/records/${e.record_id}`;
  if (kind === "google") {
    const q = new URLSearchParams({ action: "TEMPLATE", text: title, dates: `${start}/${next}`, details: body });
    return `https://calendar.google.com/calendar/render?${q.toString()}`;
  }
  const q = new URLSearchParams({ path: "/calendar/action/compose", rru: "addevent", subject: title, startdt: dash(start), enddt: dash(next), allday: "true", body });
  return `https://${kind === "office365" ? "outlook.office.com" : "outlook.live.com"}/calendar/0/deeplink/compose?${q.toString()}`;
}

const ymd = (d: string | Date) => (typeof d === "string" ? d.slice(0, 10) : d.toISOString().slice(0, 10)).replace(/-/g, "");
const stamp = (d: Date) => d.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
const esc = (v: string) => v.replace(/\\/g, "\\\\").replace(/;/g, "\\;").replace(/,/g, "\\,").replace(/\r?\n/g, "\\n");
/** RFC 5545 line folding: no line longer than 75 octets. */
function fold(line: string): string {
  const out: string[] = [];
  let cur = "";
  let bytes = 0;
  for (const ch of line) {
    const b = Buffer.byteLength(ch, "utf8");
    if (bytes + b > (out.length ? 74 : 75)) { out.push(cur); cur = ch; bytes = b; } else { cur += ch; bytes += b; }
  }
  out.push(cur);
  return out.join("\r\n ");
}

/** An iCalendar file of the given deadlines, in the reader's language. */
export function toIcs(events: CalEvent[], locale: Locale, base: string, accountId?: string): string {
  const t = translator(locale);
  const now = stamp(new Date());
  const lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Meesam//Deadlines//EN", "CALSCALE:GREGORIAN", "METHOD:PUBLISH",
    `X-WR-CALNAME:${esc(t("calendar.name"))}`, "REFRESH-INTERVAL;VALUE=DURATION:PT6H", "X-PUBLISHED-TTL:PT6H"];
  for (const e of events) {
    const start = ymd(e.due_date);
    const next = new Date(Date.UTC(Number(start.slice(0, 4)), Number(start.slice(4, 6)) - 1, Number(start.slice(6, 8)) + 1));
    const mark = `${pickText(e.mark_text, locale) || e.number || "—"} (${e.registry_code}${e.number ? ` ${e.number}` : ""})`;
    const link = `${base}/${locale}/records/${e.record_id}${accountId ? `?for=${accountId}` : ""}`;
    lines.push("BEGIN:VEVENT", `UID:${e.timer_id}@meesam`, `DTSTAMP:${now}`,
      `DTSTART;VALUE=DATE:${start}`, `DTEND;VALUE=DATE:${ymd(next)}`,
      `SUMMARY:${esc(`${timerLabel(t, e.timer_type)} — ${mark}`)}`,
      `DESCRIPTION:${esc(`${t("calendar.note", { timezone: e.timezone })}\n${t("calendar.check")}\n${link}`)}`,
      `URL:${link}`, "TRANSP:TRANSPARENT", "END:VEVENT");
  }
  lines.push("END:VCALENDAR");
  return lines.map(fold).join("\r\n") + "\r\n";
}

import { formatDate, pickText, translator, type Locale } from "@meesam/i18n";

/**
 * Mail sent by the worker (deadline reminders). Same provider and brand frame as the web service
 * (Postmark, ruled 14 Nov 2026): server token in EMAIL_PROVIDER_KEY, sender in EMAIL_FROM, links from APP_URL.
 */
export const mailConfigured = (): boolean => Boolean(process.env.EMAIL_PROVIDER_KEY);

function appUrl(): string {
  const m = (process.env.APP_URL ?? "").match(/https?:\/\/[^\s'"<>]+/);
  return m ? m[0].replace(/\/+$/, "") : "http://localhost:3000";
}

/** Where a message for an address goes, and what to do when the e-mail service refuses it: set by main.ts, which holds the database (migration 0196). */
type Router = { route: (to: string) => Promise<{ to: string; viaBackup: boolean }>; bounced: (to: string, note: string) => Promise<string | null> };
let router: Router | null = null;
export function setMailRouter(r: Router): void { router = r; }

const viaBackupLine = (): string => `${translator("en")("mail.viaBackup")}\n${translator("ar")("mail.viaBackup")}`;
function withBackupLine(html: string): string {
  const esc = (x: string) => x.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const note = `<p style="background:#fbf3df;border:1px solid #e9d9a8;border-radius:8px;padding:10px 12px;font-size:13px">${esc(translator("en")("mail.viaBackup"))}<br><span dir="rtl">${esc(translator("ar")("mail.viaBackup"))}</span></p>`;
  const at = html.indexOf('line-height:1.6">');
  return at < 0 ? note + html : html.slice(0, at + 17) + note + html.slice(at + 17);
}

function postMail(token: string, to: string, subject: string, text: string, html: string): Promise<Response> {
  return fetch("https://api.postmarkapp.com/email", {
    method: "POST",
    headers: { "content-type": "application/json", accept: "application/json", "X-Postmark-Server-Token": token },
    body: JSON.stringify({ From: process.env.EMAIL_FROM ?? "Meesam <no-reply@meesam.ae>", To: to, Subject: subject, TextBody: text, HtmlBody: html, MessageStream: process.env.EMAIL_STREAM ?? "outbound" }),
  });
}

async function sendMail(to: string, subject: string, text: string, html: string): Promise<void> {
  // an Arabic subject that opens with a Latin name (an agency, a mark) is marked right-to-left so it is not shown reversed
  if (/[\u0600-\u06FF]/.test(subject) && !/^[\u0600-\u06FF\u200F]/.test(subject)) subject = `\u200F${subject}`;
  const token = process.env.EMAIL_PROVIDER_KEY;
  if (!token) throw new Error("EMAIL_PROVIDER_KEY not set");
  // a login whose main address bounces is written to at its confirmed backup address (migration 0196)
  const r = router ? await router.route(to).catch(() => ({ to, viaBackup: false })) : { to, viaBackup: false };
  const res = await postMail(token, r.to, subject, r.viaBackup ? `${viaBackupLine()}\n\n${text}` : text, r.viaBackup ? withBackupLine(html) : html);
  if (res.ok) return;
  const body = (await res.text()).slice(0, 200);
  // the e-mail service has stopped delivering to this address: mark it and use the backup, if there is one
  let inactive = false;
  try { inactive = Number((JSON.parse(body) as { ErrorCode?: number }).ErrorCode) === 406; } catch { /* not JSON */ }
  if (inactive && !r.viaBackup && router) {
    const backup = await router.bounced(to, "the e-mail service refused the address at sending").catch(() => null);
    if (backup) {
      const again = await postMail(token, backup, subject, `${viaBackupLine()}\n\n${text}`, withBackupLine(html));
      if (again.ok) return;
    }
  }
  throw new Error(`mail provider returned ${res.status}: ${body}`);
}

/**
 * To a backup address, once, when Meesam records that the login's main address bounces (Founder rulings 11 Dec 2026):
 * what could not be delivered, and that notices and alerts come here until the main address works again.
 */
export async function sendBackupTakesOverMail(m: { backup: string; name: string; locale: string; main: string; subject: string | null }): Promise<void> {
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/settings#backup`;
  const body = t(m.subject ? "mail.backupTakesOver.bodySubject" : "mail.backupTakesOver.body", { name: m.name, main: m.main, subject: m.subject ?? "", link });
  const token = process.env.EMAIL_PROVIDER_KEY;
  if (!token) throw new Error("EMAIL_PROVIDER_KEY not set");
  const res = await postMail(token, m.backup, t("mail.backupTakesOver.subject"), body, mailHtml(locale, body, link, t("mail.backupTakesOver.button")));
  if (!res.ok) throw new Error(`mail provider returned ${res.status}: ${(await res.text()).slice(0, 200)}`);
}

/** The addresses the e-mail service has stopped delivering to, since a date (its bounce list; the key is the one already used for sending). */
export async function listInactiveBounces(sinceDay: string): Promise<Array<{ ID: number; Email: string; Type: string; BouncedAt: string; Details?: string; Description?: string; Subject?: string }>> {
  const token = process.env.EMAIL_PROVIDER_KEY;
  if (!token) return [];
  const res = await fetch(`https://api.postmarkapp.com/bounces?count=200&offset=0&inactive=true&fromdate=${encodeURIComponent(sinceDay)}`, { headers: { accept: "application/json", "X-Postmark-Server-Token": token } });
  if (!res.ok) throw new Error(`bounce list returned ${res.status}: ${(await res.text()).slice(0, 200)}`);
  const j = (await res.json()) as { Bounces?: Array<{ ID: number; Email: string; Type: string; BouncedAt: string; Details?: string; Description?: string; Subject?: string }> };
  return j.Bounces ?? [];
}

function mailHtml(locale: Locale, text: string, link: string, button: string): string {
  const dir = locale === "ar" ? "rtl" : "ltr";
  // Mail programs drop what is written on <html> and <body>, so the direction is repeated on every cell and paragraph
  // (Founder, 15 Dec 2026: an Arabic e-mail arrived laid out left to right).
  const align = dir === "rtl" ? "right" : "left";
  const esc = (x: string) => x.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const href = (x: string) => x.replace(/&/g, "&amp;").replace(/"/g, "%22");
  const BUTTON = "\u0000button\u0000";
  // The main link becomes the button, in the place where the text gives it (Founder, 11 Dec 2026: "log in here:" was
  // followed by nothing, the button sitting far below); every other address in the text is a link that can be pressed.
  const inBody = text.includes(link);
  const body = esc(inBody ? text.replace(link, BUTTON) : text)
    .replace(/(https?:\/\/[^\s<]+[^\s<.,;:!?)])/g, (u) => `<a href="${href(u.replace(/&amp;/g, "&"))}" style="color:#121a2b;text-decoration:underline;word-break:break-all">${u}</a>`)
    .split("\n\n")
    .map((p) => `<p dir="${dir}" style="direction:${dir};text-align:${align};margin:0 0 14px">${p.replace(/\n/g, "<br>")}</p>`)
    .join("");
  const buttonHtml = `<a href="${href(link)}" style="background:#121a2b;color:#ffffff;text-decoration:none;padding:12px 20px;border-radius:8px;display:inline-block;margin:6px 0">${esc(button)}</a>`;
  const placed = inBody ? body.replace(BUTTON, buttonHtml) : `${body}\n<p dir="${dir}" style="margin:24px 0 8px;direction:${dir};text-align:${align}">${buttonHtml}</p>`;
  // Brand header: the bilingual wordmark (reversed) on the ink band, the same in light and dark mail clients.
  const logo = `${appUrl()}/brand/meesam-reversed.png`;
  return `<!doctype html><html lang="${locale}" dir="${dir}"><body style="margin:0;padding:0;background:#f5f2ea;font-family:system-ui,-apple-system,'Segoe UI',sans-serif;color:#121a2b">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f5f2ea"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" dir="${dir}" width="560" cellpadding="0" cellspacing="0" style="max-width:560px;width:100%;background:#ffffff;border:1px solid #e3ded2;border-radius:10px;overflow:hidden">
<tr><td style="background:#121a2b;padding:18px 24px"><img src="${logo}" alt="ميسم Meesam" height="26" style="display:block;height:26px;width:auto;border:0"></td></tr>
<tr><td dir="${dir}" align="${align}" style="padding:24px;font-size:15px;direction:${dir};text-align:${align};line-height:1.6">${placed}
<p dir="${dir}" style="color:#6b7280;font-size:12px;margin:16px 0 0;word-break:break-all;direction:${dir};text-align:${align}">${esc(button)}: <a href="${href(link)}" style="color:#6b7280">${esc(link)}</a></p></td></tr>
</table></td></tr></table></body></html>`;
}

export interface ReminderMail {
  id: string; email: string; name: string; locale: string; account_id: string; record_id: string; severity: string; point: string;
  timer_type: string; due_date: string | Date; days: number; timezone: string; mark_text: Record<string, string> | null; number: string | null; registry_code: string;
  /** nobody in the reader's account has acknowledged this deadline (escalation, 4.11) */
  unack?: boolean;
}

/**
 * One deadline reminder (System Description 4.11). The wording states what Meesam computed and asks the reader to
 * check it against the registry: Meesam computes expectations and never asserts registry facts (item 44 v).
 */
export async function sendReminderMail(m: ReminderMail): Promise<void> {
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const months = /_reminder_(\d+)m$/.exec(m.timer_type)?.[1];
  const what = months
    ? t("timers.renewalReminder", { months: months === "1" ? t("timers.oneMonth") : t("timers.nMonths", { n: months }) })
    : t(`timers.${m.timer_type}`);
  const mark = `${pickText(m.mark_text, locale) || m.number || "—"} (${m.registry_code}${m.number ? ` ${m.number}` : ""})`;
  const date = formatDate(typeof m.due_date === "string" ? m.due_date : m.due_date.toISOString().slice(0, 10), locale);
  const days = Number(m.days);
  const left = days > 1 ? t("mail.reminder.left", { days }) : days === 1 ? t("mail.reminder.leftOne") : days === 0 ? t("mail.reminder.today") : t("mail.reminder.past", { days: -days });
  const link = `${appUrl()}/${locale}/records/${m.record_id}?for=${m.account_id}`;
  const extra = (m.timer_type === "expiry" && days <= 0 ? `\n${t("mail.reminder.expiryNote")}` : m.timer_type === "renewal_window" ? `\n${t("mail.reminder.windowNote")}` : "")
    + (m.unack ? `\n\n${t("mail.reminder.unackNote")}` : "");
  // a renewal reminder counts down to the expiry date, so it is worded around the expiry
  const body = t(months ? "mail.reminder.bodyRenewal" : "mail.reminder.body", { name: m.name, what, mark, date, left, timezone: m.timezone, link, extra });
  const subject = t(m.unack ? "mail.reminder.subjectUnack" : m.severity === "critical" ? "mail.reminder.subjectCritical" : "mail.reminder.subject", { what, mark, left });
  await sendMail(m.email, subject, body, mailHtml(locale, body, link, t("mail.reminder.button")));
}

export interface DigestRow {
  user_id: string; email: string; name: string; locale: string; account_id: string; item: "reminder" | "changes"; record_id: string;
  mark_text: Record<string, string> | null; number: string | null; registry_code: string; timer_type: string | null; due_date: string | Date | null; days: number | null; changes: number | null;
}

/** The daily summary for one user (System Description 4.11): Important reminders the user chose to receive here, and trademarks the other side changed. */
export async function sendDigestMail(rows: DigestRow[]): Promise<void> {
  const first = rows[0];
  if (!first) return;
  const locale: Locale = first.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const markOf = (r: DigestRow) => `${pickText(r.mark_text, locale) || r.number || "—"} (${r.registry_code}${r.number ? ` ${r.number}` : ""})`;
  const reminders = rows.filter((r) => r.item === "reminder").map((r) => {
    const months = /_reminder_(\d+)m$/.exec(r.timer_type ?? "")?.[1];
    const what = months ? t("timers.renewalReminder", { months: months === "1" ? t("timers.oneMonth") : t("timers.nMonths", { n: months }) }) : t(`timers.${r.timer_type}`);
    const days = Number(r.days ?? 0);
    const left = days > 1 ? t("mail.reminder.left", { days }) : days === 1 ? t("mail.reminder.leftOne") : days === 0 ? t("mail.reminder.today") : t("mail.reminder.past", { days: -days });
    const date = r.due_date ? formatDate(typeof r.due_date === "string" ? r.due_date : r.due_date.toISOString().slice(0, 10), locale) : "—";
    return `• ${what} — ${markOf(r)}: ${date} (${left})`;
  });
  const changes = rows.filter((r) => r.item === "changes").map((r) => `• ${markOf(r)}: ${Number(r.changes) === 1 ? t("mail.digest.oneChange") : t("mail.digest.nChanges", { n: Number(r.changes) })}`);
  const parts: string[] = [];
  if (reminders.length) parts.push(`${t("mail.digest.reminders")}\n${reminders.join("\n")}`);
  if (changes.length) parts.push(`${t("mail.digest.changes")}\n${changes.join("\n")}`);
  const link = `${appUrl()}/${locale}/dashboard?for=${first.account_id}`;
  const body = t("mail.digest.body", { name: first.name, content: parts.join("\n\n"), link });
  await sendMail(first.email, t("mail.digest.subject", { date: formatDate(new Date(), locale) }), body, mailHtml(locale, body, link, t("mail.digest.button")));
}

export interface ManualReminder { source_id: string; registry_code: string; registry_name: Record<string, string> | null; stream: string; due_on: string | Date; last_issue: string | null; where_from: string | null; email: string; name: string; locale: string }

/** A by-hand source is due (temporary ruling of 19 Nov 2026): tells the watch operations lead which issue to fetch and where to add it. */
export async function sendManualReminderMail(m: ManualReminder): Promise<void> {
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const registry = `${m.registry_code} · ${pickText(m.registry_name, locale)}`;
  const link = `${appUrl()}/${locale}/ops/inbox#by-hand`;
  const date = formatDate(typeof m.due_on === "string" ? m.due_on : m.due_on.toISOString().slice(0, 10), locale);
  const body = t("mail.opsManual.body", { name: m.name, registry, stream: t(`ops.streams.${m.stream}`), date, last: m.last_issue ?? t("mail.opsManual.none"), where: m.where_from ?? "—", link });
  await sendMail(m.email, t("mail.opsManual.subject", { registry }), body, mailHtml(locale, body, link, t("mail.opsManual.button")));
}

export interface AlertMail { email: string; name: string; locale: string; account_id: string; kind: "new" | "reminder"; alerts: number; high: number; nearest_deadline: string | Date | null; days_left: number | null;
  /** the marks the alerts are about (migration 0083): shown in the e-mail, strongest first */
  items?: Array<{ mark: string | null; registry: string; score: number; band: string; same_class: boolean; classes: number[]; /** the band the two pictures reached, where they were matched (migration 0143) */ picture?: string | null;
    /** the band the words read inside the published picture reached, and those words (migration 0144) */ logo?: string | null; logo_words?: string | null;
    /** the band a likeness of meaning reached, and the meaning (migration 0149) */ meaning?: string | null; meaning_text?: string | null;
    /** the printed wording made the match */ words?: boolean }> | null }

/**
 * Watch alerts (MSM-PRD-02 Section 8.2): new alerts for an account, or a reminder that alerts are still new while the
 * time to oppose runs out. The wording describes; it never says a mark is likely to be confused with another.
 */
export async function sendAlertMail(m: AlertMail): Promise<void> {
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/alerts?for=${m.account_id}`;
  const n = Number(m.alerts);
  const count = n === 1 ? t("mail.alert.one") : t("mail.alert.many", { n });
  const high = Number(m.high) > 0 ? `\n${t("mail.alert.high", { n: Number(m.high) })}` : "";
  const date = m.nearest_deadline ? formatDate(typeof m.nearest_deadline === "string" ? m.nearest_deadline : m.nearest_deadline.toISOString().slice(0, 10), locale) : null;
  // a period that has ended is said in words, never as a negative number of days
  const left = Number(m.days_left ?? 0);
  const deadline = !date ? `\n${t("mail.alert.noDeadline")}` : left < 0 ? `\n${t("mail.alert.deadlinePassed", { date })}` : `\n${t("mail.alert.deadline", { date, days: left })}`;
  // each mark by name: the published mark, its registry, the likeness and whether a class is shared (Founder ruling 22 Nov 2026)
  const items = Array.isArray(m.items) ? m.items : [];
  // a match the pictures or the words inside the published picture made says so; where the printed wording did not
  // match there is no likeness of wording to give (migrations 0143 and 0144)
  const lines = items.map((x) => {
    const v = { mark: x.mark ?? t("mail.alert.noWording"), registry: x.registry, score: Number(x.score), band: t(`alerts.band.${x.band}`),
      cls: x.same_class ? t("mail.alert.sameClass") : t("mail.alert.otherClass"), words: x.logo_words ?? "", meaning: x.meaning_text ?? "" };
    const key = x.words !== false ? "mail.alert.item" : x.logo ? "mail.alert.itemLogo" : x.picture ? "mail.alert.itemPicture" : x.meaning ? "mail.alert.itemMeaning" : "mail.alert.item";
    const also = [x.picture && key !== "mail.alert.itemPicture" ? t("mail.alert.pictureToo") : "", x.logo && key !== "mail.alert.itemLogo" ? t("mail.alert.logoToo", { words: x.logo_words ?? "" }) : "",
      x.meaning && key !== "mail.alert.itemMeaning" ? t("mail.alert.meaningToo", { meaning: x.meaning_text ?? "" }) : ""].filter(Boolean).join(" ");
    return `• ${t(key, v)}${also ? ` ${also}` : ""}`;
  });
  if (n > items.length && items.length) lines.push(t("mail.alert.more", { n: n - items.length }));
  const list = lines.length ? `\n\n${lines.join("\n")}` : "";
  const main = t(m.kind === "reminder" ? "mail.alert.bodyReminder" : "mail.alert.body", { name: m.name, count, high: `${high}${deadline}${list}`, deadline: "", link });
  // Founder, 26 Nov 2026: wherever Meesam shows a trademark it says whose the trademarks are; the alert e-mail names published marks.
  const body = `${main}\n\n${t("footer.trademarks")}`;
  await sendMail(m.email, t(m.kind === "reminder" ? "mail.alert.subjectReminder" : "mail.alert.subject", { count }), body, mailHtml(locale, body, link, t("mail.alert.button")));
}

export interface NewsMail { email: string; name: string; locale: string; account_id: string; news: number;
  items?: Array<{ record_id: string; mark: string | null; number: string | null; registry: string; part: string; date: string | Date }> | null }

/**
 * News from a registry's bulletin about the account's own trademarks (Founder ruling 29 Nov 2026; migration 0116):
 * a transfer, a renewal, a registration, a change or a cancellation the registry published under a number the
 * account holds. Sent once, as soon as the part is read, for marks whose watch is on. The e-mail names what was
 * published and where to read it; it changes nothing on the record.
 */
export async function sendNewsMail(m: NewsMail): Promise<void> {
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const n = Number(m.news);
  const items = Array.isArray(m.items) ? m.items : [];
  const first = items[0];
  const link = first && n === 1 ? `${appUrl()}/${locale}/records/${first.record_id}?tab=overview` : `${appUrl()}/${locale}/records`;
  const lines = items.map((x) => `• ${t("mail.news.item", { mark: x.mark ?? x.number ?? "—", number: x.number ?? "—", registry: x.registry, what: t(`news.parts.${x.part}`), date: formatDate(x.date instanceof Date ? x.date : new Date(String(x.date)), locale) })}`);
  if (n > items.length && items.length) lines.push(t("mail.news.more", { n: n - items.length }));
  const body = `${t("mail.news.body", { name: m.name, count: n === 1 ? t("mail.news.one") : t("mail.news.many", { n }), list: lines.join("\n"), link })}\n\n${t("footer.trademarks")}`;
  await sendMail(m.email, t("mail.news.subject", { count: n === 1 ? t("mail.news.one") : t("mail.news.many", { n }) }), body, mailHtml(locale, body, link, t("mail.news.button")));
}

/**
 * An office invited to receive an instruction has not joined Meesam (migration 0217; Founder ruling 14 Dec 2026):
 * it is reminded once, with the day the invitation ends.
 */
export interface InviteReminder { invite_id: string; email: string; locale: string; sender: Record<string, string> | null; mark_text: Record<string, string> | null; number: string | null; registry_code: string; note: string | null; ends_at: string | Date }
const inviteMark = (text: Record<string, string> | null, registry: string, number: string | null, locale: Locale): string =>
  `${pickText(text ?? {}, locale) || "—"} (${registry}${number ? ` ${number}` : ""})`;
export async function sendOfficeInviteReminderMail(m: InviteReminder): Promise<void> {
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const from = pickText(m.sender ?? {}, locale) || "—";
  const link = `${appUrl()}/${locale}/create-account/agency?email=${encodeURIComponent(m.email)}`;
  const date = formatDate(m.ends_at instanceof Date ? m.ends_at : new Date(String(m.ends_at)), locale);
  const body = t("mail.officeInviteReminder.body", { from, mark: inviteMark(m.mark_text, m.registry_code, m.number, locale), note: m.note || "—", date, link });
  await sendMail(m.email, t("mail.officeInviteReminder.subject", { from }), body, mailHtml(locale, body, link, t("mail.officeInvite.button")));
}

/** The invitation's time ran out and the office had not joined: the people of the sender's account are told. */
export interface InviteEnded { invite_id: string; email: string; name: string; locale: string; account_id: string; office: string; mark_text: Record<string, string> | null; number: string | null; registry_code: string }
export async function sendOfficeInviteEndedMail(m: InviteEnded): Promise<void> {
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/instructions?for=${m.account_id}`;
  const body = t("mail.officeInviteEnded.body", { name: m.name, office: m.office, mark: inviteMark(m.mark_text, m.registry_code, m.number, locale), link });
  await sendMail(m.email, t("mail.officeInviteEnded.subject", { office: m.office }), body, mailHtml(locale, body, link, t("mail.officeInviteEnded.button")));
}

/** Slow pages (migration 0224): one e-mail to a System Administrator for the pages that took longer than expected. */
export interface SlowPageNotice { email: string; name: string; locale: string; path: string; times: number; worst_ms: number; last_at: string; expected_ms: number }
export async function sendSlowPagesMail(rows: SlowPageNotice[]): Promise<void> {
  const m = rows[0];
  if (!m) return;
  const locale: Locale = m.locale === "ar" ? "ar" : "en";
  const t = translator(locale);
  const secs = (ms: number) => (ms / 1000).toFixed(1);
  const link = `${appUrl()}/${locale}/admin/pages`;
  const lines = rows.map((r) => t("mail.slowPages.line", { path: r.path, times: r.times, worst: secs(r.worst_ms) })).join("\n");
  const body = t("mail.slowPages.body", { name: m.name, expected: secs(m.expected_ms), lines, link });
  await sendMail(m.email, t("mail.slowPages.subject", { n: rows.length }), body, mailHtml(locale, body, link, t("mail.slowPages.button")));
}

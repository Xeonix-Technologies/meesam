import { sql } from "drizzle-orm";
import { withRole } from "@meesam/db";
import { pickText, translator, type Locale, formatDateTime } from "@meesam/i18n";
import { db } from "./db";

/**
 * System mail through Postmark (ruled 14 Nov 2026). Server token in EMAIL_PROVIDER_KEY (sealed),
 * sender in EMAIL_FROM. Without a token (local dev) the message is logged, not sent.
 */
export async function sendMail(to: string, subject: string, text: string, html?: string): Promise<void> {
  // an Arabic subject that opens with a Latin name (an agency, a mark) is marked right-to-left so it is not shown reversed
  if (/[\u0600-\u06FF]/.test(subject) && !/^[\u0600-\u06FF\u200F]/.test(subject)) subject = `\u200F${subject}`;
  const token = process.env.EMAIL_PROVIDER_KEY;
  if (!token) {
    console.log(JSON.stringify({ level: "warn", at: "mail.skipped", message: "mail not sent: EMAIL_PROVIDER_KEY is not set", subject }));
    return;
  }
  // a login whose main address bounces is written to at its confirmed backup address (migration 0196)
  const route = await mailRoute(to);
  const res = await postMail(token, route.to, subject, route.viaBackup ? `${viaBackupLine()}\n\n${text}` : text, route.viaBackup && html ? withBackupLine(html) : html);
  if (res.ok) return;
  const body = await res.text();
  // the e-mail service no longer delivers to this address (it bounced before): mark it, and use the backup if there is one
  if (!route.viaBackup && isInactiveRecipient(res.status, body)) {
    const told = await markBounced(to, "the e-mail service refused the address at sending");
    if (told) {
      const again = await postMail(token, told, subject, `${viaBackupLine()}\n\n${text}`, html ? withBackupLine(html) : html);
      if (again.ok) return;
    }
  }
  console.error(JSON.stringify({ level: "error", at: "mail.failed", message: `mail refused by the e-mail service (${res.status}): ${body.slice(0, 300)}`, status: res.status }));
  throw new Error(`mail provider returned ${res.status}`);
}

function postMail(token: string, to: string, subject: string, text: string, html?: string): Promise<Response> {
  const from = process.env.EMAIL_FROM ?? "Meesam <no-reply@meesam.ae>";
  return fetch("https://api.postmarkapp.com/email", {
    method: "POST",
    headers: { "content-type": "application/json", accept: "application/json", "X-Postmark-Server-Token": token },
    body: JSON.stringify({ From: from, To: to, Subject: subject, TextBody: text, HtmlBody: html ?? textToHtml(text), MessageStream: process.env.EMAIL_STREAM ?? "outbound" }),
  });
}

/** Postmark's answer for an address it has stopped delivering to: HTTP 422 with ErrorCode 406 ("inactive recipient"). */
function isInactiveRecipient(status: number, body: string): boolean {
  if (status !== 422 && status !== 406) return false;
  try { return Number((JSON.parse(body) as { ErrorCode?: number }).ErrorCode) === 406; } catch { return false; }
}

/** Where a message for this address goes (migration 0196). Any failure of the lookup sends to the address itself. */
async function mailRoute(to: string): Promise<{ to: string; viaBackup: boolean }> {
  try {
    const r = (await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT send_to, via_backup FROM core.fn_mail_to(${to})`))) as unknown as Array<{ send_to: string; via_backup: boolean }>;
    return r[0]?.send_to ? { to: r[0].send_to, viaBackup: Boolean(r[0].via_backup) } : { to, viaBackup: false };
  } catch { return { to, viaBackup: false }; }
}

/** Marks a login's main address as not receiving; gives back its confirmed backup address, if it has one. */
async function markBounced(email: string, note: string): Promise<string | null> {
  try {
    const r = (await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT backup FROM core.sp_email_bounced(${email}, now(), ${note}, NULL)`))) as unknown as Array<{ backup: string | null }>;
    return r[0]?.backup ?? null;
  } catch { return null; }
}

/** The line that opens a message sent to a backup address, in both languages (the reader's language is not known here). */
function viaBackupLine(): string {
  return `${translator("en")("mail.viaBackup")}\n${translator("ar")("mail.viaBackup")}`;
}
function withBackupLine(html: string): string {
  const esc = (x: string) => x.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const note = `<p style="background:#fbf3df;border:1px solid #e9d9a8;border-radius:8px;padding:10px 12px;font-size:13px">${esc(translator("en")("mail.viaBackup"))}<br><span dir="rtl">${esc(translator("ar")("mail.viaBackup"))}</span></p>`;
  const at = html.indexOf('line-height:1.6">');
  return at < 0 ? note + html : html.slice(0, at + 17) + note + html.slice(at + 17);
}

function textToHtml(text: string): string {
  const esc = text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const linked = esc.replace(/(https?:\/\/[^\s]+)/g, '<a href="$1">$1</a>');
  return `<pre style="font-family:inherit;white-space:pre-wrap">${linked}</pre>`;
}

/** APP_URL, tolerant of a value pasted as "APP_URL = https://…" or with a trailing slash. */
export function appUrl(): string {
  const raw = process.env.APP_URL ?? "";
  const m = raw.match(/https?:\/\/[^\s'"<>]+/);
  if (!m) return "http://localhost:3000";
  if (m[0] !== raw.trim()) console.warn(JSON.stringify({ level: "warn", at: "config.APP_URL", message: "APP_URL contains extra text; using the URL inside it" }));
  return m[0].replace(/\/+$/, "");
}

/** APP_URL when it is a well-formed link, else null (the caller then takes the origin from the request). A malformed value is logged, never thrown at a visitor. */
export function appUrlOrNull(): string | null {
  if (!process.env.APP_URL) return null;
  const u = appUrl();
  try { new URL("/", u); return u; } catch {
    console.error(JSON.stringify({ level: "error", at: "config.APP_URL", message: "APP_URL is not a valid link; using the request's own address" }));
    return null;
  }
}

export async function sendVerifyMail(to: string, name: string, locale: Locale, token: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/verify-email?token=${encodeURIComponent(token)}`;
  await sendMail(to, t("mail.verify.subject"), t("mail.verify.body", { name, link }), mailHtml(locale, t("mail.verify.body", { name, link }), link, t("mail.verify.button")));
}

/**
 * Sign-up with an address that already has a Meesam login (Founder, 9 Dec 2026): the sign-up page says nothing of it,
 * so a stranger cannot learn who is a customer; the address itself is told, with the way to log in.
 */
export async function sendAccountExistsMail(to: string, locale: Locale): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/login`;
  const forgot = `${appUrl()}/${locale}/forgot-password`;
  const body = t("mail.exists.body", { link, forgot });
  await sendMail(to, t("mail.exists.subject"), body, mailHtml(locale, body, link, t("mail.exists.button")));
}

/**
 * The Contact form (Founder, 11 Dec 2026): the person who wrote is told that the message arrived. The wording is fixed
 * and never repeats the message, so the form cannot be used to send someone else a text of the sender's choosing.
 */
export async function sendContactReceivedMail(to: string, name: string, locale: Locale, topic: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/help`;
  const body = t("mail.contactReceived.body", { name, topic: t(`contact.topics.${topic}`), link });
  await sendMail(to, t("mail.contactReceived.subject"), body, mailHtml(locale, body, link, t("mail.contactReceived.button")));
}

/**
 * A Contact message or a feedback note arrived (Founder, 11 Dec 2026): Meesam's System Administrators are told that
 * one waits, with its kind and topic and the way to Feedback. The writer's name, address and words stay in Meesam.
 */
export async function sendFeedbackNoticeMail(to: string, name: string, locale: Locale, kind: "contact" | "feedback", topic: string | null): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/admin/feedback`;
  const what = kind === "contact" ? t("mail.feedbackNotice.contact", { topic: t(`contact.topics.${topic ?? "other"}`) }) : t("mail.feedbackNotice.feedback");
  const body = t("mail.feedbackNotice.body", { name, what, link });
  await sendMail(to, t("mail.feedbackNotice.subject"), body, mailHtml(locale, body, link, t("mail.feedbackNotice.button")));
}

/**
 * Tells the writer of a feedback note that Meesam received it (Founder ruling 17 Dec 2026): when, the words sent, how many
 * screenshots, and that the form is not a support channel. An acknowledgement, not a reply; signed-in users only (a
 * visitor's Contact form address is typed by hand and not confirmed, so nothing is sent to it).
 */
export async function sendFeedbackReceivedMail(to: string, name: string, locale: Locale, text: string, shots: number): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/dashboard`;
  const body = t("mail.feedbackReceived.body", { name, when: formatDateTime(new Date(), locale), text, shots: shots > 0 ? t("mail.feedbackReceived.shots", { n: shots }) : "" });
  await sendMail(to, t("mail.feedbackReceived.subject"), body, mailHtml(locale, body, link, t("mail.feedbackReceived.button")));
}

/** Tells a System Administrator that an account has confirmed its e-mail and waits under Account verification (migration 0215): the kind of account and a link; the account's details stay in Meesam. */
export async function sendReviewNoticeMail(to: string, name: string, locale: Locale, accountKind: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/admin`;
  const kind = t(accountKind === "agency_office" ? "mail.reviewNotice.agency" : "mail.reviewNotice.owner");
  const body = t("mail.reviewNotice.body", { name, kind, link });
  await sendMail(to, t("mail.reviewNotice.subject"), body, mailHtml(locale, body, link, t("mail.reviewNotice.button")));
}

/** The confirmation link for a backup address (migration 0196): sent to the backup address itself; seven days, single use. */
export async function sendBackupConfirmMail(to: string, locale: Locale, token: string, main: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/confirm-backup?token=${encodeURIComponent(token)}`;
  const body = t("mail.backupConfirm.body", { main, link });
  await sendMail(to, t("mail.backupConfirm.subject"), body, mailHtml(locale, body, link, t("mail.backupConfirm.button")));
}

/** The link that makes a new address the main address of a login (migration 0240): sent to the new address only. */
export async function sendEmailChangeConfirmMail(to: string, locale: Locale, token: string, main: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/confirm-email-change?token=${encodeURIComponent(token)}`;
  const body = t("mail.emailChange.confirmBody", { main, link });
  await sendMail(to, t("mail.emailChange.confirmSubject"), body, mailHtml(locale, body, link, t("mail.emailChange.confirmButton")));
}

/** The old address is told that a change of the login's address was asked for, or was made (migration 0240). It never names the new address. */
export async function sendEmailChangeNoticeMail(to: string, locale: Locale, what: "asked" | "made"): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/login`;
  const body = t(`mail.emailChange.${what}Body`, { link });
  await sendMail(to, t(`mail.emailChange.${what}Subject`), body, mailHtml(locale, body, link, t("nav.login")));
}

export async function sendResetMail(to: string, name: string, locale: Locale, token: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/reset-password?token=${encodeURIComponent(token)}`;
  await sendMail(to, t("mail.reset.subject"), t("mail.reset.body", { name, link }), mailHtml(locale, t("mail.reset.body", { name, link }), link, t("mail.reset.button")));
}

/** Invitation to join a company or agency account as one of its users (link valid 7 days). */
export async function sendInviteMail(to: string, name: string, locale: Locale, token: string, account: string, by: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/accept-invite?token=${encodeURIComponent(token)}`;
  const body = t("mail.invite.body", { name, link, account, by });
  await sendMail(to, t("mail.invite.subject", { account }), body, mailHtml(locale, body, link, t("mail.invite.button")));
}

/** Appointment events told to the other side: requested, accepted, declined, ended, scope. */
export async function sendAppointmentMail(to: string, name: string, locale: Locale, kind: "requested" | "accepted" | "declined" | "ended" | "scope", from: string, path: string, note: string, forAccount: string): Promise<void> {
  const t = translator(locale);
  // "for" names the account the message was sent to, so the page can say so when the browser is signed in to another one
  const link = `${appUrl()}/${locale}/${path}?for=${forAccount}`;
  const body = t(`mail.appointment.${kind}.body`, { name, from, link, note: note || "—" });
  await sendMail(to, t(`mail.appointment.${kind}.subject`, { from }), body, mailHtml(locale, body, link, t("mail.appointment.button")));
}

/** An agency invites an owner who has no Meesam account yet: a link to create one, with the address filled in. */
export async function sendOwnerInviteMail(to: string, locale: Locale, agency: string, note: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/create-account?email=${encodeURIComponent(to)}`;
  const body = t("mail.ownerInvite.body", { agency, link, note: note || "—" });
  await sendMail(to, t("mail.ownerInvite.subject", { agency }), body, mailHtml(locale, body, link, t("mail.ownerInvite.button")));
}

/** An owner invites an agency that has no Meesam account yet (migration 0086): a link to open an agency account with this address. */
export async function sendAgencyInviteMail(to: string, locale: Locale, owner: string, note: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/create-account/agency?email=${encodeURIComponent(to)}`;
  const body = t("mail.agencyInvite.body", { owner, link, note: note || "—" });
  await sendMail(to, t("mail.agencyInvite.subject", { owner }), body, mailHtml(locale, body, link, t("mail.agencyInvite.button")));
}

/** Cross-border instruction events told to the other office: requested, accepted, declined, ended. */
export async function sendInstructionMail(to: string, name: string, locale: Locale, kind: "requested" | "accepted" | "declined" | "ended", from: string, mark: string, note: string, forAccount: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/instructions?for=${forAccount}`;
  const body = t(`mail.instruction.${kind}.body`, { name, from, mark, link, note: note || "—" });
  await sendMail(to, t(`mail.instruction.${kind}.subject`, { from, mark }), body, mailHtml(locale, body, link, t("mail.appointment.button")));
}

/** To the staff: an owner account was verified by an agency's invitation, without review (Founder ruling 19 Nov 2026). */
export async function sendStaffInviteVerifiedMail(to: string, name: string, locale: Locale, owner: Record<string, string>, email: string, agency: Record<string, string>): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/admin`;
  const body = t("mail.staffInviteVerified.body", { name, owner: pickText(owner, locale) || "—", email, agency: pickText(agency, locale) || "—", link });
  await sendMail(to, t("mail.staffInviteVerified.subject", { owner: pickText(owner, locale) || email }), body, mailHtml(locale, body, link, t("mail.appointment.button")));
}

/** An agency office that is not on Meesam is invited to receive an instruction: a link to create an agency account with the address filled in. */
export async function sendOfficeInviteMail(to: string, locale: Locale, from: string, mark: string, note: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/create-account/agency?email=${encodeURIComponent(to)}`;
  const body = t("mail.officeInvite.body", { from, mark, link, note: note || "—" });
  await sendMail(to, t("mail.officeInvite.subject", { from }), body, mailHtml(locale, body, link, t("mail.officeInvite.button")));
}

/** A deadline was assigned to this user by a colleague in the same account. */
export async function sendTimerAssignedMail(to: string, name: string, locale: Locale, by: string, what: string, mark: string, date: string, recordId: string, forAccount: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/records/${recordId}?for=${forAccount}`;
  const body = t("mail.timerAssigned.body", { name, by, what, mark, date, link });
  await sendMail(to, t("mail.timerAssigned.subject", { what, mark }), body, mailHtml(locale, body, link, t("mail.reminder.button")));
}

/** A new message on a record's thread, told to the other side with the text and a link to the thread. */
export async function sendMessageMail(to: string, name: string, locale: Locale, from: string, author: string, mark: string, text: string, recordId: string, forAccount: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/records/${recordId}?tab=messages&for=${forAccount}`;
  const body = t("mail.message.body", { name, from, author, mark: mark || "—", text, link });
  await sendMail(to, t("mail.message.subject", { from, mark: mark || "—" }), body, mailHtml(locale, body, link, t("mail.message.button")));
}

/** Owner pass sent by the agency to its client: the code and a link that opens it (valid 30 days, single use). */
export async function sendPassMail(to: string, locale: Locale, agency: string, mark: string, code: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/pass?code=${encodeURIComponent(code)}`;
  const body = t("mail.pass.body", { agency, mark: mark || "—", code, link });
  await sendMail(to, t("mail.pass.subject", { agency, mark: mark || "—" }), body, mailHtml(locale, body, link, t("mail.pass.button")));
}

/** Tells the agency that the person who opened its pass said the trademark is not theirs (migration 0218). */
export async function sendPassDeclinedMail(to: string, name: string, locale: Locale, mark: string, sentTo: string, recordId: string, forAccount: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/records/${recordId}?tab=agencies&for=${forAccount}`;
  const body = t("mail.passDeclined.body", { name, mark: mark || "—", address: sentTo || "—", link });
  await sendMail(to, t("mail.passDeclined.subject", { mark: mark || "—" }), body, mailHtml(locale, body, link, t("mail.passDeclined.button")));
}

/** Tells the owner that the agency took back a trademark it had handed over by pass. */
export async function sendTakenBackMail(to: string, name: string, locale: Locale, agency: string, mark: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/records`;
  const body = t("mail.takenBack.body", { name, agency, mark: mark || "—", link });
  await sendMail(to, t("mail.takenBack.subject", { agency, mark: mark || "—" }), body, mailHtml(locale, body, link, t("mail.appointment.button")));
}

/** The sign-in code of two-factor sign-in (valid 15 minutes, single use). */
export async function sendLoginCodeMail(to: string, locale: Locale, code: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/login/verify`;
  const body = t("mail.loginCode.body", { code, link });
  await sendMail(to, t("mail.loginCode.subject", { code }), body, mailHtml(locale, body, link, t("mail.loginCode.button")));
}

/** Tells an account's users the outcome of the verification review. */
export async function sendReviewMail(to: string, name: string, locale: Locale, approved: boolean, note: string): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/login`;
  const key = approved ? "mail.verified" : "mail.rejected";
  const body = t(`${key}.body`, { name, link, note: note || "—" });
  await sendMail(to, t(`${key}.subject`), body, mailHtml(locale, body, link, t(`${key}.button`)));
}

/**
 * A correction of what a certificate says that the checks did not bear out (migrations 0113, 0114): to the person who
 * entered it, and to Meesam's System Administrators for their record (they open and settle nothing).
 */
export async function sendCorrectionMail(to: string, name: string, locale: Locale, kind: "held" | "heldStaff",
                                         p: { mark: string; field: string; value: string; note: string; path: string }): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/${p.path}`;
  const body = t(`mail.correction.${kind}.body`, { name, mark: p.mark || "—", field: t(`record.certConfirm.fields.${p.field}`), value: p.value, note: p.note || "—", link });
  await sendMail(to, t(`mail.correction.${kind}.subject`, { mark: p.mark || "—" }), body, mailHtml(locale, body, link, t("mail.correction.button")));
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

/** A System Administrator's invitation to open an account while sign-up is closed (migration 0245): the link opens the sign-up pages for this address only. */
export async function sendSignupInviteMail(to: string, locale: Locale, token: string, days: number): Promise<void> {
  const t = translator(locale);
  const link = `${appUrl()}/${locale}/create-account?invite=${encodeURIComponent(token)}`;
  const body = t("mail.signupInvite.body", { link, days: String(days) });
  await sendMail(to, t("mail.signupInvite.subject"), body, mailHtml(locale, body, link, t("mail.signupInvite.button")));
}

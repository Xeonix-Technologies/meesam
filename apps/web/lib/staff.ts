import { sql } from "drizzle-orm";
import { withRole } from "@meesam/db";
import type { I18nText } from "@meesam/db";
import { db } from "./db";
import type { Session } from "./session";

/**
 * Staff roles (Staff Services and Pages v0.1, Section 2): system_admin, watch_lead, publication_reviewer.
 * Staff use a separate staff login: a user of the internal staff account, invited from System Admin → Staff
 * (migration 0025). The first one of an environment comes from SYSTEM_ADMIN_EMAILS (see bootstrapStaffAdmin).
 */
export type StaffRole = "system_admin" | "watch_lead" | "publication_reviewer";
const rows = <T = Record<string, unknown>>(r: unknown) => r as unknown as T[];

export const STAFF_ROLES: StaffRole[] = ["system_admin", "watch_lead", "publication_reviewer"];
const listedAdmins = () => (process.env.SYSTEM_ADMIN_EMAILS ?? "").split(",").map((x) => x.trim().toLowerCase()).filter(Boolean);

/** The staff roles of the signed-in user. Roles are given inside the System Admin (or by the bootstrap below), never claimed here. */
export async function staffRoles(s: Session): Promise<StaffRole[]> {
  return rows<{ roles: StaffRole[] }>(await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT platform.fn_staff_roles(${s.userId}::uuid) AS roles`)))[0]?.roles ?? [];
}

/** Whether the address is named as a first System Administrator of this environment (SYSTEM_ADMIN_EMAILS). */
export const isListedAdmin = (email: string): boolean => listedAdmins().includes(email.toLowerCase());

/**
 * First System Administrator of an environment (Founder ruling 18 Nov 2026: a separate staff login). An address
 * named in SYSTEM_ADMIN_EMAILS that has no login yet gets a staff login, invited by e-mail, when a password
 * reset is asked for that address: only someone who controls the mailbox can complete it. Returns the new
 * user id, or null when the address is not listed or already has a login.
 */
export async function bootstrapStaffAdmin(email: string): Promise<string | null> {
  if (!listedAdmins().includes(email.toLowerCase())) return null;
  try {
    const r = rows<{ id: string }>(await withRole(db(), "meesam_admin", (tx) => tx.execute(sql`SELECT platform.fn_staff_invite(${email}::citext, ${email.split("@")[0] ?? "Admin"}, 'system_admin', NULL) AS id`)));
    return r[0]?.id ?? null;
  } catch (e) {
    // usually "the address already has a login"; any other reason must be seen, not swallowed
    const err = e as { code?: string; cause?: { code?: string; message?: string }; message?: string };
    console.error(JSON.stringify({ level: "error", at: "staff.bootstrap", message: `first administrator not created: ${(err.cause?.message ?? err.message ?? "").slice(0, 160)}`, code: err.cause?.code ?? err.code ?? null }));
    return null;
  }
}

export interface StaffMember { id: string; email: string; name: string; status: string; last_login_at: string | null; totp: boolean; roles: StaffRole[]; separate_login: boolean; account_name: I18nText }
export async function listStaff(): Promise<StaffMember[]> {
  return rows<StaffMember>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT * FROM platform.v_staff ORDER BY separate_login DESC, created_at`)));
}
export async function inviteStaff(by: Session, email: string, name: string, role: StaffRole): Promise<string> {
  return rows<{ id: string }>(await withRole(db(), "meesam_admin", (tx) => tx.execute(sql`SELECT platform.fn_staff_invite(${email}::citext, ${name}, ${role}, ${by.userId}::uuid) AS id`)))[0]!.id;
}
/** Gives or takes one role of a staff member (a person may hold several; the last role and the last System Administrator stay). */
export const setStaffRole = (by: Session, userId: string, role: StaffRole, on: boolean) =>
  withRole(db(), "meesam_admin", (tx) => tx.execute(sql`SELECT platform.fn_staff_role_set(${userId}::uuid, ${role}, ${on}, ${by.userId}::uuid)`));

export const removeStaff = (userId: string) => withRole(db(), "meesam_admin", (tx) => tx.execute(sql`SELECT platform.fn_staff_remove(${userId}::uuid)`));

export interface AdminAccount {
  id: string; kind: string; name: I18nText; country: string; city: string | null; registration_ref: string | null; licence_no: string | null;
  contact: Record<string, string> | null; verification_status: string; verified_at: string | null; review_note: string | null; created_at: string;
  users: Array<{ id: string; name: string; email: string; role: string; status: string }> | null;
  licences: Array<{ registry: string; ref: string; verified_at: string | null }> | null; records: number;
}

export async function listAdminAccounts(): Promise<AdminAccount[]> {
  return rows<AdminAccount>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`
    SELECT * FROM platform.v_admin_account ORDER BY (verification_status = 'pending_review') DESC, created_at DESC LIMIT 500`)));
}

/** Approves or rejects an account (item 4.2: verification before activation). Returns the users to notify. */
export async function reviewAccount(by: Session, accountId: string, approve: boolean, note: string): Promise<Array<{ email: string; name: string; locale: string }>> {
  return withRole(db(), "meesam_staff", async (tx) => {
    await tx.execute(sql`CALL core.sp_review_account(${accountId}::uuid, ${approve}, 'staff', ${by.userId}::uuid, ${note || null})`);
    return rows<{ email: string; name: string; locale: string }>(await tx.execute(sql`SELECT email, name, locale FROM core.app_user WHERE account_id = ${accountId}::uuid AND status = 'active'`));
  });
}

/**
 * Sends the queued notices to the staff (migration 0028: an owner verified by an agency's invitation, no review needed).
 * Called after the actions that can queue one; a failure is logged and never undoes the action.
 */
export async function flushStaffNotices(): Promise<void> {
  try {
    const list = rows<{ email: string; name: string; locale: string; kind: string; payload: { owner?: Record<string, string>; email?: string; agency?: Record<string, string>; kind?: string } }>(
      await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT email::text AS email, name, locale, kind, payload FROM platform.fn_staff_notices_take()`)));
    const { sendStaffInviteVerifiedMail } = await import("./mail");
    await Promise.allSettled(list.map((n) => sendStaffInviteVerifiedMail(n.email, n.name, n.locale === "ar" ? "ar" : "en", n.payload.owner ?? {}, n.payload.email ?? "", n.payload.agency ?? {})));
  } catch (e) { console.error(JSON.stringify({ level: "error", at: "staff.notices", message: (e as Error).message })); }
}

/**
 * Sends the e-mail that tells an owner an agency's invitation is now a request in their account (migration 0029;
 * the inviting office can switch it off). Returns the appointments mailed. A failure is logged, never thrown.
 */
export async function flushInviteRequestMails(): Promise<string[]> {
  try {
    const list = rows<{ email: string; name: string; locale: string; account_id: string; appointment_id: string; agency: Record<string, string> | null; note: string | null }>(
      await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT email::text AS email, name, locale, account_id, appointment_id, agency, note FROM platform.fn_invite_request_mails_take()`)));
    const { sendAppointmentMail } = await import("./mail");
    const { pickText } = await import("@meesam/i18n");
    await Promise.allSettled(list.map((n) => { const l = n.locale === "ar" ? "ar" : "en";
      return sendAppointmentMail(n.email, n.name, l, "requested", pickText(n.agency ?? {}, l), "agencies", n.note ?? "", n.account_id); }));
    return [...new Set(list.map((n) => n.appointment_id))];
  } catch (e) { console.error(JSON.stringify({ level: "error", at: "staff.inviteMails", message: (e as Error).message })); return []; }
}

/** Tells a newly verified agency office by e-mail that an instruction it was invited for is waiting in its account (0034). */
export async function flushInstructionInviteMails(): Promise<void> {
  try {
    const list = rows<{ email: string; name: string; locale: string; account_id: string; sender: Record<string, string> | null; mark_text: Record<string, string> | null; number: string | null; registry_code: string; note: string | null }>(
      await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT email::text AS email, name, locale, account_id, sender, mark_text, number, registry_code, note FROM platform.fn_instruction_invite_mails_take()`)));
    const { sendInstructionMail } = await import("./mail");
    const { pickText } = await import("@meesam/i18n");
    await Promise.allSettled(list.map((n) => { const l = n.locale === "ar" ? "ar" : "en";
      return sendInstructionMail(n.email, n.name, l, "requested", pickText(n.sender ?? {}, l), `${pickText(n.mark_text ?? {}, l) || n.number || "—"} (${n.registry_code})`, n.note ?? "", n.account_id); }));
  } catch (e) { console.error(JSON.stringify({ level: "error", at: "staff.instructionInviteMails", message: (e as Error).message })); }
}

/** Second copy of the database (plan item A7; migration 0062): the runs the worker recorded, newest first. */
export interface BackupRun {
  id: string; started_at: string; finished_at: string | null; ok: boolean | null; trigger: string; requested_by_name: string | null;
  bytes: string | null; entries: number | null; restore_ok: boolean | null; restore: { seconds?: number; error?: string; mismatch?: boolean; counts?: { restored?: { tables?: number } } } | null; error: string | null; deleted_at: string | null;
}
export async function listBackups(): Promise<BackupRun[]> {
  return rows<BackupRun>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`
    SELECT b.id, b.started_at, b.finished_at,
           -- a run with no outcome after two hours was interrupted (the worker restarted in the middle)
           CASE WHEN b.ok IS NULL AND b.started_at < now() - interval '2 hours' THEN false ELSE b.ok END AS ok, b.trigger, (SELECT u.name FROM core.app_user u WHERE u.id = b.requested_by) AS requested_by_name,
           b.bytes::text, b.entries, b.restore_ok, b.restore,
           CASE WHEN b.ok IS NULL AND b.started_at < now() - interval '2 hours' THEN 'Interrupted before it finished' ELSE b.error END AS error, b.deleted_at
      FROM platform.backup_run b ORDER BY b.started_at DESC LIMIT 60`)));
}
export interface FillingRun {
  id: string; mode: "rehearsal" | "run"; started_at: string; finished_at: string | null; ok: boolean | null; error: string | null; requested_by_name: string | null;
  report: { tables?: Array<{ table: string; read: number; added: number; already_here_or_left_out: number; changed: string[]; files: string[] }>; files?: { named: number; copied: number; here: number; missing: number }; notes?: string[] } | null;
}
/** The filling of production from staging: its rehearsals and its run (migration 0249). */
export async function listFillingRuns(): Promise<FillingRun[]> {
  return rows<FillingRun>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`
    SELECT f.id, f.mode, f.started_at, f.finished_at,
           CASE WHEN f.ok IS NULL AND f.started_at < now() - interval '6 hours' THEN false ELSE f.ok END AS ok,
           CASE WHEN f.ok IS NULL AND f.started_at < now() - interval '6 hours' THEN 'Interrupted before it finished' ELSE f.error END AS error,
           (SELECT u.name FROM core.app_user u WHERE u.id = f.requested_by) AS requested_by_name, f.report
      FROM platform.filling_run f ORDER BY f.started_at DESC LIMIT 20`)));
}
/** A system administrator asks for a rehearsal or for the filling itself; the database checks the role and the order. */
export const requestFilling = (by: Session, mode: "rehearsal" | "run") =>
  withRole(db(), "meesam_staff", async (tx) => {
    await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
    await tx.execute(sql`SELECT platform.fn_fill_request(${mode})`);
  });
/** A system administrator asks for a copy now, with or without a restore test; the database checks the role. */
export const requestBackup = (by: Session, restoreTest: boolean) =>
  withRole(db(), "meesam_staff", async (tx) => {
    await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
    await tx.execute(sql`SELECT platform.fn_backup_request(${restoreTest})`);
  });

/** Feedback written by signed-in users (ruling R11; migration 0077), newest first. */
export interface FeedbackItem { id: string; created_at: string; body: string; page: string | null; user_name: string | null; account_name: I18nText | null;
  /** 'contact': a message from the public Contact form (0163), with its topic and the visitor's name and address */ kind: "feedback" | "contact"; topic: string | null; contact_name: string | null; contact_email: string | null;
  /** how many screenshots came with the note (migration 0199) */ shots: number;
  /** how staff handle it (migration 0234): a message nobody has touched is new */ state: "new" | "handling" | "done"; sort: "fault" | "wish" | "question" | "praise" | null; handler_name: string | null; staff_note: string | null }
export async function listFeedback(): Promise<FeedbackItem[]> {
  return rows<FeedbackItem>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`
    SELECT f.id, f.created_at, f.body, f.page, f.kind, f.topic, f.contact_name, f.contact_email, jsonb_array_length(f.attachments) AS shots, (SELECT u.name FROM core.app_user u WHERE u.id = f.user_id) AS user_name,
           COALESCE(h.state, 'new') AS state, h.sort, h.staff_note, (SELECT u.name FROM core.app_user u WHERE u.id = h.handler_user_id) AS handler_name,
           (SELECT a.name FROM core.account a WHERE a.id = f.account_id) AS account_name
      FROM platform.feedback f LEFT JOIN platform.feedback_handling h ON h.feedback_id = f.id ORDER BY f.created_at DESC LIMIT 500`)));
}

/** A System Administrator sets a message's state, kind and private note (migration 0234); the database checks the role. */
export async function handleFeedback(by: Session, id: string, state: string, sort: string, note: string): Promise<void> {
  await withRole(db(), "meesam_staff", async (tx) => {
    await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
    await tx.execute(sql`SELECT platform.fn_feedback_handle(${id}::uuid, ${state}, ${sort}, ${note})`);
  });
}

/** How many messages arrived since this login last opened System Admin, Feedback (migration 0223). */
export async function feedbackNewCount(userId: string): Promise<number> {
  return Number(rows<{ n: number }>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT platform.fn_feedback_new_count(${userId}::uuid) AS n`)))[0]?.n ?? 0);
}
/** Opening the page: the time of the visit before this one (null at a first visit); this visit is recorded. */
export async function feedbackSeen(userId: string): Promise<string | null> {
  return rows<{ t: string | null }>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT platform.fn_feedback_seen(${userId}::uuid) AS t`)))[0]?.t ?? null;
}

/** One screenshot of a feedback note, by its place in the note (1 to 3). The place is cast to a number: sent as text it is read as a key's name and finds nothing. */
export async function feedbackAttachment(id: string, n: number): Promise<{ key: string; type: string } | null> {
  const r = rows<{ a: { key?: string; type?: string } | null }>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT attachments -> (${n - 1})::int AS a FROM platform.feedback WHERE id = ${id}::uuid`)))[0]?.a;
  return r?.key && r.type && /^image\/(png|jpeg|webp)$/.test(r.type) ? { key: r.key, type: r.type } : null;
}

/**
 * System Admin → Certificates (migrations 0113, 0114; Founder ruling 29 Nov 2026): the record of corrections that the
 * certificate or the publication did not bear out, with how many the same user has. A record only: staff open
 * nothing and settle nothing.
 */
export interface UnborneCorrection { id: string; created_at: string; account: I18nText; user_name: string; user_email: string; by_user: number; registry_code: string; number: string | null; mark_text: I18nText | null; field: string;
  certificate_value: string | null; corrected_value: string; certificate_check: string | null; certificate_passage: string | null; published_check: string | null; published_value: string | null; state: string }
export async function listUnborneCorrections(): Promise<UnborneCorrection[]> {
  return rows<UnborneCorrection>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT * FROM platform.fn_certificate_corrections()`)));
}
/** What the certificate reader used, by month and model (for the cost report). */
export interface ReaderUsage { month: string; readings: number; checks: number; input_tokens: number; output_tokens: number; model: string | null }
export async function readerUsage(): Promise<ReaderUsage[]> {
  return rows<ReaderUsage>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT month::text, readings, checks, input_tokens::float8 AS input_tokens, output_tokens::float8 AS output_tokens, model FROM platform.fn_certificate_reader_usage()`)));
}

/** System Admin → Accounts: the logins whose main e-mail address does not receive, and whether a backup took over (migration 0196). */
export interface BouncingLogin { account_name: Record<string, string>; user_name: string; email: string; bounced_at: string; note: string | null; has_backup: boolean }
export async function listBouncing(): Promise<BouncingLogin[]> {
  try {
    return rows<BouncingLogin>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT * FROM platform.fn_staff_bouncing()`)));
  } catch (e) {
    console.error(JSON.stringify({ level: "error", at: "staff.bouncing", message: (e as Error).message }));
    return [];
  }
}

/** Slow pages (migration 0224): each page that took longer than expected in the last days. */
export interface SlowPage { path: string; times: number; worst_ms: number; usual_ms: number; opened: number; last_at: string }
export async function listSlowPages(days: number): Promise<SlowPage[]> {
  return rows<SlowPage>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT path, times, worst_ms, usual_ms, opened, last_at FROM platform.fn_page_slow_list(${days}::int)`)));
}
/** The time a page may take before it counts as slow (configuration, 0224); 3 seconds when it cannot be read. */
export async function pageExpectedMs(): Promise<number> {
  try {
    return Number(rows<{ n: number }>(await withRole(db(), "meesam_app", (tx) => tx.execute(sql`SELECT platform.fn_page_expected_ms() AS n`)))[0]?.n ?? 3000);
  } catch { return 3000; }
}

/** Invitations to open an account while sign-up is closed (migration 0245; Founder, 21 Dec 2026). System Administrators only; the database checks it again. */
export interface SignupInvite { id: string; email: string; by_name: string; created_at: string; expires_at: string; state: "waiting" | "used" | "withdrawn" | "expired" }
export async function listSignupInvites(): Promise<SignupInvite[]> {
  try { return rows<SignupInvite>(await withRole(db(), "meesam_staff", (tx) => tx.execute(sql`SELECT id, email, by_name, created_at::text, expires_at::text, state FROM platform.fn_signup_invites()`))); }
  catch (e) { console.error(JSON.stringify({ level: "error", at: "staff.signupInvites", message: (e as Error).message })); return []; }
}
export const createSignupInvite = (by: Session, email: string, tokenHash: Buffer, days: number) => withRole(db(), "meesam_staff", async (tx) => {
  await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
  await tx.execute(sql`SELECT platform.fn_signup_invite_create(${email}, ${tokenHash}, ${days}::int)`);
});
export const withdrawSignupInvite = (by: Session, id: string) => withRole(db(), "meesam_staff", async (tx) => {
  await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
  await tx.execute(sql`SELECT platform.fn_signup_invite_withdraw(${id}::uuid)`);
});

/** An account a System Administrator closed, still inside the days in which it can be reopened (migration 0247). Names and counts only. */
export type ClosedAccount = { account_id: string; name: I18nText; kind: string; closed_at: string; closed_by: string; by_name: string | null; reason: string | null; marks: number; reopen_until: string };
export async function listClosedAccounts(by: Session): Promise<ClosedAccount[]> {
  try {
    return await withRole(db(), "meesam_staff", async (tx) => {
      await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
      return rows<ClosedAccount>(await tx.execute(sql`SELECT account_id, name, kind, closed_at::text, closed_by, by_name, reason, marks, reopen_until::text FROM platform.fn_staff_accounts_closed()`));
    });
  } catch (e) { console.error(JSON.stringify({ level: "error", at: "staff.closedAccounts", message: (e as Error).message })); return []; }
}
export const closeAccount = (by: Session, accountId: string, reason: string) => withRole(db(), "meesam_staff", async (tx) => {
  await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
  await tx.execute(sql`SELECT platform.fn_staff_account_close(${accountId}::uuid, ${reason})`);
});
/** Reopens a closed account; answers how many of its trademarks stayed out because their number is now active elsewhere. */
export const reopenAccount = (by: Session, accountId: string): Promise<number> => withRole(db(), "meesam_staff", async (tx) => {
  await tx.execute(sql`SELECT set_config('meesam.user_id', ${by.userId}, true)`);
  const r = rows<{ n: number }>(await tx.execute(sql`SELECT platform.fn_staff_account_reopen(${accountId}::uuid) AS n`));
  return Number(r[0]?.n ?? 0);
});

import http from "node:http";
import os from "node:os";
import path from "node:path";
import { sql } from "drizzle-orm";
import { createDb, migrate, withRole, type Db, type Job } from "@meesam/db";
import { sendSlowPagesMail, type SlowPageNotice, mailConfigured, sendDigestMail, sendManualReminderMail, sendAlertMail, sendNewsMail, type NewsMail, type AlertMail, sendReminderMail, type DigestRow, type ManualReminder, type ReminderMail, listInactiveBounces, sendBackupTakesOverMail, setMailRouter, sendOfficeInviteReminderMail, sendOfficeInviteEndedMail, type InviteReminder, type InviteEnded } from "./mail.js";
import { runWatchFetch } from "./watch/fetch.js";
import { runBackup } from "./backup.js";
import { runFill } from "./fill.js";
import { runReadTest } from "./watch/read.js";
import { runMarkPages, runReadRun } from "./watch/read-run.js";
import { runMarkPictures } from "./watch/mark-pictures.js";
import { runMarkEmbed } from "./watch/mark-embed.js";
import { runRecordEmbed } from "./watch/record-embed.js";
import { runLogoRun } from "./watch/logo-words.js";
import { runBenchImport, runBenchRun } from "./watch/bench.js";
import { runMeaningRun } from "./watch/meaning.js";
import { runBenchPictures } from "./watch/bench-pictures.js";
import { runBenchNames } from "./watch/bench-names.js";
import { runBenchMeaning } from "./watch/bench-meaning.js";
import { runTranslate } from "./watch/translate.js";

/**
 * Meesam worker — job-table runner (Data Architecture 14.11, Ruled).
 * Jobs are claimed with platform.claim_jobs() (SELECT … FOR UPDATE SKIP LOCKED) as meesam_worker.
 * Handlers register by kind; Step 3 adds them: timers and notifications (3.6), pricing batches (3.7),
 * watch fetch → extract → verify → compare → alert (3.8), prospects (3.9).
 */
type Handler = (db: Db, job: Job) => Promise<void>;

const handlers: Record<string, Handler> = {
  // Compare and alert (plan item A4; migration 0069): a verified published mark against the watched trademarks of its
  // registry; a new or changed trademark against what is already published; a registry again when its re-use entry allows showing.
  "watch.compare": async (db, job) => {
    const p = job.payload as { registry_id?: string; publication_date?: string; mark_id?: string };
    await db.execute(sql`SELECT watch.fn_compare(${String(p.registry_id)}::uuid, ${String(p.publication_date)}::date, ${String(p.mark_id)}::uuid)`);
  },
  "watch.compare_record": async (db, job) => {
    await db.execute(sql`SELECT watch.fn_compare_record(${String((job.payload as { record_id?: string }).record_id)}::uuid)`);
  },
  // a whole issue against the watched trademarks of its registry: one job, not one per mark (migration 0082)
  "watch.compare_issue": async (db, job) => {
    await db.execute(sql`SELECT watch.fn_compare_issue(${String((job.payload as { issue_id?: string }).issue_id)}::uuid)`);
    // an alert nobody has acted on whose match is now only Low (a rule changed) is withdrawn (migration 0083)
    await db.execute(sql`SELECT watch.fn_alerts_settle()`);
  },
  "watch.compare_registry": async (db, job) => {
    await db.execute(sql`SELECT watch.fn_compare_registry(${String((job.payload as { registry_id?: string }).registry_id)}::uuid)`);
  },
  // E-mails about alerts: new ones once, then reminders while an alert is still new and its deadline is near (PRD Section 8.2).
  "watch.alert_mail": async (db) => {
    if (!mailConfigured()) return;
    const due = (await db.execute(sql`SELECT * FROM watch.fn_alert_mails_take()`)) as unknown as AlertMail[];
    let bad = 0;
    for (const m of due) {
      try { await sendAlertMail(m); } catch (err) { bad += 1; log("error", "watch.alert.mail", { account: m.account_id, message: cause(err) }); }
    }
    if (due.length) log("info", "watch.alert.mails", { sent: due.length - bad, failed: bad });
  },
  // E-mails about what a bulletin said of the account's own trademarks (Founder ruling 29 Nov 2026; migration 0116): once, as soon as a part is read.
  "watch.news_mail": async (db) => {
    if (!mailConfigured()) return;
    const due = (await db.execute(sql`SELECT * FROM watch.fn_news_mails_take()`)) as unknown as NewsMail[];
    let bad = 0;
    for (const m of due) {
      try { await sendNewsMail(m); } catch (err) { bad += 1; log("error", "watch.news.mail", { account: m.account_id, message: cause(err) }); }
    }
    if (due.length) log("info", "watch.news.mails", { sent: due.length - bad, failed: bad });
  },
  // Bounced addresses (migration 0196; Founder rulings 11 Dec 2026): the e-mail service is asked which addresses it has
  // stopped delivering to; each is kept once, the login's main address is marked, and its confirmed backup is told.
  "mail.bounces": async (db) => {
    if (!mailConfigured()) return;
    const since = new Date(Date.now() - 3 * 24 * 60 * 60 * 1000).toISOString().slice(0, 10);
    const list = await listInactiveBounces(since);
    let marked = 0;
    for (const b of list) {
      const detail = (b.Details ?? b.Description ?? b.Type ?? "").slice(0, 300);
      const fresh = (await db.execute(sql`INSERT INTO platform.mail_bounce (bounce_id, email, kind, bounced_at, detail) VALUES (${b.ID}, ${b.Email}, ${b.Type}, ${b.BouncedAt}::timestamptz, ${detail}) ON CONFLICT (bounce_id) DO NOTHING RETURNING bounce_id`)) as unknown as unknown[];
      if (!fresh.length) continue;
      const told = (await db.execute(sql`SELECT name, locale, backup FROM core.sp_email_bounced(${b.Email}, ${b.BouncedAt}::timestamptz, ${detail}, ${b.ID})`)) as unknown as Array<{ name: string; locale: string; backup: string }>;
      marked += 1;
      for (const u of told) {
        try { await sendBackupTakesOverMail({ backup: u.backup, name: u.name, locale: u.locale, main: b.Email, subject: b.Subject ?? null }); } catch (err) { log("error", "mail.bounces.notice", { message: cause(err) }); }
      }
    }
    if (marked) log("info", "mail.bounces", { seen: list.length, fresh: marked });
  },
  // An account whose e-mail was not confirmed while its link was good is removed; its address can sign up again
  // (migration 0201; Founder ruling 12 Dec 2026).
  "accounts.unconfirmed": async (db) => {
    const r = (await db.execute(sql`SELECT core.fn_sweep_unconfirmed_accounts() AS n`)) as unknown as Array<{ n: number }>;
    if (Number(r[0]?.n) > 0) log("info", "accounts.unconfirmed", { removed: Number(r[0]!.n) });
  },
  // An office invited to receive an instruction and not on Meesam (migration 0217; Founder ruling 14 Dec 2026): reminded
  // once on the working day the rule gives, and the invitation ended when its time runs out, the sender's account told.
  "instructions.invites": async (db) => {
    if (!mailConfigured()) return;
    const due = (await db.execute(sql`SELECT * FROM core.fn_instruction_invite_reminders_take()`)) as unknown as InviteReminder[];
    const ended = (await db.execute(sql`SELECT * FROM core.fn_instruction_invites_end_take()`)) as unknown as InviteEnded[];
    let bad = 0;
    for (const m of due) {
      try { await sendOfficeInviteReminderMail(m); } catch (err) { bad += 1; log("error", "instructions.invites.reminder", { invite: m.invite_id, message: cause(err) }); }
    }
    for (const m of ended) {
      try { await sendOfficeInviteEndedMail(m); } catch (err) { bad += 1; log("error", "instructions.invites.ended", { invite: m.invite_id, message: cause(err) }); }
    }
    if (due.length || ended.length) log("info", "instructions.invites", { reminded: due.length, ended: new Set(ended.map((e) => e.invite_id)).size, failed: bad });
  },
  // Slow pages (migration 0224; Founder, 16 Dec 2026): the System Administrators are told of the pages that took
  // longer than expected, one e-mail each with every such page, and a page is told of once within the rule's gap.
  "pages.slow": async (db) => {
    if (!mailConfigured()) return;
    const rows = (await db.execute(sql`SELECT * FROM platform.fn_page_slow_notices_take()`)) as unknown as SlowPageNotice[];
    if (!rows.length) return;
    const by = new Map<string, SlowPageNotice[]>();
    for (const r of rows) by.set(r.email, [...(by.get(r.email) ?? []), r]);
    let bad = 0;
    for (const [, mine] of by) {
      try { await sendSlowPagesMail(mine); } catch (err) { bad += 1; log("error", "pages.slow.mail", { message: cause(err) }); }
    }
    log("info", "pages.slow", { pages: new Set(rows.map((r) => r.path)).size, told: by.size, failed: bad });
  },
  // Figures (migration 0227): the narrow copy the console's Figures page counts from is made anew when the published
  // marks have changed since it was made, or once a day; otherwise the call does nothing.
  "figures.refresh": async (db) => {
    const r = (await db.execute(sql`SELECT watch.fn_figures_refresh() AS made`)) as unknown as { made: boolean }[];
    if (r[0]?.made) log("info", "figures.refresh", { made: true });
  },
  // Nightly housekeeping: partitions ahead, stale running jobs back to the queue.
  "platform.housekeeping": async (db) => {
    await db.execute(sql`SELECT platform.ensure_month_partitions('platform', 'audit_event', 12)`);
    await db.execute(sql`SELECT platform.ensure_month_partitions('platform', 'telemetry_event', 3)`);
    await db.execute(sql`SELECT platform.ensure_year_partitions('watch', 'candidate', 1)`);
    await db.execute(sql`SELECT platform.fn_rate_cleanup()`);
    await db.execute(sql`SELECT watch.ensure_published_mark_partitions(id, 1) FROM registry.registry`);
    await db.execute(sql`SELECT platform.requeue_stale_jobs(interval '30 minutes')`);
    await db.execute(sql`SELECT core.fn_sweep_intake_drafts(interval '30 days')`);
  },
  // Deadline reminders (System Description 4.11): work out the reminder points that fell due, then send their e-mails.
  // Both steps are idempotent; a point is notified once however often this runs.
  "notifications.reminders": async (db) => {
    const made = (await db.execute(sql`SELECT core.fn_reminders_materialise() AS n`)) as unknown as Array<{ n: number }>;
    // escalation (4.11): a hard deadline nobody in an account acknowledged is re-sent marked "unacknowledged" at 7 and 3 days
    const esc = (await db.execute(sql`SELECT core.fn_reminders_escalate() AS n`)) as unknown as Array<{ n: number }>;
    let sent = 0;
    let bad = 0;
    if (!mailConfigured()) {
      // without the mail token the reminders stay queued, so nothing is lost when it is set later
      log("info", "reminders.mail", { message: "EMAIL_PROVIDER_KEY not set on the worker; reminder e-mails stay queued", written: Number(made[0]?.n ?? 0) });
      return;
    }
    for (let round = 0; round < 8; round++) {
      const batchRows = (await db.execute(sql`SELECT * FROM platform.fn_reminder_mails_take(25)`)) as unknown as ReminderMail[];
      if (batchRows.length === 0) break;
      for (const m of batchRows) {
        try {
          await sendReminderMail(m);
          sent += 1;
        } catch (err) {
          bad += 1;
          await db.execute(sql`SELECT platform.fn_notification_failed(${m.id}::uuid, ${cause(err)})`);
        }
      }
    }
    // The daily summary (4.11): once a day after DIGEST_HOUR_UTC (default 04:00 UTC, 08:00 in the Gulf), one e-mail per user
    // with the Important reminders they chose to receive there and the trademarks the other side changed.
    const hour = Number(process.env.DIGEST_HOUR_UTC ?? 4);
    const digest = (await db.execute(sql`SELECT * FROM platform.fn_digest_take(now(), ${hour}::int)`)) as unknown as DigestRow[];
    const perUser = new Map<string, DigestRow[]>();
    for (const r of digest) perUser.set(r.user_id, [...(perUser.get(r.user_id) ?? []), r]);
    let summaries = 0;
    for (const list of perUser.values()) {
      try {
        await sendDigestMail(list);
        summaries += 1;
      } catch (err) {
        bad += 1;
        log("error", "digest.mail", { user: list[0]?.user_id, message: cause(err) });
      }
    }
    log("info", "reminders.run", { written: Number(made[0]?.n ?? 0), escalated: Number(esc[0]?.n ?? 0), sent, summaries, failed: bad });
  },
};

/**
 * Jobs that talk to the outside world for minutes (downloads). They get the connection, not a transaction, and
 * make their own short transactions, so nothing is held open and a failure leaves its record behind.
 */
const longHandlers: Record<string, Handler> = {
  // Watch, stage 1: poll the publication sources that are due and fetch new issues (MSM-PRD-02 Section 4).
  "watch.fetch": async (conn) => {
    await runWatchFetch(conn, log);
    // sources collected by hand for now (temporary ruling of 19 Nov 2026): remind the watch operations lead when an issue is due
    if (!mailConfigured()) return;
    const due = (await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT * FROM watch.fn_manual_reminders_take()`))) as unknown as ManualReminder[];
    for (const m of due) {
      try { await sendManualReminderMail(m); } catch (err) { log("error", "watch.manual.mail", { registry: m.registry_code, message: cause(err) }); }
    }
    if (due.length) log("info", "watch.manual.reminders", { sent: due.length });
  },
  // Second copy of the database each night, in another company's storage (plan item A7): the job looks every
  // half hour and copies only when one is due; a system administrator can also ask for one now.
  "platform.backup": (conn, job) => runBackup(conn, job, log),
  // the one-time filling of production from staging (Founder rulings 22 and 23 Dec 2026; migration 0249): started by a System Administrator only
  "platform.fill": (conn, job) => runFill(conn, job, log),
  // Reading test (plan item A1, first step): a few pages of a stored issue through the AI reader, for the lead to look at.
  "watch.read_test": (conn, job) => runReadTest(conn, job, log),
  // Reading a whole issue (plan item A1): in slices of a few minutes, each queuing the next; marks are stored waiting for verification.
  "watch.read_run": (conn, job) => runReadRun(conn, job, log),
  // For the reviewer's queue (plan item A2): the page(s) of each mark read are cut out of the issue and kept beside it.
  "watch.mark_pages": (conn, job) => runMarkPages(conn, job, log),
  // The picture of each mark read by labels, cut out of the issue and kept beside it (first step toward comparing pictures).
  "watch.mark_pictures": (conn, job) => runMarkPictures(conn, job, log),
  // The vector of each mark's picture, from the embeddings service (second step; nothing is compared yet).
  "watch.mark_embed": (conn, job) => runMarkEmbed(conn, job, log),
  // The vectors of a trademark's own picture, then its comparison with the published pictures (migration 0143).
  "core.record_embed": (conn, job) => runRecordEmbed(conn, job, log),
  // The words inside the published pictures, read by the AI reader on the lead's request and compared as words (migration 0144).
  "watch.logo_run": (conn, job) => runLogoRun(conn, job, log),
  // The watch's test bench: a scoring of every pair, and the load of a public set of decided conflicts (migration 0146).
  "watch.bench_run": (conn, job) => runBenchRun(conn, job, log),
  "watch.bench_import": (conn, job) => runBenchImport(conn, job, log),
  // Likeness of meaning, read by the AI reader on the lead's request and compared (migration 0149).
  "watch.meaning_run": (conn, job) => runMeaningRun(conn, job, log),
  // The picture test bench: the Brazilian set's pictures stored and given their vectors, in slices (migration 0153).
  "watch.bench_pictures": (conn, job) => runBenchPictures(conn, job, log),
  "watch.bench_names": (conn, job) => runBenchNames(conn, job, log),
  "watch.bench_meaning": (conn, job) => runBenchMeaning(conn, job, log),
  // What a registry published, translated beside its own text for the reviewer or for the users of an alerted account (migration 0080).
  "watch.translate": (conn, job) => runTranslate(conn, job, log),
};

/**
 * Recurring jobs. The worker queues each one when its interval has passed; the dedupe key keeps a single
 * queued or running copy across replicas. (A job cannot queue its own next run: its dedupe key is still
 * taken while it runs, which is why housekeeping used to run only once per start.)
 */
const schedule: Array<{ kind: string; everyMs: number; last: number }> = [
  { kind: "platform.housekeeping", everyMs: 24 * 60 * 60 * 1000, last: 0 },
  { kind: "notifications.reminders", everyMs: Number(process.env.REMINDERS_EVERY_MS ?? 60 * 60 * 1000), last: 0 },
  // the job looks every two minutes (one small query when nothing is due); each source carries its own next poll
  // time (hourly for on-demand registries), and a staff "Poll now" queues the job at once (migration 0042)
  { kind: "watch.fetch", everyMs: Number(process.env.WATCH_FETCH_EVERY_MS ?? 2 * 60 * 1000), last: 0 },
  { kind: "platform.backup", everyMs: 30 * 60 * 1000, last: 0 },
  { kind: "watch.alert_mail", everyMs: 10 * 60 * 1000, last: 0 },
  { kind: "watch.news_mail", everyMs: 10 * 60 * 1000, last: 0 },
  { kind: "mail.bounces", everyMs: 10 * 60 * 1000, last: 0 },
  { kind: "accounts.unconfirmed", everyMs: 60 * 60 * 1000, last: 0 },
  { kind: "instructions.invites", everyMs: 60 * 60 * 1000, last: 0 },
  { kind: "pages.slow", everyMs: 10 * 60 * 1000, last: 0 },
  { kind: "figures.refresh", everyMs: 10 * 60 * 1000, last: 0 },
];
async function queueDue(conn: Db): Promise<void> {
  const now = Date.now();
  for (const s of schedule) {
    if (now - s.last < s.everyMs) continue;
    await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT platform.enqueue_job(${s.kind}, '{}'::jsonb, now(), ${s.kind})`));
    s.last = now;
  }
}

const port = Number(process.env.PORT ?? 8080);
const pollMs = Number(process.env.WORKER_POLL_MS ?? 5000);
const batch = Number(process.env.WORKER_BATCH ?? 5);
const backgroundRestMs = Number(process.env.WORKER_BACKGROUND_REST_MS ?? 4000);
const workerId = `${os.hostname()}:${process.pid}`;
let ticks = 0;
let processed = 0;
let failed = 0;
let stopping = false;
let db: Db | null = null;

function log(level: "info" | "error", at: string, extra: Record<string, unknown> = {}): void {
  const line = JSON.stringify({ level, at, worker: workerId, ...extra });
  if (level === "error") console.error(line);
  else console.log(line);
}

/**
 * A job in hand is kept alive by a heartbeat on its lock every 30 seconds. A job whose lock has not been
 * touched for two minutes belongs to a worker that died (a redeploy in the middle of a download, a crash), and
 * any worker puts it back in the queue. Without this a killed job stayed "running" until the nightly
 * housekeeping and, through its dedupe key, kept every later run of the same kind from being queued
 * (staging, 19 Nov 2026: the watch fetcher stopped polling after a redeploy).
 */
let inHand: string | null = null;
let staleChecked = 0;
setInterval(() => {
  if (!db || !inHand) return;
  const id = inHand;
  void withRole(db, "meesam_worker", (tx) => tx.execute(sql`UPDATE platform.job SET locked_at = now() WHERE id = ${id}::uuid AND status = 'running' AND locked_by = ${workerId}`)).catch(() => undefined);
}, 30_000).unref();
async function releaseStale(conn: Db): Promise<void> {
  if (Date.now() - staleChecked < 60_000) return;
  staleChecked = Date.now();
  const r = (await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT platform.requeue_stale_jobs(interval '2 minutes') AS n`))) as unknown as Array<{ n: number }>;
  if (Number(r[0]?.n ?? 0) > 0) log("info", "jobs.requeued", { stale: Number(r[0]?.n) });
}

async function runJob(conn: Db, job: Job): Promise<void> {
  const long = longHandlers[job.kind];
  const handler = handlers[job.kind];
  if (!handler && !long) {
    await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT platform.fail_job(${job.id}::uuid, ${"no handler for kind " + job.kind})`));
    failed += 1;
    return;
  }
  inHand = String(job.id);
  try {
    // the handler runs as meesam_worker in one transaction; completion is recorded in a second one
    if (long) await long(conn, job);
    else await withRole(conn, "meesam_worker", (tx) => handler!(tx, job));
    await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT platform.complete_job(${job.id}::uuid)`));
    processed += 1;
  } catch (err) {
    failed += 1;
    const message = cause(err);
    log("error", "job.failed", { kind: job.kind, id: job.id, message });
    await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT platform.fail_job(${job.id}::uuid, ${message})`));
  } finally {
    inHand = null;
  }
}

/** Runs the next job. Returns its priority, or null when the queue had nothing due. */
async function tick(): Promise<number | null> {
  ticks += 1;
  if (!db) return null;
  const conn = db;
  await releaseStale(conn);
  await queueDue(conn);
  const claimed = await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT * FROM platform.claim_jobs(${workerId}, 1)`));
  // one job at a time (29 Nov 2026): a job taken with others and left waiting behind a long one was handed back as stale
  // after two minutes and then ran twice; and the queue's order by priority is kept only when each job is chosen when its turn comes
  const rows = claimed as unknown as Array<Record<string, unknown>>;
  for (const row of rows) {
    const job = {
      id: row.id,
      kind: row.kind,
      payload: row.payload,
      status: row.status,
      runAt: row.run_at,
      priority: row.priority,
      attempts: row.attempts,
      maxAttempts: row.max_attempts,
      lockedAt: row.locked_at,
      lockedBy: row.locked_by,
      finishedAt: row.finished_at,
      lastError: row.last_error,
      dedupeKey: row.dedupe_key,
      createdAt: row.created_at,
      updatedAt: row.updated_at,
    } as Job;
    await runJob(conn, job);
  }
  return rows.length > 0 ? Number(rows[0]!.priority ?? 100) : null;
}

async function loop(): Promise<void> {
  while (!stopping) {
    let ran: number | null = null;
    try {
      ran = await tick();
    } catch (err) {
      log("error", "worker.tick", { message: cause(err) });
    }
    // with work in hand the next job is taken at once; an empty queue is asked again after the pause. Background work
    // (pictures, fingerprints, translations: priority above 100, migration 0122) rests between jobs, so that some thirty
    // issues' worth of it does not keep the database busy without a break while people use Meesam (found 29 Nov 2026)
    if (ran === null) await new Promise((r) => setTimeout(r, pollMs));
    else if (ran > 100) await new Promise((r) => setTimeout(r, backgroundRestMs));
  }
}

function cause(err: unknown): string {
  const e = err as Error & { cause?: Error };
  // the database's own reason first: a failed query's message carries the whole query and its values, which would hide it
  return [e.cause?.message, e.cause ? e.message.slice(0, 300) : e.message].filter(Boolean).join(" — ");
}

/**
 * Start-up: apply pending migrations (idempotent; advisory-locked, so a pre-deploy run and this
 * run never conflict), then seed the housekeeping job. A database that is not ready yet is
 * retried every 15 s rather than crashing the service; /health reports db:false meanwhile.
 */
async function boot(): Promise<void> {
  const url = process.env.DATABASE_URL;
  if (!url) {
    log("info", "worker.db", { connected: false, message: "DATABASE_URL not set; idling" });
    return;
  }
  const migrationsDir = process.env.MIGRATIONS_DIR ?? path.resolve(process.cwd(), "migrations");
  for (let attempt = 1; ; attempt++) {
    try {
      const applied = await migrate({ url, dir: migrationsDir, log: (line) => log("info", "migrate", { message: line }) });
      if (applied.length > 0) log("info", "migrate.applied", { applied });
      const conn = createDb("direct");
      db = conn;   // the recurring jobs are queued by the first tick (queueDue)
      // e-mails for a login whose main address bounces go to its confirmed backup address (migration 0196)
      setMailRouter({
        route: async (to) => {
          const r = (await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT send_to, via_backup FROM core.fn_mail_to(${to})`))) as unknown as Array<{ send_to: string; via_backup: boolean }>;
          return r[0]?.send_to ? { to: r[0].send_to, viaBackup: Boolean(r[0].via_backup) } : { to, viaBackup: false };
        },
        bounced: async (to, note) => {
          const r = (await withRole(conn, "meesam_worker", (tx) => tx.execute(sql`SELECT backup FROM core.sp_email_bounced(${to}, now(), ${note}, NULL)`))) as unknown as Array<{ backup: string | null }>;
          return r[0]?.backup ?? null;
        },
      });
      log("info", "worker.db", { connected: true, attempt });
      return;
    } catch (err) {
      log("error", "worker.boot", { attempt, message: cause(err) });
      await new Promise((r) => setTimeout(r, 15_000));
    }
  }
}

const server = http.createServer((req, res) => {
  if (req.url === "/health") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(
      JSON.stringify({
        status: "ok",
        service: "worker",
        ticks,
        processed,
        failed,
        db: db !== null,
        environment: process.env.RAILWAY_ENVIRONMENT_NAME ?? "local",
      }),
    );
    return;
  }
  res.writeHead(404).end();
});

server.listen(port, () => log("info", "worker.start", { port, pollMs, batch }));
void loop();
void boot();

for (const sig of ["SIGTERM", "SIGINT"] as const) {
  process.on(sig, () => {
    stopping = true;
    // hand back the job in hand so the next worker takes it at once (a redeploy stops this process within seconds)
    const back = db && inHand
      ? withRole(db, "meesam_worker", (tx) => tx.execute(sql`UPDATE platform.job SET status = 'queued', locked_at = NULL, locked_by = NULL, updated_at = now() WHERE status = 'running' AND locked_by = ${workerId}`)).catch(() => undefined)
      : Promise.resolve();
    void back.finally(() => server.close(() => process.exit(0)));
    setTimeout(() => process.exit(0), 5000).unref();
  });
}

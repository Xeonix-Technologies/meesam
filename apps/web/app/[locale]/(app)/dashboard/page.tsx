import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { formatDate, isLocale, pickText, translator } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { calendarMine } from "@/lib/calendar";
import { dashboard, listPortfolio } from "@/lib/records";
import { unreadByRecord } from "@/lib/messages";
import { cookies } from "next/headers";
import { passAddressee, passPreview } from "@/lib/pass";
import { timerLabel } from "@/lib/timers";
import { Btn, Due, Empty, MarkName, PageHead, Panel, Table } from "@/components/ms";
import { FileDrop } from "@/components/FileDrop";

import { filingRequestOn } from "@/lib/filing";
import { countAgentMarks } from "@/lib/agentMarks";
import { countSameMarks } from "@/lib/sameMark";
import { myBackup } from "@/lib/backup";
export const dynamic = "force-dynamic";

const STAGES = [
  "pre_filing", "filing_examination", "acceptance_publication_opposition", "appeals", "registration",
  "post_registration_recordals", "renewal_grace_expiry", "challenges", "enforcement",
] as const;
const EVENT_STAGES = new Set([6, 8, 9]);

/** Owner 3.2 / Agency 3.2 dashboard (Pilot Prototype screen 2), live from the account's records. */
export default async function Dashboard({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ error?: string }> }) {
  const { locale } = await params;
  const { error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  if (session.isStaff) redirect(`/${locale}/admin`);
  if (session.verificationStatus !== "verified") redirect(`/${locale}/verification`);
  const t = translator(locale);
  // the backup e-mail (migration 0196): asked for until it is given; a warning while the main address does not receive
  // How long each part of the Dashboard takes (Founder, 16 Dec 2026: two minutes with 5,000 trademarks). A slow load
  // writes one line to the log with the parts' times and nothing else: no account, no trademark.
  const took: Record<string, number> = {};
  const timed = async <T,>(part: string, load: () => Promise<T>): Promise<T> => { const at = Date.now(); try { return await load(); } finally { took[part] = Date.now() - at; } };
  const bk = await timed("backup", () => myBackup(session));
  const backupNote = bk.bounced_at
    ? <div className="ms-note ms-note--warn" role="alert"><div className="ms-note__t">{t(bk.backup_email && bk.confirmed ? "dashboard.backup.bouncedBackup" : "dashboard.backup.bouncedNoBackup", { main: session.email, backup: bk.backup_email ?? "" })} <Link href={`/${locale}/settings#backup`} className="ms-link">{t("dashboard.backup.open")}</Link></div></div>
    : !bk.backup_email
      ? <p className="ms-sub">{t("dashboard.backup.ask")} <Link href={`/${locale}/settings#backup`} className="ms-link">{t("dashboard.backup.add")}</Link></p>
      : !bk.confirmed
        ? <p className="ms-sub">{t("dashboard.backup.waiting", { backup: bk.backup_email })} <Link href={`/${locale}/settings#backup`} className="ms-link">{t("dashboard.backup.open")}</Link></p>
        : null;
  const isAgency = session.accountKind === "agency_office";
  const data = await timed("main", () => dashboard(session));
  const calMine = session.verificationStatus === "verified" ? await timed("calendar", () => calendarMine(session)) : null;
  const unread = await timed("unread", () => unreadByRecord(session).catch(() => []));
  // an owner pass opened before logging in or registering is still waiting in this browser
  const heldCode = isAgency ? null : (await cookies()).get("ms_pass_hold")?.value ?? null;
  const heldFor = heldCode ? await passAddressee(heldCode, session.email).catch(() => null) : null;
  const heldPass = heldCode && (heldFor === "named" || heldFor === "open") ? await passPreview(heldCode).catch(() => null) : null;
  const total = Object.values(data.stageCounts).reduce((a, b) => a + b, 0);
  // an agency is reminded of its own marks in the bulletins that are not in its account yet (Founder, 30 Nov 2026)
  const inBulletins = isAgency && session.role !== "viewer" ? await timed("agentMarks", () => countAgentMarks(session)) : 0;
  // owners and agencies are told of the other numbers the registry printed for a mark they hold (Founder rulings 7 Dec 2026)
  const sameMarks = session.verificationStatus === "verified" ? await timed("sameMarks", () => countSameMarks(session)) : 0;
  // short and with the slowest part first, so the whole of it shows in a log viewer that cuts long lines
  const tookAll = Object.values(took).reduce((a, b) => a + b, 0);
  if (tookAll > 1500) console.log(`dashboard.timing total=${tookAll} ${Object.entries(took).sort((a, b) => b[1] - a[1]).map(([k, v]) => `${k}=${v}`).join(" ")}`);
  const acc = pickText(session.accountName, locale) || session.userName;
  const actions = (
    <>
      {/* the form that prepares an application to a registry is set aside (Founder ruling 29 Nov 2026): shown only where FILING_REQUEST=on */}
      <Btn href={`/${locale}/records/new`} quiet={filingRequestOn()}>{t("dashboard.actions.addExisting")}</Btn>
      {filingRequestOn() ? <Btn href={`/${locale}/records/request`}>{t("dashboard.actions.newFiling")}</Btn> : null}
      {isAgency ? <Btn href={`/${locale}/clients`} quiet>{t("nav.clients")}</Btn> : <Btn href={`/${locale}/agencies`} quiet>{t("dashboard.actions.findAgency")}</Btn>}
    </>
  );
  const linksHref = `/${locale}/${isAgency ? "clients" : "agencies"}`;
  // shown on every dashboard state, including an account with no records yet (a new agency receiving its first request)
  const head = (
    <>
      <PageHead title={t("dashboard.title")} sub={`${acc} · ${t("tagline")}`} actions={session.role === "viewer" ? undefined : actions} />
      {data.pending.appointments_requested > 0 ? (
        <div className="ms-note ms-note--warn" role="status"><div className="ms-note__t">{t("dashboard.pendingKinds.appointments", { n: data.pending.appointments_requested })} <Link href={linksHref} className="ms-link">{t("dashboard.answer")}</Link></div></div>
      ) : null}
      {heldPass && heldCode ? (
        <div className="ms-note ms-note--info" role="status"><div>
          <div className="ms-note__t">{t("pass.waiting", { mark: pickText(heldPass.mark_text, locale) || "—", agency: pickText(heldPass.agency_name, locale) })}</div>
          <div><Link href={`/${locale}/pass?code=${encodeURIComponent(heldCode)}`} className="ms-link">{t("pass.waitingLink")}</Link></div>
        </div></div>
      ) : null}
      {unread.length ? (
        <div className="ms-note ms-note--info" role="status"><div>
          <div className="ms-note__t">{t("dashboard.unreadMessages", { n: unread.reduce((a, u) => a + u.n, 0) })}</div>
          <div className="ms-row">{unread.slice(0, 6).map((u) => <Link key={u.record_id} href={`/${locale}/records/${u.record_id}?tab=messages`} className="ms-link">{pickText(u.mark_text, locale) || "—"} <span className="nav-badge">{u.n}</span></Link>)}</div>
        </div></div>
      ) : null}
      {inBulletins > 0 ? (
        <div className="ms-note ms-note--info" role="status"><div>
          <div className="ms-note__t">{t("agentMarks.remind", { n: inBulletins })}</div>
          <div><Link href={`/${locale}/records/bulletins`} className="ms-link">{t("agentMarks.open")}</Link></div>
        </div></div>
      ) : null}
      {sameMarks > 0 ? (
        <div className="ms-note ms-note--info" role="status"><div>
          <div className="ms-note__t">{t("sameMark.remind", { n: sameMarks })}</div>
          <div><Link href={`/${locale}/records/same-mark`} className="ms-link">{t("sameMark.open")}</Link></div>
        </div></div>
      ) : null}
      {error === "readOnly" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t("dashboard.errors.readOnly")}</div></div> : null}
    </>
  );

  if (total === 0) {
    // trademarks that are loaded but not active are not counted above: say so instead of "No trademarks yet"
    const waiting = (await listPortfolio(session)).filter((r) => !r.activated_at && !r.terminal).length;
    return (
      <>
        {head}
        {waiting > 0 ? (
          <div className="ms-note ms-note--info" role="status">
            <div className="ms-note__t">{t("dashboard.waiting.title", { n: waiting })}</div>
            <div>{t("dashboard.waiting.body")} <Link href={`/${locale}/records`} className="ms-link">{t("dashboard.openPortfolio")}</Link></div>
          </div>
        ) : null}
        <Empty title={t(waiting > 0 ? "dashboard.waiting.emptyTitle" : "dashboard.emptyTitle")} body={t(waiting > 0 ? "dashboard.waiting.empty" : "dashboard.empty")} actions={<form method="post" action="/api/intake/start" encType="multipart/form-data" className="quick-add"><input type="hidden" name="locale" value={locale} /><FileDrop kb={t("common.fileKb", { n: "{n}" })} mb={t("common.fileMb", { n: "{n}" })} auto busyHint={t("common.dropBusy")} hint={t("dashboard.quickAdd")} name="file" accept=".pdf,.png,.jpg,.jpeg,.webp,.tif,.tiff" required /><p className="ms-cap"><a className="ms-link" href={`/${locale}/records/new`}>{t("dashboard.quickAddByHand")}</a></p></form>} />
        <Panel title={t("dashboard.notices")}>{backupNote}<p className="ms-sub">{t("dashboard.noticePilot")}</p></Panel>
      </>
    );
  }

  const counters: Array<{ key: string; n: number; href?: string }> = [
    { key: "quotes", n: data.pending.quotes_received },
    { key: "appointments", n: data.pending.appointments_requested, href: linksHref },
    { key: "deadlines", n: data.pending.awaiting_deadlines, href: `/${locale}/records` },
    { key: "unpaid", n: data.pending.unpaid_records, href: `/${locale}/records` },
    { key: "suggestions", n: data.pending.suggestions, href: `/${locale}/records` },
  ];
  const needsYou = data.pending.awaiting_deadlines + data.pending.suggestions + data.pending.appointments_requested;

  return (
    <>
      {head}
      <Panel title={t("dashboard.pending")}>
        <div className="ag-pend">
          {counters.map((c) => {
            const inner = <><span className="ms-cap">{t(`dashboard.counters.${c.key}.label`)}</span><span className="ms-tile__v num">{c.n}</span><span className="ms-cap">{t(`dashboard.counters.${c.key}.sub`)}</span></>;
            return c.href && c.n > 0 ? <Link key={c.key} href={c.href} className="ms-tile ag-counter">{inner}</Link> : <div key={c.key} className="ms-tile">{inner}</div>;
          })}
        </div>
      </Panel>

      <div className="ms-grid2 dash-grid">
        <Panel title={t("dashboard.nextDates")} sub={t("dashboard.nextDatesSub")} actions={<><Link href={`/${locale}/settings#calendar`} className="ms-link">{t("dashboard.calendarFeed")}</Link> <Link href={`/${locale}/records`} className="ms-link">{t("dashboard.openPortfolio")}</Link></>}>
          {calMine?.stale ? <div className="ms-note ms-note--warn" role="alert"><div className="ms-note__t">{t("calendar.stale")} <Link href={`/${locale}/settings#calendar`} className="ms-link">{t("calendar.openSettings")}</Link></div></div> : null}
          {data.nextDates.length === 0 ? <p className="ms-sub">{t("dashboard.none")}</p> : (
            <Table head={[t("portfolio.cols.mark"), t("dashboard.cols.registryStage"), t("dashboard.cols.due"), isAgency ? t("portfolio.cols.client") : t("dashboard.cols.with")]}>
              {data.nextDates.map((n) => {
                const stageIx = n.stage ? STAGES.indexOf(n.stage as (typeof STAGES)[number]) : -1;
                return (
                  <tr key={n.timer_id}>
                    <td><Link href={`/${locale}/records/${n.record_id}`} className="ms-link"><MarkName size="sm" runs={[n.mark_text?.ar, n.mark_text?.en]} /></Link></td>
                    <td>{n.registry_code}{stageIx >= 0 ? <div className="ms-cap"><span className="num">{stageIx + 1}</span> · {t(`stages.${STAGES[stageIx]}`)}</div> : null}</td>
                    <td><Due t={t} what={timerLabel(t, n.timer_type)} date={n.due_date} dateLabel={n.due_date ? formatDate(n.due_date, locale) : undefined} awaiting={n.awaiting_user_entry} /></td>
                    <td className="small">{isAgency ? (n.client ? pickText(n.client, locale) : t("portfolio.self")) : n.with_agency ? pickText(n.with_agency, locale) : t("portfolio.self")}</td>
                  </tr>
                );
              })}
            </Table>
          )}
        </Panel>
        <div className="ms-stack">
          <Panel title={t("dashboard.alerts")}>
            {data.newAlerts ? <p><span className="num">{data.newAlerts}</span> {t("dashboard.alertsNew")} <Link href={`/${locale}/alerts`}>{t("dashboard.alertsSee")}</Link></p> : <p className="ms-sub">{t("dashboard.noAlerts")}</p>}
          </Panel>
          {needsYou > 0 ? (
            <Panel title={t("dashboard.confirm")} sub={t("dashboard.confirmSub")}>
              {data.pending.appointments_requested > 0 ? <div className="ag-line"><span>{t("dashboard.pendingKinds.appointments", { n: data.pending.appointments_requested })}</span><Link href={linksHref} className="ms-link">{t("dashboard.answer")}</Link></div> : null}
              {data.pending.awaiting_deadlines > 0 ? <div className="ag-line"><span>{t("dashboard.pendingKinds.deadlines", { n: data.pending.awaiting_deadlines })}</span><Link href={`/${locale}/records`} className="ms-link">{t("dashboard.openPortfolio")}</Link></div> : null}
              {data.pending.suggestions > 0 ? <div className="ag-line"><span>{t("dashboard.pendingKinds.suggestions", { n: data.pending.suggestions })}</span><Link href={`/${locale}/records`} className="ms-link">{t("dashboard.openPortfolio")}</Link></div> : null}
            </Panel>
          ) : null}
          <Panel title={t("dashboard.notices")}>{backupNote}<ul className="ms-list ms-sub"><li>{t("dashboard.noticePilot")}</li></ul></Panel>
        </div>
      </div>

      <Panel title={t("dashboard.portfolio")} sub={t("dashboard.portfolioSub")}>
        <ol className="ag-stagecount">
          {STAGES.map((s, i) => {
            const n = data.stageCounts[s] ?? 0;
            const cls = `${n ? "has" : ""}${EVENT_STAGES.has(i + 1) ? " ev" : ""}`;
            return (
              <li key={s}>
                <Link href={`/${locale}/records?stage=${s}`} className={cls}>
                  <span className="ag-stagecount__bar" />
                  <span className="ms-tile__v num" style={{ fontSize: 20 }}>{n}</span>
                  <span className="ms-cap"><span className="num">{i + 1}</span> · {t(`stages.${s}`)}</span>
                </Link>
              </li>
            );
          })}
        </ol>
      </Panel>
    </>
  );
}

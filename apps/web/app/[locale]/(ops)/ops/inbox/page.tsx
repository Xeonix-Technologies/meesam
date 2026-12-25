import { notFound } from "next/navigation";
import { leadOnly } from "@/lib/opsGuard";
import { formatDate, formatDateTime, isLocale, translator } from "@meesam/i18n";
import { Empty, PageHead, Panel, Table } from "@/components/ms";
import { listIssues, listMailIntake, listSources } from "@/lib/ops";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { FileDrop } from "@/components/FileDrop";
import { PastIssues } from "@/components/PastIssues";

export const dynamic = "force-dynamic";

const size = (b: string | null) => { const n = Number(b ?? 0); return !n ? "—" : n >= 1048576 ? `${(n / 1048576).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`; };

/** Operations Console → Publications inbox (Section 9A): every issue received, newest first, with its file and its stage. */
/** The issue number as a file's name gives it: the last run of two or more digits ("Publication - 2_ 363نشرة_.zip" gives 363). The lead may change it. */
const issueFromName = (name: string): string => (name.replace(/\.[A-Za-z0-9]+$/, "").match(/\d{2,}/g) ?? []).pop() ?? "";

export default async function OpsInbox({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  await leadOnly();
  const t = translator(locale);
  const issues = await listIssues();
  const session = await getSession();
  const lead = session ? (await staffRoles(session)).includes("watch_lead") : false;
  const allSources = await listSources();
  const byHand = allSources.filter((x) => x.active && x.manual_intake);
  const today = new Date().toISOString().slice(0, 10);
  const mail = await listMailIntake();
  return (
    <>
      <PageHead title={t("ops.inbox.title")} sub={t("ops.inbox.sub")} />
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`ops.saved.${saved}`)}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.manual.errors.${error}`)}</div></div> : null}
      {byHand.length ? (
        <Panel title={t("ops.manual.title")} sub={t("ops.manual.sub")}>
          <div id="by-hand" className="ops-list">
            {byHand.map((x) => {
              const page = (x.fetch_spec.manual_page ?? x.fetch_spec.url) as string | undefined;
              return (
                <div key={x.id} className="ops-src">
                  <div className="ops-src__head">
                    <div><b><span className="num">{x.code}</span> · {t(`ops.streams.${x.stream}`)}</b> {x.manual_due ? <span className="flag flag-amber">{t("ops.manual.dueNow")}</span> : x.manual_due_on ? <span className="ms-cap">{t("ops.manual.dueOn", { date: formatDate(x.manual_due_on, locale) })}</span> : null}
                      <div className="ms-cap">{t("ops.manual.lastHeld")}: {x.last_release ? formatDate(x.last_release, locale) : "—"}{page ? <> · <a href={page} target="_blank" rel="noopener noreferrer">{t("ops.manual.open")}</a></> : null}</div></div>
                  </div>
                  {lead ? (
                    <form method="post" action="/api/ops/intake" encType="multipart/form-data" className="ops-intake">
                      <input type="hidden" name="locale" value={locale} /><input type="hidden" name="source" value={x.id} />
                      <label className="ms-field"><span className="ms-field__l">{t("ops.inbox.issue")}</span><input className="ms-input" name="issue_no" required maxLength={80} dir="ltr" placeholder={typeof x.fetch_spec.start_issue === "string" ? x.fetch_spec.start_issue : undefined} /></label>
                      <label className="ms-field"><span className="ms-field__l">{t("ops.inbox.issueDate")}</span><input className="ms-input" name="published_on" type="date" required max={today} /></label>
                      <label className="ms-field"><span className="ms-field__l">{t(String(x.fetch_spec.container ?? "pdf") === "pdf" ? "ops.manual.file" : "ops.manual.fileOrPdf", { kind: ["rar", "zip"].includes(String(x.fetch_spec.container)) ? "RAR / ZIP" : String(x.fetch_spec.container ?? "pdf").toUpperCase() })}</span><FileDrop kb={t("common.fileKb", { n: "{n}" })} mb={t("common.fileMb", { n: "{n}" })} hint={t("common.dropHint")} folderHint={t("common.dropFolder")} className="ms-input" name="file" required accept={String(x.fetch_spec.container ?? "pdf") === "pdf" ? ".pdf" : ".rar,.zip,.pdf"} /></label>
                      <button type="submit" className="ms-btn">{t("ops.manual.addBtn")}</button>
                    </form>
                  ) : null}
                </div>
              );
            })}
          </div>
          <p className="ms-cap">{t("ops.manual.rule")}</p>
        </Panel>
      ) : null}
      {/* past issues, many at a time, for the lead only (Founder rulings 29 Nov 2026; migration 0118) */}
      {lead ? (
        <Panel title={t("ops.past.title")} sub={t("ops.past.sub")}>
          <PastIssues locale={locale} sources={allSources.filter((x) => x.active).map((x) => ({ id: x.id, label: `${x.code} · ${t(`ops.streams.${x.stream}`)}` }))}
            labels={{ drop: t("ops.past.drop"), choose: t("ops.past.choose"), source: t("ops.past.source"), issue: t("ops.past.issue"), files: t("ops.past.files"), size: t("ops.past.size"), date: t("ops.past.date"),
              state: t("ops.past.state"), load: t("ops.past.load", { n: "{n}" }), none: t("ops.past.none"), waiting: t("ops.past.waiting"), packing: t("ops.past.packing"), sending: t("ops.past.sending"), done: t("ops.past.done"), completed: t("ops.past.completed"), already: t("ops.past.already"), reason: t("ops.past.reason", { detail: "{detail}" }),
              noNumber: t("ops.past.noNumber", { n: "{n}" }),
              errors: { shape: t("ops.past.errors.shape"), tooLarge: t("ops.past.errors.tooLarge"), duplicate: t("ops.past.errors.duplicate"), date: t("ops.past.errors.date"), notAllowed: t("ops.past.errors.notAllowed"),
                        bucket: t("ops.past.errors.bucket"), required: t("ops.past.errors.required"), generic: t("ops.past.errors.generic"),
                        read: t("ops.past.errors.read"), network: t("ops.past.errors.network"), server: t("ops.past.errors.server"), storage: t("ops.past.errors.storage") } }} />
          <p className="ms-cap">{t("ops.past.rule")}</p>
        </Panel>
      ) : null}
      {mail.length ? (
        <Panel title={`${t("ops.mail.title")} · ${mail.length}`} sub={t("ops.mail.sub")}>
          <div id="by-mail" className="ops-list">
            {mail.map((x) => (
              <div key={x.id} className="ops-src">
                <div className="ops-src__head">
                  <div><b dir="auto">{x.file_name}</b> <span className="ms-cap num">{size(x.bytes)}</span>
                    <div className="ms-cap" dir="auto">{t("ops.mail.from", { sender: x.sender, when: formatDateTime(x.received_at, locale) })}{x.subject ? ` · ${x.subject}` : ""}</div></div>
                </div>
                {lead ? (
                  <>
                    {byHand.length ? (
                      <form method="post" action="/api/ops/mail" className="ops-intake">
                        <input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={x.id} />
                        <label className="ms-field"><span className="ms-field__l">{t("ops.mail.source")}</span>
                          <select className="ms-input" name="source" required>{byHand.map((b) => <option key={b.id} value={b.id}>{b.code} · {t(`ops.streams.${b.stream}`)}</option>)}</select></label>
                        <label className="ms-field"><span className="ms-field__l">{t("ops.inbox.issue")}</span><input className="ms-input" name="issue_no" required maxLength={80} dir="ltr" defaultValue={issueFromName(x.file_name)} /></label>
                        <label className="ms-field"><span className="ms-field__l">{t("ops.inbox.issueDate")}</span><input className="ms-input" name="published_on" type="date" required max={today} /></label>
                        <button type="submit" className="ms-btn">{t("ops.manual.addBtn")}</button>
                      </form>
                    ) : <p className="ms-cap">{t("ops.mail.noSource")}</p>}
                    <form method="post" action="/api/ops/mail">
                      <input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={x.id} /><input type="hidden" name="do" value="discard" />
                      <button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.mail.discard")}</button>
                    </form>
                  </>
                ) : null}
              </div>
            ))}
          </div>
          <p className="ms-cap">{t("ops.mail.rule")}</p>
        </Panel>
      ) : null}
      <Panel title={`${t("ops.inbox.list")} · ${issues.length}`}>
        {issues.length === 0 ? <Empty title={t("ops.inbox.none")} body={t("ops.inbox.noneBody")} /> : (
          <div className="ops-table"><Table head={[t("ops.cols.registry"), t("ops.cols.stream"), t("ops.inbox.issue"), t("ops.inbox.issueDate"), t("ops.inbox.file"), t("ops.inbox.received"), t("ops.inbox.stage"), t("ops.inbox.window")]}>
            {issues.map((i) => (
              <tr key={i.id}>
                <td><b className="num">{i.code}</b></td>
                <td>{t(`ops.streams.${i.stream}`)}</td>
                <td><b className="num">{i.issue_no}</b>{i.source_url ? <div className="ms-cap"><a href={i.source_url} target="_blank" rel="noopener noreferrer">{t("ops.inbox.source")}</a></div> : null}</td>
                <td>{i.published_on ? formatDate(i.published_on, locale) : t("ops.toConfirm")}
                  {lead && i.intake === "manual" && i.stored ? (
                    <details className="ms-cap"><summary>{t("ops.inbox.correct")}</summary>
                      <form method="post" action="/api/ops">
                        <input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={i.id} />
                        <label className="ms-field"><span className="ms-field__l">{t("ops.inbox.correctNo")}</span><input className="ms-input" name="issue_no" defaultValue={i.issue_no} required maxLength={80} /></label>
                        <label className="ms-field"><span className="ms-field__l">{t("ops.inbox.correctDate")}</span><input className="ms-input" type="date" name="published_on" defaultValue={(i.published_on ?? "").slice(0, 10)} max={today} required /></label>
                        <button type="submit" name="action" value="issue_correct" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.inbox.correctSave")}</button>
                      </form>
                    </details>
                  ) : null}</td>
                <td>{i.stored ? <><span className="num">{(i.container ?? "").toUpperCase()} · {size(i.size_bytes)}</span><div className="ms-cap num" dir="ltr">{i.checksum}…</div></> : "—"}</td>
                <td>{i.fetched_at ? formatDateTime(i.fetched_at, locale) : "—"}{i.intake === "manual" ? <div className="ms-cap">{t("ops.manual.addedBy", { name: i.added_by_name ?? "—" })}</div> : null}{i.attempts > 1 ? <div className="ms-cap">{t("ops.inbox.attempts", { n: i.attempts })}</div> : null}</td>
                <td>{i.fetch_status === "failed" ? <span className="flag flag-red">{t("ops.stage.failed")}</span> : i.stored ? <span className="flag flag-green">{t("ops.stage.received")}</span> : <span className="flag">{t("ops.stage.duplicate")}</span>}
                  {i.shown && i.stored ? (
                    <div>{i.hidden ? <span className="flag flag-amber">{t("ops.shown.issueHidden")}</span> : <span className="ms-cap">{t("ops.shown.issueShown")}</span>}
                      {lead ? <form method="post" action="/api/ops" className="inline"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={i.id} /><button type="submit" name="action" value={i.hidden ? "issue_unhide" : "issue_hide"} className="ms-btn ms-btn--sm ms-btn--quiet">{t(i.hidden ? "ops.shown.putBack" : "ops.shown.leaveOut")}</button></form> : null}</div>
                  ) : null}</td>
                <td>{i.window_end ? <>{formatDate(i.window_end, locale)}<div className="ms-cap">{(i.days_left ?? 0) >= 0 ? t("ops.daysLeft", { n: i.days_left ?? 0 }) : t("ops.windowClosed")}</div></> : t("ops.windowNone")}</td>
              </tr>
            ))}
          </Table></div>
        )}
      </Panel>
      <p className="ms-cap">{t("ops.inbox.notYet")}</p>
    </>
  );
}

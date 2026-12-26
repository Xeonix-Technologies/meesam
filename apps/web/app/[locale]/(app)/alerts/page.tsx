import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { formatDate, isLocale, pickText, translator } from "@meesam/i18n";
import { getSession } from "@/lib/session";
import { ALERT_VIEWS, DISMISS_REASONS, GOODS_LANGS, listAlerts, pendingIssues, type AlertRow, type AlertView } from "@/lib/alerts";
import { Empty, MarkName, PageHead } from "@/components/ms";
import { OtherAccount } from "@/components/OtherAccount";
import { GoodsOfficial } from "@/components/GoodsOfficial";
import { goodsSource } from "@/lib/printFix";

export const dynamic = "force-dynamic";

const BAND: Record<string, string> = { very_high: "flag flag-red", high: "flag flag-orange", medium: "flag flag-amber", low: "flag" };

/**
 * Watch alerts of the account (MSM-PRD-02 Section 8): a newly published mark that resembles one of the account's
 * trademarks, shown beside it with the reasons the two were matched. The wording describes the likeness and never
 * says a mark is likely to be confused with another; the decision to act is the reader's.
 * The registry's own wording is shown as published (R5: what a registry publishes is kept apart from what an account enters).
 */
export default async function Alerts({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ view?: string; saved?: string; error?: string; for?: string; record?: string; cls?: string; gl?: string }> }) {
  const { locale } = await params;
  const { view: viewRaw, saved, error, for: forAccount, record, cls, gl: glRaw } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  if (!session) redirect(`/${locale}/login`);
  if (session.verificationStatus !== "verified") redirect(`/${locale}/verification`);
  if (forAccount && forAccount !== session.accountId) return <OtherAccount locale={locale} name={pickText(session.accountName, locale) || session.userName} email={session.email} />;
  const t = translator(locale);
  const view: AlertView = (ALERT_VIEWS as readonly string[]).includes(viewRaw ?? "") ? (viewRaw as AlertView) : "open";
  const recordId = record && /^[0-9a-f-]{36}$/.test(record) ? record : undefined;
  const gl = (GOODS_LANGS as readonly string[]).includes(glRaw ?? "") ? glRaw : undefined;
  const [alerts, pending] = await Promise.all([listAlerts(session, view, recordId, cls === "same", locale, gl), pendingIssues(session)]);
  const glSource = gl ? await goodsSource(session, gl) : null;
  // the same list with the goods in another language of the official list (migration 0190); everything else stays
  const goodsHref = (l: string | undefined, id: string) => `/${locale}/alerts?view=${view}${cls === "same" ? "&cls=same" : ""}${recordId ? `&record=${recordId}` : ""}${l ? `&gl=${l}` : ""}#a-${id}`;
  const canAct = session.role !== "viewer";
  const reasonText = (a: AlertRow) => {
    return a.reasons.map((r) => t(`alerts.reasons.${r.code}${(r as { weak?: boolean }).weak ? "_weak" : ""}`, { script: r.script ? t(`alerts.script.${r.script}`) : "", pct: typeof r.score === "number" ? Math.round(r.score * 100) : 0, word: r.word ?? "" }));
  };
  const hidden = (a: AlertRow) => <><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={a.id} /><input type="hidden" name="view" value={view} /></>;
  // Issues received and not read yet are told in one line per registry (25 Dec 2026): twenty lines pushed the alerts
  // off the page, and "being read" was not true of an issue whose reading has not been started.
  const day = (d: string | null) => (d ? formatDate(d, locale) : "—");
  const unreadGroups = [...new Set(pending.filter((p) => p.marks === 0).map((p) => p.registry_code))].map((registry) => {
    const of = pending.filter((p) => p.marks === 0 && p.registry_code === registry).sort((x, y) => (x.published_on ?? "").localeCompare(y.published_on ?? ""));
    return { registry, n: of.length, first: of[0]!, last: of[of.length - 1]! };
  });
  return (
    <>
      <PageHead title={t("alerts.title")} sub={t("alerts.sub")} />
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`alerts.saved.${saved}`)}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`alerts.errors.${error}`)}</div></div> : null}
      {pending.length ? (
        <div className="ms-note ms-note--info" role="status"><div>
          <div className="ms-note__t">{t("alerts.pending.title")}</div>
          <ul className="al-pending">
            {unreadGroups.map((g) => <li key={`u-${g.registry}`}>{t("alerts.pending.unreadGroup", { n: g.n, registry: g.registry, first: g.first.issue_no, firstDate: day(g.first.published_on), last: g.last.issue_no, lastDate: day(g.last.published_on) })}</li>)}
            {pending.filter((p) => p.marks > 0).map((p) => <li key={`${p.registry_code}-${p.issue_no}`}>{t("alerts.pending.review", { registry: p.registry_code, issue: p.issue_no, date: day(p.published_on), n: p.marks, waiting: p.waiting })}</li>)}
          </ul>
          <div>{t("alerts.pending.note")}</div>
        </div></div>
      ) : null}
      <nav className="ms-row al-views" aria-label={t("alerts.title")}>
        {ALERT_VIEWS.map((v) => <Link key={v} href={`/${locale}/alerts?view=${v}${cls === "same" ? "&cls=same" : ""}`} className={v === view ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"} aria-current={v === view ? "page" : undefined}>{t(`alerts.views.${v}`)}</Link>)}
        <span className="al-views__sep" aria-hidden="true" />
        <Link href={`/${locale}/alerts?view=${view}${cls === "same" ? "" : "&cls=same"}`} className={cls === "same" ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"} aria-pressed={cls === "same"}>{t("alerts.sameClassOnly")}</Link>
      </nav>
      {alerts.length === 0 ? <Empty title={t("alerts.none")} body={t("alerts.noneBody")} /> : (
        <div className="al-list">
          {alerts.map((a) => {
            const open = a.status === "new" || a.status === "reviewing";
            return (
              <article key={a.id} id={`a-${a.id}`} className="al-card">
                <header className="al-card__head">
                  <div className="ms-row"><span className={BAND[a.band]}>{t(`alerts.band.${a.band}`)}</span><span className={a.class_kind === "same" ? "flag flag-green" : "flag"}>{a.class_kind === "same" ? t(a.class_overlap.length === 1 ? "alerts.classSame" : "alerts.classesSame", { classes: a.class_overlap.join(", ") }) : t("alerts.classDifferent")}</span><span className="flag">{t(`alerts.status.${a.status}`)}</span>
                    {a.status === "dismissed" && a.dismiss_reason ? <span className="ms-cap">{t(`alerts.dismiss.${a.dismiss_reason}`)}</span> : null}</div>
                  <div className="al-card__when">
                    {a.deadline
                      ? <><b>{t("alerts.lastDay", { date: formatDate(a.deadline, locale) })}</b> <span className={a.days_left !== null && a.days_left <= 10 ? "flag flag-red" : "flag"}>{a.days_left !== null && a.days_left >= 0 ? t("alerts.daysLeft", { n: a.days_left }) : t("alerts.windowClosed")}</span>
                          <div className="ms-cap">{t(a.deadline_by_hand ? "alerts.deadlineByHand" : a.deadline_printed ? "alerts.deadlinePrinted" : "alerts.deadlineComputed")}</div></>
                      : <span className="ms-cap">{t("alerts.noDeadline")}</span>}
                    {/* a match from an issue loaded as history says so, with its date (Founder ruling 29 Nov 2026) */}
                    {a.past ? <div><b className="flag flag-amber">{t("alerts.past", { date: formatDate(a.published_on, locale) })}</b></div> : null}
                  </div>
                </header>
                <div className="al-pair">
                  <section>
                    <div className="ms-cap">{t("alerts.yours")}</div>
                    {/* eslint-disable-next-line @next/next/no-img-element */}
                    {a.own_image ? <img className="al-pic" src={`/api/documents/${a.own_image}?inline`} alt={t("alerts.pictureYours")} loading="lazy" /> : null}
                    <Link href={`/${locale}/records/${a.record_id}`}><MarkName size="sm" runs={[a.mark_text?.ar, a.mark_text?.en]} /></Link>
                    <div className="ms-cap num">{a.home_code ?? a.registry_code}{a.number ? ` · ${a.number}` : ""}{a.home_code && a.home_code !== a.registry_code ? <span> · {t("alerts.watchedIn", { registry: a.registry_code })}</span> : null}</div>
                    <div className="ms-cap">{t("alerts.classes", { classes: a.record_classes.join(", ") || "—" })}</div>
                  </section>
                  <section>
                    <div className="ms-cap">{t("alerts.published", { registry: a.registry_code, issue: `\u2068${a.issue_no}\u2069`, date: formatDate(a.published_on, locale) })}</div>
                    {/* eslint-disable-next-line @next/next/no-img-element */}
                    {a.pub_image ? <img className="al-pic" src={`/api/alerts/picture?alert=${a.id}`} alt={t("alerts.picturePublished")} loading="lazy" /> : null}
                    <MarkName size="sm" runs={[a.pub_text?.ar, a.pub_text?.en]} />
                    <div className="ms-cap num" dir="ltr">{a.pub_no ?? "—"}</div>
                    <div className="ms-cap">{t("alerts.classes", { classes: a.pub_classes.join(", ") || (a.pub_classes_blank ? t("alerts.classesNotPrinted") : "—") })}</div>
                    {a.applicant_name ? <div className="ms-cap">{t("alerts.applicant")}: <span dir="auto">{a.applicant_name}</span>{a.applicant_country ? <span className="num"> · {a.applicant_country}</span> : null}{a.t?.applicant_name ? <div className="tr-line" dir="auto">{a.t.applicant_name}</div> : null}</div> : null}
                    {a.agent_name ? <div className="ms-cap">{t("alerts.agent")}: <span dir="auto">{a.agent_name}</span>{a.t?.agent_name ? <div className="tr-line" dir="auto">{a.t.agent_name}</div> : null}</div> : null}
                    {a.goods ? (
                      <details className="al-goods" id={`a-${a.id}`} open={!!gl}><summary>{t("alerts.goods")}</summary>
                        <div className="gl-row">
                          <Link href={goodsHref(undefined, a.id)} scroll={false} className={gl ? "gl-btn" : "gl-btn gl-btn--on"} aria-current={gl ? undefined : "true"}>{t("goodsOfficial.asPublished")}</Link>
                          {GOODS_LANGS.map((l) => <Link key={l} href={goodsHref(l, a.id)} scroll={false} className={l === gl ? "gl-btn gl-btn--on" : "gl-btn"} aria-current={l === gl ? "true" : undefined} title={t(`goodsOfficial.lang.${l}`)}>{l.toUpperCase()}</Link>)}
                        </div>
                        {gl && a.goods_official ? <GoodsOfficial source={glSource} items={a.goods_official} lang={gl} t={t} /> : <>
                        <p className="ms-cap" dir="auto">{a.goods}</p>
                        {a.t?.goods ? <p className="ms-cap tr-line" dir="auto">{a.t.goods}</p> : null}
                        </>}
                      </details>
                    ) : null}
                    {a.t && (a.t.applicant_name || a.t.agent_name || (a.t.goods && !gl)) ? <div className="ms-cap al-trnote">{t("alerts.translationNote")}</div> : null}
                  </section>
                </div>
                <div className="al-why">
                  <div className="ms-cap">{t("alerts.why")}</div>
                  <ul>
                    {a.picture ? <li><b>{t(a.picture.same ? "alerts.reasons.same_picture" : "alerts.reasons.looks_alike", { band: t(`alerts.band.${a.picture.band}`) })}</b></li> : null}
                    {/* the words the AI reader read inside the published picture (migration 0144), shown as read */}
                    {/* a likeness of meaning (migration 0149): what each mark means, as the AI reader gave it */}
                    {a.meaning && a.meaning.band !== "low" ? (() => {
                      // each side's own meaning is named (Founder's look of 19 Dec 2026: "The two marks mean the same: gold bull point"
                      // was said of Oro Selekt, which shares one word of it): the line no longer claims the two mean the same
                      const side = (m?: { en?: string; ar?: string } | null) => [m?.en, m?.ar].filter(Boolean).join(" · ");
                      const yours = side(a.meaning.yours), theirs = side(a.meaning.theirs), band = t(`alerts.band.${a.meaning.band}`);
                      const how = a.meaning.how === "both" && yours && theirs ? "both" : (a.meaning.how === "theirs" && theirs) || !yours ? "theirs" : "yours";
                      return <li><b>{how === "both" ? t("alerts.reasons.meaningBoth", { yours, theirs, band }) : how === "yours" ? t("alerts.reasons.meaningYours", { yours, band }) : t("alerts.reasons.meaningTheirs", { theirs, band })}</b></li>;
                    })() : null}
                    {a.logo && a.logo.band !== "low" ? <li><b>{t("alerts.reasons.logo_words", { words: [a.logo.words.en, a.logo.words.ar].filter(Boolean).join(" · "), band: t(`alerts.band.${a.logo.band}`) })}</b></li> : null}
                    {reasonText(a).map((x, k) => <li key={k}>{x}</li>)}
                  </ul>
                  {a.reasons.length ? <div className="ms-cap">{t("alerts.score", { pct: Math.round(a.score * 100) })}</div> : null}
                  {a.picture ? <div className="ms-cap">{t("alerts.pictureNote")}</div> : null}
                  {a.logo && a.logo.band !== "low" ? <div className="ms-cap">{t("alerts.logoNote")}</div> : null}
                  {a.meaning && a.meaning.band !== "low" ? <div className="ms-cap">{t("alerts.meaningNote")}</div> : null}
                </div>
                {canAct ? (
                  <div className="al-acts">
                    {open ? (
                      <form method="post" action="/api/alerts" className="ms-row">
                        {hidden(a)}
                        {!a.deadline ? <label className="ms-field"><span className="ms-field__l">{t("alerts.enterDeadline")}</span><input className="ms-input" type="date" max="9999-12-31" name="deadline" /></label> : null}
                        {a.status === "new" ? <button type="submit" name="action" value="reviewing" className="ms-btn ms-btn--sm">{t("alerts.act.reviewed")}</button> : null}
                        <button type="submit" name="action" value="actioned" className="ms-btn ms-btn--sm ms-btn--quiet">{t("alerts.act.opposed")}</button>
                      </form>
                    ) : (
                      <form method="post" action="/api/alerts" className="ms-row">{hidden(a)}<button type="submit" name="action" value="new" className="ms-btn ms-btn--sm ms-btn--quiet">{t("alerts.act.reopen")}</button></form>
                    )}
                    {open ? (
                      <form method="post" action="/api/alerts" className="ms-row">
                        {hidden(a)}
                        <label className="ms-field"><span className="ms-field__l">{t("alerts.dismissWhy")}</span>
                          <select className="ms-input" name="reason" defaultValue="">
                            <option value="" disabled>{t("alerts.choose")}</option>
                            {DISMISS_REASONS.map((d) => <option key={d} value={d}>{t(`alerts.dismiss.${d}`)}</option>)}
                          </select>
                        </label>
                        <button type="submit" name="action" value="dismissed" className="ms-btn ms-btn--sm ms-btn--quiet">{t("alerts.act.dismiss")}</button>
                      </form>
                    ) : null}
                  </div>
                ) : null}
              </article>
            );
          })}
        </div>
      )}
      <p className="ms-cap">{t("alerts.footnote")}</p>
    </>
  );
}

import { notFound } from "next/navigation";
import { AutoRefresh } from "@/components/AutoRefresh";
import { formatDate, formatDateTime, isLocale, translator, type Locale, type Translator } from "@meesam/i18n";
import Link from "next/link";
import { PageHead, Panel } from "@/components/ms";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { findPublishedNumber, findPublishedWording, listIssues, listPrintFixes, listGoodsTrial, countPrintFixes, listReadRuns, listReadTests, READ_LANGS, READ_MODELS } from "@/lib/ops";
import { MarksTable } from "./marks";
import { RunCard } from "./run-card";

export const dynamic = "force-dynamic";

const TONE: Record<string, string> = { queued: "flag flag-amber", running: "flag flag-amber", done: "flag flag-green", failed: "flag flag-red" };
const issueLabel = (i: { code: string; stream: string; issue_no: string; published_on: string | null; container: string | null }, locale: Locale, t: Translator) =>
  `${i.code} · ${t(`ops.streams.${i.stream}`)} · ${i.issue_no}${i.published_on ? ` · ${formatDate(i.published_on, locale)}` : ""}${i.container ? ` · ${i.container.toUpperCase()}` : ""}`;

/**
 * Operations Console → Reading tests (plan item A1, first step; Founder ruling R2, 21 Nov 2026): a few pages of a
 * stored issue are sent to the AI reader and what it read is shown here. Nothing is loaded among the published
 * marks and nothing reaches an account; the page exists to judge the reader before the reading stage is built.
 */
export default async function OpsReading({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string; number?: string; mark?: string; mp?: string; mpall?: string; mpgoods?: string; mptry?: string; mprule?: string }> }) {
  const { locale } = await params;
  const { saved, error, number, mark, mp, mpall, mpgoods, mptry, mprule } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const session = await getSession();
  const myRoles = session ? await staffRoles(session) : [];
  const lead = myRoles.includes("watch_lead");
  // finding by wording is for the watch operations lead and System Administrators (Founder, 7 Dec 2026); never for an account
  const mayFindWords = lead || myRoles.includes("system_admin");
  const words = mayFindWords ? (mark ?? "").replace(/\s+/g, " ").trim().slice(0, 80) : "";
  const byWords = words.length >= 2 ? await findPublishedWording(words) : [];
  const [issues, tests, runs] = await Promise.all([listIssues(), listReadTests(), listReadRuns()]);
  // one number's lines, read or waiting: the list itself holds the waiting ones first, sixty at a time
  const mpDigits = (mp ?? "").replace(/[^0-9]/g, "").slice(0, 20);
  const mpAll = mpall === "1";
  // goods wait for the list of goods and services or the certificate, not for typing: they are listed only when asked for
  const mpGoods = mpgoods === "1";
  const mpTry = mptry === "1";
  const mpRule = mprule === "lamalef" ? "lamalef" : "";
  const misprints = mayFindWords ? await listPrintFixes(mpDigits, mpAll, mpGoods, mpRule) : [];
  // what a looser rule would accept for goods (0182): the lead and System Administrators, a view only
  const goodsTrial = mpTry && mayFindWords && session ? await listGoodsTrial(session).catch(() => null) : null;
  const misprintCounts: { state: string; how: string | null; source: string | null; goods: boolean; n: number }[] = mayFindWords ? await countPrintFixes() : [];
  const mpN = (state: string, source?: string) => misprintCounts.filter((c) => c.state === state && (source === undefined || c.source === source)).reduce((a, c) => a + c.n, 0);
  const mayOpenPage = lead || myRoles.includes("publication_reviewer");   // as the page route itself
  const asked = (number ?? "").trim().slice(0, 40);
  const found = asked ? await findPublishedNumber(asked) : [];
  const readable = issues.filter((i) => i.readable);
  const stored = issues.filter((i) => i.stored);
  // language names in the reader's own language, from the platform's own list (no names kept in code)
  const names = new Intl.DisplayNames([locale], { type: "language" });
  const langName = (c: string) => { try { return names.of(c) ?? c; } catch { return c; } };
  return (
    <>
      {/* while a reading or a page test is running the page refreshes itself (Founder, 22 Nov 2026: "Why every time I have to refresh the page?") */}
      {runs.some((r) => r.status === "queued" || r.status === "reading") || tests.some((x) => x.status === "queued" || x.status === "running") ? <AutoRefresh seconds={12} /> : null}
      <PageHead title={t("ops.reading.title")} sub={t("ops.reading.sub")} />
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`ops.saved.${saved}`)}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.errors.${error}`)}</div></div> : null}
      {/* one number, wherever Meesam holds it: read or not, verified or waiting (Founder, 30 Nov 2026) */}
      <Panel title={t("ops.reading.find.title")} sub={t("ops.reading.find.sub")}>
        <form method="get" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap" }}>
          <label className="ms-field"><span className="ms-field__l">{t("ops.reading.find.number")}</span><input className="ms-input" name="number" defaultValue={asked} dir="ltr" required /></label>
          <div><button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.reading.find.go")}</button></div>
        </form>
        {asked && found.length === 0 ? <p className="ms-sub" role="status">{t("ops.reading.find.none", { number: asked })}</p> : null}
        {found.length > 0 ? (
          <ul className="ms-list" role="status">
            {found.map((x, k) => (
              <li key={k}>
                <b>{x.code} · {t("news.issue", { no: x.issue_no })}</b> · {formatDate(x.published_on, locale)}{x.page ? ` · ${t("news.page", { n: x.page })}` : ""}
                {" · "}{x.kind === "mark" ? <>{t("ops.reading.find.asMark")}{x.mark ? <>: <bdi>{x.mark}</bdi></> : null} · <b>{t(`ops.reading.verify.${x.state}`)}</b>{x.picture ? ` · ${t("ops.reading.find.picture")}` : ""}</> : <>{t("ops.reading.find.asNotice")}: {x.part}</>}
              </li>
            ))}
          </ul>
        ) : null}
      </Panel>
      {mayFindWords ? (
        <Panel title={t("ops.reading.findWords.title")} sub={t("ops.reading.findWords.sub")}>
          <form method="get" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap" }}>
            <label className="ms-field"><span className="ms-field__l">{t("ops.reading.findWords.words")}</span><input className="ms-input" name="mark" defaultValue={words} dir="auto" required minLength={2} maxLength={80} /></label>
            <div><button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.reading.find.go")}</button></div>
          </form>
          {words.length >= 2 && byWords.length === 0 ? <p className="ms-sub" role="status">{t("ops.reading.findWords.none", { words })}</p> : null}
          {byWords.length > 0 ? (
            <>
              <p className="ms-cap" role="status">{t(byWords.length >= 80 ? "ops.reading.findWords.first" : "ops.reading.findWords.count", { n: byWords.length })}</p>
              <ul className="ms-list">
                {byWords.map((x, k) => (
                  <li key={k}>
                    <b><bdi>{[x.mark_en, x.mark_ar].filter(Boolean).join(" · ") || "—"}</bdi></b> · <span className="num"><bdi dir="ltr">{x.code} {x.application_no ?? "—"}</bdi></span>
                    {x.classes?.length ? <> · {t("news.fields.classes")}: <span className="num">{x.classes.join(", ")}</span></> : null}
                    {x.applicant ? <> · <bdi>{x.applicant}</bdi></> : null}
                    {" · "}{t("news.issue", { no: x.issue_no })} · {formatDate(x.published_on, locale)}{x.page ? ` · ${t("news.page", { n: x.page })}` : ""} · <b>{t(`ops.reading.verify.${x.state}`)}</b>
                  </li>
                ))}
              </ul>
            </>
          ) : null}
        </Panel>
      ) : null}
      {/* a "?" the registry printed inside an Arabic word: the ones Meesam could not read wait for a person (Founder, 7 Dec 2026) */}
      {misprintCounts.length > 0 ? (
        <div id="misprints">
          <Panel title={t("ops.reading.misprints.title", { n: misprintCounts.filter((c) => c.state === "waiting" && !c.goods).reduce((a, c) => a + c.n, 0) })} sub={t("ops.reading.misprints.sub")}>
            <p className="ms-cap" role="status">{t("ops.reading.misprints.counts", { ok: mpN("accepted"), bulletin: mpN("accepted", "bulletin"), person: mpN("accepted", "person"), owner: mpN("accepted", "owner"), certificate: mpN("accepted", "certificate") + mpN("accepted", "list"), proposed: mpN("proposed") })}</p>
            <form method="get" action={`/${locale}/ops/reading#misprints`} className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap" }}>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.misprints.findNumber")}</span><input className="ms-input" name="mp" defaultValue={mpDigits} inputMode="numeric" maxLength={20} /></label>
              <div><button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.reading.misprints.find")}</button></div>
            </form>
            {mpDigits && misprints.length === 0 ? <p className="ms-sub" role="status">{t("ops.reading.misprints.noneFor", { number: mpDigits })}</p> : null}
            {/* the result of a save is said here, beside the list, not only at the top of the page */}
            {saved === "misprint" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.saved.misprint")}</div></div> : null}
            {error === "misprintWhole" || error === "misprintWords" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.errors.${error}`)}</div></div> : null}
            {!mpDigits ? <p className="ms-cap"><a className="ms-link" href={`/${locale}/ops/reading${mpAll ? "" : "?mpall=1"}#misprints`}>{t(mpAll ? "ops.reading.misprints.onlyWaiting" : "ops.reading.misprints.showRead")}</a>
              {!mpAll ? <> · <a className="ms-link" href={`/${locale}/ops/reading${mpGoods ? "" : "?mpgoods=1"}#misprints`}>{t(mpGoods ? "ops.reading.misprints.namesWaiting" : "ops.reading.misprints.goodsWaiting", { n: misprintCounts.filter((c) => c.state === "waiting" && c.goods).reduce((a, c) => a + c.n, 0) })}</a></> : null}</p> : null}
            {!mpDigits && !mpAll && !mpGoods && !mpRule && misprints.length === 0 ? <p className="ms-sub" role="status">{t("ops.reading.misprints.noneWaiting")}</p> : null}
            {mayFindWords && !mpDigits ? <p className="ms-cap"><a className="ms-link" href={`/${locale}/ops/reading${mpRule ? "" : "?mprule=lamalef"}#misprints`}>{t(mpRule ? "ops.reading.misprints.onlyWaiting" : "ops.reading.misprints.lamAlef")}</a>{mpRule && misprints.length === 0 ? <> · {t("ops.reading.misprints.lamAlefNone")}</> : null}</p> : null}
            {mayFindWords && !mpDigits ? <p className="ms-cap"><a className="ms-link" href={`/${locale}/ops/reading${mpTry ? "" : "?mptry=1"}#misprints`}>{t(mpTry ? "ops.reading.misprints.trial.hide" : "ops.reading.misprints.trial.show")}</a></p> : null}
            {mpTry && goodsTrial ? (
              <div className="ms-note" role="status" style={{ marginBlockEnd: 12 }}>
                <div className="ms-note__t">{t("ops.reading.misprints.trial.title")}</div>
                <p className="ms-cap">{t("ops.reading.misprints.trial.sum", { lines: goodsTrial.length, strict: goodsTrial.filter((x) => x.items.length > 0 && x.items.every((i) => i.item)).length, loose: goodsTrial.filter((x) => x.items.length > 0 && x.items.every((i) => i.item || i.words)).length })}</p>
                <ul className="ms-list">
                  {goodsTrial.map((x) => (
                    <li key={x.id}>
                      <div><span className="num"><bdi dir="ltr">{x.code} {x.application_no ?? "—"}</bdi></span> · {t("news.issue", { no: x.issue_no })}{x.page ? ` · ${t("news.page", { n: x.page })}` : ""}
                        {mayOpenPage ? <> · <a className="ms-link" href={`/api/ops/page?issue=${x.issue_id}&mark=${x.mark_id}&locale=${locale}#view=FitH`} target="_blank" rel="noopener noreferrer">{t("ops.reading.misprints.openPage")}</a></> : null}</div>
                      {x.items.length === 0 ? <div className="ms-cap">{t("ops.reading.misprints.trial.none")}</div> : x.items.map((i, k) => (
                        <div key={k} style={{ marginBlockStart: 4 }}>
                          <div>{t("ops.reading.misprints.printed")}: <bdi>{i.printed}</bdi></div>
                          <div>{t("ops.reading.misprints.trial.reads")}: <bdi>{i.reads}</bdi></div>
                          <div className="ms-cap"><b>{t(i.item ? "ops.reading.misprints.trial.itemYes" : "ops.reading.misprints.trial.itemNo")}</b> · <b>{t(i.item || i.words ? "ops.reading.misprints.trial.wordsYes" : "ops.reading.misprints.trial.wordsNo")}</b>
                            {i.missing.length > 0 ? <> · {t("ops.reading.misprints.trial.missing")}: <bdi>{i.missing.join("، ")}</bdi></> : null}</div>
                        </div>
                      ))}
                    </li>
                  ))}
                </ul>
              </div>
            ) : null}
            <ul className="ms-list">
              {misprints.map((x) => (
                <li key={x.id}>
                  <form method="post" action="/api/ops/misprints" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap" }}>
                    <input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={x.id} />
                    <div style={{ flex: "1 1 260px", minWidth: 0 }}>
                      <div><b>{t(`ops.reading.misprints.state.${x.state}`)}</b> · <span className="num"><bdi dir="ltr">{x.code} {x.application_no ?? "—"}</bdi></span> · {t("news.issue", { no: x.issue_no })}{x.page ? ` · ${t("news.page", { n: x.page })}` : ""} · {t(`ops.reading.misprints.field.${x.field}`)}</div>
                      <div>{t("ops.reading.misprints.printed")}: <bdi>{x.printed}</bdi></div>
                      {x.certificate_says && x.state === "waiting" ? <div>{t("ops.reading.misprints.certificateSays")}: <bdi>{x.certificate_says}</bdi></div> : null}
                      <div className="ms-cap">{x.how ? t(`ops.reading.misprints.how.${x.how}`) : t("ops.reading.misprints.how.none")}{x.source ? ` · ${t(`ops.reading.misprints.source.${x.source}`)}` : ""}{x.by_name ? ` · ${x.by_name}` : ""}{x.agreed > 0 ? ` · ${t("ops.reading.misprints.agreed")}` : ""}{x.said !== null ? <> · {t("ops.reading.misprints.said")}{x.said ? <>: <bdi>{x.said}</bdi></> : null}</> : null}
                        {/* the page as the registry printed it, to check the word against (Founder, 7 Dec 2026) */}
                        {mayOpenPage ? <> · <a className="ms-link" href={`/api/ops/page?issue=${x.issue_id}&mark=${x.mark_id}&locale=${locale}#view=FitH`} target="_blank" rel="noopener noreferrer">{t("ops.reading.misprints.openPage")}</a></> : null}</div>
                    </div>
                    <label className="ms-field" style={{ flex: "1 1 260px", minWidth: 0 }}><span className="ms-field__l">{t("ops.reading.misprints.reading")}</span><input className="ms-input" name="reading" defaultValue={x.reading} dir="auto" required maxLength={600} /></label>
                    <div><button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.reading.misprints.save")}</button></div>
                  </form>
                </li>
              ))}
            </ul>
          </Panel>
        </div>
      ) : null}
      {lead ? (
        <Panel title={t("ops.reading.whole.ask")}>
          {readable.length === 0 ? <p className="ms-sub">{t("ops.reading.whole.noIssues")}</p> : (
            <form method="post" action="/api/ops" className="ops-form" style={{ borderBlockStart: 0, paddingBlockStart: 0, marginBlockStart: 0 }}>
              <input type="hidden" name="locale" value={locale} />
              <label className="ms-field ops-form__wide"><span className="ms-field__l">{t("ops.reading.issue")}</span>
                <select className="ms-input" name="id" required>{readable.map((i) => <option key={i.id} value={i.id}>{`${issueLabel(i, locale, t)}${i.by_codes ? ` · ${t("ops.reading.whole.byCodes")}` : i.has_layout ? "" : ` · ${t("ops.reading.whole.pagesOnly")}`}`}</option>)}</select>
              </label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.model")}</span>
                <select className="ms-input" name="model">{READ_MODELS.map((m) => <option key={m} value={m}>{t(`ops.reading.models.${m}`)}</option>)}</select>
              </label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.whole.fromPage")}</span><input className="ms-input" name="from_page" inputMode="numeric" pattern="[0-9]*" dir="ltr" /></label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.whole.toPage")}</span><input className="ms-input" name="to_page" inputMode="numeric" pattern="[0-9]*" dir="ltr" /></label>
              <div><button type="submit" name="action" value="read_run" className="ms-btn ms-btn--sm">{t("ops.reading.whole.run")}</button></div>
              <p className="ms-cap ops-form__wide">{t("ops.reading.whole.hint")}</p>
              {readable.some((i) => i.by_codes) ? <p className="ms-cap ops-form__wide">{t("ops.reading.whole.byCodesHint")}</p> : null}
            </form>
          )}
        </Panel>
      ) : null}
      <Panel title={`${t("ops.reading.whole.runs")} · ${runs.length}`}>
        {runs.length === 0 ? <p className="ms-sub">{t("ops.reading.whole.none")}</p> : (
          <div className="ops-list">
            {runs.map((r) => <RunCard key={r.id} run={r} locale={locale} t={t} lead={lead} link={<Link className="ms-btn ms-btn--sm ms-btn--quiet" href={`/${locale}/ops/reading/${r.id}`}>{t("ops.reading.whole.seeMarks", { n: r.marks })}</Link>} />)}
          </div>
        )}
      </Panel>
      {lead ? (
        <Panel title={t("ops.reading.ask")}>
          {stored.length === 0 ? <p className="ms-sub">{t("ops.reading.noIssues")}</p> : (
            <form method="post" action="/api/ops" className="ops-form" style={{ borderBlockStart: 0, paddingBlockStart: 0, marginBlockStart: 0 }}>
              <input type="hidden" name="locale" value={locale} />
              <label className="ms-field ops-form__wide"><span className="ms-field__l">{t("ops.reading.issue")}</span>
                <select className="ms-input" name="id" required>
                  {stored.map((i) => <option key={i.id} value={i.id}>{issueLabel(i, locale, t)}</option>)}
                </select>
              </label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.firstPage")}</span><input className="ms-input" name="first_page" type="number" min={1} placeholder={t("ops.reading.auto")} /></label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.pages")}</span><input className="ms-input" name="pages" type="number" min={1} max={5} defaultValue={5} required /></label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.model")}</span>
                <select className="ms-input" name="model">{READ_MODELS.map((m) => <option key={m} value={m}>{t(`ops.reading.models.${m}`)}</option>)}</select>
              </label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.reading.translateTo")}</span>
                <select className="ms-input" name="translate_to"><option value="">{t("ops.reading.noTranslation")}</option>{READ_LANGS.map((c) => <option key={c} value={c}>{langName(c)}</option>)}</select>
              </label>
              <div><button type="submit" name="action" value="read_test" className="ms-btn ms-btn--sm">{t("ops.reading.run")}</button></div>
              <p className="ms-cap ops-form__wide">{t("ops.reading.hint")}</p>
            </form>
          )}
        </Panel>
      ) : null}
      <Panel title={`${t("ops.reading.tests")} · ${tests.length}`}>
        {tests.length === 0 ? <p className="ms-sub">{t("ops.reading.none")}</p> : (
          <div className="ops-list">
            {tests.map((x) => {
              const marks = x.result?.marks ?? [];
              return (
                <div key={x.id} className="ops-src">
                  <div className="ops-src__head">
                    <div><b><span className="num">{x.code}</span> · {x.issue_no}</b> <span className="ms-cap">· {x.page_count ? t("ops.reading.pagesOf", { from: x.first_page, to: x.first_page + x.pages - 1, n: x.page_count }) : x.auto_start ? t("ops.reading.pagesAuto", { n: x.pages }) : t("ops.reading.pagesAsked", { from: x.first_page, n: x.pages })}{x.auto_start && x.page_count ? ` (${t("ops.reading.auto")})` : ""} · {t(`ops.reading.models.${x.model}`)}{x.translate_to ? ` · ${t("ops.reading.translatedTo", { lang: langName(x.translate_to) })}` : ""}</span>
                      <div className="ms-cap">{formatDateTime(x.created_at, locale)}{x.requested_by_name ? ` · ${x.requested_by_name}` : ""}{x.file_name ? <> · <span dir="ltr">{x.file_name}</span></> : null}</div>
                    </div>
                    <div className="ops-src__state"><span className={TONE[x.status] ?? "flag"}>{t(`ops.reading.status.${x.status}`)}</span>{x.status === "done" ? <span className="ms-cap">{t("ops.reading.marksN", { n: marks.length })}</span> : null}</div>
                  </div>
                  {x.error ? <div className="ms-note ms-note--danger"><div>{x.error}</div></div> : null}
                  {x.status === "done" ? (
                    <>
                      <dl className="ops-facts">
                        <div><dt>{t("ops.reading.kind")}</dt><dd>{x.result?.page_kind ?? "—"}</dd></div>
                        <div><dt>{t("ops.reading.language")}</dt><dd>{x.result?.language ?? "—"}</dd></div>
                        <div><dt>{t("ops.reading.model")}</dt><dd className="ms-cap">{t("ops.reading.size", { in: x.input_tokens ?? 0, out: x.output_tokens ?? 0, s: x.seconds ?? 0 })}</dd></div>
                        {x.result?.notes || x.result?.start ? <div><dt>{t("ops.reading.notes")}</dt><dd>{[x.result?.start, x.result?.notes].filter(Boolean).join(" ")}</dd></div> : null}
                      </dl>
                      {x.translate_to ? <p className="ms-cap">{t("ops.reading.translationNote")}</p> : null}
                      {marks.length ? (
                        <MarksTable marks={marks} firstPage={x.first_page} locale={locale} t={t} />
                      ) : null}
                    </>
                  ) : null}
                </div>
              );
            })}
          </div>
        )}
      </Panel>
    </>
  );
}

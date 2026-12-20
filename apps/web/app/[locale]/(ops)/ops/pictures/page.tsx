import Link from "next/link";
import { leadOnly } from "@/lib/opsGuard";
import { notFound } from "next/navigation";
import { formatDate, formatDateTime, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel, Table } from "@/components/ms";
import { listLogoRuns, listPictureIssues, logoGate, logoPrice, READ_MODELS } from "@/lib/ops";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { AutoRefresh } from "@/components/AutoRefresh";
import { FileDrop } from "@/components/FileDrop";

export const dynamic = "force-dynamic";

/**
 * Operations Console → Pictures: the issues whose marks have a picture cut out of the bulletin, with how many carry
 * each model's fingerprint. A staff view for judging the fingerprints before any rule is made; nothing here is compared for alerts.
 */
export default async function OpsPictures({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ error?: string; saved?: string; cmp?: string; s?: string; d?: string; same?: string }> }) {
  const { locale } = await params;
  const { error, saved, cmp, s, d, same } = await searchParams;
  const fig = (v?: string) => (v && /^-?\d{1,3}\.\d$/.test(v) ? v : null);
  if (!isLocale(locale)) notFound();
  await leadOnly();
  const t = translator(locale);
  const session = await getSession();
  const lead = session ? (await staffRoles(session)).includes("watch_lead") : false;
  const [issues, runs, gate] = await Promise.all([listPictureIssues(), listLogoRuns(), logoGate()]);
  const LOGO_ERRORS = ["logoOneIssue", "logoOff", "readReuse", "logoActive", "logoNone", "logoMany", "readInput", "generic"];
  // the issues the reader may be asked to read now: any, or only the first one until the Founder has seen its cost
  const askable = issues.filter((i) => gate.wider || !gate.first_issue || i.issue_id === gate.first_issue);
  const usd = (n: number) => new Intl.NumberFormat(locale, { style: "currency", currency: "USD", maximumFractionDigits: 2 }).format(n);
  return (
    <>
      <PageHead title={t("ops.pictures.title")} sub={t("ops.pictures.sub")} />
      <Panel title={`${t("ops.pictures.issues")} · ${issues.length}`}>
        {issues.length === 0 ? <p className="ms-sub">{t("ops.pictures.none")}</p> : (
          <div className="ops-table"><Table head={[t("ops.verify.cols.issue"), t("ops.verify.cols.published"), t("ops.verify.cols.marks"), t("ops.pictures.cols.pictures"), "SigLIP 2", "DINOv3", ""]}>
            {issues.map((i) => (
              <tr key={i.issue_id}>
                <td className="ops-wraps"><b><span className="num">{i.code}</span> · {i.issue_no}</b><div className="ms-cap">{t(`ops.streams.${i.stream}`)}</div></td>
                <td>{i.published_on ? formatDate(i.published_on, locale) : "—"}</td>
                <td className="num">{i.total}</td>
                <td className="num">{i.pictures}</td>
                <td className="num">{i.siglip}</td>
                <td className="num">{i.dino}</td>
                <td>{i.siglip + i.dino > 0 ? <Link className="ms-btn ms-btn--sm" href={`/${locale}/ops/pictures/${i.issue_id}`}>{t("ops.pictures.open")}</Link> : <span className="ms-cap">{t("ops.pictures.noPrints")}</span>}</td>
              </tr>
            ))}
          </Table></div>
        )}
        <p className="ms-cap">{t("ops.pictures.note")}</p>
      </Panel>
      {runs.some((r) => r.status === "queued" || r.status === "reading") ? <AutoRefresh seconds={15} /> : null}
      <div id="logo" />
      {/* the words inside the published pictures, read by the AI reader (Founder, 3 Dec 2026): one issue first, its cost reported */}
      <Panel title={t("ops.pictures.logo.title")}>
        <p className="ms-sub">{t("ops.pictures.logo.sub")}</p>
        {saved && ["logoAsked", "logoStopped"].includes(saved) ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`ops.pictures.logo.saved.${saved}`)}</div></div> : null}
        {error && LOGO_ERRORS.includes(error) ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.pictures.logo.errors.${error}`)}</div></div> : null}
        <p className="ms-cap">{t(gate.wider ? "ops.pictures.logo.gateOpen" : "ops.pictures.logo.gateOne")}</p>
        {lead && gate.on ? (askable.length === 0 ? <p className="ms-sub">{t("ops.pictures.none")}</p> : (
          <form method="post" action="/api/ops" className="ops-form" style={{ borderBlockStart: 0, paddingBlockStart: 0, marginBlockStart: 0 }}>
            <input type="hidden" name="locale" value={locale} />
            <label className="ms-field ops-form__wide"><span className="ms-field__l">{t("ops.reading.issue")}</span>
              <select className="ms-input" name="id" required>{askable.map((i) => <option key={i.issue_id} value={i.issue_id}>{`${i.code} · ${i.issue_no}${i.published_on ? ` · ${formatDate(i.published_on, locale)}` : ""} · ${t("ops.pictures.logo.pictures", { n: i.pictures })}`}</option>)}</select>
            </label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.reading.model")}</span>
              <select className="ms-input" name="model" defaultValue="claude-haiku-5-5">{READ_MODELS.map((m) => <option key={m} value={m}>{t(`ops.reading.models.${m}`)}</option>)}</select>
            </label>
            <label className="check"><input type="checkbox" name="only_unworded" /> {t("ops.pictures.logo.onlyUnworded")}</label>
            <div><button type="submit" name="action" value="logo_run" className="ms-btn ms-btn--sm">{t("ops.pictures.logo.run")}</button></div>
            <p className="ms-cap ops-form__wide">{t("ops.pictures.logo.hint")}</p>
          </form>
        )) : null}
        {runs.length === 0 ? <p className="ms-sub">{t("ops.pictures.logo.noRuns")}</p> : (
          <div className="ops-list">
            {runs.map((r) => {
              const price = logoPrice(r.model);
              const cost = price ? (r.input_tokens * price.in + r.output_tokens * price.out) / 1_000_000 : null;
              const per = r.pictures_read > 0 ? Math.round((r.input_tokens + r.output_tokens) / r.pictures_read) : null;
              return (
                <div key={r.id} className="ms-note" role="group">
                  <div className="ms-note__t"><span className="num">{r.code}</span> · {r.issue_no}{r.published_on ? ` · ${formatDate(r.published_on, locale)}` : ""} · <b>{t(`ops.pictures.logo.status.${r.status}`)}</b></div>
                  <div className="ms-cap">{t(`ops.reading.models.${r.model}`)}{r.only_unworded ? ` · ${t("ops.pictures.logo.onlyUnworded")}` : ""}{r.started_at ? ` · ${formatDateTime(r.started_at, locale)}` : ""}</div>
                  <div>{t("ops.pictures.logo.counts", { read: r.pictures_read, total: r.pictures_total, words: r.words_found, skipped: r.skipped, alerts: r.alerts ?? 0 })}</div>
                  <div className="ms-cap">{t("ops.pictures.logo.tokens", { requests: r.requests, in: r.input_tokens, out: r.output_tokens, s: r.seconds ?? 0, per: per ?? 0 })}</div>
                  <div><b>{cost !== null ? t("ops.pictures.logo.cost", { cost: usd(cost), per: r.pictures_read > 0 ? usd(cost / r.pictures_read) : "—" }) : t("ops.pictures.logo.noPrice")}</b></div>
                  {r.error ? <div className="ms-cap">{r.error}</div> : null}
                  {lead && (r.status === "queued" || r.status === "reading") ? (
                    <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={r.id} />
                      <button type="submit" name="action" value="logo_stop" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.pictures.logo.stop")}</button></form>
                  ) : null}
                </div>
              );
            })}
          </div>
        )}
      </Panel>
      <div id="compare" />
      <Panel title={t("ops.pictures.compare.title")}>
        <p className="ms-sub">{t("ops.pictures.compare.sub")}</p>
        {error && ["pictureServiceOff", "pictureMissing", "pictureTooLarge", "pictureKind"].includes(error) ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.pictures.compare.errors.${error}`)}</div></div> : null}
        {cmp ? (
          <div className="ms-note ms-note--ok" role="status">
            <div className="ms-note__t">{t("ops.pictures.compare.result")}</div>
            <div className="la__result"><span>SigLIP 2: <b className="num">{fig(s) ?? "—"}</b></span><span>DINOv3: <b className="num">{fig(d) ?? "—"}</b></span></div>
            {same ? <div>{t("ops.pictures.compare.same")}</div> : null}
          </div>
        ) : null}
        <form method="post" action="/api/ops/pictures/compare" encType="multipart/form-data" className="la__find">
          <input type="hidden" name="locale" value={locale} />
          <label className="ms-field"><span className="ms-field__l">{t("ops.pictures.compare.first")}</span><FileDrop choose={t("common.chooseFile")} kb={t("common.fileKb", { n: "{n}" })} mb={t("common.fileMb", { n: "{n}" })} hint={t("common.dropHint")} className="ms-input" name="a" accept="image/png,image/jpeg,image/webp,image/gif,image/bmp" required /></label>
          <label className="ms-field"><span className="ms-field__l">{t("ops.pictures.compare.second")}</span><FileDrop choose={t("common.chooseFile")} kb={t("common.fileKb", { n: "{n}" })} mb={t("common.fileMb", { n: "{n}" })} hint={t("common.dropHint")} className="ms-input" name="b" accept="image/png,image/jpeg,image/webp,image/gif,image/bmp" required /></label>
          <button type="submit" className="ms-btn ms-btn--sm">{t("ops.pictures.compare.go")}</button>
        </form>
        <p className="ms-cap">{t("ops.pictures.compare.note")}</p>
      </Panel>
    </>
  );
}

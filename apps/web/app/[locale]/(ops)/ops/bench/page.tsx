import { notFound } from "next/navigation";
import { leadOnly } from "@/lib/opsGuard";
import { formatDateTime, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel } from "@/components/ms";
import { AutoRefresh } from "@/components/AutoRefresh";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { benchCounts, benchImagesState, benchNamesCuts, benchNamesMissed, lastBenchMeaning, lastBenchNames, logoPrice, READ_MODELS, listBenchImports, listBenchPairs, listBenchRuns } from "@/lib/ops";

export const dynamic = "force-dynamic";

const BANDS = ["very_high", "high", "medium", "low", "none"] as const;

/**
 * Operations Console → Test bench (migration 0146). Pairs of marks with the answer a person or an office gave, scored by
 * the watch's own word engine with its settings in force, so that each change of the levels is measured on real cases
 * (Founder, 3 Dec 2026: "strict first, then loosen from the real cases seen"). Staff only; nothing here raises an alert.
 */
export default async function OpsBenchPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  await leadOnly();
  const t = translator(locale);
  const session = await getSession();
  const lead = session ? (await staffRoles(session)).includes("watch_lead") : false;
  const [runs, counts, imports, pics, names, meaning] = await Promise.all([listBenchRuns(), benchCounts(), listBenchImports(), benchImagesState(), lastBenchNames(), lastBenchMeaning()]);
  const last = runs.find((r) => r.status === "done") ?? null;
  const pairs = await listBenchPairs(last?.id ?? null);
  const [cuts, missed] = names?.status === "done" ? await Promise.all([benchNamesCuts(names.id), benchNamesMissed(names.id)]) : [[], []];
  const busy = runs.some((r) => r.status === "queued" || r.status === "running") || pics.working || names?.status === "queued" || names?.status === "running" || meaning?.status === "queued" || meaning?.status === "reading";
  const num = (n: number) => new Intl.NumberFormat(locale).format(n);
  const pct = (a: number, b: number) => (b > 0 ? new Intl.NumberFormat(locale, { style: "percent", maximumFractionDigits: 0 }).format(a / b) : "—");
  const words = (x: { en?: string; ar?: string }) => [x.en, x.ar].filter(Boolean).join(" · ");
  const SAVED = ["bench_meaning", "bench_meaning_stop", "bench_names", "bench_add", "bench_remove", "bench_run", "bench_import", "bench_pictures"];
  const ERRORS = ["benchRole", "benchInput", "benchEmpty", "benchRunning", "generic"];
  return (
    <>
      {busy ? <AutoRefresh seconds={15} /> : null}
      <PageHead title={t("ops.bench.title")} sub={t("ops.bench.sub")} />
      {saved && SAVED.includes(saved) ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`ops.bench.saved.${saved}`)}</div></div> : null}
      {error && ERRORS.includes(error) ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.bench.errors.${error}`)}</div></div> : null}

      <Panel title={t("ops.bench.result")}>
        <p className="ms-cap">{counts.length === 0 ? t("ops.bench.noPairs") : counts.map((c) => t("ops.bench.count", { what: t(`ops.bench.kind.${c.source}_${c.expected}`), n: num(c.n) })).join(" · ")}</p>
        {last && last.summary ? (
          <div className="ops-list">
            <p className="ms-cap">{t("ops.bench.lastRun", { date: formatDateTime(last.finished_at ?? last.created_at, locale), config: last.config ?? "—", n: num(last.pairs) })}</p>
            {Object.entries(last.summary).map(([k, v]) => {
              const expected = k.endsWith(":alert") ? "alert" : "no_alert";
              return (
                <div key={k} className="ms-note" role="group">
                  <div className="ms-note__t"><b>{t(`ops.bench.kind.${k.replace(":", "_")}`)}</b> · {num(v.pairs ?? 0)}</div>
                  <div><b>{t(expected === "alert" ? "ops.bench.caught" : "ops.bench.falseAlerts", { pct: pct(v.alerted ?? 0, v.pairs ?? 0), n: num(v.alerted ?? 0) })}</b></div>
                  <div className="ms-cap">{BANDS.map((b) => `${t(`ops.bench.band.${b}`)} ${num(v[b] ?? 0)}`).join(" · ")}</div>
                  {/* the pictures of the pairs that have two (migration 0153), and words or pictures together */}
                  {(v.pic_pairs ?? 0) > 0 ? <>
                    <div><b>{t(expected === "alert" ? "ops.bench.picCaught" : "ops.bench.picFalse", { pct: pct(v.pic_alerted ?? 0, v.pic_pairs ?? 0), n: num(v.pic_alerted ?? 0), of: num(v.pic_pairs ?? 0) })}</b></div>
                    <div className="ms-cap">{(["very_high", "high", "medium", "none"] as const).map((b) => `${t(`ops.bench.band.${b}`)} ${num(v[`pic_${b}`] ?? 0)}`).join(" · ")}</div>
                    <div><b>{t("ops.bench.either", { pct: pct(v.either_alerted ?? 0, v.all_pairs ?? 0), n: num(v.either_alerted ?? 0), of: num(v.all_pairs ?? 0) })}</b></div>
                  </> : null}
                  {/* likeness of meaning, where the AI reader has given both wordings' meanings (migration 0158) */}
                  {(v.mean_pairs ?? 0) > 0 ? <>
                    <div><b>{t(expected === "alert" ? "ops.bench.meanCaught" : "ops.bench.meanFalse", { pct: pct(v.mean_alerted ?? 0, v.mean_pairs ?? 0), n: num(v.mean_alerted ?? 0), of: num(v.mean_pairs ?? 0) })}</b></div>
                    <div className="ms-cap">{t("ops.bench.meanWords", { words: pct(v.mean_words_alerted ?? 0, v.mean_pairs ?? 0), either: pct(v.mean_either ?? 0, v.mean_pairs ?? 0) })}</div>
                  </> : null}
                </div>
              );
            })}
          </div>
        ) : <p className="ms-sub">{t("ops.bench.noRun")}</p>}
        {runs.filter((r) => r.status !== "done").slice(0, 1).map((r) => <p key={r.id} className="ms-cap">{t(`ops.bench.status.${r.status}`)}{r.error ? ` · ${r.error}` : ""}</p>)}
        {lead ? (
          <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} />
            <button type="submit" name="action" value="bench_run" className="ms-btn" disabled={runs.some((r) => r.status === "queued" || r.status === "running") || counts.length === 0}>{t("ops.bench.run")}</button></form>
        ) : null}
      </Panel>

      <Panel title={t("ops.bench.pairs")}>
        <p className="ms-cap">{t("ops.bench.pairsHint")}</p>
        {pairs.length === 0 ? <p className="ms-sub">{t("ops.bench.noLeadPairs")}</p> : (
          <div className="ops-list">
            {pairs.map((p) => (
              <div key={p.id} className="ms-note" role="group">
                <div className="ms-note__t"><bdi>{words(p.a_text)}</bdi> ↔ <bdi>{words(p.b_text)}</bdi></div>
                <div className="ms-cap">{t(`ops.bench.expect.${p.expected}`)} · {p.band ? t("ops.bench.got", { band: t(`ops.bench.band.${p.band}`), score: Math.round((p.score ?? 0) * 100) }) : t("ops.bench.notScored")}{p.source !== "lead" ? ` · ${t(`ops.bench.src.${p.source}`)}` : ""}{p.note ? ` · ${p.note}` : ""}</div>
                {lead && p.source === "lead" ? (
                  <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={p.id} />
                    <button type="submit" name="action" value="bench_remove" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.bench.remove")}</button></form>
                ) : null}
              </div>
            ))}
          </div>
        )}
        {lead ? (
          <form method="post" action="/api/ops" className="ops-form">
            <input type="hidden" name="locale" value={locale} />
            <label className="ms-field"><span className="ms-field__l">{t("ops.bench.aEn")}</span><input className="ms-input" name="a_en" maxLength={200} dir="ltr" /></label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.bench.aAr")}</span><input className="ms-input" name="a_ar" maxLength={200} dir="rtl" /></label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.bench.bEn")}</span><input className="ms-input" name="b_en" maxLength={200} dir="ltr" /></label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.bench.bAr")}</span><input className="ms-input" name="b_ar" maxLength={200} dir="rtl" /></label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.bench.expected")}</span>
              <select className="ms-input" name="expected" defaultValue="alert"><option value="alert">{t("ops.bench.expect.alert")}</option><option value="no_alert">{t("ops.bench.expect.no_alert")}</option></select></label>
            <label className="ms-field ops-form__wide"><span className="ms-field__l">{t("ops.bench.note")}</span><input className="ms-input" name="note" maxLength={300} /></label>
            <div><button type="submit" name="action" value="bench_add" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.bench.add")}</button></div>
          </form>
        ) : null}
      </Panel>

      <Panel title={t("ops.bench.sets")}>
        {(["cmad", "ttab"] as const).map((set) => (
          <div key={set} className="ms-note" role="group">
            <p className="ms-cap">{t(`ops.bench.${set}`)}</p>
            {/* the last load of each set only: one line, not one per press */}
            {imports.filter((i) => i.source === set).slice(0, 1).map((i, k) => <p key={k} className="ms-cap">{formatDateTime(i.created_at, locale)} · {t(`ops.bench.import.${i.status}`, { added: num(i.added), rows: num(i.rows_seen) })}{i.detail ? ` · ${i.detail}` : ""}</p>)}
            {lead ? (
              <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="set" value={set} />
                <button type="submit" name="action" value="bench_import" className="ms-btn ms-btn--sm ms-btn--quiet">{t(`ops.bench.load_${set}`)}</button></form>
            ) : null}
            {set === "cmad" ? <p className="ms-cap">{t("ops.bench.pictures", { held: num(pics.held), ready: num(pics.ready), failed: num(pics.failed) })}</p> : null}
            {set === "cmad" && pics.working ? <p className="ms-cap" role="status">{t(`ops.bench.picStep.${pics.step === "upload" || pics.step === "embed" ? pics.step : "load"}`)}</p> : null}
            {set === "cmad" && pics.last_error ? <p className="ms-cap">{t("ops.bench.picError", { error: pics.last_error })}</p> : null}
            {set === "cmad" && lead ? (
              <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} />
                <button type="submit" name="action" value="bench_pictures" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.bench.load_pictures")}</button></form>
            ) : null}
          </div>
        ))}
      </Panel>

      <Panel title={t("ops.bench.meaning.title")}>
        <p className="ms-cap">{t("ops.bench.meaning.sub")}</p>
        {meaning ? (() => {
          const price = logoPrice(meaning.model);
          const cost = price ? (meaning.input_tokens * price.in + meaning.output_tokens * price.out) / 1_000_000 : null;
          return (
            <div className="ms-note" role="group">
              <div className="ms-note__t">{formatDateTime(meaning.created_at, locale)} · {t(`ops.bench.meaning.status.${meaning.status}`)} · {t(`ops.reading.models.${meaning.model}`)}</div>
              <p className="ms-cap">{t("ops.bench.meaning.progress", { read: num(meaning.items_read), of: num(meaning.items_total), pairs: num(meaning.pairs), requests: num(meaning.requests), tin: num(meaning.input_tokens), tout: num(meaning.output_tokens) })}</p>
              {cost !== null ? <p className="ms-cap">{t("ops.bench.meaning.cost", { usd: new Intl.NumberFormat(locale, { style: "currency", currency: "USD", maximumFractionDigits: 2 }).format(cost) })}</p> : null}
              {meaning.error ? <p className="ms-cap">{meaning.error}</p> : null}
              {lead && (meaning.status === "queued" || meaning.status === "reading") ? (
                <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={meaning.id} />
                  <button type="submit" name="action" value="bench_meaning_stop" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.bench.meaning.stop")}</button></form>
              ) : null}
            </div>
          );
        })() : null}
        {lead && !(meaning?.status === "queued" || meaning?.status === "reading") ? (
          <form method="post" action="/api/ops" className="ops-form" style={{ borderBlockStart: 0, paddingBlockStart: 0, marginBlockStart: 0 }}>
            <input type="hidden" name="locale" value={locale} />
            <label className="ms-field"><span className="ms-field__l">{t("ops.bench.meaning.pairs")}</span>
              <select className="ms-input" name="pairs" defaultValue="200">{[200, 500, 1000, 2000, 4000].map((n) => <option key={n} value={n}>{num(n)}</option>)}</select></label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.reading.model")}</span>
              <select className="ms-input" name="model" defaultValue="claude-haiku-5-5">{READ_MODELS.map((m) => <option key={m} value={m}>{t(`ops.reading.models.${m}`)}</option>)}</select></label>
            <div><button type="submit" name="action" value="bench_meaning" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.bench.meaning.start")}</button></div>
            <p className="ms-cap ops-form__wide">{t("ops.bench.meaning.hint")}</p>
          </form>
        ) : null}
        <p className="ms-cap">{t("ops.bench.meaning.credit")}</p>
      </Panel>

      <Panel title={t("ops.bench.names.title")}>
        <p className="ms-cap">{t("ops.bench.names.sub")}</p>
        {names ? (
          <div className="ms-note" role="group">
            <div className="ms-note__t">{formatDateTime(names.created_at, locale)} · {t(`ops.bench.names.status.${names.status}`)}{names.engine ? ` · ${names.engine}` : ""}</div>
            {names.summary ? (() => {
              const s = names.summary;
              const pc = (a: number, b: number) => (b > 0 ? new Intl.NumberFormat(locale, { style: "percent", maximumFractionDigits: 0 }).format(a / b) : "–");
              return (<>
                <p className="ms-cap">{t("ops.bench.names.ours", { caught: pc(s.ours_caught ?? 0, s.should ?? 0), wrong: pc(s.ours_wrong ?? 0, s.should_not ?? 0), n: num(s.should ?? 0) })}</p>
                <p className="ms-cap">{t("ops.bench.names.theirs", { caught: pc(s.theirs_caught ?? 0, s.should ?? 0), wrong: pc(s.theirs_wrong ?? 0, s.should_not ?? 0) })}</p>
                <p className="ms-cap">{t("ops.bench.names.either", { caught: pc(s.either_caught ?? 0, s.should ?? 0), wrong: pc(s.either_wrong ?? 0, s.should_not ?? 0) })}</p>
              </>);
            })() : null}
            {names.error ? <p className="ms-cap">{names.error}</p> : null}
            {cuts.length > 0 ? (
              <div className="ms-table-wrap"><table className="ms-table">
                <thead><tr><th>{t("ops.bench.names.cutWho")}</th><th>{t("ops.bench.names.cut")}</th><th>{t("ops.bench.names.cutCaught")}</th><th>{t("ops.bench.names.cutWrong")}</th></tr></thead>
                <tbody>{cuts.map((c) => (
                  <tr key={`${c.who}${c.cut}`}><td>{t(`ops.bench.names.who.${c.who}`)}</td><td className="num">{c.who === "ours" ? `${Math.round(c.cut * 100)}%` : num(c.cut)}</td>
                    <td className="num">{pct(c.caught, c.should)}</td><td className="num">{pct(c.wrong, c.should_not)}</td></tr>
                ))}</tbody>
              </table></div>
            ) : null}
            {missed.length > 0 ? (<>
              <p className="ms-cap"><b>{t("ops.bench.names.missed")}</b></p>
              <div className="ms-table-wrap"><table className="ms-table">
                <thead><tr><th>{t("ops.bench.names.latin")}</th><th>{t("ops.bench.names.arabic")}</th><th>{t("ops.bench.names.guess")}</th><th>{t("ops.bench.names.scores")}</th></tr></thead>
                <tbody>{missed.map((m, k) => (
                  <tr key={k}><td dir="ltr"><bdi>{m.latin}</bdi></td><td dir="rtl" lang="ar"><bdi>{m.arabic}</bdi></td><td dir="rtl" lang="ar"><bdi>{m.guess ?? "–"}</bdi></td>
                    <td className="num">{`${Math.round(m.ours * 100)}% · ${m.theirs === null ? "–" : num(Math.round(m.theirs))}`}</td></tr>
                ))}</tbody>
              </table></div>
            </>) : null}
          </div>
        ) : null}
        {lead ? (
          <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} />
            <button type="submit" name="action" value="bench_names" className="ms-btn ms-btn--sm ms-btn--quiet" disabled={names?.status === "queued" || names?.status === "running"}>{t("ops.bench.names.run")}</button></form>
        ) : null}
        <p className="ms-cap">{t("ops.bench.names.credit")}</p>
      </Panel>
    </>
  );
}

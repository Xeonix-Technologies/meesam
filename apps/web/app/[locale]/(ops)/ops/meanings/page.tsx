import { notFound } from "next/navigation";
import { leadOnly } from "@/lib/opsGuard";
import { formatDate, formatDateTime, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel } from "@/components/ms";
import { AutoRefresh } from "@/components/AutoRefresh";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { listMeaningRuns, listWordedIssues, logoPrice, meaningGate, READ_MODELS } from "@/lib/ops";

export const dynamic = "force-dynamic";

/**
 * Operations Console → Meanings (migration 0149; Founder agreed 4 Dec 2026). The AI reader gives the dictionary meaning
 * of each wording of one issue and of the watched trademarks of its registry; marks that mean the same are alerted, strict
 * to begin with. Nothing starts by itself; one issue until the Founder has seen its cost.
 */
export default async function OpsMeaningsPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  await leadOnly();
  const t = translator(locale);
  const session = await getSession();
  const lead = session ? (await staffRoles(session)).includes("watch_lead") : false;
  const [runs, gate, issues] = await Promise.all([listMeaningRuns(), meaningGate(), listWordedIssues()]);
  const askable = issues.filter((i) => gate.wider || !gate.first_issue || i.issue_id === gate.first_issue);
  const usd = (n: number) => new Intl.NumberFormat(locale, { style: "currency", currency: "USD", maximumFractionDigits: 2 }).format(n);
  const num = (n: number) => new Intl.NumberFormat(locale).format(n);
  const pct = new Intl.NumberFormat(locale, { style: "percent", maximumFractionDigits: 0 }).format(gate.weight);
  const ERRORS = ["oneIssue", "off", "readReuse", "active", "none", "many", "readInput", "generic"];
  return (
    <>
      {runs.some((r) => r.status === "queued" || r.status === "reading") ? <AutoRefresh seconds={15} /> : null}
      <PageHead title={t("ops.meanings.title")} sub={t("ops.meanings.sub", { weight: pct })} />
      {saved && ["asked", "stopped"].includes(saved) ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`ops.meanings.saved.${saved}`)}</div></div> : null}
      {error && ERRORS.includes(error) ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.meanings.errors.${error}`)}</div></div> : null}
      <Panel title={t("ops.meanings.run")}>
        <p className="ms-cap">{t(gate.wider ? "ops.meanings.gateOpen" : "ops.meanings.gateOne")}</p>
        {lead && gate.on ? (askable.length === 0 ? <p className="ms-sub">{t("ops.meanings.noIssues")}</p> : (
          <form method="post" action="/api/ops" className="ops-form" style={{ borderBlockStart: 0, paddingBlockStart: 0, marginBlockStart: 0 }}>
            <input type="hidden" name="locale" value={locale} />
            <label className="ms-field ops-form__wide"><span className="ms-field__l">{t("ops.reading.issue")}</span>
              <select className="ms-input" name="id" required>{askable.map((i) => <option key={i.issue_id} value={i.issue_id}>{`${i.code} · ${i.issue_no}${i.published_on ? ` · ${formatDate(i.published_on, locale)}` : ""} · ${t("ops.meanings.marks", { n: num(i.marks) })}`}</option>)}</select>
            </label>
            <label className="ms-field"><span className="ms-field__l">{t("ops.reading.model")}</span>
              <select className="ms-input" name="model" defaultValue="claude-haiku-5-5">{READ_MODELS.map((m) => <option key={m} value={m}>{t(`ops.reading.models.${m}`)}</option>)}</select>
            </label>
            <div><button type="submit" name="action" value="meaning_run" className="ms-btn">{t("ops.meanings.start")}</button></div>
            <p className="ms-cap ops-form__wide">{t("ops.meanings.hint")}</p>
          </form>
        )) : null}
      </Panel>
      <Panel title={t("ops.meanings.runs")}>
        {runs.length === 0 ? <p className="ms-sub">{t("ops.meanings.noRuns")}</p> : (
          <div className="ops-list">
            {runs.map((r) => {
              const price = logoPrice(r.model);
              const cost = price ? (r.input_tokens * price.in + r.output_tokens * price.out) / 1_000_000 : null;
              const per = r.items_read > 0 ? Math.round((r.input_tokens + r.output_tokens) / r.items_read) : 0;
              return (
                <div key={r.id} className="ms-note" role="group">
                  <div className="ms-note__t"><span className="num">{r.code}</span> · {r.issue_no}{r.published_on ? ` · ${formatDate(r.published_on, locale)}` : ""} · <b>{t(`ops.meanings.status.${r.status}`)}</b></div>
                  <div className="ms-cap">{t(`ops.reading.models.${r.model}`)}{r.started_at ? ` · ${formatDateTime(r.started_at, locale)}` : ""}</div>
                  <div>{t("ops.meanings.counts", { read: num(r.items_read), total: num(r.items_total), meanings: num(r.meanings), alerts: num(r.alerts ?? 0) })}</div>
                  <div className="ms-cap">{t("ops.meanings.tokens", { requests: num(r.requests), in: num(r.input_tokens), out: num(r.output_tokens), s: num(r.seconds ?? 0), per: num(per) })}</div>
                  <div><b>{cost !== null ? t("ops.meanings.cost", { cost: usd(cost), per: r.items_read > 0 ? usd(cost / r.items_read) : "—" }) : t("ops.meanings.noPrice")}</b></div>
                  {r.error ? <div className="ms-cap">{r.error}</div> : null}
                  {lead && (r.status === "queued" || r.status === "reading") ? (
                    <form method="post" action="/api/ops"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={r.id} />
                      <button type="submit" name="action" value="meaning_stop" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.meanings.stop")}</button></form>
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

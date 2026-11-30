import Link from "next/link";
import { notFound } from "next/navigation";
import { formatDate, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel, Table } from "@/components/ms";
import { getFigures, listFigureRegistries } from "@/lib/ops";
import { AgentFigures } from "@/components/AgentFigures";

export const dynamic = "force-dynamic";

/**
 * Operations Console → Figures (Founder, 29 Nov 2026): what the bulletins Meesam has read add up to, per registry:
 * marks per month, national or international, the agents named most often, the applicants' countries and the notices
 * by kind. For Meesam's own use: staff only, counted only where the re-use register allows deriving, never a contact
 * list and never shown to an account (rule 13).
 */
export default async function OpsFiguresPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ registry?: string }> }) {
  const { locale } = await params;
  const { registry } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const registries = await listFigureRegistries();
  const code = registries.find((r) => r.code === registry)?.code ?? registries[0]?.code ?? null;
  // every agent name is listed (Founder, 29 Nov 2026: "list all of them"); the ceiling only guards the page against a runaway list
  const f = code ? await getFigures(code, 5000) : null;
  const n = (v: number) => new Intl.NumberFormat(locale).format(v);
  const total = f ? f.months.reduce((a, m) => a + m.national + m.international, 0) : 0;
  const national = f ? f.months.reduce((a, m) => a + m.national, 0) : 0;
  const peak = f ? Math.max(1, ...f.months.map((m) => m.national + m.international)) : 1;
  // a row for each year, growing as issues are loaded, older years included when they are added (Founder, 30 Nov 2026)
  const years = f ? [...f.months.reduce((a, m) => { const y = m.month.slice(0, 4); const r = a.get(y) ?? { year: y, issues: 0, national: 0, international: 0 }; r.issues += m.issues; r.national += m.national; r.international += m.international; return a.set(y, r); }, new Map<string, { year: string; issues: number; national: number; international: number }>()).values()].sort((a, b) => a.year.localeCompare(b.year)) : [];
  const peakYear = Math.max(1, ...years.map((y) => y.national + y.international));
  const pct = (v: number, of: number) => (of > 0 ? `${new Intl.NumberFormat(locale, { maximumFractionDigits: 1 }).format((v * 100) / of)}%` : "—");
  const bar = (v: number, of: number) => <span className="fig-bar" aria-hidden="true"><span style={{ inlineSize: `${Math.round((v * 100) / of)}%` }} /></span>;
  return (
    <>
      <PageHead title={t("ops.figures.title")} sub={t("ops.figures.sub")} />
      {!f || !code ? <Panel><p className="ms-sub">{t("ops.figures.none")}</p></Panel> : (
        <>
          <div className="ms-row" style={{ marginBlockEnd: 12 }}>
            {registries.map((r) => <Link key={r.code} href={`/${locale}/ops/figures?registry=${r.code}`} className={r.code === code ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"}><span className="num">{r.code}</span> · {n(r.marks)}</Link>)}
          </div>
          <Panel title={t("ops.figures.totals")}>
            <dl className="ops-facts">
              <div><dt>{t("ops.figures.marks")}</dt><dd className="num">{n(total)}</dd></div>
              <div><dt>{t("ops.figures.national")}</dt><dd><span className="num">{n(national)}</span> · {pct(national, total)}</dd></div>
              <div><dt>{t("ops.figures.international")}</dt><dd><span className="num">{n(total - national)}</span> · {pct(total - national, total)}</dd></div>
              <div><dt>{t("ops.figures.issues")}</dt><dd className="num">{n(f.months.reduce((a, m) => a + m.issues, 0))}</dd></div>
              <div><dt>{t("ops.figures.agentNames")}</dt><dd className="num">{n(f.agentNames)}</dd></div>
              <div><dt>{t("ops.figures.unnamed")}</dt><dd><span className="num">{n(f.unnamed)}</span> · {pct(f.unnamed, total)}</dd></div>
            </dl>
            {f.waiting ? <p className="ms-cap">{t("ops.figures.waiting", { n: n(f.waiting) })}</p> : null}
          </Panel>
          <Panel title={t("ops.figures.perYear")} sub={t("ops.figures.perYearSub")}>
            <Table head={[t("ops.figures.year"), t("ops.figures.issues"), t("ops.figures.national"), t("ops.figures.international"), t("ops.figures.marks"), ""]}>
              {years.map((y) => (
                <tr key={y.year}><td className="num">{y.year}</td><td className="num">{n(y.issues)}</td><td className="num">{n(y.national)}</td><td className="num">{n(y.international)}</td>
                  <td className="num"><b>{n(y.national + y.international)}</b></td><td>{bar(y.national + y.international, peakYear)}</td></tr>
              ))}
            </Table>
          </Panel>
          <div className="fig-grid">
            <Panel title={t("ops.figures.perMonth")} sub={t("ops.figures.perMonthSub")}>
              <Table head={[t("ops.figures.month"), t("ops.figures.issues"), t("ops.figures.national"), t("ops.figures.international"), t("ops.figures.marks"), ""]}>
                {f.months.map((m) => (
                  <tr key={m.month}><td className="num">{m.month}</td><td className="num">{n(m.issues)}</td><td className="num">{n(m.national)}</td><td className="num">{n(m.international)}</td>
                    <td className="num"><b>{n(m.national + m.international)}</b></td><td>{bar(m.national + m.international, peak)}</td></tr>
                ))}
              </Table>
            </Panel>
            <Panel title={t("ops.figures.countries")} sub={t("ops.figures.countriesSub")}>
              <Table head={[t("ops.figures.country"), t("ops.figures.marks"), t("ops.figures.share")]}>
                {f.countries.map((c) => <tr key={c.country ?? "-"}><td className="num">{c.country ?? t("ops.figures.notRead")}</td><td className="num">{n(c.marks)}</td><td className="num">{pct(c.marks, total)}</td></tr>)}
              </Table>
              <h3 className="ms-panel__title" style={{ marginBlockStart: 16 }}>{t("ops.figures.notices")}</h3>
              <Table head={[t("ops.figures.kind"), t("ops.figures.count")]}>
                {f.parts.map((p) => <tr key={p.part}><td>{t(`news.parts.${p.part}`)}</td><td className="num">{n(p.notices)}</td></tr>)}
              </Table>
            </Panel>
          </div>
          <Panel title={`${t("ops.figures.agents")} · ${f.agents.length}`} sub={t("ops.figures.agentsSub")}>
            <AgentFigures
              rows={f.agents.map((x, i) => ({ rank: i + 1, name: x.name, marks: n(x.marks), share: pct(x.marks, total), national: n(x.national), international: n(x.international),
                                              seen: `${formatDate(x.first, locale)} – ${formatDate(x.last, locale)}` }))}
              labels={{ search: t("ops.figures.search"), found: t("ops.figures.found", { n: "{n}", of: "{of}" }), none: t("ops.figures.noMatch"),
                        head: ["#", t("ops.figures.agent"), t("ops.figures.marks"), t("ops.figures.share"), t("ops.figures.national"), t("ops.figures.international"), t("ops.figures.seen")] }} />
          </Panel>
          <p className="ms-cap">{t("ops.figures.rule")}</p>
        </>
      )}
    </>
  );
}

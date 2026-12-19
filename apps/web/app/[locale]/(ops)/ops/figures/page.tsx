import Link from "next/link";
import { notFound } from "next/navigation";
import { formatDate, isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel, Table } from "@/components/ms";
import { getFigures, listFigureRegistries, figuresCountedAt, listNameGroups, type NameGroup } from "@/lib/ops";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { AgentFigures } from "@/components/AgentFigures";
import { MonthFigures } from "@/components/MonthFigures";

export const dynamic = "force-dynamic";

/**
 * Operations Console → Figures (Founder, 29 Nov 2026): what the bulletins Meesam has read add up to, per registry:
 * marks per month, national or international, the agents named most often, the applicants' countries and the notices
 * by kind. For Meesam's own use: staff only, counted only where the re-use register allows deriving, never a contact
 * list and never shown to an account (rule 13).
 */
export default async function OpsFiguresPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ registry?: string; saved?: string; error?: string; list?: string }> }) {
  const { locale } = await params;
  const { registry, saved, error, list } = await searchParams;
  if (!isLocale(locale)) notFound();
  // Founder ruling 19 Dec 2026 ("Close Figures to reviewers"): the watch operations lead and System Administrators only
  const session = await getSession();
  const roles = session ? await staffRoles(session) : [];
  if (!session || !(roles.includes("watch_lead") || roles.includes("system_admin"))) notFound();
  const t = translator(locale);
  const [registries, countedAt] = await Promise.all([listFigureRegistries(), figuresCountedAt()]);
  const code = registries.find((r) => r.code === registry)?.code ?? registries[0]?.code ?? null;
  // every agent name is listed (Founder, 29 Nov 2026: "list all of them"); the ceiling only guards the page against a runaway list
  const t0 = Date.now();
  // the figures and the name proposals are asked for side by side (19 Dec 2026): neither waits for the other
  let figuresMs = 0;
  const figuresAsked = code ? getFigures(code, 5000).then((x) => { figuresMs = Date.now() - t0; return x; }) : Promise.resolve(null);
  figuresAsked.catch(() => undefined);
  const n = (v: number) => new Intl.NumberFormat(locale).format(v);
  // the month a name was first and last printed: the day adds nothing in this table and the short form keeps it narrow
  const monthOf = (d: string) => new Intl.DateTimeFormat(locale, { month: "short", year: "numeric", timeZone: "UTC" }).format(new Date(`${d.slice(0, 10)}T00:00:00Z`));
  // names printed in more than one way wait for a person's decision (0132): the lead and System Administrators see how many
  const decides = roles.includes("watch_lead") || roles.includes("system_admin");
  const none: NameGroup[] = [];
  const [bySpelling, byWording] = session && decides && code
    ? await Promise.all([listNameGroups(session, code, "spelling"), listNameGroups(session, code, "wording")]).catch(() => [none, none] as const) : [none, none] as const;
  const namesMs = Date.now() - t0;
  const f = await figuresAsked;
  // the page's parts, timed (the page timing of 18 Dec 2026 reported 24 s): a line only when they are slow
  if (Date.now() - t0 > 1500) console.log(`figures.timing total=${Date.now() - t0} figures=${figuresMs} names=${namesMs} groups=${bySpelling.length + byWording.length}`);
  const total = f ? f.months.reduce((a, m) => a + m.national + m.international, 0) : 0;
  const national = f ? f.months.reduce((a, m) => a + m.national, 0) : 0;
  // a row for each year, growing as issues are loaded, older years included when they are added (Founder, 30 Nov 2026)
  const years = f ? [...f.months.reduce((a, m) => { const y = m.month.slice(0, 4); const r = a.get(y) ?? { year: y, issues: 0, national: 0, international: 0 }; r.issues += m.issues; r.national += m.national; r.international += m.international; return a.set(y, r); }, new Map<string, { year: string; issues: number; national: number; international: number }>()).values()].sort((a, b) => a.year.localeCompare(b.year)) : [];
  const peakYear = Math.max(1, ...years.map((y) => y.national + y.international));
  const pct = (v: number, of: number) => (of > 0 ? `${new Intl.NumberFormat(locale, { maximumFractionDigits: 1 }).format((v * 100) / of)}%` : "—");
  const bar = (v: number, of: number) => <span className="fig-bar" aria-hidden="true"><span style={{ inlineSize: `${Math.round((v * 100) / of)}%` }} /></span>;
  return (
    <>
      <PageHead title={t("ops.figures.title")} sub={t("ops.figures.sub")} />
      {countedAt ? <p className="ms-cap">{t("ops.figures.countedAt", { at: new Intl.DateTimeFormat(locale, { dateStyle: "medium", timeStyle: "short", timeZone: "Asia/Dubai" }).format(new Date(countedAt)) })}</p> : null}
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
              <MonthFigures months={f.months} locale={locale} labels={{ year: t("ops.figures.year"), month: t("ops.figures.month"), issues: t("ops.figures.issues"), national: t("ops.figures.national"), international: t("ops.figures.international"), marks: t("ops.figures.marks") }} />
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
          {/* the registry's own list of registered agents (Founder, 1 Dec 2026): names only, pasted by the lead; its names get a star below */}
          <Panel title={t("ops.figures.registered.title")} sub={t("ops.figures.registered.sub")}>
            {saved === "list" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.figures.registered.saved")}</div></div> : null}
            {error && error !== "move" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.figures.registered.errors.${error === "noNames" ? "noNames" : "generic"}`)}</div></div> : null}
            {f.registered.total > 0 ? (
              <>
                <p><span className="fig-star" aria-hidden="true">★</span> {t("ops.figures.registered.state", { total: n(f.registered.total), seen: n(f.registered.seen), unseen: n(f.registered.unseen.length), date: f.registered.loaded_at ? formatDate(f.registered.loaded_at.slice(0, 10), locale) : "—" })}</p>
                {f.registered.unseen.length > 0 ? <details><summary className="ms-cap">{t("ops.figures.registered.unseen", { n: n(f.registered.unseen.length) })}</summary><p className="ms-cap" dir="auto">{f.registered.unseen.join(" · ")}</p></details> : null}
              </>
            ) : <p className="ms-sub">{t("ops.figures.registered.none")}</p>}
            {/* open and plain while no list is held, so that the box cannot be missed; folded behind a button once one is */}
            <details open={f.registered.total === 0} style={{ marginBlockStart: 10 }}>
              <summary className="ms-btn ms-btn--sm ms-btn--quiet" style={{ display: "inline-block", cursor: "pointer", marginBlockEnd: 10 }}>{t(f.registered.total > 0 ? "ops.figures.registered.replace" : "ops.figures.registered.load")}</summary>
              <form method="post" action="/api/ops/figures">
                <input type="hidden" name="locale" value={locale} /><input type="hidden" name="registry" value={code ?? ""} />
                <label className="ms-field"><span className="ms-field__l">{t("ops.figures.registered.names")}</span>
                  <textarea className="ms-input grow-text" name="names" rows={6} dir="auto" required /></label>
                <p className="ms-cap">{t("ops.figures.registered.hint")}</p>
                <button type="submit" className="ms-btn ms-btn--sm">{t("ops.figures.registered.save")}</button>
              </form>
            </details>
          </Panel>
          {decides ? (
            <Panel title={t("ops.figures.names.title")} sub={t("ops.figures.names.sub")}>
              <p>{t("ops.figures.names.state", { spelling: n(bySpelling.length), wording: n(byWording.length) })}</p>
              <Link href={`/${locale}/ops/figures/names?registry=${code}`} className="ms-btn ms-btn--sm">{t("ops.figures.names.review")}</Link>
            </Panel>
          ) : null}
          <div id="agents" />
          {error === "move" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t("ops.figures.kinds.notMoved")}</div></div> : null}
          {saved === "known" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.figures.known.saved")}</div></div> : null}
          {saved === "moved" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.figures.kinds.moved")}</div></div> : null}
          <Panel title={`${t("ops.figures.agents")} · ${f.agents.length < f.agentNames ? t("ops.figures.shownOf", { n: n(f.agents.length), of: n(f.agentNames) }) : n(f.agents.length)}`} sub={t("ops.figures.agentsSub")}>
            <AgentFigures locale={locale} registry={code} canMove={decides} start={list === "owner" ? "owner" : "agent"}
              rows={f.agents.map((x, i) => ({ rank: i + 1, id: x.key, count: x.marks, kind: x.kind, placed: x.placed, known: x.known, name: x.name, marks: n(x.marks), share: pct(x.marks, total),
                                              seen: `${monthOf(x.first)} – ${monthOf(x.last)}`, registered: x.registered,
                                              spellings: x.spellings > 1 ? t("ops.figures.names.spellings", { n: n(x.spellings) }) : undefined,
                                              years: years.map((y) => (x.years[y.year] ? n(x.years[y.year]!) : "")) }))}
              labels={{ search: t("ops.figures.search"), found: t("ops.figures.found", { n: "{n}", of: "{of}" }), none: t("ops.figures.noMatch"),
                        star: t("ops.figures.registered.star"), onlyStar: t("ops.figures.registered.only"),
                        agents: t("ops.figures.kinds.agents"), owners: t("ops.figures.kinds.owners"), ownersNote: t("ops.figures.kinds.ownersNote"), toOwners: t("ops.figures.kinds.toOwners"), toAgents: t("ops.figures.kinds.toAgents"),
                        placed: t("ops.figures.kinds.placed"), show: t("ops.figures.kinds.show"), hide: t("ops.figures.kinds.hide"), bandSum: t("ops.figures.kinds.bandSum", { names: "{names}", marks: "{marks}" }), allBands: t("ops.figures.kinds.allBands"), seeMarks: t("ops.figures.names.seeMarks"), knownStar: t("ops.figures.known.star"), addKnown: t("ops.figures.known.add"), removeKnown: t("ops.figures.known.remove"),
                        bands: [t("ops.figures.kinds.bands.b100"), t("ops.figures.kinds.bands.b50"), t("ops.figures.kinds.bands.b10"), t("ops.figures.kinds.bands.b2"), t("ops.figures.kinds.bands.b1")],
                        head: ["#", t("ops.figures.agent"), t("ops.figures.marks"), t("ops.figures.share"), ...years.map((y) => y.year), t("ops.figures.seen")] }} />
          </Panel>
          <p className="ms-cap">{t("ops.figures.rule")}</p>
        </>
      )}
    </>
  );
}

import Link from "next/link";
import { notFound } from "next/navigation";
import { isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel, Table } from "@/components/ms";
import { listFigureRegistries, listNameGroups, listNearNames } from "@/lib/ops";
import type { NearSign } from "@/lib/agentNames";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";

export const dynamic = "force-dynamic";
const PAGE = 100;

/**
 * Operations Console → Figures → names printed in more than one way (Founder, 1 Dec 2026: "show me which need to be
 * merged before you do and I will approve it"). Meesam proposes groups; the watch operations lead or a System
 * Administrator chooses for each: the same office, different, or later. Spelling groups come first; the wording
 * groups follow when no spelling group is left. Nothing is counted together without a decision made here.
 */
export default async function OpsFigureNamesPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ registry?: string; level?: string; saved?: string; joined?: string; error?: string }> }) {
  const { locale } = await params;
  const { registry, level: asked, saved, joined, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const session = await getSession();
  const roles = session ? await staffRoles(session) : [];
  if (!session || !(roles.includes("watch_lead") || roles.includes("system_admin"))) notFound();
  const t = translator(locale);
  const n = (v: number) => new Intl.NumberFormat(locale).format(v);
  const registries = await listFigureRegistries();
  const code = registries.find((r) => r.code === registry)?.code ?? registries[0]?.code ?? null;
  if (!code) notFound();
  const [spelling, wording] = await Promise.all([listNameGroups(session, code, "spelling"), listNameGroups(session, code, "wording")]);
  // spelling first, then wording, then the names that are nearly the same across the whole list (0135)
  const level: "spelling" | "wording" | "near" = asked === "near" || asked === "wording" || asked === "spelling" ? asked : spelling.length > 0 ? "spelling" : wording.length > 0 ? "wording" : "near";
  // the near names are worked out only when their tab is open: every name of the registry is compared
  // a failure here must not take the whole page away: the other two tabs and the box below still work
  let nearFailed = false;
  const near = level === "near" ? await listNearNames(session, code).catch((e: unknown) => {
    console.error(JSON.stringify({ level: "error", at: "ops.figures.names.near", message: ((e as Error & { cause?: { message?: string } }).cause?.message ?? (e as Error).message ?? "").slice(0, 300) }));
    nearFailed = true; return [];
  }) : [];
  const groups = level === "near" ? near.map((c) => ({ key: "", marks: c.marks, shared: c.shared, names: c.names.map((x) => ({ ...x, decided: false })) }))
    : (level === "spelling" ? spelling : wording).map((g) => ({ ...g, shared: [] as NearSign[], names: g.names.map((x) => ({ ...x, core: "", cores: [] as string[], key: "", box: null as string | null, also: [] as { name: string; marks: number }[] })) }));
  const marksOf = (name: string) => `/${locale}/ops/figures/marks?registry=${code}&name=${encodeURIComponent(name)}`;
  // a line of the near tab can hold several printed spellings already counted together: its marks are all of theirs
  const marksOfLine = (x: { name: string; key: string; also: unknown[] }) => (x.key && x.also.length > 0 ? `/${locale}/ops/figures/marks?registry=${code}&key=${encodeURIComponent(x.key)}` : marksOf(x.name));
  const shown = groups.slice(0, PAGE);
  const back = `/${locale}/ops/figures?registry=${code}`;
  return (
    <>
      <PageHead title={t("ops.figures.names.title")} sub={t("ops.figures.names.sub")} />
      <div className="ms-row" style={{ marginBlockEnd: 12 }}>
        {(["spelling", "wording", "near"] as const).map((l) => (
          <Link key={l} href={`/${locale}/ops/figures/names?registry=${code}&level=${l}`} className={l === level ? "ms-btn ms-btn--sm" : "ms-btn ms-btn--sm ms-btn--quiet"}>
            {t(`ops.figures.names.levels.${l}.title`)}{l === "near" ? (level === "near" ? ` · ${n(near.length)}` : "") : ` · ${n((l === "spelling" ? spelling : wording).length)}`}
          </Link>
        ))}
        <Link href={back} className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.figures.names.back")}</Link>
      </div>
      {saved !== undefined ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{Number(saved) > 0 ? t("ops.figures.names.saved", { n: n(Number(saved)) }) : t("ops.figures.names.savedNone")}</div></div> : null}
      {joined !== undefined ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t("ops.figures.names.join.saved", { n: n(Number(joined) || 0) })}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(error === "joinMissing" ? "ops.figures.names.join.missing" : error === "joinFew" ? "ops.figures.names.join.few" : "ops.figures.names.error")}</div></div> : null}
      <Panel title={t(`ops.figures.names.levels.${level}.title`)} sub={t(`ops.figures.names.levels.${level}.sub`)}>
        {nearFailed ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t("ops.figures.names.nearFailed")}</div></div> : null}
        {level === "near" && shown.length > 0 ? <p className="ms-cap">{t("ops.figures.names.tickNote")}</p> : null}
        {shown.length === 0 ? <p className="ms-sub">{t("ops.figures.names.noneLeft")}</p> : (
          <form method="post" action="/api/ops/figures/names">
            <input type="hidden" name="locale" value={locale} /><input type="hidden" name="registry" value={code} /><input type="hidden" name="level" value={level} />
            {groups.length > shown.length ? <p className="ms-cap">{t("ops.figures.names.more", { n: n(shown.length), of: n(groups.length) })}</p> : null}
            <Table head={[t("ops.figures.names.head.decision"), t("ops.figures.names.head.names"), t("ops.figures.names.head.marks")]}>
              {shown.map((g, i) => (
                <tr key={g.key || i}>
                  <td>
                    {level === "near"
                      ? <><input type="hidden" name={`n${i}`} value={JSON.stringify(g.names.map((x) => x.name))} /><input type="hidden" name={`c${i}`} value={JSON.stringify(g.names.map((x) => x.core))} /><input type="hidden" name={`a${i}`} value={JSON.stringify(g.names.map((x) => x.cores))} /></>
                      : <input type="hidden" name={`k${i}`} value={g.key} />}
                    {/* spelling groups are the same letters, so "same" is offered first; a wording group is left for the person to judge */}
                    <select className="ms-input" style={{ inlineSize: "auto", minInlineSize: 220 }} name={`d${i}`} id={`d${i}`} defaultValue={level === "spelling" ? "same" : "later"} aria-label={t("ops.figures.names.head.decision")}>
                      <option value="same">{t("ops.figures.names.same")}</option>
                      <option value="apart">{t("ops.figures.names.apart")}</option>
                      <option value="later">{t("ops.figures.names.later")}</option>
                    </select>
                  </td>
                  <td>{g.names.map((x, k) => (
                    <div key={k} className="ms-row" style={{ gap: 6, alignItems: "baseline" }}>
                      {/* a cluster of near names can hold one that is another office: a name whose tick is taken off is left out of "same office" and kept apart from the others */}
                      {level === "near" ? <input type="checkbox" name={`p${i}_${k}`} id={`p${i}_${k}`} value="1" defaultChecked aria-label={t("ops.figures.names.tick")} /> : null}
                      <span><bdi>{x.name}</bdi> <span className="ms-cap">· {t("ops.figures.names.marksOf", { n: n(x.marks) })}{x.decided ? ` · ${t("ops.figures.names.decided")}` : ""}{x.box ? ` · ${t("ops.figures.names.box", { n: x.box })}` : ""} · <a href={marksOfLine(x)} target="_blank" rel="noopener">{t("ops.figures.names.seeMarks")}</a></span>
                        {x.also.length > 0 ? <span className="ms-cap" style={{ display: "block" }}>{t("ops.figures.names.alsoPrinted", { n: n(x.also.length) })}: {x.also.map((y, j) => <span key={j}>{j > 0 ? " · " : ""}<bdi>{y.name}</bdi> ({n(y.marks)})</span>)}</span> : null}</span>
                    </div>
                  ))}</td>
                  <td className="num"><b>{n(g.marks)}</b>{g.shared.map((k) => <div key={k}><span className="flag flag-green">{t(`ops.figures.names.shares.${k}`)}</span></div>)}</td>
                </tr>
              ))}
            </Table>
            <input type="hidden" name="count" value={shown.length} />
            <button type="submit" className="ms-btn" style={{ marginBlockStart: 12 }}>{t("ops.figures.names.save")}</button>
          </form>
        )}
      </Panel>
      {/* names that are one office although a real word differs: Meesam cannot propose these, so the person names them (0134) */}
      <Panel title={t("ops.figures.names.join.title")} sub={t("ops.figures.names.join.sub")}>
        <form method="post" action="/api/ops/figures/names">
          <input type="hidden" name="locale" value={locale} /><input type="hidden" name="registry" value={code} /><input type="hidden" name="level" value={level} />
          <label className="ms-field"><span className="ms-field__l">{t("ops.figures.names.join.names")}</span>
            <textarea className="ms-input grow-text" name="names" id="join-names" rows={3} dir="auto" required /></label>
          <button type="submit" name="action" value="join" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.figures.names.join.do")}</button>
        </form>
      </Panel>
      <p className="ms-cap">{t("ops.figures.rule")}</p>
    </>
  );
}

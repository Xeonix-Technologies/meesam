import Link from "next/link";
import { notFound } from "next/navigation";
import { isLocale, translator } from "@meesam/i18n";
import { PageHead, Panel } from "@/components/ms";
import { getSession } from "@/lib/session";
import { staffRoles } from "@/lib/staff";
import { LABEL_KINDS, labelCounts, listWordEquiv, marksWithMeaning, nextLabelPair, wordEquivCounts } from "@/lib/ops";

export const dynamic = "force-dynamic";

/**
 * Operations Console → UAE pairs (migration 0160; Founder, 4 Dec 2026). Meesam's own UAE test set, judged by the watch
 * team from what the registry published: pairs of words, pictures and meanings, each mark's two scripts, and word pairs
 * from marks printed in both scripts. "Alike" and "not alike" become Test bench pairs; word pairs are kept as data.
 */
export default async function OpsLabelsPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ kind?: string; saved?: string; error?: string }> }) {
  const { locale } = await params;
  const { kind: kindRaw, saved, error } = await searchParams;
  if (!isLocale(locale)) notFound();
  const t = translator(locale);
  const session = await getSession();
  const roles = session ? await staffRoles(session) : [];
  const may = roles.includes("watch_lead") || roles.includes("publication_reviewer");
  const registry = "AE";
  const kind = kindRaw === "wordpairs" || (LABEL_KINDS as readonly string[]).includes(kindRaw ?? "") ? kindRaw! : "words";
  const [counts, pair, equiv, equivCounts] = await Promise.all([
    labelCounts(registry), kind === "wordpairs" ? Promise.resolve(null) : nextLabelPair(registry, kind),
    kind === "wordpairs" ? listWordEquiv(registry) : Promise.resolve([]), wordEquivCounts(registry)]);
  const meant = kind === "meaning" ? await marksWithMeaning(registry) : -1;
  const num = (n: number) => new Intl.NumberFormat(locale).format(n);
  const of = (k: string) => counts.filter((c) => c.kind === k);
  const open = (k: string) => of(k).filter((c) => c.answer === null).reduce((a, c) => a + c.n, 0);
  const done = (k: string) => of(k).filter((c) => c.answer !== null).reduce((a, c) => a + c.n, 0);
  const words = (x: { en?: string; ar?: string }) => [x.en, x.ar].filter(Boolean).join(" · ") || t("ops.labels.noWords");
  const answers = kind === "bilingual" ? ["sound", "translation", "unrelated", "unsure"] : ["alike", "not_alike", "unsure"];
  const pic = (issue: string | null, mark: string) => (issue ? `/api/ops/picture?issue=${issue}&mark=${mark}` : null);
  const eng = pair?.engine ?? {};
  return (
    <>
      <PageHead title={t("ops.labels.title")} sub={t("ops.labels.sub")} />
      {saved === "draw" || saved === "harvest" ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`ops.labels.saved.${saved}`)}</div></div> : null}
      {error === "reuse" || error === "generic" ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.labels.errors.${error}`)}</div></div> : null}
      <nav className="tabs" aria-label={t("ops.labels.title")}>
        {[...LABEL_KINDS, "wordpairs"].map((k) => (
          <Link key={k} href={`/${locale}/ops/labels?kind=${k}`} className={k === kind ? "active" : ""} aria-current={k === kind ? "page" : undefined}>
            {t(`ops.labels.kind.${k}`)}{k === "wordpairs" ? "" : ` · ${num(done(k))}/${num(done(k) + open(k))}`}
          </Link>
        ))}
      </nav>
      {kind !== "wordpairs" ? (
        <Panel title={t(`ops.labels.kind.${kind}`)}>
          <p className="ms-cap">{t(`ops.labels.how.${kind}`)}</p>
          {pair ? (
            <div className="ms-note" role="group">
              <div className="lbl-pair">
                {[{ text: pair.a_text, issue: pair.a_issue, mark: pair.a_mark_id, has: pair.a_pic, no: pair.a_no, cls: pair.a_classes },
                  ...(kind === "bilingual" ? [] : [{ text: pair.b_text, issue: pair.b_issue, mark: pair.b_mark_id, has: pair.b_pic, no: pair.b_no, cls: pair.b_classes }])].map((m, k) => (
                  <div key={k} className="lbl-side">
                    {kind === "picture" && m.has && pic(m.issue, m.mark) ? <img src={pic(m.issue, m.mark)!} alt={t("ops.labels.picture")} className="lbl-img" /> : null}
                    <div className="ms-note__t"><bdi>{words(m.text)}</bdi></div>
                    <div className="ms-cap">{t("ops.labels.markLine", { no: m.no ?? "–", classes: (m.cls ?? []).join(", ") || "–" })}
                      {m.issue ? <> · <a href={`/api/ops/page?issue=${m.issue}&mark=${m.mark}&locale=${locale}#view=FitH`} target="_blank" rel="noopener noreferrer">{t("ops.labels.printed")}</a></> : null}</div>
                  </div>
                ))}
                {kind === "bilingual" ? <div className="lbl-side"><div className="ms-note__t" dir="rtl" lang="ar"><bdi>{pair.b_text.ar}</bdi></div></div> : null}
              </div>
              {kind === "meaning" ? <p className="ms-cap">{t("ops.labels.meanings", { a: String((eng.a_meaning as { en?: string } | undefined)?.en ?? "–"), b: String((eng.b_meaning as { en?: string } | undefined)?.en ?? "–") })}</p> : null}
              {may ? (
                <form method="post" action="/api/ops/labels" className="lbl-answers">
                  <input type="hidden" name="locale" value={locale} /><input type="hidden" name="kind" value={kind} /><input type="hidden" name="id" value={pair.id} /><input type="hidden" name="action" value="answer" />
                  {answers.map((a, k) => <button key={a} type="submit" name="answer" value={a} className={`ms-btn ms-btn--sm${k === 0 ? "" : " ms-btn--quiet"}`}>{t(`ops.labels.answer.${a}`)}</button>)}
                </form>
              ) : null}
              <p className="ms-cap">{t("ops.labels.hidden")}</p>
            </div>
          ) : <p className="ms-sub">{meant === 0 ? t("ops.labels.noMeanings") : t("ops.labels.none")}</p>}
          {may ? (
            <form method="post" action="/api/ops/labels"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="kind" value={kind} />
              <button type="submit" name="action" value="draw" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.labels.draw")}</button></form>
          ) : null}
        </Panel>
      ) : (
        <Panel title={t("ops.labels.kind.wordpairs")}>
          <p className="ms-cap">{t("ops.labels.how.wordpairs")}</p>
          <p className="ms-cap">{t("ops.labels.equivCounts", { open: num(equivCounts.filter((c) => c.decided === null).reduce((a, c) => a + c.n, 0)), sound: num(equivCounts.find((c) => c.decided === "sound")?.n ?? 0), translation: num(equivCounts.find((c) => c.decided === "translation")?.n ?? 0), neither: num(equivCounts.find((c) => c.decided === "neither")?.n ?? 0) })}</p>
          {equiv.length > 0 ? (
            <div className="ms-table-wrap"><table className="ms-table">
              <thead><tr><th>{t("ops.labels.latin")}</th><th>{t("ops.labels.arabic")}</th><th>{t("ops.labels.marks")}</th><th /></tr></thead>
              <tbody>{equiv.map((e) => (
                <tr key={`${e.latin}|${e.arabic}`}><td dir="ltr"><bdi>{e.latin}</bdi></td><td dir="rtl" lang="ar"><bdi>{e.arabic}</bdi></td><td className="num">{num(e.marks)}</td>
                  <td>{may ? (
                    <form method="post" action="/api/ops/labels" className="lbl-answers">
                      <input type="hidden" name="locale" value={locale} /><input type="hidden" name="kind" value="wordpairs" /><input type="hidden" name="action" value="decide" />
                      <input type="hidden" name="latin" value={e.latin} /><input type="hidden" name="arabic" value={e.arabic} />
                      {["sound", "translation", "neither"].map((d) => <button key={d} type="submit" name="decided" value={d} className="ms-btn ms-btn--sm ms-btn--quiet">{t(`ops.labels.decided.${d}`)}</button>)}
                    </form>) : null}</td></tr>
              ))}</tbody>
            </table></div>
          ) : <p className="ms-sub">{t("ops.labels.noEquiv")}</p>}
          {may ? (
            <form method="post" action="/api/ops/labels"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="kind" value="wordpairs" />
              <button type="submit" name="action" value="harvest" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.labels.harvest")}</button></form>
          ) : null}
        </Panel>
      )}
    </>
  );
}

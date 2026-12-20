import Link from "next/link";
import { leadOnly } from "@/lib/opsGuard";
import { notFound } from "next/navigation";
import { isLocale, pickText, translator } from "@meesam/i18n";
import { PageHead, Panel, Table } from "@/components/ms";
import { getPictureMark, getPictureSpread, listIssueKinds, listLookalikes, listMarkKinds, listPictureIssues, listPictureMarksByIds, type OpsLookalike } from "@/lib/ops";
import { FileDrop } from "@/components/FileDrop";

export const dynamic = "force-dynamic";

const N = 10;

/**
 * Operations Console → Pictures → one issue: a mark's picture and the pictures of the same issue that each model
 * finds nearest to it, with both models' closeness. For judging the fingerprints on real marks before the Founder
 * rules how a picture score becomes a band (25 Nov 2026). Nothing here raises or changes an alert.
 */
export default async function OpsPictureIssue({ params, searchParams }: { params: Promise<{ locale: string; issue: string }>; searchParams: Promise<{ m?: string; no?: string; r?: string; spread?: string; pr?: string; ps?: string; pd?: string; ls?: string; ld?: string; pk?: string; ks?: string; kd?: string; k?: string; error?: string }> }) {
  const { locale, issue } = await params;
  const { m, no, r, spread, pr, ps, pd, ls, ld, pk, ks, kd, k, error } = await searchParams;
  if (!isLocale(locale) || !/^[0-9a-f-]{36}$/.test(issue)) notFound();
  await leadOnly();
  const t = translator(locale);
  const head = (await listPictureIssues()).find((i) => i.issue_id === issue);
  if (!head) notFound();
  const kinds = await listMarkKinds();
  const kindName = (code: string | null | undefined) => { const x = kinds.find((y) => y.code === code); return x ? pickText(x.label, locale) : null; };
  const wantKind = kinds.some((x) => x.code === k) ? k : undefined;
  const asked = no && no.trim() ? no.trim().slice(0, 60) : null;
  const mark = (m && /^[0-9a-f-]{36}$/.test(m) ? await getPictureMark(issue, { id: m }) : null)
    ?? (asked ? await getPictureMark(issue, { no: asked }) : null)
    ?? (r ? await getPictureMark(issue, { random: true, kind: wantKind }) : null)
    ?? (asked ? null : await getPictureMark(issue, {}));
  const near = mark ? await listLookalikes(issue, mark.id, N) : [];
  const issueKinds = await listIssueKinds(issue);
  const nearKinds = near.length ? await listPictureMarksByIds(issue, near.map((x) => x.id)) : [];
  const spreadRows = spread ? await getPictureSpread(issue) : [];
  // The result of "one picture against this issue" travels in the address: the marks' ids with their figures, and the counts per step.
  const num = (v: string | undefined) => (v !== undefined && /^-?[0-9]+(\.[0-9]+)?$/.test(v) ? Number(v) : null);
  const probed = (pr ?? "").split(",").slice(0, 20).map((e) => e.split("_")).filter((e) => /^[0-9a-f-]{36}$/.test(e[0] ?? ""))
    .map((e) => ({ id: e[0]!, siglip: num(e[1]), dino: num(e[2]), rank_siglip: num(e[3]), rank_dino: num(e[4]) }));
  const probedMarks = probed.length ? await listPictureMarksByIds(issue, probed.map((x) => x.id)) : [];
  const probeNear: OpsLookalike[] = probed.flatMap((x) => { const k = probedMarks.find((y) => y.id === x.id); return k ? [{ ...k, ...x }] : []; });
  const probeCounts = (v: string | undefined) => (v && /^[0-9]+(\.[0-9]+){10}$/.test(v) ? v.split(".").map(Number) : null);
  const probeS = probeCounts(ps), probeD = probeCounts(pd);
  const upTo = (c: number[] | null, i: number) => (c ? c.slice(0, i + 1).reduce((a, b) => a + b, 0) : 0);
  const all = (c: number[] | null) => (c ? c.reduce((a, b) => a + b, 0) : 0);
  // The picture's usual level against the issue and the spread of its figures (migration 0095): "level_spread_pictures".
  const levelOf = (v: string | undefined) => { const e = (v ?? "").split("_").map(num); return e.length === 3 && e[0] !== null && e[1] !== null && e[2] !== null ? { level: e[0]!, spread: e[1]!, n: e[2]! } : null; };
  const levelS = levelOf(ls), levelD = levelOf(ld);
  const ownS = levelOf(ks), ownD = levelOf(kd);
  const kindOf = (id: string) => kindName(nearKinds.find((y) => y.id === id)?.mark_kind ?? probedMarks.find((y) => y.id === id)?.mark_kind);
  const out = (v: number | null, l: { level: number; spread: number } | null) => (v === null || !l || l.spread <= 0 ? null : (v - l.level) / l.spread);
  const levelLine = (name: string, l: { level: number; spread: number; n: number } | null) => (l ? (
    <p><b>{name}</b> · {t("ops.pictures.probe.level", { level: l.level.toFixed(1), spread: l.spread.toFixed(1), n: l.n })}{" "}
      {l.spread > 0 ? t("ops.pictures.probe.need", { a: (l.level + 3 * l.spread).toFixed(1), b: (l.level + 4 * l.spread).toFixed(1), c: (l.level + 5 * l.spread).toFixed(1) }) : null}</p>
  ) : null);
  const probeErrors = ["pictureServiceOff", "pictureMissing", "pictureTooLarge", "pictureKind"];
  const steps = [90, 80, 70, 60, 50, 40, 30, 20, 10, 0, -10];
  const count = (model: string, step: number) => spreadRows.find((x) => x.model === model && x.step === step)?.marks ?? 0;
  const total = (model: string) => spreadRows.filter((x) => x.model === model).reduce((n, x) => n + x.marks, 0);
  const atLeast = (model: string, step: number) => spreadRows.filter((x) => x.model === model && x.step >= step).reduce((n, x) => n + x.marks, 0);
  const share = (n: number, of: number) => (of > 0 ? `${Math.round((n / of) * 100)}%` : "—");
  const src = (id: string) => `/api/ops/picture?issue=${issue}&mark=${id}`;
  const here = `/${locale}/ops/pictures/${issue}`;
  const shared = (c: number[]) => (mark ? c.filter((x) => mark.classes.includes(x)) : []);
  const pct = (v: number | null) => (v === null ? "—" : `${v.toFixed(1)}`);
  const rows = (by: "siglip" | "dino", from: OpsLookalike[] = near) => from.filter((x) => (by === "siglip" ? x.rank_siglip : x.rank_dino) !== null && (by === "siglip" ? x.rank_siglip! : x.rank_dino!) <= N)
    .sort((a, b) => (by === "siglip" ? a.rank_siglip! - b.rank_siglip! : a.rank_dino! - b.rank_dino!));
  const table = (list: OpsLookalike[], by: "siglip" | "dino", probe = false) => (
    <div className="ops-table"><Table head={["#", t("ops.pictures.cols.picture"), t("ops.pictures.cols.mark"), t("ops.pictures.cols.classes"), "SigLIP 2", "DINOv3"]}>
      {list.map((x, i) => (
        <tr key={x.id}>
          <td className="num">{i + 1}</td>
          <td><Link href={`${here}?m=${x.id}`} title={t("ops.pictures.choose")}><img className="la__thumb" src={src(x.id)} alt="" loading="lazy" /></Link></td>
          <td className="ops-wraps"><b className="num">{x.application_no ?? "—"}</b>
            <div dir="auto">{[x.mark_ar, x.mark_en].filter(Boolean).join(" · ") || <span className="ms-cap">{t("ops.pictures.noWording")}</span>}</div>
            <div className="ms-cap" dir="auto">{x.applicant_name ?? ""}</div>{kindOf(x.id) ? <div><span className="flag">{kindOf(x.id)}</span></div> : null}</td>
          <td className="num ops-wraps">{x.classes.join(", ") || "—"}{shared(x.classes).length ? <div><span className="flag flag-amber">{t("ops.pictures.sameClass")}</span></div> : null}</td>
          <td className="num">{by === "siglip" ? <b>{pct(x.siglip)}</b> : pct(x.siglip)}{probe && out(x.siglip, levelS) !== null ? <div className="ms-cap">{t("ops.pictures.probe.stands")} {out(x.siglip, levelS)!.toFixed(1)}</div> : null}{x.rank_siglip && by !== "siglip" ? <div className="ms-cap">#{x.rank_siglip}</div> : null}</td>
          <td className="num">{by === "dino" ? <b>{pct(x.dino)}</b> : pct(x.dino)}{probe && out(x.dino, levelD) !== null ? <div className="ms-cap">{t("ops.pictures.probe.stands")} {out(x.dino, levelD)!.toFixed(1)}</div> : null}{x.rank_dino && by !== "dino" ? <div className="ms-cap">#{x.rank_dino}</div> : null}</td>
        </tr>
      ))}
    </Table></div>
  );
  return (
    <>
      <PageHead title={`${t("ops.pictures.title")} · ${head.code} ${head.issue_no}`} sub={t("ops.pictures.issueSub", { pictures: head.pictures, siglip: head.siglip, dino: head.dino })} />
      <p><Link href={`/${locale}/ops/pictures`}>← {t("ops.pictures.back")}</Link></p>
      <Panel title={t("ops.pictures.chosen")}>
        <form method="get" action={here} className="la__find">
          <label className="ms-field"><span className="ms-field__l">{t("ops.verify.find.label")}</span><input className="ms-input" name="no" defaultValue={asked ?? ""} inputMode="text" /></label>
          <button type="submit" className="ms-btn ms-btn--sm">{t("ops.verify.find.go")}</button>
          <Link className="ms-btn ms-btn--sm ms-btn--quiet" href={`${here}?r=${Date.now() % 100000}`}>{t("ops.pictures.random")}</Link>
        </form>
        {asked && !mark ? <div className="ms-note"><div className="ms-note__t">{t("ops.pictures.absent", { no: asked })}</div></div> : null}
        {mark ? (
          <div className="la__chosen">
            <img className="la__big" src={src(mark.id)} alt="" />
            <div>
              <div><b className="num">{mark.application_no ?? "—"}</b></div>
              <div dir="auto">{[mark.mark_ar, mark.mark_en].filter(Boolean).join(" · ") || <span className="ms-cap">{t("ops.pictures.noWording")}</span>}</div>
              <div className="ms-cap" dir="auto">{mark.applicant_name ?? ""}</div>
              <div className="ms-cap">{t("ops.pictures.cols.classes")}: <span className="num">{mark.classes.join(", ") || "—"}</span></div>
              <div className="ms-cap">{t("ops.pictures.kind.label")}: <b>{kindName(mark.mark_kind) ?? t("ops.pictures.kind.none")}</b></div>
              {mark.description ? <div className="ms-cap" dir="auto">{t("ops.pictures.kind.description")}: {mark.description.slice(0, 400)}</div> : null}
              {mark.same_picture > 0 ? <div className="ms-cap">{t("ops.pictures.samePicture", { n: mark.same_picture })}</div> : null}
              {!mark.has_siglip && !mark.has_dino ? <div className="ms-note"><div className="ms-note__t">{t("ops.pictures.noPrint")}</div></div> : null}
            </div>
          </div>
        ) : null}
      </Panel>
      {mark && (mark.has_siglip || mark.has_dino) ? (
        <div className="la__cols">
          <Panel title={t("ops.pictures.nearBy", { model: "SigLIP 2", n: N })}>{mark.has_siglip ? table(rows("siglip"), "siglip") : <p className="ms-sub">{t("ops.pictures.noPrint")}</p>}</Panel>
          <Panel title={t("ops.pictures.nearBy", { model: "DINOv3", n: N })}>{mark.has_dino ? table(rows("dino"), "dino") : <p className="ms-sub">{t("ops.pictures.noPrint")}</p>}</Panel>
        </div>
      ) : null}
      <p className="ms-cap">{t("ops.pictures.howToRead")}</p>
      <Panel title={t("ops.pictures.kind.title")}>
        <p className="ms-sub">{t("ops.pictures.kind.sub")}</p>
        <div className="ops-table"><Table head={[t("ops.pictures.kind.label"), t("ops.pictures.kind.standard"), t("ops.pictures.cols.pictures"), ""]}>
          {kinds.map((x) => (
            <tr key={x.code}>
              <td>{pickText(x.label, locale)}</td>
              <td>{t(`ops.pictures.kind.std.${x.standard}`)}</td>
              <td className="num">{issueKinds.find((y) => y.kind === x.code)?.marks ?? 0}</td>
              <td><Link className="ms-btn ms-btn--sm ms-btn--quiet" href={`${here}?r=${Date.now() % 100000}&k=${x.code}`}>{t("ops.pictures.kind.random")}</Link></td>
            </tr>
          ))}
          <tr><td>{t("ops.pictures.kind.none")}</td><td>—</td><td className="num">{issueKinds.find((y) => y.kind === null)?.marks ?? 0}</td><td /></tr>
        </Table></div>
        <p className="ms-cap">{t("ops.pictures.kind.note")}</p>
      </Panel>
      <div id="probe" />
      <Panel title={t("ops.pictures.probe.title")}>
        <p className="ms-sub">{t("ops.pictures.probe.sub")}</p>
        {error && probeErrors.includes(error) ? <div className="ms-note"><div className="ms-note__t">{t(`ops.pictures.compare.errors.${error}`)}</div></div> : null}
        <form method="post" action="/api/ops/pictures/probe" encType="multipart/form-data" className="la__find">
          <input type="hidden" name="locale" value={locale} /><input type="hidden" name="issue" value={issue} />
          <label className="ms-field"><span className="ms-field__l">{t("ops.pictures.probe.picture")}</span><FileDrop choose={t("common.chooseFile")} kb={t("common.fileKb", { n: "{n}" })} mb={t("common.fileMb", { n: "{n}" })} hint={t("common.dropHint")} className="ms-input" name="picture" accept="image/png,image/jpeg,image/webp,image/gif,image/bmp" required /></label>
          <label className="ms-field"><span className="ms-field__l">{t("ops.pictures.probe.kind")}</span>
            <select className="ms-input" name="kind" defaultValue={pk ?? ""}><option value="">{t("ops.pictures.probe.kindAny")}</option>{kinds.map((x) => <option key={x.code} value={x.code}>{pickText(x.label, locale)}</option>)}</select></label>
          <button type="submit" className="ms-btn ms-btn--sm">{t("ops.pictures.probe.go")}</button>
        </form>
        <p className="ms-cap">{t("ops.pictures.probe.note")}</p>
        {probeS || probeD ? (
          <>
            <h3>{t("ops.pictures.probe.counts")}</h3>
            <div className="ops-table"><Table head={[t("ops.pictures.probe.step"), "SigLIP 2", t("ops.pictures.spread.orMore"), "DINOv3", t("ops.pictures.spread.orMore")]}>
              {steps.map((st, i) => (
                <tr key={st}>
                  <td className="num">{st === 90 ? "90 – 100" : st === -10 ? t("ops.pictures.spread.below") : `${st} – ${st + 9}`}</td>
                  <td className="num">{probeS ? probeS[i] : "—"}</td>
                  <td className="num">{probeS ? <>{upTo(probeS, i)} <span className="ms-cap">({share(upTo(probeS, i), all(probeS))})</span></> : "—"}</td>
                  <td className="num">{probeD ? probeD[i] : "—"}</td>
                  <td className="num">{probeD ? <>{upTo(probeD, i)} <span className="ms-cap">({share(upTo(probeD, i), all(probeD))})</span></> : "—"}</td>
                </tr>
              ))}
            </Table></div>
            <p className="ms-cap">{t("ops.pictures.probe.countsNote")}</p>
          </>
        ) : null}
        {levelS || levelD ? (
          <>
            <h3>{t("ops.pictures.probe.levelTitle")}</h3>
            {levelLine("SigLIP 2", levelS)}{levelLine("DINOv3", levelD)}
            {ownS || ownD ? <><h3>{t("ops.pictures.probe.ownKind", { kind: kindName(pk) ?? "" })}</h3>{levelLine("SigLIP 2", ownS)}{levelLine("DINOv3", ownD)}</> : null}
            <p className="ms-cap">{t("ops.pictures.probe.levelNote")}</p>
          </>
        ) : null}
        {probeNear.length ? (
          <div className="la__cols">
            <div><h3>{t("ops.pictures.nearBy", { model: "SigLIP 2", n: N })}</h3>{table(rows("siglip", probeNear), "siglip", true)}</div>
            <div><h3>{t("ops.pictures.nearBy", { model: "DINOv3", n: N })}</h3>{table(rows("dino", probeNear), "dino", true)}</div>
          </div>
        ) : null}
      </Panel>
      <div id="spread" />
      <Panel title={t("ops.pictures.spread.title")}>
        <p className="ms-sub">{t("ops.pictures.spread.sub")}</p>
        {spread ? (
          <div className="ops-table"><Table head={[t("ops.pictures.spread.step"), "SigLIP 2", t("ops.pictures.spread.orMore"), "DINOv3", t("ops.pictures.spread.orMore")]}>
            {steps.map((st) => (
              <tr key={st}>
                <td className="num">{st === 90 ? "90 – 100" : st === -10 ? t("ops.pictures.spread.below") : `${st} – ${st + 9}`}</td>
                <td className="num">{count("siglip2", st)}</td>
                <td className="num">{atLeast("siglip2", st)} <span className="ms-cap">({share(atLeast("siglip2", st), total("siglip2"))})</span></td>
                <td className="num">{count("dinov3", st)}</td>
                <td className="num">{atLeast("dinov3", st)} <span className="ms-cap">({share(atLeast("dinov3", st), total("dinov3"))})</span></td>
              </tr>
            ))}
          </Table></div>
        ) : <p><Link className="ms-btn ms-btn--sm" href={`${here}?${mark ? `m=${mark.id}&` : ""}spread=1#spread`}>{t("ops.pictures.spread.show")}</Link></p>}
        <p className="ms-cap">{t("ops.pictures.spread.note")}</p>
      </Panel>
    </>
  );
}

import { notFound } from "next/navigation";
import { leadOnly } from "@/lib/opsGuard";
import { formatDate, isLocale, translator } from "@meesam/i18n";
import { Empty, PageHead, Panel, Table } from "@/components/ms";
import { headingEditions, headingParts, headingRenderings } from "@/lib/ops";

export const dynamic = "force-dynamic";
const REGISTRY = "AE";

/**
 * Operations Console → Class headings (migration 0241; plan row 105). A registry often writes a class heading in its own
 * wording; each part of it is shown to an owner beside the same part of the official heading only once a person has
 * approved that wording as that part (Founder, 12 Dec 2026: Meesam never works a pairing out by itself). Here the watch
 * operations lead or a System Administrator approves a wording, sees what is approved, and takes one away.
 */
export default async function OpsHeadingsPage({ params, searchParams }: { params: Promise<{ locale: string }>; searchParams: Promise<{ saved?: string; error?: string; edition?: string; cls?: string }> }) {
  const { locale } = await params;
  const { saved, error, edition: editionRaw, cls: clsRaw } = await searchParams;
  if (!isLocale(locale)) notFound();
  await leadOnly();
  const t = translator(locale);
  const [editions, approved] = await Promise.all([headingEditions(), headingRenderings(REGISTRY)]);
  const edition = editions.find((e) => e.edition === editionRaw) ?? editions[0] ?? null;
  const cls = edition && edition.classes.includes(Number(clsRaw)) ? Number(clsRaw) : null;
  const parts = edition && cls ? await headingParts(edition.edition, cls) : [];
  const text = (p: Record<string, string> | null) => (p ? [p.en, p.fr].filter(Boolean).join(" · ") : "—");
  return (
    <>
      <PageHead title={t("ops.headings.title")} sub={t("ops.headings.sub")} />
      {saved ? <div className="ms-note ms-note--ok" role="status"><div className="ms-note__t">{t(`ops.headings.saved.${saved === "removed" ? "removed" : "approved"}`)}</div></div> : null}
      {error ? <div className="ms-note ms-note--danger" role="alert"><div className="ms-note__t">{t(`ops.headings.errors.${error === "required" || error === "part" ? error : "generic"}`)}</div></div> : null}
      <Panel title={t("ops.headings.approve")} sub={t("ops.headings.approveSub", { registry: REGISTRY })}>
        {!edition ? <p className="ms-sub">{t("ops.headings.noEdition")}</p> : (
          <>
            <form method="get" className="ms-row" style={{ alignItems: "flex-end", flexWrap: "wrap" }}>
              <label className="ms-field"><span className="ms-field__l">{t("ops.headings.edition")}</span>
                <select className="ms-input" name="edition" defaultValue={edition.edition}>{editions.map((e) => <option key={e.edition} value={e.edition}>{e.edition}</option>)}</select></label>
              <label className="ms-field"><span className="ms-field__l">{t("ops.headings.class")}</span>
                <select className="ms-input" name="cls" defaultValue={cls ? String(cls) : ""} required>{[<option key="" value="" disabled>{t("ops.headings.choose")}</option>, ...edition.classes.map((c) => <option key={c} value={c}>{c}</option>)]}</select></label>
              <div><button type="submit" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.headings.show")}</button></div>
            </form>
            {cls && parts.length ? (
              <form method="post" action="/api/ops/headings" className="ops-form">
                <input type="hidden" name="locale" value={locale} /><input type="hidden" name="edition" value={edition.edition} /><input type="hidden" name="cls" value={cls} /><input type="hidden" name="registry" value={REGISTRY} />
                <div className="ops-form__wide">
                  <div className="ms-cap">{t("ops.headings.parts", { cls: String(cls), edition: edition.edition })}</div>
                  {parts.map((p) => <div key={p.part_no} className="ag-line"><span><b className="num">{p.part_no}</b> · <bdi dir="ltr">{text(p.part)}</bdi></span></div>)}
                </div>
                <label className="ms-field"><span className="ms-field__l">{t("ops.headings.wording", { registry: REGISTRY })}</span>
                  <input className="ms-input" name="wording" dir="auto" required maxLength={300} autoComplete="off" /></label>
                <label className="ms-field"><span className="ms-field__l">{t("ops.headings.part")}</span>
                  <select className="ms-input" name="part" required defaultValue="">{[<option key="" value="" disabled>{t("ops.headings.choose")}</option>, ...parts.map((p) => <option key={p.part_no} value={p.part_no}>{p.part_no} · {p.part?.en ?? p.part?.fr ?? ""}</option>)]}</select></label>
                <label className="ms-field ops-form__wide"><span className="ms-field__l">{t("ops.headings.note")}</span>
                  <input className="ms-input" name="note" required maxLength={500} /></label>
                <div className="ops-form__wide ms-row" style={{ justifyContent: "flex-end" }}><button type="submit" name="action" value="approve" className="ms-btn">{t("ops.headings.button")}</button></div>
              </form>
            ) : null}
          </>
        )}
      </Panel>
      <Panel title={`${t("ops.headings.approved")} · ${approved.length}`}>
        {approved.length === 0 ? <Empty title={t("ops.headings.none")} /> : (
          <div className="acc-table"><Table head={[t("ops.headings.class"), t("ops.headings.cols.wording"), t("ops.headings.cols.official"), t("ops.headings.cols.ground"), ""]}>
            {approved.map((r) => (
              <tr key={r.id}>
                <td className="num nw">{r.class_number} · {r.part_no}</td>
                <td><bdi>{r.wording}</bdi></td>
                <td><bdi dir="ltr">{text(r.part)}</bdi><div className="ms-cap">{r.edition}</div></td>
                <td>{r.approved_note}<div className="ms-cap">{r.approved_by ? `${r.approved_by} · ` : ""}{formatDate(r.created_at.slice(0, 10), locale)}</div></td>
                <td><form method="post" action="/api/ops/headings" className="inline"><input type="hidden" name="locale" value={locale} /><input type="hidden" name="id" value={r.id} />
                  <button type="submit" name="action" value="remove" className="ms-btn ms-btn--sm ms-btn--quiet">{t("ops.headings.remove")}</button></form></td>
              </tr>
            ))}
          </Table></div>
        )}
      </Panel>
    </>
  );
}

/**
 * Published goods and services, item by item, in the official list's own wording of another language (migration
 * 0190; Founder, 10 Dec 2026: "using the official list, not our translation"). An item found in the list shows the
 * list's wording with its basic number; an item that is in no list stays as the registry published it, marked so,
 * and is never translated here.
 */
export type GoodsOfficialItem = { p: string; t: string | null; no: string | null; /** a part of a class heading, not an item of the list (migration 0202) */ h?: boolean; /** found once the word "خدمات" before it was set aside (migration 0203) */ s?: boolean; /** a part of a class heading in the registry's approved rendering: the edition whose official heading it is shown from (migration 0209) */ e?: string | null };

export function GoodsOfficial({ items, lang, t, heading, classNumber, own, source }: { /** the line naming whose wording this is: WIPO, or the office of the language (migration 0210) */ source?: string | null; items: GoodsOfficialItem[]; lang: string; t: (key: string, vars?: Record<string, string | number>) => string; /** the class heading as issued in this language, shown beside the items */ heading?: string | null; classNumber?: number; /** the record's own goods (as filed), not goods a registry published */ own?: boolean }) {
  const found = items.filter((x) => x.t).length;
  const dash = <span className="ms-cap">—</span>;
  return (
    <div className="gl-box">
      <table className="gl-table">
        <thead><tr><th scope="col">{t(own ? "goodsOfficial.asFiled" : "goodsOfficial.asPublished")}</th><th scope="col">{t("goodsOfficial.colOfficial", { language: t(`goodsOfficial.lang.${lang}`) })}</th><th scope="col">{t("goodsOfficial.colNo")}</th></tr></thead>
        <tbody>
          {items.map((x, i) => (
            <tr key={i} className={x.t ? undefined : "gl-kept"}>
              <td><bdi dir="auto">{x.p}</bdi></td>
              <td>{x.t ? <span lang={lang} dir="ltr">{x.t}</span> : <span className="gl-tag">{t(x.h ? "goodsOfficial.headingPartShort" : "goodsOfficial.ownWording")}</span>}</td>
              {x.t && x.e ? <td><span className="gl-tag">{t("goodsOfficial.fromHeading", { edition: x.e })}</span></td> : <td className="num" title={t("goodsOfficial.number")}>{x.t && x.no ? x.no : dash}</td>}
            </tr>
          ))}
        </tbody>
      </table>
      {heading ? <p className="gl-head" lang={lang} dir="ltr"><span className="ms-cap">{t("goodsOfficial.classHeading", { class: classNumber ?? "", language: t(`goodsOfficial.lang.${lang}`) })}</span> {heading}</p> : null}
      {source ? <p className="ms-cap gl-note"><bdi dir="ltr">{t("goodsOfficial.sourceLine", { source })}</bdi></p> : null}
      <p className="ms-cap gl-note">{t(found === 0 ? "goodsOfficial.noteNone" : found === items.length ? "goodsOfficial.noteAll" : "goodsOfficial.note", { found, all: items.length, language: t(`goodsOfficial.lang.${lang}`) })}</p>
    </div>
  );
}

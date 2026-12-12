/**
 * Published goods and services, item by item, in the official list's own wording of another language (migration
 * 0190; Founder, 10 Dec 2026: "using the official list, not our translation"). An item found in the list shows the
 * list's wording with its basic number; an item that is in no list stays as the registry published it, marked so,
 * and is never translated here.
 */
export type GoodsOfficialItem = { p: string; t: string | null; no: string | null; /** a part of a class heading, not an item of the list (migration 0202) */ h?: boolean; /** found once the word "خدمات" before it was set aside (migration 0203) */ s?: boolean };

export function GoodsOfficial({ items, lang, t, heading, classNumber, own }: { items: GoodsOfficialItem[]; lang: string; t: (key: string, vars?: Record<string, string | number>) => string; /** the class heading as issued in this language, shown beside the items */ heading?: string | null; classNumber?: number; /** the record's own goods (as filed), not goods a registry published */ own?: boolean }) {
  const found = items.filter((x) => x.t).length;
  return (
    <div className="gl-box">
      <ul className="gl-list">
        {items.map((x, i) => x.t
          ? <li key={i} lang={lang} dir="ltr"><span>{x.t}</span>{x.no ? <span className="gl-no num" title={t("goodsOfficial.number")}>{x.no}</span> : null}<bdi className="gl-as ms-cap" lang="ar" dir="rtl" title={t("goodsOfficial.asWritten")}>{x.p}</bdi></li>
          : <li key={i} className="gl-kept" dir="auto"><span>{x.p}</span><span className="gl-tag">{t(x.h ? "goodsOfficial.headingPart" : own ? "goodsOfficial.keptFiled" : "goodsOfficial.kept")}</span></li>)}
      </ul>
      {heading ? <p className="gl-head" lang={lang} dir="ltr"><span className="ms-cap">{t("goodsOfficial.classHeading", { class: classNumber ?? "", language: t(`goodsOfficial.lang.${lang}`) })}</span> {heading}</p> : null}
      <p className="ms-cap gl-note">{t(found === 0 ? "goodsOfficial.noteNone" : found === items.length ? "goodsOfficial.noteAll" : "goodsOfficial.note", { found, all: items.length, language: t(`goodsOfficial.lang.${lang}`) })}</p>
    </div>
  );
}

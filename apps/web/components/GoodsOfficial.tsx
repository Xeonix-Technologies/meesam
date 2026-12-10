/**
 * Published goods and services, item by item, in the official list's own wording of another language (migration
 * 0190; Founder, 10 Dec 2026: "using the official list, not our translation"). An item found in the list shows the
 * list's wording with its basic number; an item that is in no list stays as the registry published it, marked so,
 * and is never translated here.
 */
export type GoodsOfficialItem = { p: string; t: string | null; no: string | null };

export function GoodsOfficial({ items, lang, t }: { items: GoodsOfficialItem[]; lang: string; t: (key: string, vars?: Record<string, string | number>) => string }) {
  const found = items.filter((x) => x.t).length;
  return (
    <div className="gl-box">
      <ul className="gl-list">
        {items.map((x, i) => x.t
          ? <li key={i} lang={lang} dir="ltr"><span>{x.t}</span>{x.no ? <span className="gl-no num" title={t("goodsOfficial.number")}>{x.no}</span> : null}</li>
          : <li key={i} className="gl-kept" dir="auto"><span>{x.p}</span><span className="gl-tag">{t("goodsOfficial.kept")}</span></li>)}
      </ul>
      <p className="ms-cap gl-note">{t("goodsOfficial.note", { found, all: items.length, language: t(`goodsOfficial.lang.${lang}`) })}</p>
    </div>
  );
}

-- 0213 (Founder, 13 Dec 2026, scenario 6 step 4: the published goods of Oro Selekt read "إدارة امآعمال التجارية", so
-- three of its four items found no official wording, while the same items as filed did): the stored goods that still
-- carry the "لأ" → "مآ" reading fault, fixed in the worker on 1 Dec 2026 and in the stored wordings by 0162. It is a
-- fault of Meesam's reading of the file, not of the registry's print: "ال" followed by "أ" came out as "امآ", a
-- sequence Arabic does not write. The goods before the correction are kept in the mark's extraction
-- (`goods_before_0213`), so the change can be undone. Names (applicant, agent) are not touched, as in 0162.
BEGIN;

CREATE FUNCTION watch.fn_fix_lam_alef_goods() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  UPDATE watch.published_mark m
     SET extraction = m.extraction
                      || jsonb_build_object('goods_before_0213', m.extraction ->> 'goods')
                      || jsonb_build_object('goods', replace(m.extraction ->> 'goods', 'امآ', 'الأ')),
         goods_read = replace(m.goods_read, 'امآ', 'الأ')
   WHERE m.extraction ->> 'goods' LIKE '%امآ%';
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE watch.published_mark m SET goods_read = replace(m.goods_read, 'امآ', 'الأ') WHERE m.goods_read LIKE '%امآ%';
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_fix_lam_alef_goods() FROM PUBLIC;

SELECT watch.fn_fix_lam_alef_goods();

COMMIT;

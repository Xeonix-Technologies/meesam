-- Tests for migration 0183: a goods item printed with a "?" is written as the list writes it when it fits one item
-- of a list; an item that is in no list is kept as printed.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_goods_item_from_list('ا?دارة العقارات') = 'إدارة العقارات', 'a ? after an alef is its hamza, written as the list writes it: ' || COALESCE(watch.fn_goods_item_from_list('ا?دارة العقارات'), 'null');
  ASSERT watch.fn_goods_item_from_list('?لات حاسبة') IS NULL AND watch.fn_goods_item_from_list('ا?لات حاسبة') = 'آلات حاسبة', 'the madda too: ' || COALESCE(watch.fn_goods_item_from_list('ا?لات حاسبة'), 'null');
  ASSERT watch.fn_goods_item_from_list('استشارات إدارة ا?عمال') LIKE '%الأعمال' AND watch.fn_goods_key(watch.fn_goods_item_from_list('استشارات إدارة ا?عمال')) = watch.fn_goods_key('استشارات إدارة الأعمال'), 'a ? for a lam-alef written as one sign: ' || COALESCE(watch.fn_goods_item_from_list('استشارات إدارة ا?عمال'), 'null');
  ASSERT watch.fn_goods_item_from_list('جمع النفا?ات المنزلية والصناعية والقمامة') = 'جمع النفايات المنزلية والصناعية والقمامة', 'a ? after an alef that is a lost letter: ' || COALESCE(watch.fn_goods_item_from_list('جمع النفا?ات المنزلية والصناعية والقمامة'), 'null');
  ASSERT watch.fn_goods_item_from_list('خدمات ا?دارة العقارات زقزقزق') IS NULL, 'not an item of a list: nothing';
  ASSERT watch.fn_goods_item_from_list('إدارة العقارات') IS NULL, 'nothing printed with a ?: nothing to do';
  ASSERT watch.fn_print_goods_separators('ا?دارة العقارات؛ خدمات زقزقزق ا?دارية، ا?لات حاسبة') = 'إدارة العقارات؛ خدمات زقزقزق ا?دارية، آلات حاسبة', 'items of the list are written as the list writes them, the rest is kept as printed: ' || watch.fn_print_goods_separators('ا?دارة العقارات؛ خدمات زقزقزق ا?دارية، ا?لات حاسبة');
  ASSERT watch.fn_print_goods_separators('إدارة العقارات، كربون') = 'إدارة العقارات، كربون', 'a text with no ? is untouched';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T183', current_date - 5, 'AE/national_bulletin/T183_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Goods"}', ARRAY[36]::smallint[], 'Applicant Co', jsonb_build_object('goods', x.goods), 'waived'
    FROM _t, (VALUES ('1830001', 'ا?دارة العقارات؛ ا?لات حاسبة'),
                     ('1830002', 'ا?دارة العقارات؛ خدمات زقزقزق ا?دارية')) x(no, goods);
DO $$ DECLARE a watch.published_mark; b watch.published_mark; BEGIN
  PERFORM watch.fn_print_fix_mark(id) FROM watch.published_mark WHERE application_no IN ('1830001', '1830002');
  SELECT * INTO a FROM watch.published_mark WHERE application_no = '1830001';
  SELECT * INTO b FROM watch.published_mark WHERE application_no = '1830002';
  ASSERT a.goods_read = 'إدارة العقارات؛ آلات حاسبة', 'every item is in the list: the goods as the list writes them: ' || COALESCE(a.goods_read, 'null');
  ASSERT a.extraction ->> 'goods' = 'ا?دارة العقارات؛ ا?لات حاسبة', 'the print is never rewritten';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.print_fix WHERE mark_id = a.id AND field = 'goods'), 'nobody is asked about it';
  ASSERT b.goods_read = 'إدارة العقارات؛ خدمات زقزقزق ا?دارية', 'the item in the list is corrected, the other is kept as printed: ' || COALESCE(b.goods_read, 'null');
  ASSERT (SELECT state FROM watch.print_fix WHERE mark_id = b.id AND field = 'goods') = 'proposed', 'the word left damaged keeps its line, a proposal that is not in use';
END $$;
ROLLBACK;
\echo ALL 0183 TESTS PASSED

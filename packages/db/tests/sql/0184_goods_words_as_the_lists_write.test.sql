-- Tests for migration 0184: a damaged word of the goods is read as the lists write it; where the text prints a
-- hamza on an alef whole, a "?" after an alef is a lam-alef, not that hamza.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE h text := 'وأجهزة وأدوات الوزن'; BEGIN
  ASSERT watch.fn_goods_word_from_list('ا?جهزة', h) = 'الأجهزة', 'the hamza prints whole in this text, so the ? is a lam-alef: ' || COALESCE(watch.fn_goods_word_from_list('ا?جهزة', h), 'null');
  ASSERT watch.fn_goods_word_from_list('وا?دوات', h) = 'والأدوات', 'with its "و": ' || COALESCE(watch.fn_goods_word_from_list('وا?دوات', h), 'null');
  ASSERT watch.fn_goods_word_from_list('والم?حية', h) = 'والملاحية', 'a lam-alef inside the word, "وال" put back: ' || COALESCE(watch.fn_goods_word_from_list('والم?حية', h), 'null');
  ASSERT watch.fn_goods_word_from_list('ل?جهزة', h) = 'للأجهزة', 'after a lam: ' || COALESCE(watch.fn_goods_word_from_list('ل?جهزة', h), 'null');
  ASSERT watch.fn_goods_word_from_list('تا?جير', 'خدمات') = 'تأجير', 'no hamza printed whole in the text: the ? after an alef is its hamza: ' || COALESCE(watch.fn_goods_word_from_list('تا?جير', 'خدمات'), 'null');
  ASSERT watch.fn_goods_word_from_list('النفا?ات', 'خدمات') = 'النفايات', 'a lost letter: ' || COALESCE(watch.fn_goods_word_from_list('النفا?ات', 'خدمات'), 'null');
  ASSERT watch.fn_goods_word_from_list('زقزق?زقزق', h) IS NULL, 'a word of no list is left to the rules';
  ASSERT watch.fn_goods_word_from_list('الأجهزة', h) IS NULL, 'a whole word: nothing to do';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T184', current_date - 5, 'AE/national_bulletin/T184_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT registry_id, current_date - 5, issue_id, '1840001', '{"en": "Goods"}', ARRAY[9]::smallint[], 'Applicant Co',
         jsonb_build_object('goods', 'الفئة 9: ا?جهزة وا?دوات العلمية زقزقزق والم?حية وأجهزة وأدوات الوزن'), 'waived' FROM _t;
DO $$ DECLARE f watch.print_fix; m watch.published_mark; BEGIN
  PERFORM watch.fn_print_fix_mark(id) FROM watch.published_mark WHERE application_no = '1840001';
  SELECT * INTO m FROM watch.published_mark WHERE application_no = '1840001';
  SELECT * INTO f FROM watch.print_fix WHERE mark_id = m.id AND field = 'goods';
  ASSERT f.reading ~ 'الأجهزة' AND f.reading ~ 'والأدوات' AND f.reading ~ 'والملاحية' AND f.reading !~ '[?]', 'the words are read as the lists write them: ' || COALESCE(f.reading, 'null');
  ASSERT f.state = 'proposed' AND m.goods_read IS NULL, 'not an item of a list: a proposal, not in use: ' || f.state || ' ' || COALESCE(m.goods_read, 'null');
  ASSERT m.extraction ->> 'goods' LIKE '%ا?جهزة%', 'the print is never rewritten';
END $$;
ROLLBACK;
\echo ALL 0184 TESTS PASSED

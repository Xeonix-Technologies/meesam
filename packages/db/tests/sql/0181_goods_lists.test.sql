-- Tests for migration 0181: both lists of goods and services are held, the list in force has its Arabic, and the
-- list bears out a goods reading only when the whole item printed with a "?" reads as an item of a list.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE n13 int; n10 int; BEGIN
  SELECT count(*) INTO n13 FROM registry.nice_list_item WHERE list_code = 'AE-NCL13-2026';
  SELECT count(*) INTO n10 FROM registry.nice_list_item WHERE list_code = 'AE-NCL10';
  ASSERT n13 = 10042 AND n10 = 10786, 'both lists are held whole: ' || n13 || ' ' || n10;
  ASSERT (SELECT ar FROM registry.nice_list_item WHERE list_code = 'AE-NCL13-2026' AND basic_number = '010074') = 'أنتيمون', 'the 13th, by basic number';
  ASSERT (SELECT en FROM registry.nice_list_item WHERE list_code = 'AE-NCL13-2026' AND basic_number = '010074') ILIKE 'antimony', 'its English is the list in force';
  ASSERT EXISTS (SELECT 1 FROM registry.nice_list_item WHERE list_code = 'AE-NCL10' AND basic_number = '010148' AND ar = 'كربون' AND en = 'Carbon'), 'the 10th, with its own English';
  ASSERT (SELECT count(*) FROM registry.nice_list_item WHERE list_code = 'AE-NCL13-2026' AND ar IS NULL) = 1, 'one line of the 13th has no Arabic printed';
  ASSERT (SELECT term ->> 'ar' FROM registry.nice_term WHERE basic_number = '010074' AND in_force_from = DATE '2026-01-01') = 'أنتيمون', 'the list in force carries the Arabic';
  ASSERT (SELECT term ->> 'en' FROM registry.nice_term WHERE basic_number = '010074' AND in_force_from = DATE '2026-01-01') IS NOT NULL, 'and keeps its English';
  ASSERT (SELECT count(*) FROM registry.nice_term WHERE in_force_from = DATE '2026-01-01' AND term ->> 'ar' IS NOT NULL) > 9500, 'nearly every term in force has its Arabic';
  ASSERT EXISTS (SELECT 1 FROM watch.print_vocab WHERE word = 'أنتيمون'), 'the list''s words are words printed whole';
  ASSERT watch.fn_goods_key(' زلال  [حيواني] ') = watch.fn_goods_key('زلال حيواني'), 'brackets and spaces do not matter to the key';
  ASSERT EXISTS (SELECT 1 FROM watch.nice_list_key WHERE key = watch.fn_goods_key('أنتيمون')), 'an item is found by its key';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T181', current_date - 5, 'AE/national_bulletin/T181_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Goods"}', ARRAY[1]::smallint[], 'Applicant Co', jsonb_build_object('goods', x.goods), 'waived'
    FROM _t, (VALUES ('1810001', 'أنتي?ون، كربون'),
                     ('1810002', 'أنتي?ون صناعي زقزق، كربون'),
                     ('1810003', 'مستحضرات لمنع تبرعم الخض?اوات؛ أنتيمون')) x(no, goods);
DELETE FROM watch.print_fix WHERE field = 'goods' AND mark_id IN (SELECT id FROM watch.published_mark WHERE application_no LIKE '18100__');
INSERT INTO watch.print_fix (mark_id, field, printed, reading, how, state)
  SELECT m.id, 'goods', x.printed, x.reading, 'known', 'accepted'
    FROM watch.published_mark m JOIN (VALUES ('1810001', 'أنتي?ون', 'أنتيمون'), ('1810002', 'أنتي?ون', 'أنتيمون'), ('1810003', 'الخض?اوات', 'الخضراوات')) x(no, printed, reading) ON x.no = m.application_no;
DO $$ DECLARE f record; BEGIN
  FOR f IN SELECT p.id FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no LIKE '18100__' AND p.field = 'goods' LOOP
    PERFORM watch.fn_print_fix_settle(f.id);
  END LOOP;
  ASSERT (SELECT p.state || ' ' || COALESCE(p.source, '-') FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1810001' AND p.field = 'goods') = 'accepted list', 'an item of the list bears the reading out';
  ASSERT (SELECT p.state || ' ' || COALESCE(p.source, '-') FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1810002' AND p.field = 'goods') = 'proposed -', 'a word of the list inside another item is not enough';
  ASSERT (SELECT p.state || ' ' || COALESCE(p.source, '-') FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1810003' AND p.field = 'goods') = 'accepted list', 'a longer item, cut at the semicolon';
END $$;
ROLLBACK;
\echo ALL 0181 TESTS PASSED

-- Tests for migration 0242: a lam-alef after an alef, a word wrapped in "?" that ends in an alef, and two whole words
-- with one "?" between them.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO watch.print_vocab (word, n) VALUES ('الاختبارزقية', 5), ('اعتمادزقية', 4), ('الاعتمادزقية', 9), ('تابيزقا', 4), ('خبززق', 7), ('خدماتزق', 6), ('التصميمزق', 3), ('سمعيةزق', 2), ('بصريةزق', 2)
  ON CONFLICT (word) DO NOTHING;
DO $$ DECLARE r record; t text; BEGIN
  -- 1. a lam-alef after an alef, only where the hamza reading is a word the registry never prints
  SELECT * INTO r FROM watch.fn_print_read('شركة ا?ختبارزقية', NULL, NULL, NULL);
  ASSERT r.reading = 'شركة الاختبارزقية' AND r.whole AND r.how = 'elsewhere', 'the lam-alef is read where only that word is printed: ' || r.reading || ' / ' || COALESCE(r.how, '-');
  SELECT * INTO r FROM watch.fn_print_read('شركة ا?عتمادزقية', NULL, NULL, NULL);
  ASSERT r.reading = 'شركة اعتمادزقية' AND r.how = 'rule', 'the hamza reading stays where its word is printed too: ' || r.reading;
  SELECT * INTO r FROM watch.fn_print_read('شركة ا?مجهولزقية', NULL, NULL, NULL);
  ASSERT r.reading = 'شركة امجهولزقية', 'with no printed word either way, the rule reads as before: ' || r.reading;
  -- 2. a word wrapped in "?" on both sides that ends in an alef
  t := watch.fn_print_goods_marks('?تابيزقا?؛ خبززق');
  ASSERT t = 'تابيزقا؛ خبززق', 'the wrapped word that ends in an alef loses its marks: ' || t;
  ASSERT watch.fn_print_goods_marks('تابيزقا??؛ خبززق') = 'تابيزقا??؛ خبززق', 'a "?" after an alef on one side only is left';
  -- 3. two whole words with one "?" between them
  ASSERT watch.fn_print_two_words('خدماتزق?التصميمزق') = 'خدماتزق التصميمزق', 'two printed words are read as two';
  ASSERT watch.fn_print_two_words('وسمعيةزق?بصريةزق') = 'وسمعيةزق بصريةزق', 'also behind a "و"';
  ASSERT watch.fn_print_two_words('خدماتزق?مجهولزق') IS NULL, 'not when one side is no printed word';
  ASSERT watch.fn_print_two_words('تابيزقا?خبززق') IS NULL, 'not after an alef';
  ASSERT watch.fn_print_two_words('خدماتزق??التصميمزق') IS NULL, 'not with two "?"';
END $$;
-- the stored line of a mark carries the two-word reading, as a proposal or a sourced reading, never joined
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T242', current_date - 5, 'AE/national_bulletin/T242_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (id, registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT '00000000-0000-0000-0000-000000242e01', registry_id, current_date - 5, issue_id, '2420001', '{"en": "Two Words 242"}'::jsonb, ARRAY[42]::smallint[], 'Applicant 242', 'waived'::watch.verify_state,
         jsonb_build_object('goods', 'خبززق؛ خدماتزق?التصميمزق؛ خبززق') FROM _t;
SELECT watch.fn_print_fix_mark('00000000-0000-0000-0000-000000242e01');
DO $$ DECLARE p watch.print_fix; BEGIN
  SELECT * INTO p FROM watch.print_fix WHERE mark_id = '00000000-0000-0000-0000-000000242e01' AND field = 'goods';
  ASSERT p.id IS NOT NULL, 'the goods line is kept';
  ASSERT p.reading = 'خدماتزق التصميمزق', 'its reading is the two words: ' || COALESCE(p.reading, 'null');
  ASSERT (SELECT applicant_name FROM watch.published_mark WHERE id = p.mark_id) = 'Applicant 242'
     AND (SELECT extraction ->> 'goods' FROM watch.published_mark WHERE id = p.mark_id) LIKE '%خدماتزق?التصميمزق%', 'the print itself is not rewritten';
END $$;
ROLLBACK;
\echo ALL 0242 TESTS PASSED

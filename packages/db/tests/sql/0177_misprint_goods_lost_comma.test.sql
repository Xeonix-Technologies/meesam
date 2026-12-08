-- Tests for migration 0177: in goods a "?" at the edge of a word the registry prints whole is a lost comma.
BEGIN;
SET client_min_messages = warning;
INSERT INTO watch.print_vocab (word, n) VALUES ('بيتزازق', 5), ('خبززق', 7), ('سندويشاتزق', 3) ON CONFLICT (word) DO NOTHING;
DO $$ BEGIN
  ASSERT watch.fn_print_goods_separators('بيتزازق? ?خبززق? ?سندويشاتزق?') = 'بيتزازق، ،خبززق، ،سندويشاتزق،', 'commas: ' || watch.fn_print_goods_separators('بيتزازق? ?خبززق? ?سندويشاتزق?');
  ASSERT watch.fn_print_goods_separators('?مجهولزق? و خب?ززق') = '?مجهولزق? و خب?ززق', 'a word nobody printed, and a "?" inside a word, are left';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T177', current_date - 5, 'AE/national_bulletin/T177_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Goods"}', ARRAY[30]::smallint[], 'Applicant Co', jsonb_build_object('goods', x.goods), 'waived'
    FROM _t, (VALUES ('1770001', 'بيتزازق? ?خبززق? ?سندويشاتزق?'),
                     ('1770002', 'بيتزازق? ?خبززق? ومواد غذاي?ية')) x(no, goods);
DO $$ DECLARE f record; BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1770001'), 'only commas lost: no line, nobody asked';
  ASSERT (SELECT m.goods_read FROM watch.published_mark m WHERE m.application_no = '1770001') = 'بيتزازق، ،خبززق، ،سندويشاتزق،', 'the text with its commas is kept beside the print';
  ASSERT (SELECT m.extraction ->> 'goods' FROM watch.published_mark m WHERE m.application_no = '1770001') = 'بيتزازق? ?خبززق? ?سندويشاتزق?', 'the print is kept';
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1770002';
  ASSERT f.field = 'goods' AND f.printed = 'غذاي?ية' AND f.reading = 'غذائية' AND f.state = 'proposed', 'only the word with a missing letter is listed, as a proposal: ' || f.printed || ' ' || f.state;
END $$;
ROLLBACK;
\echo ALL 0177 TESTS PASSED

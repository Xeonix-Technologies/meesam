-- Tests for migration 0175: the goods of a published mark are read word for word, the print kept, the holder asked.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT 'القانونية' = ANY (watch.fn_print_vocab_cands('القانون?ة')) AND 'للاستشارات' = ANY (watch.fn_print_vocab_cands('ل?ستشارات'))
     AND 'كهربائيات' = ANY (watch.fn_print_vocab_cands('كهرباي?يات')), 'what a damaged word can become';
  ASSERT cardinality(watch.fn_print_vocab_cands('ا?ب?ج?د?')) = 0, 'more than three "?": not tried';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000175a00', 'owner_company', '{"en": "Owner 175"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T175', current_date - 5, 'AE/national_bulletin/T175_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000175f01', '00000000-0000-0000-0000-000000175a00', '{"en": "Goods"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000175e01', '00000000-0000-0000-0000-000000175f01', registry_id, '1750002', 'bulk_import', 'free_loaded', '{"en": "Goods"}' FROM _t;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Goods"}', ARRAY[45]::smallint[], 'Applicant Co', jsonb_build_object('goods', x.goods), 'waived'
    FROM _t, (VALUES ('1750001', 'الخدماتزق القانونيةزق؛ خدمات الاستشاراتزق القانونيةزق'),
                     ('1750002', 'الخدماتزق القانون?ةزق؛ تا?جير العقاراتزق؛ القانون?ةزق والمواد الغذاي?ية'),
                     ('1750003', 'خدمات ?زقزقزق غير معروفة')) x(no, goods);
DO $$ DECLARE f record; BEGIN
  ASSERT (SELECT n FROM watch.print_vocab WHERE word = 'القانونيةزق') >= 2, 'goods printed whole are counted';
  SELECT p.*, m.goods_read, m.extraction ->> 'goods' AS goods INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1750002';
  ASSERT f.field = 'goods' AND f.state IN ('accepted', 'proposed'), 'the goods are read: ' || f.state || ' ' || f.reading;
  ASSERT cardinality(regexp_split_to_array(f.printed, ' ')) = 3 AND cardinality(regexp_split_to_array(f.reading, ' ')) = 3, 'the line holds the damaged words, each once: ' || f.printed;
  ASSERT f.state = 'proposed' AND f.goods_read IS NULL, 'a proposal is not in use (0176)';
  ASSERT f.goods = 'الخدماتزق القانون?ةزق؛ تا?جير العقاراتزق؛ القانون?ةزق والمواد الغذاي?ية', 'the print is kept';
  ASSERT (SELECT p.state = 'waiting' AND m.goods_read IS NULL FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1750003'), 'a word nothing explains waits';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE account_id = '00000000-0000-0000-0000-000000175a00' AND part = 'misprint' AND number_key = '1750002') = 1, 'the holder is told';
END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000175a00', true);
DO $$ BEGIN
  ASSERT (SELECT field FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000175e01')) = 'goods', 'and sees the words and their readings';
  PERFORM watch.fn_print_fix_answer('00000000-0000-0000-0000-000000175e01', (SELECT fix_id FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000175e01')), 'right', NULL);
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT m.goods_read FROM watch.published_mark m WHERE m.application_no = '1750002') = 'الخدماتزق القانونيةزق؛ تأجير العقاراتزق؛ القانونيةزق والمواد الغذائية', 'confirmed by the holder: the whole text as read';
END $$;
-- the lead types the word that waited: one reading for each word
SELECT set_config('t175.lead', platform.fn_staff_invite('lead@x175.test', 'Lead OneSeventyFive', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x175.test';
SELECT set_config('t175.fix', (SELECT p.id::text FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1750003'), false);
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t175.lead'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_print_fix_set(current_setting('t175.fix')::uuid, 'كلمة أخرى'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'two readings for one word are refused: ' || code;
  PERFORM watch.fn_print_fix_set(current_setting('t175.fix')::uuid, 'پزقزقزق');
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT m.goods_read FROM watch.published_mark m WHERE m.application_no = '1750003') = 'خدمات پزقزقزق غير معروفة', 'the typed word is put in its place in the text';
END $$;
ROLLBACK;
\echo ALL 0175 TESTS PASSED

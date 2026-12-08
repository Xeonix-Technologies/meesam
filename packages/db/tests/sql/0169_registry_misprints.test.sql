-- Tests for migration 0169: a "?" the registry printed inside an Arabic word is read by rule, by the same word in the
-- issue, or by a person; the print is never rewritten; the holder of the number is told and says whether it is right.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_print_damaged('واحات ل?ستثمار') AND watch.fn_print_damaged('?يرشوال') AND NOT watch.fn_print_damaged('Who? LLC') AND NOT watch.fn_print_damaged('ما هذا ?'),
    'damaged: a "?" touching an Arabic letter, nothing else';
  ASSERT watch.fn_print_step1('ا?دارة') = 'ادارة' AND watch.fn_print_step1('Who? LLC') = 'Who? LLC', 'the hamza of an alef';
  ASSERT watch.fn_normalise_arabic('ا?دارة العقارات') = watch.fn_normalise_arabic('إدارة العقارات'), 'compared as the word it is';
  ASSERT watch.fn_applicant_key('Who? LLC') IS NOT NULL, 'a Latin name keeps its key';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000169a00', 'owner_company', '{"en": "Owner 169"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000169b00', 'owner_company', '{"en": "Other Owner 169"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T169', current_date - 5, 'AE/national_bulletin/T169_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
-- the owner holds two numbers: one printed whole, one printed with a "?"
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000169f01', '00000000-0000-0000-0000-000000169a00', '{"en": "Oro Nine"}', 'word'),
  ('00000000-0000-0000-0000-000000169f02', '00000000-0000-0000-0000-000000169a00', '{"en": "Oro Nine"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT x.id::uuid, x.fam::uuid, registry_id, x.no, 'bulk_import', 'free_loaded', '{"en": "Oro Nine"}'
    FROM _t, (VALUES ('00000000-0000-0000-0000-000000169e01', '00000000-0000-0000-0000-000000169f01', '1690001'),
                     ('00000000-0000-0000-0000-000000169e02', '00000000-0000-0000-0000-000000169f02', '1690004')) x(id, fam, no);
-- the issue: names printed whole first, so that the same word is there to compare with
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.en, 'ar', x.ar), ARRAY[35]::smallint[], x.applicant, 'waived'
    FROM _t, (VALUES ('1690001', 'Oro Nine', 'اورو', 'واحات للاستثمار ش.ذ.م.م'),
                     ('1690011', 'Alpha', 'الفا', 'الخليج للاستثمار'),
                     ('1690012', 'Beta', 'بيتا', 'دار النور للاستثمار'),
                     ('1690013', 'Gamma', 'بيت', 'شركة بنت'),
                     ('1690002', 'Oro Nine', 'اورو', 'واحات ل?ستثمار ش.ذ.م.م'),
                     ('1690003', 'Delta', 'ا?دارة الذهبية', 'Who? LLC'),
                     ('1690004', 'Oro Nine', 'اورو', '?يرشوال سيكيوريتي'),
                     ('1690005', 'Epsilon', 'دلتا', 'ب?ت الخبرة')) x(no, en, ar, applicant);
DO $$ DECLARE f record; BEGIN
  SELECT p.*, m.applicant_name, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1690002';
  ASSERT f.field = 'applicant' AND f.how = 'same_word' AND f.state = 'accepted' AND f.source = 'bulletin' AND f.reading = 'واحات للاستثمار ش.ذ.م.م', 'the same word in the issue: ' || COALESCE(f.reading, 'none') || ' ' || COALESCE(f.how, '-');
  ASSERT f.applicant_name = 'واحات ل?ستثمار ش.ذ.م.م' AND f.applicant_read = f.reading, 'the print is kept, the reading beside it';
  SELECT p.*, m.wording_read, m.mark_text, m.mark_text_norm INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1690003';
  ASSERT f.field = 'wording' AND f.how = 'rule' AND f.state IN ('accepted', 'proposed') AND f.state = 'proposed' AND f.wording_read IS NULL AND f.reading = 'ادارة الذهبية', 'the hamza rule, a proposal until borne out (0176): ' || COALESCE(f.reading, 'none');
  ASSERT f.mark_text ->> 'ar' = 'ا?دارة الذهبية' AND f.mark_text_norm ->> 'ar' = watch.fn_normalise_arabic('إدارة الذهبية'), 'the wording as printed, compared as read';
  ASSERT (SELECT count(*) FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1690003') = 1, 'a "?" in a Latin name is nobody''s misprint';
  ASSERT (SELECT p.state = 'waiting' AND m.applicant_read IS NULL FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1690004'), 'no such word in the issue: it waits';
  ASSERT (SELECT p.state = 'waiting' FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1690005'), 'two words fit equally: it waits';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE part = 'misprint') = 0, 'nobody holds a misprinted number with a reading yet';
END $$;
-- the owner of 1690001 now sees 1690002 as another application of its mark, by the reading
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000169a00', true);
DO $$ BEGIN
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others('00000000-0000-0000-0000-000000169e01')) = ARRAY['1690002'],
    'found by the reading: ' || COALESCE((SELECT string_agg(application_no, ',') FROM watch.fn_same_mark_others('00000000-0000-0000-0000-000000169e01')), 'none');
  ASSERT (SELECT count(*) FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000169e02')) = 0, 'a reading that waits is not shown to the holder';
END $$;
RESET ROLE;
-- step 3: the lead types the word; a reviewer cannot
SELECT set_config('t169.lead', platform.fn_staff_invite('lead@x169.test', 'Lead OneSixtyNine', 'watch_lead')::text, false);
SELECT set_config('t169.rev', platform.fn_staff_invite('rev@x169.test', 'Reviewer OneSixtyNine', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x169.test', 'rev@x169.test');
SELECT set_config('t169.fix', (SELECT p.id::text FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1690004'), false);
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t169.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_print_fix_set(current_setting('t169.fix')::uuid, 'فيرشوال سيكيوريتي'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer cannot give the reading: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t169.lead'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_print_fix_set(current_setting('t169.fix')::uuid, '?يرشوال'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'a reading still holding a "?" is refused: ' || code;
  PERFORM watch.fn_print_fix_set(current_setting('t169.fix')::uuid, '  فيرشوال   سيكيوريتي ');
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT p.how = 'person' AND p.state IN ('accepted', 'proposed') AND p.decided_by_user_id = current_setting('t169.lead')::uuid AND m.applicant_read = 'فيرشوال سيكيوريتي' AND m.applicant_name = '?يرشوال سيكيوريتي'
            FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE p.id = current_setting('t169.fix')::uuid), 'typed by the lead, recorded, the print kept';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE account_id = '00000000-0000-0000-0000-000000169a00' AND part = 'misprint' AND number_key = '1690004' AND told AND mailed_at IS NULL) = 1, 'the holder is told once, to be e-mailed';
  ASSERT (SELECT count(*) FROM platform.notification WHERE account_id = '00000000-0000-0000-0000-000000169a00' AND kind = 'registry_news' AND payload ->> 'part' = 'misprint') = 1, 'and noted in the application';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE account_id = '00000000-0000-0000-0000-000000169b00') = 0, 'nobody else is told';
END $$;
-- a mark verified again does not undo the person's reading or tell twice
UPDATE watch.published_mark SET verify_state = 'human_verified' WHERE application_no = '1690004';
DO $$ BEGIN
  ASSERT (SELECT p.how = 'person' AND p.reading = 'فيرشوال سيكيوريتي' FROM watch.print_fix p WHERE p.id = current_setting('t169.fix')::uuid), 'the person''s reading stands';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE part = 'misprint' AND number_key = '1690004') = 1, 'not told twice';
END $$;
-- the holder sees the print and the reading and answers; another account cannot
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000169b00', true);
DO $$ DECLARE code text := ''; BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000169e02')) = 0, 'another account sees nothing';
  BEGIN PERFORM watch.fn_print_fix_answer('00000000-0000-0000-0000-000000169e02', current_setting('t169.fix')::uuid, 'right', NULL); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'and answers nothing: ' || code;
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000169a00', true);
DO $$ DECLARE f record; BEGIN
  SELECT * INTO f FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000169e02');
  ASSERT f.field = 'applicant' AND f.printed = '?يرشوال سيكيوريتي' AND f.reading = 'فيرشوال سيكيوريتي' AND f.issue_no = 'T169' AND f.answer IS NULL, 'the print and the reading, not answered yet';
  PERFORM watch.fn_print_fix_answer('00000000-0000-0000-0000-000000169e02', f.fix_id, 'right', NULL);
  ASSERT (SELECT answer FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000169e02')) = 'right', 'approved';
  PERFORM watch.fn_print_fix_answer('00000000-0000-0000-0000-000000169e02', f.fix_id, 'not_right', 'فرشوال');
  ASSERT (SELECT count(*) FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000169e02')) = 0, '"not right": no longer shown as Meesam''s reading';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT p.state = 'waiting' AND m.applicant_read IS NULL FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE p.id = current_setting('t169.fix')::uuid), 'back with the lead, and no longer used';
  ASSERT (SELECT note FROM watch.print_fix_answer WHERE fix_id = current_setting('t169.fix')::uuid) = 'فرشوال', 'with what the holder wrote';
END $$;
ROLLBACK;
\echo ALL 0169 TESTS PASSED

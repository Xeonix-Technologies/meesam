-- Tests for migration 0178: the e-mail printed with a mark is stored as its own field, corrected by the lead or a
-- System Administrator (logged), and shown to an account only when it is the e-mail the account was created with.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000178a00', 'owner_company', '{"en": "Owner 178"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (account_id, email, name, role, status, created_at) VALUES
  ('00000000-0000-0000-0000-000000178a00', 'first@owner178.test', 'First', 'company_admin', 'active', now() - interval '2 days'),
  ('00000000-0000-0000-0000-000000178a00', 'second@owner178.test', 'Second', 'tm_manager', 'active', now() - interval '1 day');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T178', current_date - 5, 'AE/national_bulletin/T178_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000178f01', '00000000-0000-0000-0000-000000178a00', '{"en": "Zqzq One"}', 'word'),
  ('00000000-0000-0000-0000-000000178f02', '00000000-0000-0000-0000-000000178a00', '{"en": "Zqzq Two"}', 'word'),
  ('00000000-0000-0000-0000-000000178f03', '00000000-0000-0000-0000-000000178a00', '{"en": "Zqzq Three"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT x.id::uuid, x.fam::uuid, registry_id, x.no, 'bulk_import', 'free_loaded', '{"en": "Zqzq"}'
    FROM _t, (VALUES ('00000000-0000-0000-0000-000000178e01', '00000000-0000-0000-0000-000000178f01', '1780001'),
                     ('00000000-0000-0000-0000-000000178e02', '00000000-0000-0000-0000-000000178f02', '1780002'),
                     ('00000000-0000-0000-0000-000000178e03', '00000000-0000-0000-0000-000000178f03', '1780003')) x(id, fam, no);
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Zqzq"}', ARRAY[35]::smallint[], 'Zqzq Trading', 'waived', jsonb_build_object('applicant_address', x.addr)
    FROM _t, (VALUES ('1780001', 'P.O. Box 1, Dubai, First@Owner178.test'),
                     ('1780002', 'P.O. Box 2, Dubai, other@elsewhere178.test'),
                     ('1780003', 'P.O. Box 3, Dubai'),
                     ('1780004', 'P.O. Box 4, Dubai, fourth@elsewhere178.test')) x(no, addr);
DO $$ BEGIN
  ASSERT (SELECT e.printed FROM watch.mark_email e JOIN watch.published_mark m ON m.id = e.mark_id WHERE m.application_no = '1780001') = 'first@owner178.test', 'the printed e-mail is stored with its mark';
  ASSERT (SELECT e.printed FROM watch.mark_email e JOIN watch.published_mark m ON m.id = e.mark_id WHERE m.application_no = '1780002') = 'other@elsewhere178.test', 'each mark its own';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.mark_email e JOIN watch.published_mark m ON m.id = e.mark_id WHERE m.application_no = '1780003'), 'no e-mail printed, nothing stored';
END $$;
SELECT set_config('t178.m2', (SELECT id::text FROM watch.published_mark WHERE application_no = '1780002'), false);
SELECT set_config('t178.m3', (SELECT id::text FROM watch.published_mark WHERE application_no = '1780003'), false);
-- the account: only the e-mail it was created with
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000178a00', true);
DO $$ DECLARE code text := ''; BEGIN
  ASSERT watch.fn_record_mark_email('00000000-0000-0000-0000-000000178e01') = 'first@owner178.test', 'its own e-mail is shown';
  ASSERT watch.fn_record_mark_email('00000000-0000-0000-0000-000000178e02') IS NULL, 'a different e-mail on its own mark is not shown';
  ASSERT watch.fn_record_mark_email('00000000-0000-0000-0000-000000178e03') IS NULL, 'nothing printed, nothing shown';
  BEGIN PERFORM 1 FROM watch.mark_email; EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account cannot read the table: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_mark_email(current_setting('t178.m2')::uuid); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'nor the staff function: ' || code;
END $$;
RESET ROLE;
-- staff: the lead corrects; a reviewer cannot
SELECT set_config('t178.lead', platform.fn_staff_invite('lead@x178.test', 'Lead OneSevenEight', 'watch_lead')::text, false);
SELECT set_config('t178.rev', platform.fn_staff_invite('rev@x178.test', 'Reviewer OneSevenEight', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x178.test', 'rev@x178.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t178.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_mark_email_set(current_setting('t178.m2')::uuid, 'x@y178.test'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer cannot correct: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_mark_email(current_setting('t178.m2')::uuid); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'nor see: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t178.lead'), true);
DO $$ DECLARE code text := ''; j jsonb; BEGIN
  BEGIN PERFORM watch.fn_mark_email_set(current_setting('t178.m2')::uuid, 'not an address'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'not an e-mail address: ' || code;
  PERFORM watch.fn_mark_email_set(current_setting('t178.m2')::uuid, ' First@Owner178.test ');
  j := watch.fn_mark_email(current_setting('t178.m2')::uuid);
  ASSERT j ->> 'printed' = 'other@elsewhere178.test' AND j ->> 'corrected' = 'first@owner178.test', 'the correction sits beside the print: ' || j::text;
  PERFORM watch.fn_mark_email_set(current_setting('t178.m3')::uuid, 'added@elsewhere178.test');
  ASSERT watch.fn_mark_email(current_setting('t178.m3')::uuid) ->> 'corrected' = 'added@elsewhere178.test', 'added where nothing was printed';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.mark_email_change c WHERE c.mark_id = current_setting('t178.m2')::uuid AND c.was IS NULL AND c.now_is = 'first@owner178.test' AND c.by_user_id = current_setting('t178.lead')::uuid) = 1, 'the change is logged with who made it';
END $$;
-- the entry read again: the print follows the entry, the correction stands
UPDATE watch.published_mark SET extraction = jsonb_build_object('applicant_address', 'P.O. Box 2, Dubai, newer@elsewhere178.test') WHERE application_no = '1780002';
UPDATE watch.published_mark SET extraction = jsonb_build_object('applicant_address', 'P.O. Box 4, Dubai') WHERE application_no = '1780004';
DO $$ DECLARE e record; BEGIN
  SELECT * INTO e FROM watch.mark_email WHERE mark_id = current_setting('t178.m2')::uuid;
  ASSERT e.printed = 'newer@elsewhere178.test' AND e.corrected = 'first@owner178.test', 'read again: ' || e.printed || ' ' || e.corrected;
  ASSERT NOT EXISTS (SELECT 1 FROM watch.mark_email x JOIN watch.published_mark m ON m.id = x.mark_id WHERE m.application_no = '1780004'), 'an e-mail no longer printed is no longer held';
END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000178a00', true);
DO $$ BEGIN
  ASSERT watch.fn_record_mark_email('00000000-0000-0000-0000-000000178e02') = 'first@owner178.test', 'corrected to its own e-mail: now shown';
END $$;
RESET ROLE;
-- the correction taken away: the print stays; an added one with no print goes
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t178.lead'), true);
SELECT watch.fn_mark_email_set(current_setting('t178.m2')::uuid, '');
SELECT watch.fn_mark_email_set(current_setting('t178.m3')::uuid, NULL);
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT corrected IS NULL AND printed = 'newer@elsewhere178.test' FROM watch.mark_email WHERE mark_id = current_setting('t178.m2')::uuid), 'the print stays';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.mark_email WHERE mark_id = current_setting('t178.m3')::uuid), 'nothing left where nothing was printed';
END $$;
ROLLBACK;
\echo ALL 0178 TESTS PASSED

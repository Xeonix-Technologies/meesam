-- Tests for migration 0114: held corrections are a record only; a test environment clears an account's trademarks.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000114a00', 'owner_company', '{"en": "Owner 114"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000114b00', 'owner_company', '{"en": "Other 114"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000114a01', '00000000-0000-0000-0000-000000114a00', 'adm@x114.test', 'Adm', 'company_admin', 'active'),
  ('00000000-0000-0000-0000-000000114a02', '00000000-0000-0000-0000-000000114a00', 'mgr@x114.test', 'Mgr', 'tm_manager', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000114f01', '00000000-0000-0000-0000-000000114a00', '{"en": "One"}', 'word'),
  ('00000000-0000-0000-0000-000000114f02', '00000000-0000-0000-0000-000000114a00', '{"en": "Two"}', 'word'),
  ('00000000-0000-0000-0000-000000114f03', '00000000-0000-0000-0000-000000114b00', '{"en": "Theirs"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, registration_no, filing_date, registration_date, expiry_date, entry_mode, paid_state, mark_text)
  SELECT v.id::uuid, v.fam::uuid, g.id, v.no, v.no, '2026-08-12', '2026-11-11', '2036-08-12', 'bulk_import', 'free_loaded', '{"en": "M"}'
    FROM registry.registry g, (VALUES ('00000000-0000-0000-0000-000000114e01', '00000000-0000-0000-0000-000000114f01', 'T114-1'),
                                      ('00000000-0000-0000-0000-000000114e02', '00000000-0000-0000-0000-000000114f02', 'T114-2'),
                                      ('00000000-0000-0000-0000-000000114e03', '00000000-0000-0000-0000-000000114f03', 'T114-3')) v(id, fam, no)
   WHERE g.code = 'AE';
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000114e02';
INSERT INTO core.document (id, record_id, doc_type, object_key, file_name, content_type, size_bytes, sha256, uploaded_by_account_id) VALUES
  ('00000000-0000-0000-0000-000000114d01', '00000000-0000-0000-0000-000000114e01', 'ORC', 'AE/x114_a.pdf', 'a.pdf', 'application/pdf', 10, decode('04', 'hex'), '00000000-0000-0000-0000-000000114a00'),
  ('00000000-0000-0000-0000-000000114d02', '00000000-0000-0000-0000-000000114e01', 'ORC', 'AE/x114_b.pdf', 'b.pdf', 'application/pdf', 10, decode('05', 'hex'), '00000000-0000-0000-0000-000000114a00');

SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000114a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000114a01', true);
DO $$ DECLARE v uuid; n record; code text := ''; BEGIN
  -- a held correction ends when a new certificate is read for the record
  PERFORM core.fn_certificate_reading_set('00000000-0000-0000-0000-000000114d01', '2036-08-12', '2026-08-12', 'T114-1', NULL, 0.95, 'x', 'm');
  v := core.fn_certificate_correction_open('00000000-0000-0000-0000-000000114e01', 'expiry_date', '2040-01-01');
  ASSERT core.fn_certificate_correction_check(v, 'contradicts', '12/08/2036') = 'held', 'a later expiry the certificate does not print is held';
  SELECT * INTO n FROM core.fn_activation_needs('00000000-0000-0000-0000-000000114e01');
  ASSERT n.corrections_open = 1, 'held: activation waits';
  PERFORM core.fn_certificate_reading_set('00000000-0000-0000-0000-000000114d02', '2036-08-12', '2026-08-12', 'T114-1', NULL, 0.95, 'x', 'm');
  SELECT * INTO n FROM core.fn_activation_needs('00000000-0000-0000-0000-000000114e01');
  ASSERT n.corrections_open = 0 AND (SELECT state FROM core.certificate_correction WHERE id = v) = 'withdrawn', 'a new certificate ends the correction of the old one';
  -- clearing test data: refused where the environment does not say so
  BEGIN PERFORM core.fn_test_data_clear(); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '0A000', 'not a test environment: ' || code;
  PERFORM set_config('meesam.test_clear', 'on', true);
  PERFORM set_config('meesam.user_id', '00000000-0000-0000-0000-000000114a02', true);
  code := '';
  BEGIN PERFORM core.fn_test_data_clear(); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'the administrator only: ' || code;
  PERFORM set_config('meesam.user_id', '00000000-0000-0000-0000-000000114a01', true);
  ASSERT core.fn_test_data_clear() = 2, 'both of the account''s marks are removed, the active one too';
  ASSERT (SELECT count(*) FROM core.record WHERE id IN ('00000000-0000-0000-0000-000000114e01', '00000000-0000-0000-0000-000000114e02')) = 0, 'they left the account''s pages';
  ASSERT core.fn_test_data_clear() = 0, 'nothing is left to clear';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM core.record WHERE id IN ('00000000-0000-0000-0000-000000114e01', '00000000-0000-0000-0000-000000114e02') AND removed_at IS NOT NULL AND activated_at IS NULL) = 2, 'the rows are kept, removed and not active';
  ASSERT (SELECT removed_at IS NULL FROM core.record WHERE id = '00000000-0000-0000-0000-000000114e03'), 'another account''s mark is untouched';
  -- the numbers are free again
  INSERT INTO core.record (mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
    SELECT '00000000-0000-0000-0000-000000114f01', g.id, 'T114-2', 'bulk_import', 'free_loaded', '{"en": "M"}' FROM registry.registry g WHERE g.code = 'AE';
  -- the staff record keeps the correction that was not borne out, with the user's count
  ASSERT (SELECT count(*) FROM platform.fn_certificate_corrections() WHERE user_email = 'adm@x114.test' AND field = 'expiry_date' AND state = 'withdrawn' AND by_user = 1) = 1, 'kept on the record after it ended';
  ASSERT to_regprocedure('platform.fn_certificate_correction_settle(uuid, boolean, text, uuid)') IS NULL AND to_regprocedure('platform.fn_certificate_correction_file(uuid)') IS NULL, 'staff neither settle nor open';
END $$;
ROLLBACK;
\echo ALL 0114 TESTS PASSED

-- Tests for migration 0248: a reopened account gets its trademarks back, also a copy whose number is active elsewhere.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000248a00', 'owner_company', '{"en": "Copy Holder 248"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000248a01', 'owner_company', '{"en": "Active Holder 248"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000248c00', '00000000-0000-0000-0000-000000248a00', 'copy@x248.test', 'Copy Admin', 'company_admin', 'active', 'en');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000248f00', '00000000-0000-0000-0000-000000248a00', '{"en": "Same 248"}', 'word'),
  ('00000000-0000-0000-0000-000000248f02', '00000000-0000-0000-0000-000000248a00', '{"en": "Own 248"}', 'word'),
  ('00000000-0000-0000-0000-000000248f01', '00000000-0000-0000-0000-000000248a01', '{"en": "Same 248"}', 'word');
-- the copy that is not active is entered first; then the other account enters the number and it is active there
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text, activated_at)
  SELECT '00000000-0000-0000-0000-000000248e00', '00000000-0000-0000-0000-000000248f00', g.id, '2480001', 'bulk_import', 'free_loaded', '{"en": "Same 248"}', NULL FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text, activated_at)
  SELECT '00000000-0000-0000-0000-000000248e02', '00000000-0000-0000-0000-000000248f02', g.id, '2480002', 'bulk_import', 'free_loaded', '{"en": "Own 248"}', NULL FROM registry.registry g WHERE g.code = 'AE';
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000248e02';
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text, activated_at)
  SELECT '00000000-0000-0000-0000-000000248e01', '00000000-0000-0000-0000-000000248f01', g.id, '2480001', 'bulk_import', 'free_loaded', '{"en": "Same 248"}', NULL FROM registry.registry g WHERE g.code = 'AE';
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000248e01';
SELECT set_config('t248.admin', platform.fn_staff_invite('admin@x248.test', 'Admin TwoFortyEight', 'system_admin')::text, false);
SELECT set_config('meesam.user_id', current_setting('t248.admin'), true);
DO $$ DECLARE n integer; code text := ''; BEGIN
  PERFORM platform.fn_staff_account_close('00000000-0000-0000-0000-000000248a00', 'test: the case seen on staging');
  ASSERT (SELECT count(*) FROM core.record WHERE mark_family_id IN ('00000000-0000-0000-0000-000000248f00', '00000000-0000-0000-0000-000000248f02') AND removed_at IS NOT NULL) = 2, 'both trademarks left with the account';
  n := platform.fn_staff_account_reopen('00000000-0000-0000-0000-000000248a00');
  ASSERT n = 0, 'nothing changed its state: ' || n;
  ASSERT (SELECT removed_at IS NULL AND activated_at IS NULL FROM core.record WHERE id = '00000000-0000-0000-0000-000000248e00'), 'the copy that was not active is back, although its number is active in another account';
  ASSERT (SELECT removed_at IS NULL AND activated_at IS NOT NULL FROM core.record WHERE id = '00000000-0000-0000-0000-000000248e02'), 'the active trademark is back and still active';
  -- the number rule still refuses a new entry of a number that is active elsewhere
  BEGIN
    INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000248f09', '00000000-0000-0000-0000-000000248a00', '{"en": "New 248"}', 'word');
    INSERT INTO core.record (mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text, activated_at)
      SELECT '00000000-0000-0000-0000-000000248f09', g.id, '2480002', 'bulk_import', 'free_loaded', '{"en": "New 248"}', NULL FROM registry.registry g WHERE g.code = 'AE';
  EXCEPTION WHEN unique_violation THEN code := 'refused'; END;
  ASSERT code = 'refused', 'a second copy of a number in the same account is still refused';
END $$;
ROLLBACK;
\echo ALL 0248 TESTS PASSED

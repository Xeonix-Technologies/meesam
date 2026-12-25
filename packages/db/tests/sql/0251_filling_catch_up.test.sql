-- Tests for migration 0251: trademarks active before the filling are caught up once; nothing without a filling.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t251.admin', platform.fn_staff_invite('admin@x251.test', 'Admin TwoFiftyOne', 'system_admin')::text, false);
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000251a00', 'owner_company', '{"en": "Owner 251"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES ('00000000-0000-0000-0000-000000251a01', '00000000-0000-0000-0000-000000251a00', 'own@x251.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000251f01', '00000000-0000-0000-0000-000000251a00', '{"en": "W"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000251e01', '00000000-0000-0000-0000-000000251f01', g.id, 'P251-1', 'bulk_import', 'paid', '{"en": "W"}' FROM registry.registry g WHERE g.code = 'AE';
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000251e01';
DELETE FROM platform.filling_run;
DO $$ BEGIN
  ASSERT watch.fn_filling_catch_up() = 0, 'nothing is done where no filling has run';
  INSERT INTO platform.filling_run (mode, requested_by, started_at, finished_at, ok, report)
  VALUES ('run', current_setting('t251.admin')::uuid, now(), now() + interval '1 hour', true, '{}'::jsonb);
  ASSERT watch.fn_filling_catch_up() >= 1, 'a trademark active before the filling is caught up';
  ASSERT (SELECT report ? 'caught_up_at' FROM platform.filling_run WHERE mode = 'run'), 'the catching up is on record';
  ASSERT watch.fn_filling_catch_up() = 0, 'and it is done once';
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.compare_record' AND payload ->> 'record_id' = '00000000-0000-0000-0000-000000251e01') >= 1, 'the comparison is asked for';
END $$;
ROLLBACK;
\echo ALL 0251 TESTS PASSED

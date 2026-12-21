-- Tests for migration 0239: an invitation to an office leaves a line in the trademark's Timeline when it is sent and
-- when it closes, with the state only (no address, no message).
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000239a00', 'owner_company', '{"en": "Owner 239"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000239c00', '00000000-0000-0000-0000-000000239a00', 'own@x239.test', 'Own', 'company_admin', 'active', 'en');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000239f01', '00000000-0000-0000-0000-000000239a00', '{"en": "mark"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000239e01', '00000000-0000-0000-0000-000000239f01', g.id, 'existing', 'free_loaded', '{"en": "mark"}' FROM registry.registry g WHERE g.code = 'AE';
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000239a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000239c00', true);
DO $$ DECLARE a record; e core.record_edit; BEGIN
  SELECT * INTO a FROM core.fn_instruction_by_email('00000000-0000-0000-0000-000000239e01', 'office@x239.test', 'please file this');
  ASSERT a.outcome = 'invited', 'the sending is an invitation';
  SELECT * INTO e FROM core.record_edit WHERE record_id = '00000000-0000-0000-0000-000000239e01' AND table_name = 'instruction_invite';
  ASSERT e.id IS NOT NULL, 'the invitation left a line';
  ASSERT e.account_id = '00000000-0000-0000-0000-000000239a00' AND e.changed -> 'after' ->> 'status' = 'pending' AND e.changed ->> 'before' IS NULL, 'the line is the sender''s and says it was sent';
  ASSERT e.changed::text NOT LIKE '%x239.test%' AND e.changed::text NOT LIKE '%please file%', 'neither the address nor the message is in the line';
END $$;
RESET ROLE;
-- Meesam ends it after its period
UPDATE core.instruction_invite SET ends_at = now() - interval '1 minute' WHERE record_id = '00000000-0000-0000-0000-000000239e01';
SELECT count(*) FROM core.fn_instruction_invites_end_take();
DO $$ DECLARE e core.record_edit; BEGIN
  ASSERT (SELECT count(*) FROM core.record_edit WHERE record_id = '00000000-0000-0000-0000-000000239e01' AND table_name = 'instruction_invite') = 2, 'the end left a second line';
  SELECT * INTO e FROM core.record_edit WHERE record_id = '00000000-0000-0000-0000-000000239e01' AND table_name = 'instruction_invite' AND changed -> 'after' ->> 'status' = 'ended';
  ASSERT e.id IS NOT NULL AND e.account_id IS NULL, 'the end is Meesam''s own line, with no account';
END $$;
ROLLBACK;
\echo ALL 0239 TESTS PASSED

-- Tests for migration 0238: the agency's own client list still counts the trademarks its account owns (the case of a
-- trademark handed to its owner by a pass is seen on staging: scenario 14).
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000238a00', 'agency_office', '{"en": "Agency 238"}', 'AE', now(), 'staff', 'verified');
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000238a00', true);
SELECT set_config('t238.c', core.fn_client_ensure('Count Test 238')::text, true);
SELECT core.fn_client_ensure('Empty Test 238');
RESET ROLE;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type, client_id) VALUES
  ('00000000-0000-0000-0000-000000238f01', '00000000-0000-0000-0000-000000238a00', '{"en": "Count One"}', 'word', current_setting('t238.c')::uuid);
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000238e01', '00000000-0000-0000-0000-000000238f01', g.id, '2380001', 'bulk_import', 'free_loaded', '{"en": "Count One"}' FROM registry.registry g WHERE g.code = 'AE';
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000238a00', true);
DO $$ BEGIN
  ASSERT (SELECT marks FROM core.fn_clients() WHERE name = 'Count Test 238') = 1, 'the client''s trademark is counted';
  ASSERT (SELECT marks FROM core.fn_clients() WHERE name = 'Empty Test 238') = 0, 'a client with no trademark counts none';
END $$;
ROLLBACK;
\echo ALL 0238 TESTS PASSED

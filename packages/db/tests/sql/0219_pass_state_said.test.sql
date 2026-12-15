-- Tests for migration 0219: what became of a pass, told to the holder of its code.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000219a00', 'agency_office', '{"en": "Agency 219"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000219c00', '00000000-0000-0000-0000-000000219a00', 'agent@x219.test', 'Agent', 'agency_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000219f01', '00000000-0000-0000-0000-000000219a00', '{"en": "mark"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000219e01', '00000000-0000-0000-0000-000000219f01', g.id, 'existing', 'free_loaded', '{"en": "mark"}' FROM registry.registry g WHERE g.code = 'AE';
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000219a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000219c00', true);
DO $$
DECLARE a text; b text;
BEGIN
  ASSERT core.fn_pass_state('AAAA-AAAA-AAAA') IS NULL, 'a code that is no pass has no state';
  a := core.fn_pass_issue('00000000-0000-0000-0000-000000219e01', 'one@x219.test');
  ASSERT core.fn_pass_state(a) = 'live', 'a fresh pass is live';
  b := core.fn_pass_issue('00000000-0000-0000-0000-000000219e01', 'two@x219.test');
  ASSERT core.fn_pass_state(a) = 'ended', 'a pass replaced by a new one has ended';
  PERFORM core.fn_pass_decline(b);
  ASSERT core.fn_pass_state(b) = 'declined', 'a pass someone said is not theirs is declined';
END $$;
RESET ROLE;
\echo ALL 0219 TESTS PASSED
ROLLBACK;

-- Tests for migration 0216: sending again to an address whose invitation waits updates that invitation.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000216a00', 'owner_company', '{"en": "Owner 216"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000216c00', '00000000-0000-0000-0000-000000216a00', 'own@x216.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000216f01', '00000000-0000-0000-0000-000000216a00', '{"en": "mark"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000216e01', '00000000-0000-0000-0000-000000216f01', g.id, 'existing', 'free_loaded', '{"en": "mark"}' FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.document (id, record_id, doc_type, object_key, file_name, sha256) VALUES
  ('00000000-0000-0000-0000-000000216d01', '00000000-0000-0000-0000-000000216e01', 'POA', 'x216/poa.pdf', 'poa.pdf', '\x02');
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000216a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000216c00', true);
DO $$
DECLARE a record; b record;
BEGIN
  SELECT * INTO a FROM core.fn_instruction_by_email('00000000-0000-0000-0000-000000216e01', 'office@x216.test');
  ASSERT a.outcome = 'invited' AND a.invite_id IS NOT NULL, 'the first sending is an invitation';
  SELECT * INTO b FROM core.fn_instruction_by_email('00000000-0000-0000-0000-000000216e01', 'Office@X216.test', NULL, NULL, '00000000-0000-0000-0000-000000216d01');
  ASSERT b.outcome = 'updated' AND b.invite_id = a.invite_id, 'sending again, now with the power of attorney, updates the same invitation';
  ASSERT (SELECT poa_doc_id = '00000000-0000-0000-0000-000000216d01' AND status = 'pending' FROM core.instruction_invite WHERE id = a.invite_id), 'the power of attorney is attached to the waiting invitation';
  ASSERT (SELECT count(*) FROM core.instruction_invite WHERE record_id = '00000000-0000-0000-0000-000000216e01') = 1, 'there is still one invitation';
END $$;
RESET ROLE;
\echo ALL 0216 TESTS PASSED
ROLLBACK;

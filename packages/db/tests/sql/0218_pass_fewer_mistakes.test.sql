-- Tests for migration 0218: three guards against an owner pass going to the wrong owner.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000218a00', 'agency_office', '{"en": "Agency 218"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000218b00', 'owner_company', '{"en": "Client 218"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000218b01', 'owner_company', '{"en": "Stranger 218"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000218c00', '00000000-0000-0000-0000-000000218a00', 'agent@x218.test', 'Agent', 'agency_admin', 'active'),
  ('00000000-0000-0000-0000-000000218c01', '00000000-0000-0000-0000-000000218b00', 'client@x218.test', 'Salim', 'company_admin', 'active'),
  ('00000000-0000-0000-0000-000000218c02', '00000000-0000-0000-0000-000000218b01', 'stranger@x218.test', 'Other', 'company_admin', 'active');
INSERT INTO core.appointment (id, owner_account_id, agency_account_id, status, requested_by, accepted_at) VALUES
  ('00000000-0000-0000-0000-000000218d00', '00000000-0000-0000-0000-000000218b00', '00000000-0000-0000-0000-000000218a00', 'accepted', 'owner', now());
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000218f01', '00000000-0000-0000-0000-000000218a00', '{"en": "mark"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000218e01', '00000000-0000-0000-0000-000000218f01', g.id, 'existing', 'free_loaded', '{"en": "mark"}' FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.document (id, record_id, doc_type, object_key, file_name, sha256) VALUES
  ('00000000-0000-0000-0000-000000218d01', '00000000-0000-0000-0000-000000218e01', 'ORC', 'x218/cert.pdf', 'cert.pdf', '\x03');
INSERT INTO core.certificate_reading (document_id, record_id, state, expiry_date, owner_name) VALUES
  ('00000000-0000-0000-0000-000000218d01', '00000000-0000-0000-0000-000000218e01', 'read', DATE '2036-01-01', 'Owner On The Certificate L.L.C');

SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000218a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000218c00', true);
DO $$
DECLARE w record; v_code text;
BEGIN
  SELECT * INTO w FROM core.fn_pass_client_of_mine('Client@X218.test');
  ASSERT w.user_name = 'Salim' AND w.account_name ->> 'en' = 'Client 218', 'the agency is told whose address it is when it is a client of its own';
  SELECT * INTO w FROM core.fn_pass_client_of_mine('stranger@x218.test');
  ASSERT w.user_name IS NULL AND w.account_name IS NULL, 'nothing is said about an address that is not its client';
  SELECT * INTO w FROM core.fn_pass_client_of_mine('nobody@x218.test');
  ASSERT w.user_name IS NULL, 'nor about an address with no account';
  v_code := core.fn_pass_issue('00000000-0000-0000-0000-000000218e01', 'stranger@x218.test');
  PERFORM set_config('t218.code', v_code, true);
  ASSERT core.fn_pass_owner_named(v_code) = 'Owner On The Certificate L.L.C', 'the pass page can show the owner as the certificate names it';
  ASSERT core.fn_pass_owner_named('AAAA-AAAA-AAAA') IS NULL, 'a code that is not a pass shows nothing';
END $$;
RESET ROLE;

-- an owner is told nothing through the agency's lookup
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000218b01', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000218c02', true);
DO $$
DECLARE w record;
BEGIN
  SELECT * INTO w FROM core.fn_pass_client_of_mine('client@x218.test');
  ASSERT w.user_name IS NULL, 'an account that is not an agency learns nothing';
END $$;
RESET ROLE;

-- the person who opened the pass says it is not theirs (no login needed: the code is what they hold)
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '', true);
SELECT set_config('meesam.user_id', '', true);
DO $$
DECLARE v_code text; n integer; failed boolean := false;
BEGIN
  v_code := current_setting('t218.code');
  SELECT count(*) INTO n FROM core.fn_pass_decline(v_code) WHERE email = 'agent@x218.test' AND sent_to = 'stranger@x218.test' AND registry_code = 'AE';
  ASSERT n = 1, 'the agency''s administrator is the one to tell';
  ASSERT (SELECT count(*) FROM core.fn_pass_preview(v_code)) = 0, 'a declined pass no longer opens';
  BEGIN PERFORM core.fn_pass_decline(v_code); EXCEPTION WHEN OTHERS THEN failed := true; END;
  ASSERT failed, 'it cannot be declined twice';
END $$;
RESET ROLE;
DO $$
BEGIN
  ASSERT (SELECT declined_at IS NOT NULL AND redeemed_at IS NULL FROM core.owner_pass WHERE record_id = '00000000-0000-0000-0000-000000218e01'), 'the pass is recorded as declined';
END $$;
\echo ALL 0218 TESTS PASSED
ROLLBACK;

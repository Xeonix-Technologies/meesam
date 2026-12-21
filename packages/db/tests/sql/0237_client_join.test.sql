-- Tests for migration 0237: two clients of an agency's own list are joined; its trademarks move, the first name
-- stays a spelling of the second, and no other account is touched.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000237a00', 'agency_office', '{"en": "Agency 237"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000237b00', 'agency_office', '{"en": "Other Agency 237"}', 'AE', now(), 'staff', 'verified');
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000237b00', true);
SELECT set_config('t237.other', core.fn_client_ensure('Join Test 237 Trading')::text, true);
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000237a00', true);
SELECT set_config('t237.a', core.fn_client_ensure('Join Test 237 Trading')::text, true);
SELECT set_config('t237.b', core.fn_client_ensure('Join Test 237 General Trading')::text, true);
SELECT core.fn_client_same('Join Test 237 Tradng', 'Join Test 237 Trading');
SELECT core.fn_client_apart('Join Test 237 Trading', 'Join Test 237 General Trading');
RESET ROLE;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type, client_id) VALUES
  ('00000000-0000-0000-0000-000000237f01', '00000000-0000-0000-0000-000000237a00', '{"en": "Join One"}', 'word', current_setting('t237.a')::uuid),
  ('00000000-0000-0000-0000-000000237f02', '00000000-0000-0000-0000-000000237a00', '{"en": "Join Two"}', 'word', current_setting('t237.b')::uuid);
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000237a00', true);
DO $$ DECLARE code text := ''; a uuid := current_setting('t237.a')::uuid; b uuid := current_setting('t237.b')::uuid; BEGIN
  BEGIN PERFORM core.fn_client_join(a, a); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'a client is not joined with itself: ' || code;
  code := '';
  BEGIN PERFORM core.fn_client_join(a, current_setting('t237.other')::uuid); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'another agency''s client cannot be joined: ' || code;
  ASSERT core.fn_client_join(a, b) = 1, 'one trademark moved';
  ASSERT (SELECT count(*) FROM core.client) = 1, 'one client is left: ' || (SELECT count(*) FROM core.client);
  ASSERT (SELECT client_id FROM core.mark_family WHERE id = '00000000-0000-0000-0000-000000237f01') = b, 'the trademark is under the kept client';
  ASSERT core.fn_client_ensure('join test 237 trading') = b, 'the first name now files under the kept client';
  ASSERT core.fn_client_ensure('Join Test 237 Tradng') = b, 'a spelling of the first follows it';
  ASSERT (SELECT count(*) FROM core.client_apart) = 0, 'the pair is no longer kept as different';
  ASSERT (SELECT count(*) FROM core.client) = 1, 'no client was made again';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000237b00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM core.client) = 1 AND (SELECT count(*) FROM core.client_alias) = 0, 'the other agency''s list is untouched';
END $$;
ROLLBACK;
\echo ALL 0237 TESTS PASSED

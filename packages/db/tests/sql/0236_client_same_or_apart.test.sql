-- Tests for migration 0236: a spelling the agency says is one of its clients files under that client; a pair it says
-- is different is kept; only the agency's own list is seen.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000236a00', 'agency_office', '{"en": "Agency 236"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000236b00', 'agency_office', '{"en": "Other Agency 236"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000236c00', 'owner_company', '{"en": "Owner 236"}', 'AE', now(), 'staff', 'verified');
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000236a00', true);
DO $$ DECLARE v1 uuid; v2 uuid; BEGIN
  v1 := core.fn_client_ensure('Nakheel Test 236 Foods LLC');
  v2 := core.fn_client_same('Nakheel Test 236 Foods Co', 'Nakheel Test 236 Foods LLC');
  ASSERT v2 = v1, 'the spelling is tied to the existing client';
  ASSERT core.fn_client_ensure('nakheel test 236  foods co.') = v1, 'loading that spelling files under the same client';
  ASSERT (SELECT count(*) FROM core.client) = 1, 'no second client was made: ' || (SELECT count(*) FROM core.client);
  ASSERT (SELECT count(*) FROM core.client_alias) = 1, 'one spelling is kept';
  -- a spelling that is already a client of its own is left alone
  PERFORM core.fn_client_ensure('Separate Test 236');
  ASSERT core.fn_client_same('Separate Test 236', 'Nakheel Test 236 Foods LLC') IS NULL, 'two existing clients are not joined here';
  ASSERT (SELECT count(*) FROM core.client) = 2, 'both clients stay';
  -- "the same" with a name that is new too: that client is added
  ASSERT core.fn_client_same('Fresh Test 236 Trading', 'Fresh Test 236 General Trading') = core.fn_client_ensure('Fresh Test 236 General Trading'), 'a new client is added for the pair';
  -- "different" is kept once, whichever way round
  PERFORM core.fn_client_apart('Apart One 236', 'Apart Two 236');
  PERFORM core.fn_client_apart('Apart Two 236', 'apart one 236');
  ASSERT (SELECT count(*) FROM core.client_apart) = 1, 'the pair is kept once: ' || (SELECT count(*) FROM core.client_apart);
  -- what the review page compares
  ASSERT (SELECT count(*) FROM core.fn_client_near_data('["Nakheel Test 236 Foods Co", "Brand New 236", "Separate Test 236", "brand new 236"]'::jsonb) WHERE NOT mine) = 1,
    'only the name that is new to the list is given: ' || (SELECT string_agg(name, ' | ') FROM core.fn_client_near_data('["Nakheel Test 236 Foods Co", "Brand New 236", "Separate Test 236", "brand new 236"]'::jsonb) WHERE NOT mine);
  ASSERT (SELECT count(*) FROM core.fn_client_near_data('[]'::jsonb) WHERE mine) = 3, 'the agency''s own clients are given';
  ASSERT (SELECT fold FROM core.fn_client_near_data('["Brand  New. 236"]'::jsonb) WHERE NOT mine) = 'brand new 236', 'the name is folded';
  ASSERT (SELECT count(*) FROM core.fn_client_form_words()) > 0, 'the company-form words are given';
END $$;
-- another agency sees and gets nothing of it
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000236b00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM core.client_alias) = 0 AND (SELECT count(*) FROM core.client_apart) = 0, 'another agency sees no answer';
  ASSERT (SELECT count(*) FROM core.fn_client_near_data('["Nakheel Test 236 Foods Co"]'::jsonb) WHERE mine) = 0, 'another agency gets none of the clients';
  ASSERT (SELECT count(*) FROM core.fn_client_near_data('["Nakheel Test 236 Foods Co"]'::jsonb) WHERE NOT mine) = 1, 'for it the name is new';
END $$;
-- an owner keeps no client list
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000236c00', true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM core.fn_client_same('A 236', 'B 236'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an owner cannot answer: ' || code;
  code := '';
  BEGIN PERFORM core.fn_client_apart('A 236', 'B 236'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an owner cannot answer: ' || code;
END $$;
ROLLBACK;
\echo ALL 0236 TESTS PASSED

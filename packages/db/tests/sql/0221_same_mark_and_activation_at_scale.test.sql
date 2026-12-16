-- Tests for migration 0221: the same-mark note and the activation counts with a large portfolio that is in the bulletins.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000221a00', 'agency_office', '{"en": "Agency 221"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000221c00', '00000000-0000-0000-0000-000000221a00', 'agent@x221.test', 'Agent', 'agency_admin', 'active');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T221', current_date - 5, 'AE/national_bulletin/T221_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
-- one applicant with 5,003 published marks under 50 wordings; the agency holds 5,000 of them
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, (2210000 + n)::text, jsonb_build_object('en', 'Scale ' || (n % 50)), ARRAY[(n % 45) + 1]::smallint[], 'Applicant Two Two One', 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, generate_series(1, 5003) n;
-- another applicant with the same wording: never listed
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, '2219999', '{"en": "Scale 1"}', ARRAY[5]::smallint[], 'Somebody Else Altogether', 'waived'::watch.verify_state, '{}'::jsonb FROM _t;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type)
  SELECT ('00000000-0000-0000-0221-' || lpad(n::text, 12, '0'))::uuid, '00000000-0000-0000-0000-000000221a00', jsonb_build_object('en', 'Scale ' || (n % 50)), 'word' FROM generate_series(1, 5000) n;
-- four in five hold the number as their registration number too, one in five only as the application number
INSERT INTO core.record (mark_family_id, registry_id, entry_mode, paid_state, mark_text, application_no, registration_no)
  SELECT ('00000000-0000-0000-0221-' || lpad(n::text, 12, '0'))::uuid, t.registry_id, 'bulk_import', 'free_loaded', jsonb_build_object('en', 'Scale ' || (n % 50)), (2210000 + n)::text, CASE WHEN n % 5 <> 0 THEN (2210000 + n)::text END
    FROM _t t, generate_series(1, 5000) n;
ANALYZE core.record;
ANALYZE watch.published_mark;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000221a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000221c00', true);
DO $$
DECLARE t0 timestamptz := clock_timestamp(); n integer; ms numeric; c record; one uuid;
BEGIN
  SELECT count(*) INTO n FROM watch.fn_same_mark_others(NULL);
  ms := extract(epoch FROM clock_timestamp() - t0) * 1000;
  RAISE WARNING 'same-mark note, 5,000 held of 5,003 published: % ms, % line(s)', round(ms), n;
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others(NULL)) = ARRAY['2215001', '2215002', '2215003'],
    'the three numbers the account does not hold are listed, and no other: ' || n;
  ASSERT ms < 2000, 'the same-mark note answers in time with 5,000 trademarks that are in the bulletins: ' || round(ms) || ' ms';
  -- for one trademark: only the numbers printed with its own wording (2215001 is Scale 1, like record 1)
  SELECT r.id INTO one FROM core.record r WHERE r.application_no = '2210001';
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others(one)) = ARRAY['2215001'], 'one trademark sees the other numbers of its own wording';
  -- "Not mine" still hides a number
  PERFORM watch.fn_same_mark_dismiss((SELECT mark_id FROM watch.fn_same_mark_others(NULL) WHERE application_no = '2215002'));
  ASSERT (SELECT count(*) FROM watch.fn_same_mark_others(NULL)) = 2, 'a number set aside as not mine is not listed';
  t0 := clock_timestamp();
  SELECT * INTO c FROM core.fn_activation_counts();
  ms := extract(epoch FROM clock_timestamp() - t0) * 1000;
  RAISE WARNING 'activation counts with 5,000 trademarks: % ms', round(ms);
  ASSERT c.waiting = 5000 AND c.ready = 0 AND c.in_basket = 0, 'five thousand wait, none is ready without an image: ' || c.waiting || '/' || c.ready || '/' || c.in_basket;
  ASSERT ms < 500, 'the activation counts answer in time with 5,000 trademarks: ' || round(ms) || ' ms';
END $$;
RESET ROLE;
\echo ALL 0221 TESTS PASSED
ROLLBACK;

-- Tests for migration 0235: one client printed several ways is one name in the import file, the agency's own client's
-- name comes first, and a name printed with a "?" is used as printed only when nothing bears a reading out.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000235a00', 'agency_office', '{"en": "Agency 235"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T235', current_date - 5, 'AE/national_bulletin/T235_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, applicant_read, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', 'Mark ' || x.no), ARRAY[35]::smallint[], x.applicant, x.read, 'Agency 235 LLC', 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('2350001', 'شركة نخيل تجربة مئتين', NULL),
                     ('2350002', 'شركة نخيل تجربة مئتين', NULL),
                     ('2350003', 'شركه  نخيل تجربه مئتين.', NULL),
                     ('2350004', 'شركة نخيل تجربة مئ?ين', 'شركة نخيل تجربة مئتين'),
                     ('2350005', 'Client Test 235 Trading', NULL),
                     ('2350006', 'client test 235  trading', NULL),
                     ('2350007', 'مؤسسة بلا مصدر ت?ربة', NULL)) x(no, applicant, read);
-- the reading in use is set after the insert (the misprint trigger works its own reading out when a mark arrives)
UPDATE watch.published_mark SET applicant_read = 'شركة نخيل تجربة مئتين' WHERE application_no = '2350004' AND registry_id = (SELECT registry_id FROM _t);
UPDATE watch.published_mark SET applicant_read = NULL WHERE application_no = '2350007' AND registry_id = (SELECT registry_id FROM _t);
INSERT INTO watch.agent_link (account_id, registry_id, agent_key, agent_name)
  SELECT '00000000-0000-0000-0000-000000235a00', registry_id, watch.fn_agent_key('Agency 235 LLC'), 'Agency 235 LLC' FROM _t;
-- the application's role does not read published marks itself: the numbers are kept beside their ids for the checks
CREATE TEMP TABLE _m AS SELECT m.id, m.application_no FROM watch.published_mark m WHERE m.registry_id = (SELECT registry_id FROM _t) AND m.application_no LIKE '23500%';
GRANT SELECT ON _m TO PUBLIC;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000235a00', true);
DO $$ DECLARE v text; BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_agent_marks_client()) = 7, 'one line per mark: ' || (SELECT count(*) FROM watch.fn_agent_marks_client());
  -- three spellings and one print with a "?" (its reading in use): one name, the one printed whole most often
  ASSERT (SELECT count(DISTINCT c.client) = 1 AND min(c.client) = 'شركة نخيل تجربة مئتين'
            FROM watch.fn_agent_marks_client() c JOIN _m m ON m.id = c.mark_id WHERE m.application_no IN ('2350001', '2350002', '2350003', '2350004')),
    'the Arabic spellings become one client: ' || (SELECT string_agg(m.application_no || '=' || COALESCE(c.client, 'null'), ' | ' ORDER BY m.application_no) FROM watch.fn_agent_marks_client() c JOIN _m m ON m.id = c.mark_id);
  ASSERT (SELECT count(DISTINCT c.client) FROM watch.fn_agent_marks_client() c JOIN _m m ON m.id = c.mark_id WHERE m.application_no IN ('2350005', '2350006')) = 1,
    'the Latin spellings become one client';
  -- nothing bears a reading out: the name stays as printed
  ASSERT (SELECT c.client FROM watch.fn_agent_marks_client() c JOIN _m m ON m.id = c.mark_id WHERE m.application_no = '2350007') = 'مؤسسة بلا مصدر ت?ربة',
    'no source, no correction';
  -- the agency's own client of the same name comes first, as the agency wrote it
  PERFORM core.fn_client_ensure('CLIENT TEST 235 TRADING');
  SELECT min(c.client) INTO v FROM watch.fn_agent_marks_client() c JOIN _m m ON m.id = c.mark_id WHERE m.application_no IN ('2350005', '2350006');
  ASSERT v = 'CLIENT TEST 235 TRADING', 'the agency''s own client name is used: ' || COALESCE(v, 'null');
END $$;
-- another account sees nothing
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000000000', true);
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.fn_agent_marks_client()) = 0, 'another account gets no line'; END $$;
ROLLBACK;
\echo ALL 0235 TESTS PASSED

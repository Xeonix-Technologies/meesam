-- Tests for migration 0129: an agency sees the marks printed under a name staff tied to its account, and no others.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t129.admin', platform.fn_staff_invite('admin@x129.test', 'Admin OneTwentyNine', 'system_admin')::text, false);
SELECT set_config('t129.rev', platform.fn_staff_invite('rev@x129.test', 'Reviewer OneTwentyNine', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('admin@x129.test', 'rev@x129.test');
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000129a00', 'agency_office', '{"en": "Agency 129"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000129b00', 'agency_office', '{"en": "Other Agency 129"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000129c00', 'owner_company', '{"en": "Owner 129"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T129', current_date - 5, 'AE/national_bulletin/T129_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.mark), ARRAY[x.cls]::smallint[], x.applicant, x.agent, x.state::watch.verify_state, '{"filing_date": "2026-08-10"}'::jsonb
    FROM _t, (VALUES ('1290001', 'alpha', 43, 'Client One', 'Agency  129 LLC', 'waived'),
                     ('1290002', 'beta', 30, 'Client Two', 'agency 129 llc', 'human_verified'),
                     ('1290003', 'gamma', 5, 'Client Three', 'Agency 129 LLC', 'ai_extracted'),
                     ('1290004', 'delta', 9, 'Client Four', 'Somebody Else', 'waived')) x(no, mark, cls, applicant, agent, state);
-- staff tie the name to the account
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t129.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_agent_link_add('00000000-0000-0000-0000-000000129a00', 'AE', 'Agency 129 LLC'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer ties nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t129.admin'), true);
DO $$ DECLARE code text := ''; v uuid; BEGIN
  BEGIN PERFORM watch.fn_agent_link_add('00000000-0000-0000-0000-000000129c00', 'AE', 'Agency 129 LLC'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'an owner account is not tied to an agent name: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_agent_link_add('00000000-0000-0000-0000-000000129a00', 'AE', 'No Such Agent'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a name no bulletin prints is refused: ' || code;
  v := watch.fn_agent_link_add('00000000-0000-0000-0000-000000129a00', 'AE', '  AGENCY 129   llc ');
  PERFORM set_config('t129.link', v::text, false);
  code := '';
  BEGIN PERFORM watch.fn_agent_link_add('00000000-0000-0000-0000-000000129b00', 'AE', 'Agency 129 LLC'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'a printed name belongs to one account at a time: ' || code;
END $$;
RESET ROLE;
-- the agency sees its own, verified or accepted, whatever the spacing and letter case of the print
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000129a00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_agent_marks()) = 2, 'two marks: ' || (SELECT count(*) FROM watch.fn_agent_marks());
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_agent_marks()) = ARRAY['1290001', '1290002'], 'the waiting one and another agent''s are not shown';
  ASSERT (SELECT applicant = 'Client One' AND filing_date = DATE '2026-08-10' AND classes = ARRAY[43]::smallint[] AND issue_no = 'T129' FROM watch.fn_agent_marks() WHERE application_no = '1290001'), 'with its details';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000129b00', true);
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.fn_agent_marks()) = 0, 'another agency sees none of them'; END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000129c00', true);
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.fn_agent_marks()) = 0, 'an owner sees none'; END $$;
RESET ROLE;
-- a mark the agency already holds leaves the list
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000129f01', '00000000-0000-0000-0000-000000129a00', '{"en": "alpha"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000129e01', '00000000-0000-0000-0000-000000129f01', registry_id, '1290001', 'bulk_import', 'free_loaded', '{"en": "alpha"}' FROM _t;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000129a00', true);
DO $$ BEGIN ASSERT (SELECT array_agg(application_no) FROM watch.fn_agent_marks()) = ARRAY['1290002'], 'held already: no longer listed'; END $$;
RESET ROLE;
-- where the re-use register does not allow showing, nothing is listed
UPDATE watch.reuse_register SET may_show = false WHERE registry_id = (SELECT registry_id FROM _t);
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000129a00', true);
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.fn_agent_marks()) = 0, 'not shown against the re-use register'; END $$;
RESET ROLE;
UPDATE watch.reuse_register SET may_show = true WHERE registry_id = (SELECT registry_id FROM _t);
-- untied, the list is empty again
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t129.admin'), true);
SELECT watch.fn_agent_link_remove(current_setting('t129.link')::uuid);
RESET ROLE;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000129a00', true);
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.fn_agent_marks()) = 0, 'untied: nothing listed'; END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0129 TESTS PASSED

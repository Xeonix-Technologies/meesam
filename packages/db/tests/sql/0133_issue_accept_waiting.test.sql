-- Tests for migration 0133: the lead accepts an issue's waiting marks as read, in one step.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T133', current_date - 5, 'AE/national_bulletin/T133_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', 'm133'), ARRAY[9]::smallint[], 'Client', 'Agent 133', x.state::watch.verify_state, '{"read_by": "labels"}'::jsonb
    FROM _t, (VALUES ('1330001', 'ai_extracted'), ('1330002', 'ai_extracted'), (NULL, 'ai_extracted'), ('1330004', 'human_verified')) x(no, state);
SELECT set_config('t133.lead', platform.fn_staff_invite('lead@x133.test', 'Lead OneThirtyThree', 'watch_lead')::text, false);
SELECT set_config('t133.rev', platform.fn_staff_invite('rev@x133.test', 'Reviewer OneThirtyThree', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x133.test', 'rev@x133.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t133.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_issue_accept_waiting((SELECT issue_id FROM _t)); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer does not accept an issue at once: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t133.lead'), true);
DO $$ DECLARE n integer; code text := ''; BEGIN
  n := watch.fn_issue_accept_waiting((SELECT issue_id FROM _t));
  ASSERT n = 2, 'the two waiting marks with a number are accepted: ' || n;
  n := watch.fn_issue_accept_waiting((SELECT issue_id FROM _t));
  ASSERT n = 0, 'a second press changes nothing: ' || n;
  BEGIN PERFORM watch.fn_issue_accept_waiting(gen_random_uuid()); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'unknown issue: ' || code;
END $$;
RESET ROLE;
DO $$ DECLARE i uuid := (SELECT issue_id FROM _t); BEGIN
  ASSERT (SELECT count(*) FROM watch.published_mark m WHERE m.issue_id = i AND m.verify_state = 'waived' AND m.extraction ->> 'accepted' = 'lead_as_read'
            AND m.extraction ->> 'accepted_by' = current_setting('t133.lead')) = 2, 'each carries the note and who accepted it';
  ASSERT (SELECT count(*) FROM watch.published_mark m WHERE m.issue_id = i AND m.verify_state = 'ai_extracted' AND m.application_no IS NULL) = 1, 'a mark with no number stays waiting';
  ASSERT (SELECT count(*) FROM watch.published_mark m WHERE m.issue_id = i AND m.verify_state = 'human_verified' AND NOT m.extraction ? 'accepted') = 1, 'a verified mark is left as it was';
  ASSERT EXISTS (SELECT 1 FROM platform.job j WHERE j.kind = 'watch.compare_issue' AND j.payload ->> 'issue_id' = i::text), 'the issue is compared';
END $$;
ROLLBACK;
\echo ALL 0133 TESTS PASSED

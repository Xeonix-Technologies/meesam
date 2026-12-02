-- Tests for migration 0140: a name marked by hand as a known agent.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T140', current_date - 5, 'AE/national_bulletin/T140_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, '1400001', '{"en": "m"}'::jsonb, ARRAY[9]::smallint[], 'A Client', 'Known140 IP Agents', 'waived'::watch.verify_state, '{}'::jsonb FROM _t;
SELECT set_config('t140.lead', platform.fn_staff_invite('lead@x140.test', 'Lead OneForty', 'watch_lead')::text, false);
SELECT set_config('t140.rev', platform.fn_staff_invite('rev@x140.test', 'Reviewer OneForty', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x140.test', 'rev@x140.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t140.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_agent_known_set('AE', 'known140 ip agents', true); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer marks nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t140.lead'), true);
DO $$ DECLARE code text := ''; reg uuid := (SELECT registry_id FROM _t); BEGIN
  BEGIN PERFORM watch.fn_agent_known_set('AE', 'never printed 140', true); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a name no bulletin prints is refused: ' || code;
  PERFORM watch.fn_agent_known_set('ae', ' known140 ip agents ', true);
  PERFORM watch.fn_agent_known_set('AE', 'known140 ip agents', true);
  ASSERT (SELECT count(*) FROM watch.agent_known k WHERE k.registry_id = reg AND k.agent_key = 'known140 ip agents' AND k.added_by_user_id::text = current_setting('t140.lead')) = 1, 'marked once, with who did it';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.registered_agent r WHERE r.registry_id = reg AND r.name_key = watch.fn_name_fold('known140 ip agents')), 'the registry''s own list is untouched';
  PERFORM watch.fn_agent_known_set('AE', 'known140 ip agents', false);
  ASSERT NOT EXISTS (SELECT 1 FROM watch.agent_known k WHERE k.registry_id = reg AND k.agent_key = 'known140 ip agents'), 'and taken off again';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM 1 FROM watch.agent_known; EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account does not read it: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0140 TESTS PASSED

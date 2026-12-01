-- Tests for migration 0136: a person moves a printed name between the agents and the owners of the Figures page.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T136', current_date - 5, 'AE/national_bulletin/T136_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, '1360001', '{"en": "m"}'::jsonb, ARRAY[9]::smallint[], 'Self136 Trading LLC', 'Self136 Trading L.L.C', 'waived'::watch.verify_state, '{}'::jsonb FROM _t;
SELECT set_config('t136.lead', platform.fn_staff_invite('lead@x136.test', 'Lead OneThirtySix', 'watch_lead')::text, false);
SELECT set_config('t136.rev', platform.fn_staff_invite('rev@x136.test', 'Reviewer OneThirtySix', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x136.test', 'rev@x136.test');
DO $$ BEGIN
  ASSERT watch.fn_agent_compact('Self136 Trading LLC') = watch.fn_agent_compact('Self136 Trading L.L.C'), 'the applicant and the agent are read as one name';
END $$;
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t136.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_agent_kind_set('AE', 'self136 trading l.l.c', 'agent'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer moves nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t136.lead'), true);
DO $$ DECLARE code text := ''; reg uuid := (SELECT registry_id FROM _t); BEGIN
  BEGIN PERFORM watch.fn_agent_kind_set('AE', 'never printed 136', 'owner'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a name no bulletin prints is refused: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_agent_kind_set('AE', 'self136 trading l.l.c', 'registry'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'only agent or owner: ' || code;
  PERFORM watch.fn_agent_kind_set('ae', 'self136 trading l.l.c', 'agent');
  ASSERT (SELECT k.kind FROM watch.agent_name_kind k WHERE k.registry_id = reg AND k.agent_key = 'self136 trading l.l.c') = 'agent', 'moved to the agents';
  PERFORM watch.fn_agent_kind_set('AE', 'self136 trading l.l.c', 'owner');
  ASSERT (SELECT count(*) FILTER (WHERE k.kind = 'owner') = 1 AND count(*) = 1 FROM watch.agent_name_kind k WHERE k.registry_id = reg AND k.agent_key = 'self136 trading l.l.c'), 'and back: one row, the last word';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM 1 FROM watch.agent_name_kind; EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account does not read it: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0136 TESTS PASSED

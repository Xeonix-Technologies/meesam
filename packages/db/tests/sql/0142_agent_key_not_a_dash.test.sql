-- Tests for migration 0142: a dash printed where no agent is named is not an agent's name.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_agent_key('-') IS NULL AND watch.fn_agent_key(' - ') IS NULL AND watch.fn_agent_key('--') IS NULL, 'a dash';
  ASSERT watch.fn_agent_key(U&'\2014') IS NULL AND watch.fn_agent_key(U&'\0640') IS NULL AND watch.fn_agent_key('. , /') IS NULL AND watch.fn_agent_key('') IS NULL AND watch.fn_agent_key(NULL) IS NULL, 'other marks alone, and nothing';
  ASSERT watch.fn_agent_key('  Abu  Ghazaleh - IP ') = 'abu ghazaleh - ip', 'a name keeps its dash and its key as before';
  ASSERT watch.fn_agent_key(U&'\0633\0627\0628\0627 \0648\0634\0631\0643\0627\0647\0645 - \062A\064A \0627\0645 \0628\064A') IS NOT NULL, 'an Arabic name is a name';
  ASSERT watch.fn_agent_key('3M') = '3m' AND watch.fn_agent_key('7') = '7', 'digits are a name';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T142', current_date - 5, 'AE/national_bulletin/T142_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "m"}'::jsonb, ARRAY[9]::smallint[], 'A Client', x.agent, 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('1420001', '-'), ('1420002', ' - '), ('1420003', 'Real142 Agents')) x(no, agent);
SELECT set_config('t142.lead', platform.fn_staff_invite('lead@x142.test', 'Lead OneFortyTwo', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x142.test';
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t142.lead'), true);
DO $$ DECLARE code text := ''; BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_agent_names_all('AE') x WHERE x.name IN ('-', ' - ')), 'the dash is not among the names';
  ASSERT EXISTS (SELECT 1 FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'real142 agents'), 'a real name is';
  BEGIN PERFORM watch.fn_agent_kind_set('AE', '-', 'agent'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code IN ('22023', 'P0002'), 'a dash cannot be placed among the agents: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0142 TESTS PASSED

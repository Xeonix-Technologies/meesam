-- Tests for migration 0134: a person joins names of one office that Meesam's proposals cannot see.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T134', current_date - 5, 'AE/national_bulletin/T134_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', 'm' || x.no), ARRAY[9]::smallint[], 'Client', x.agent, 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('1340001', 'Sawsan134 Legal Translation and Trademarks'), ('1340002', 'Sawsan134 Legal Translation and Trademarks'),
                     ('1340003', 'Sawsan134 Translation and Trademarks'), ('1340004', 'Sawsan134 Translation & Trade Marks'), ('1340005', 'Other134 IP')) x(no, agent);
SELECT set_config('t134.lead', platform.fn_staff_invite('lead@x134.test', 'Lead OneThirtyFour', 'watch_lead')::text, false);
SELECT set_config('t134.rev', platform.fn_staff_invite('rev@x134.test', 'Reviewer OneThirtyFour', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x134.test', 'rev@x134.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t134.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_agent_names_join('AE', ARRAY['Sawsan134 Legal Translation and Trademarks', 'Sawsan134 Translation and Trademarks']); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer joins nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t134.lead'), true);
DO $$ DECLARE n integer; code text := ''; reg uuid := (SELECT registry_id FROM _t); BEGIN
  BEGIN PERFORM watch.fn_agent_names_join('AE', ARRAY['Sawsan134 Legal Translation and Trademarks', 'Sawsan134 Never Printed']); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a name no bulletin prints is refused: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_agent_names_join('AE', ARRAY['Sawsan134 Translation and Trademarks', ' sawsan134  translation and trademarks ']); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'one name twice is not two names: ' || code;
  ASSERT (SELECT count(*) FROM watch.agent_name_decision WHERE registry_id = reg) = 0, 'a refused join writes nothing';
  n := watch.fn_agent_names_join('ae', ARRAY['Sawsan134 Translation and Trademarks', 'Sawsan134 Legal Translation and Trademarks']);
  ASSERT n = 2, 'two names joined: ' || n;
  ASSERT (SELECT count(*) FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.level = 'wording' AND d.counts_as = 'sawsan134 legal translation and trademarks') = 2, 'both count under the one with most marks';
  -- a third name joined to the smaller one follows to the same line, in one step
  n := watch.fn_agent_names_join('AE', ARRAY['Sawsan134 Translation & Trade Marks', 'Sawsan134 Translation and Trademarks']);
  ASSERT (SELECT count(*) FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.level = 'wording' AND d.counts_as = 'sawsan134 legal translation and trademarks') = 3, 'the third follows to the same name';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.agent_name_decision d JOIN watch.agent_name_decision e ON e.registry_id = d.registry_id AND e.level = d.level AND e.agent_key = d.counts_as
                      WHERE d.registry_id = reg AND d.level = 'wording' AND e.counts_as <> e.agent_key), 'no name is counted through two steps';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.agent_key LIKE 'other134%'), 'a name not named is untouched';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0134 TESTS PASSED

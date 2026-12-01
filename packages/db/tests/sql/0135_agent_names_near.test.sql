-- Tests for migration 0135: the names the console compares for near spellings, and the pairs decided to be different.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T135', current_date - 5, 'AE/national_bulletin/T135_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', 'm' || x.no), ARRAY[9]::smallint[], 'Client', x.agent, 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('1350001', 'Stepping135 Stones Trademarks L.L.C'), ('1350002', 'Stepping135 Stones Trademarks L.L.C'), ('1350003', 'Steping135 Stones Trademarks')) x(no, agent);
SELECT set_config('t135.lead', platform.fn_staff_invite('lead@x135.test', 'Lead OneThirtyFive', 'watch_lead')::text, false);
SELECT set_config('t135.rev', platform.fn_staff_invite('rev@x135.test', 'Reviewer OneThirtyFive', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x135.test', 'rev@x135.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t135.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM * FROM watch.fn_agent_names_all('AE'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer does not read the names: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_agent_names_apart('AE', '[["a","b"]]'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer decides nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t135.lead'), true);
DO $$ DECLARE n integer; reg uuid := (SELECT registry_id FROM _t); BEGIN
  ASSERT (SELECT x.marks FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'stepping135 stones trademarks l.l.c') = 2, 'a name with its marks';
  ASSERT (SELECT x.fold FROM watch.fn_agent_names_all('ae') x WHERE x.agent_key = 'stepping135 stones trademarks l.l.c') = 'stepping135 stones trademarks l l c', 'and its folded form';
  ASSERT (SELECT x.counts_as FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'steping135 stones trademarks') = 'steping135 stones trademarks', 'undecided: counted as itself';
  PERFORM watch.fn_agent_names_join('AE', ARRAY['Steping135 Stones Trademarks', 'Stepping135 Stones Trademarks L.L.C']);
  ASSERT (SELECT x.counts_as FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'steping135 stones trademarks') = 'stepping135 stones trademarks l.l.c', 'after a join: counted under the other';
  n := watch.fn_agent_names_apart('AE', '[["zeta","alpha"], ["alpha","zeta"], ["same","same"], ["", "x"], "junk"]'::jsonb);
  ASSERT n = 1, 'one pair, whatever its order; the same name twice and junk are left out: ' || n;
  ASSERT (SELECT a.core_a || '>' || a.core_b FROM watch.agent_name_apart a WHERE a.registry_id = reg) = 'alpha>zeta', 'kept in one order';
  n := watch.fn_agent_names_apart('AE', '[["alpha","zeta"]]'::jsonb);
  ASSERT n = 0, 'a pair already decided is not written twice';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM 1 FROM watch.agent_name_apart; EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account does not read the decisions: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0135 TESTS PASSED

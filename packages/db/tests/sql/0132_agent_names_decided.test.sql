-- Tests for migration 0132: names printed in more than one way are proposed in groups and counted together only after a person's decision.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_agent_compact(U&'\0631\0648\064A\0627\0644 \0634 \0630 \0645 \0645') = watch.fn_agent_compact(U&'\0631\0648\064A\0627\0644 \0634.\0630.\0645.\0645.'), 'dots and spaces of the legal form fold away';
  ASSERT watch.fn_agent_compact('Alpha Marks') <> watch.fn_agent_compact('Alpha Mark'), 'another wording stays another name';
  ASSERT watch.fn_agent_core('Royal Line Co. L.L.C') = watch.fn_agent_core('royal line llc'), 'company words and single letters are left out: ' || watch.fn_agent_core('Royal Line Co. L.L.C');
  ASSERT watch.fn_agent_core(U&'\0634\0631\0643\0629 \0631\0648\064A\0627\0644 \0644\0627\064A\0646 \0634.\0630.\0645.\0645') = watch.fn_agent_core(U&'\0631\0648\064A\0627\0644 \0644\0627\064A\0646 \0634 \0630 \0645 \0645'), 'the Arabic word for company is left out';
  ASSERT watch.fn_agent_core('L.L.C') = 'llc', 'a name of company words only keeps its letters';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T132', current_date - 5, 'AE/national_bulletin/T132_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', 'm' || x.no), ARRAY[9]::smallint[], 'Client', x.agent, 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('1320001', 'Zeta132 Marks L.L.C'), ('1320002', 'Zeta132 Marks L.L.C'), ('1320003', 'Zeta132 Marks LLC.'), ('1320004', 'zeta132  marks l l c'),
                     ('1320005', 'Zeta132 Marks Company'), ('1320006', 'Omega132 IP'), ('1320007', 'Theta132 Agents Ltd'), ('1320008', 'Theta132 Agents Limited')) x(no, agent);
SELECT set_config('t132.lead', platform.fn_staff_invite('lead@x132.test', 'Lead OneThirtyTwo', 'watch_lead')::text, false);
SELECT set_config('t132.rev', platform.fn_staff_invite('rev@x132.test', 'Reviewer OneThirtyTwo', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x132.test', 'rev@x132.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t132.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM * FROM watch.fn_agent_name_proposals('AE', 'spelling'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer sees no proposals: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_agent_names_decide('AE', 'spelling', ARRAY['x'], NULL); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer decides nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t132.lead'), true);
DO $$ DECLARE n integer; gk text; reg uuid := (SELECT registry_id FROM _t); code text := ''; BEGIN
  -- spelling: "L.L.C", "LLC." and "l l c" of Zeta132 are one group of two printed keys ("Zeta132 Marks L.L.C" and "zeta132 marks l l c" differ; "LLC." is a third)
  SELECT count(*), min(p.group_key) INTO n, gk FROM watch.fn_agent_name_proposals('AE', 'spelling') p WHERE p.group_key LIKE 'zeta132%';
  ASSERT n = 3, 'three spellings of one name are proposed: ' || n;
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_agent_name_proposals('AE', 'spelling') p WHERE p.group_key LIKE 'omega132%' OR p.group_key LIKE 'theta132%'), 'a single spelling, or another wording, is not a spelling group';
  ASSERT (SELECT count(*) FROM watch.agent_name_decision WHERE registry_id = reg) = 0, 'nothing is merged before a person decides';
  n := watch.fn_agent_names_decide('AE', 'spelling', ARRAY[gk], NULL);
  ASSERT n = 3, 'the three names are decided: ' || n;
  ASSERT (SELECT count(DISTINCT d.counts_as) FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.level = 'spelling') = 1, 'they count under one name';
  ASSERT (SELECT d.counts_as FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.level = 'spelling' LIMIT 1) = 'zeta132 marks l.l.c', 'under the one printed most often';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_agent_name_proposals('AE', 'spelling') p WHERE p.group_key = gk), 'a decided group is not proposed again';
  -- wording: the merged Zeta132 (LLC) and "Zeta132 Marks Company" share a core; Theta132 Ltd / Limited too
  ASSERT (SELECT count(*) FROM watch.fn_agent_name_proposals('AE', 'wording') p WHERE p.group_key = 'zeta132marks') = 2, 'the merged name and its other wording are proposed as two';
  ASSERT (SELECT max(p.marks) FROM watch.fn_agent_name_proposals('AE', 'wording') p WHERE p.group_key = 'zeta132marks') = 4, 'the merged name carries its four marks';
  ASSERT (SELECT count(*) FROM watch.fn_agent_name_proposals('AE', 'wording') p WHERE p.group_key = 'theta132agents') = 2, 'Ltd and Limited are proposed';
  n := watch.fn_agent_names_decide('AE', 'wording', ARRAY['zeta132marks'], ARRAY['theta132agents']);
  ASSERT n = 4, 'four names decided at wording: ' || n;
  ASSERT (SELECT d.counts_as FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.level = 'wording' AND d.agent_key = 'zeta132 marks company') = 'zeta132 marks l.l.c', 'the other wording counts under the merged name';
  ASSERT (SELECT count(*) FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.level = 'wording' AND d.agent_key LIKE 'theta132%' AND d.counts_as = d.agent_key) = 2, 'kept apart: each counts as itself';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_agent_name_proposals('AE', 'wording') p WHERE p.group_key IN ('zeta132marks', 'theta132agents')), 'decided groups are not asked again';
  BEGIN PERFORM watch.fn_agent_names_decide('AE', 'other', NULL, NULL); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'unknown level: ' || code;
END $$;
RESET ROLE;
-- a new spelling printed later joins the name already chosen
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, '1320009', '{"en": "late"}'::jsonb, ARRAY[9]::smallint[], 'Client', 'ZETA132 MARKS - L.L.C', 'waived'::watch.verify_state, '{}'::jsonb FROM _t;
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t132.lead'), true);
DO $$ DECLARE n integer; reg uuid := (SELECT registry_id FROM _t); BEGIN
  ASSERT (SELECT count(*) FILTER (WHERE NOT p.decided) FROM watch.fn_agent_name_proposals('AE', 'spelling') p WHERE p.group_key LIKE 'zeta132%') = 1, 'the new spelling is proposed with the decided ones';
  n := watch.fn_agent_names_decide('AE', 'spelling', (SELECT array_agg(DISTINCT p.group_key) FROM watch.fn_agent_name_proposals('AE', 'spelling') p WHERE p.group_key LIKE 'zeta132%'), NULL);
  ASSERT n = 1 AND (SELECT d.counts_as FROM watch.agent_name_decision d WHERE d.registry_id = reg AND d.level = 'spelling' AND d.agent_key = 'zeta132 marks - l.l.c') = 'zeta132 marks l.l.c', 'it joins the name chosen before';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM 1 FROM watch.agent_name_decision; EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account does not read the decisions: ' || code;
  code := '';
  BEGIN PERFORM * FROM watch.fn_agent_name_proposals('AE', 'spelling'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account sees no proposals: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0132 TESTS PASSED

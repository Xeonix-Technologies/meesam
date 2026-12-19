-- Tests for migration 0228: the copy carries the folded name and "filed by its own applicant", and the line per name.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T228', current_date - 5, 'AE/national_bulletin/T228_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
DO $$ DECLARE v_reg uuid := (SELECT registry_id FROM _t); r record; n integer; BEGIN
  INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
    SELECT registry_id, current_date - 5, issue_id, (2280000 + g)::text, jsonb_build_object('en', 'Fold ' || g), ARRAY[5]::smallint[],
           CASE WHEN g = 1 THEN 'Office Two-Two-Eight L.L.C' ELSE 'Applicant Two Two Eight' END,
           CASE WHEN g <= 2 THEN 'Office Two-Two-Eight L.L.C' ELSE 'office two-two-eight l.l.c' END, 'waived'::watch.verify_state, '{}'::jsonb
      FROM _t, generate_series(1, 3) g;
  ASSERT watch.fn_figures_refresh(), 'new marks: both copies are made anew';
  SELECT count(*) AS marks, count(*) FILTER (WHERE f.own) AS own, min(f.raw_fold) AS fold INTO r
    FROM watch.figures_mark f WHERE f.registry_id = v_reg AND f.raw_key = 'office two-two-eight l.l.c';
  ASSERT r.marks = 3 AND r.own = 1, 'three marks under the name, one filed by its own applicant: ' || r.marks || '/' || r.own;
  ASSERT r.fold = watch.fn_name_fold('office two-two-eight l.l.c'), 'the folded name is kept';
  SELECT u.marks INTO n FROM watch.figures_unit u WHERE u.registry_id = v_reg AND u.agent_key = 'office two-two-eight l.l.c';
  ASSERT n = 3, 'one line for the name with its three marks';
  UPDATE watch.reuse_register SET may_derive = true WHERE registry_id = v_reg;
  SELECT u.marks, u.name INTO r FROM watch.fn_agent_units(v_reg) u WHERE u.agent_key = 'office two-two-eight l.l.c';
  ASSERT r.marks = 3 AND r.name = 'Office Two-Two-Eight L.L.C', 'the units read from the small copy: ' || COALESCE(r.name, 'none');
  -- a mark added after the copy: the units count from the marks themselves until the next copy
  INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
    SELECT registry_id, current_date - 5, issue_id, '2280009', '{"en":"Fold 9"}'::jsonb, ARRAY[5]::smallint[], 'Applicant', 'Office Two-Two-Eight L.L.C', 'waived'::watch.verify_state, '{}'::jsonb FROM _t;
  SELECT u.marks INTO n FROM watch.fn_agent_units(v_reg) u WHERE u.agent_key = 'office two-two-eight l.l.c';
  ASSERT n = 4, 'never behind for the names: ' || n;
END $$;
ROLLBACK;
\echo ALL 0228 TESTS PASSED

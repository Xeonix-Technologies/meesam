-- Tests for migration 0227: the copy the Figures page counts from follows the published marks when asked, and only then.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T227', current_date - 5, 'AE/national_bulletin/T227_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
DO $$ DECLARE v_reg uuid := (SELECT registry_id FROM _t); n integer; BEGIN
  ASSERT watch.fn_figures_refresh(true), 'asked to, the copy is made anew';
  ASSERT NOT watch.fn_figures_refresh(), 'nothing changed: the copy is left as it is';
  INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
    SELECT registry_id, current_date - 5, issue_id, (2270000 + g)::text, jsonb_build_object('en', 'Fig ' || g), ARRAY[5]::smallint[], 'Applicant Two Two Seven',
           CASE WHEN g <= 3 THEN 'Office  Two Two Seven' ELSE 'office two two seven' END, 'waived'::watch.verify_state,
           CASE WHEN g = 4 THEN '{"part":"madrid"}'::jsonb ELSE '{}'::jsonb END
      FROM _t, generate_series(1, 4) g;
  ASSERT (SELECT count(*) FROM watch.figures_mark WHERE raw_key = 'office two two seven') = 0, 'the copy does not follow by itself';
  ASSERT watch.fn_figures_refresh(), 'new marks: the copy is made anew';
  ASSERT (SELECT count(*) FROM watch.figures_mark WHERE registry_id = v_reg AND raw_key = 'office two two seven') = 4, 'the four marks under one folded name';
  ASSERT (SELECT count(*) FROM watch.figures_mark WHERE raw_key = 'office two two seven' AND intl) = 1, 'the international one is marked';
  ASSERT (SELECT marks FROM watch.figures_state) = (SELECT count(*) FROM watch.published_mark), 'the state holds the number of marks';
  -- the marks per printed name are counted from the copy, where the re-use register allows deriving
  UPDATE watch.reuse_register SET may_derive = true WHERE registry_id = v_reg;
  SELECT u.marks INTO n FROM watch.fn_agent_units(v_reg) u WHERE u.agent_key = 'office two two seven';
  ASSERT n = 4, 'four marks under the name: ' || COALESCE(n::text, 'none');
  UPDATE watch.reuse_register SET may_derive = false WHERE registry_id = v_reg;
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_agent_units(v_reg)), 'nothing is counted where deriving is not allowed';
  -- a waiting mark changes the state too
  UPDATE watch.published_mark SET verify_state = 'ai_extracted' WHERE application_no = '2270001';
  ASSERT watch.fn_figures_refresh(), 'a mark went back to waiting: the copy is made anew';
END $$;
SET LOCAL ROLE meesam_staff;
DO $$ BEGIN
  PERFORM 1 FROM watch.figures_mark LIMIT 1;
  PERFORM counted_at FROM watch.figures_state;
  BEGIN PERFORM watch.fn_figures_refresh(true); RAISE EXCEPTION 'staff must not make the copy anew';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0227 TESTS PASSED

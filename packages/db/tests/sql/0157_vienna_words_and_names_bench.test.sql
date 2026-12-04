-- Tests for migration 0157: Vienna 27/28 = picture with words; the Arabic–Latin test's pairs and result.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_vienna_categories('27.05.01; 28.01.00') = ARRAY['27', '28'], 'dotted codes';
  ASSERT watch.fn_vienna_categories('260101 270501') = ARRAY['26', '27'], 'six digits';
  ASSERT watch.fn_picture_has_words('{"figure_codes": "26.01.01, 27.05.10"}') AND NOT watch.fn_picture_has_words('{"figure_codes": "26.01.01"}')
     AND NOT watch.fn_picture_has_words('{}'), 'words by category';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T157', current_date - 5, 'AE/national_bulletin/T157_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.en, 'ar', x.ar), ARRAY[9]::smallint[], 'Client', 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('1570001', 'Zahra157', 'زهرة'), ('1570002', 'Kareem157', 'كريم'), ('1570003', 'Noor157', 'نور')) x(no, en, ar);
DO $$ DECLARE v uuid; n integer; s jsonb; BEGIN
  DELETE FROM watch.bench_names_run;
  INSERT INTO watch.bench_names_run DEFAULT VALUES RETURNING id INTO v;
  n := watch.fn_bench_names_pairs(v, 'AE', 5000);
  ASSERT n >= 6 AND n % 2 = 0, 'each mark against its own and another Arabic wording: ' || n;
  ASSERT (SELECT count(*) FROM watch.bench_names_result WHERE run_id = v AND expected = 'alert' AND latin = 'Zahra157' AND arabic = 'زهرة') = 1, 'own pair';
  ASSERT (SELECT count(*) FROM watch.bench_names_result WHERE run_id = v AND expected = 'no_alert' AND latin = 'Zahra157' AND arabic <> 'زهرة') = 1, 'another pair';
  PERFORM watch.fn_bench_names_set(v, (SELECT jsonb_agg(jsonb_build_object('seq', seq, 'score', CASE expected WHEN 'alert' THEN 95 ELSE 20 END, 'guess', 'x')) FROM watch.bench_names_result WHERE run_id = v));
  PERFORM watch.fn_bench_names_end(v, 'arabnamer@test', NULL);
  SELECT summary INTO s FROM watch.bench_names_run WHERE id = v;
  ASSERT (s ->> 'theirs_caught')::int = (s ->> 'should')::int AND (s ->> 'theirs_wrong')::int = 0 AND (s ->> 'theirs_unscored')::int = 0, 'summary: ' || s::text;
  ASSERT (SELECT status FROM watch.bench_names_run WHERE id = v) = 'done', 'done';
END $$;
ROLLBACK;
\echo ALL 0157 TESTS PASSED

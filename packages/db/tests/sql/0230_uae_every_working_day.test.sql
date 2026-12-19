-- Tests for migration 0230: the UAE's bulletin is expected on the first working day after the latest issue held.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE v_src uuid; v_reg uuid; d date; BEGIN
  SELECT s.id, s.registry_id INTO v_src, v_reg FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin';
  ASSERT (SELECT frequency::text FROM watch.publication_schedule WHERE source_id = v_src) = 'working_days', 'the UAE is set to every working day';
  -- an issue of Friday 18 Dec 2026 held: the UAE's weekend is Saturday and Sunday, so the next is Monday 21 Dec
  INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) VALUES (v_src, 'T230', DATE '2099-12-18', 'AE/national_bulletin/T230_x.zip');
  UPDATE watch.publication_schedule SET updated_at = now() WHERE source_id = v_src;
  SELECT expected_next INTO d FROM watch.publication_schedule WHERE source_id = v_src;
  ASSERT d = registry.fn_add_working_days(v_reg, DATE '2099-12-18', 1) AND d > DATE '2099-12-18' AND EXTRACT(DOW FROM d) NOT IN (6, 0), 'the first working day after the latest issue: ' || d;
  -- another rhythm is left alone by the trigger
  ASSERT NOT EXISTS (SELECT 1 FROM watch.publication_schedule c WHERE c.frequency = 'working_days' AND c.source_id <> v_src), 'only the UAE';
END $$;
ROLLBACK;
\echo ALL 0230 TESTS PASSED

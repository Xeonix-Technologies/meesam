-- Tests for migration 0120: completing an issue stops the earlier reading; a past issue keeps only what the full set carries.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t120.lead', platform.fn_staff_invite('lead@x120.test', 'Lead OneTwenty', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x120.test';
CREATE TEMP TABLE _t AS SELECT s.id AS source_id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin';
GRANT SELECT ON _t TO PUBLIC;
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t120.lead'), true);
SELECT set_config('t120.issue', watch.fn_past_issue_add((SELECT source_id FROM _t), 'T-350', current_date - 70, 'AE/national_bulletin/T350_mixed.zip', decode('cc01', 'hex'), 60000000, 'zip', 'Trademark Bulletin No. 350.zip')::text, false);
RESET ROLE;
-- the first reading: two marks accepted, one of them from another issue's files; one notice from those files too
DO $$ DECLARE v uuid := current_setting('t120.issue')::uuid; a uuid; BEGIN
  SELECT id INTO a FROM watch.read_run WHERE issue_id = v AND status = 'queued';
  PERFORM set_config('t120.run_a', a::text, false);
  ASSERT watch.fn_read_mark_store(a, '{"application_no": "T120-1", "mark_text_en": "OWN", "classes": ["5"], "confidence": "1", "read_by": "labels", "part": "accepted"}') = 'inserted', 'its own mark';
  ASSERT watch.fn_read_mark_store(a, '{"application_no": "T120-2", "mark_text_en": "ALIEN", "classes": ["9"], "confidence": "1", "read_by": "labels", "part": "accepted"}') = 'inserted', 'a mark of another issue';
  PERFORM watch.fn_read_notices_store(a, 'renewed', '[{"application_no": "T120-7", "fields": {}}]'::jsonb, true);
  PERFORM watch.fn_read_notices_store(a, 'licence', '[{"application_no": "T120-8", "fields": {}}]'::jsonb, true);
  UPDATE watch.read_run SET status = 'done', finished_at = now() WHERE id = a;
  ASSERT watch.fn_read_run_accept(a) = 2, 'both accepted without a person';
  ASSERT (SELECT recovery_log @> '[{"step": "swept"}]'::jsonb FROM watch.publication_issue WHERE id = v) IS NOT TRUE, 'nothing is swept where no file was replaced';
  -- a reading asked again by the lead is waiting when the full set arrives
  INSERT INTO watch.read_run (issue_id, model, token_cap) VALUES (v, 'rules', 100000);
END $$;
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t120.lead'), true);
SELECT watch.fn_issue_complete((SELECT source_id FROM _t), 'T-350', 'AE/national_bulletin/T350_own.zip', decode('cc02', 'hex'), 30000000, 'zip', 'Trademark Bulletin No. 350.zip');
RESET ROLE;
DO $$ DECLARE v uuid := current_setting('t120.issue')::uuid; a uuid := current_setting('t120.run_a')::uuid; b uuid; BEGIN
  ASSERT (SELECT count(*) FROM watch.read_run WHERE issue_id = v AND status = 'stopped') = 1, 'the reading of the earlier file is stopped';
  SELECT id INTO b FROM watch.read_run WHERE issue_id = v AND status = 'queued';
  ASSERT b IS NOT NULL AND b <> a, 'and the full set is read';
  ASSERT watch.fn_read_mark_store(b, '{"application_no": "T120-1", "mark_text_en": "OWN", "classes": ["5"], "confidence": "1", "read_by": "labels", "part": "accepted"}') = 'kept', 'its own mark is met again';
  ASSERT watch.fn_read_mark_store(b, '{"application_no": "T120-3", "mark_text_en": "NEWER", "classes": ["7"], "confidence": "1", "read_by": "labels", "part": "accepted"}') = 'inserted', 'a mark the earlier file lacked';
  PERFORM watch.fn_read_notices_store(b, 'renewed', '[{"application_no": "T120-7", "fields": {}}]'::jsonb, true);
  -- stopped, the sweep does nothing
  UPDATE watch.read_run SET status = 'stopped' WHERE id = b;
  PERFORM watch.fn_read_run_accept(b);
  ASSERT (SELECT count(*) FROM watch.published_mark WHERE issue_id = v) = 3, 'a reading that did not finish takes nothing out';
  UPDATE watch.published_mark SET verify_state = 'ai_extracted' WHERE issue_id = v AND application_no = 'T120-3';
  UPDATE watch.read_run SET status = 'done', finished_at = now() WHERE id = b;
  PERFORM watch.fn_read_run_accept(b);
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.published_mark WHERE issue_id = v) = ARRAY['T120-1', 'T120-3'], 'the mark of the other issue is taken out: '
         || (SELECT string_agg(application_no, ',') FROM watch.published_mark WHERE issue_id = v);
  ASSERT (SELECT array_agg(part ORDER BY part) FROM watch.published_notice WHERE issue_id = v) = ARRAY['renewed'], 'and the notice of a part the full set does not have';
  ASSERT (SELECT recovery_log @> '[{"step": "swept", "marks": 1, "notices": 1}]'::jsonb FROM watch.publication_issue WHERE id = v), 'written to the issue''s log';
  ASSERT (watch.fn_read_run_outcome(b) ->> 'marks')::int = 2, 'the reading counts the mark it met again and the one it stored (0123): ' || (watch.fn_read_run_outcome(b) ->> 'marks');
END $$;
ROLLBACK;
\echo ALL 0120 TESTS PASSED

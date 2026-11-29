-- Tests for migration 0119: the lead completes an issue Meesam already holds; the earlier file is kept in the log.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t119.lead', platform.fn_staff_invite('lead@x119.test', 'Lead OneNineteen', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x119.test';
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, sha256, size_bytes, container, intake)
             SELECT id, 'C-354', current_date - 12, 'AE/national_bulletin/C354_one.pdf', decode('bb01', 'hex'), 40000, 'pdf', 'manual' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.id AS source_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t119.lead'), true);
DO $$ DECLARE v uuid; code text := ''; BEGIN
  BEGIN PERFORM watch.fn_issue_complete((SELECT source_id FROM _t), 'C-999', 'x', decode('bb09', 'hex'), 50000, 'zip', 'x.zip'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'an issue Meesam does not hold is not completed: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_issue_complete((SELECT source_id FROM _t), 'C-354', 'x', decode('bb01', 'hex'), 40000, 'pdf', 'same.pdf'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'the same file again changes nothing: ' || code;
  v := watch.fn_issue_complete((SELECT source_id FROM _t), 'C-354', 'AE/national_bulletin/C354_full.zip', decode('bb02', 'hex'), 30000000, 'zip', 'Trademark Bulletin No. 354.zip');
  ASSERT v = (SELECT issue_id FROM _t), 'the same issue, completed';
END $$;
RESET ROLE;
DO $$ DECLARE i watch.publication_issue; BEGIN
  SELECT * INTO i FROM watch.publication_issue WHERE id = (SELECT issue_id FROM _t);
  ASSERT i.object_key = 'AE/national_bulletin/C354_full.zip' AND i.container = 'zip' AND NOT i.past AND i.published_on = current_date - 12, 'the full set is the issue''s file; the issue stays current';
  ASSERT i.recovery_log @> '[{"step": "completed", "earlier_object_key": "AE/national_bulletin/C354_one.pdf", "earlier_sha256": "bb01"}]'::jsonb, 'the earlier file is named in the log, not lost';
  ASSERT (SELECT count(*) FROM watch.read_run WHERE issue_id = i.id AND model = 'rules') = 1, 'the issue is read again at once';
END $$;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_issue_complete((SELECT source_id FROM _t), 'C-354', 'y', decode('bb03', 'hex'), 50000, 'zip', 'y.zip'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account completes nothing: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0119 TESTS PASSED

-- Tests for migration 0250: the lead corrects the number and date of an issue added by hand, before it is read.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t250.lead', platform.fn_staff_invite('lead@x250.test', 'Lead TwoFifty', 'watch_lead')::text, false);
SELECT set_config('t250.admin', platform.fn_staff_invite('admin@x250.test', 'Admin TwoFifty', 'system_admin')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x250.test', 'admin@x250.test');
CREATE TEMP TABLE _t AS SELECT s.id AS source_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin';
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.publication_issue (id, source_id, issue_no, published_on, fetched_at, object_key, sha256, size_bytes, container, file_name, intake, fetch_status, title) VALUES
  ('00000000-0000-0000-0000-000000250e01', (SELECT source_id FROM _t), 'T250-1', current_date - 5, now(), 'AE/national_bulletin/T250-1.zip', decode('25aa01', 'hex'), 50000, 'zip', 'a.zip', 'manual', 'fetched', 'a.zip'),
  ('00000000-0000-0000-0000-000000250e02', (SELECT source_id FROM _t), 'T250-2', current_date - 4, now(), 'AE/national_bulletin/T250-2.zip', decode('25aa02', 'hex'), 50000, 'zip', 'b.zip', 'manual', 'fetched', 'b.zip'),
  ('00000000-0000-0000-0000-000000250e03', (SELECT source_id FROM _t), 'T250-3', current_date - 3, now(), 'AE/national_bulletin/T250-3.zip', decode('25aa03', 'hex'), 50000, 'zip', 'c.zip', 'fetched', 'fetched', 'c.zip');
SET LOCAL ROLE meesam_staff;

SELECT set_config('meesam.user_id', current_setting('t250.admin'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_issue_correct('00000000-0000-0000-0000-000000250e01', 'T250-1', current_date - 6); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'only the watch operations lead corrects an issue: ' || code;
END $$;

SELECT set_config('meesam.user_id', current_setting('t250.lead'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_issue_correct('00000000-0000-0000-0000-000000250e01', 'T250-2', current_date - 6); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'a number another issue has is refused: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_issue_correct('00000000-0000-0000-0000-000000250e01', 'T250-1', current_date + 9); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22008', 'a date in the future is refused: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_issue_correct('00000000-0000-0000-0000-000000250e03', 'T250-3', current_date - 6); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'only an issue added by hand is corrected: ' || code;
  PERFORM watch.fn_issue_correct('00000000-0000-0000-0000-000000250e01', 'T250-9', current_date - 6);
  ASSERT (SELECT issue_no = 'T250-9' AND published_on = current_date - 6 FROM watch.publication_issue WHERE id = '00000000-0000-0000-0000-000000250e01'), 'the number and the date are corrected';
  ASSERT (SELECT recovery_log -> -1 ->> 'step' = 'corrected' AND recovery_log -> -1 ->> 'outcome' LIKE 'number T250-1 -> T250-9%' FROM watch.publication_issue WHERE id = '00000000-0000-0000-0000-000000250e01'), 'the earlier number and date stay in the log';
END $$;
ROLLBACK;
\echo ALL 0250 TESTS PASSED

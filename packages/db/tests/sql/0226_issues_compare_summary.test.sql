-- Tests for migration 0226: the summary for many issues at once gives what the summary for one issue gives.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T226', current_date - 5, 'AE/national_bulletin/T226_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, (2260000 + n)::text, jsonb_build_object('en', 'Sum ' || n), ARRAY[5]::smallint[], 'Applicant Two Two Six',
         (CASE WHEN n <= 7 THEN 'waived' ELSE 'ai_extracted' END)::watch.verify_state, '{}'::jsonb
    FROM _t, generate_series(1, 10) n;
-- accepting a mark queues its comparing: of the seven, leave one still waiting
DELETE FROM platform.job j USING watch.published_mark m, _t
 WHERE j.kind = 'watch.compare' AND j.payload ->> 'mark_id' = m.id::text AND m.issue_id = _t.issue_id;
INSERT INTO platform.job (kind, payload, status) SELECT 'watch.compare', jsonb_build_object('mark_id', m.id), 'queued' FROM watch.published_mark m WHERE m.application_no = '2260001';
SET LOCAL ROLE meesam_staff;
DO $$ DECLARE r record; n integer; BEGIN
  SELECT s.* INTO r FROM _t, LATERAL watch.fn_issues_compare_summary(ARRAY[_t.issue_id]) s;
  ASSERT r.verified = 7 AND r.compared = 6 AND r.waiting_jobs = 1 AND r.matches = 0 AND r.alerts = 0, 'the figures of one issue: ' || r.verified || '/' || r.compared || '/' || r.waiting_jobs;
  -- every issue the database holds: the two ways agree, figure for figure
  SELECT count(*) INTO n
    FROM watch.fn_issues_compare_summary(ARRAY(SELECT id FROM watch.publication_issue)) a
    JOIN watch.publication_issue i ON i.id = a.issue_id, LATERAL watch.fn_issue_compare_summary(i.id) b
   WHERE (a.verified, a.compared, a.matches, a.alerts, a.held, a.own, a.waiting_jobs, a.low, a.watched, a.may_show)
         IS DISTINCT FROM (b.verified, b.compared, b.matches, b.alerts, b.held, b.own, b.waiting_jobs, b.low, b.watched, b.may_show);
  ASSERT n = 0, 'the summary for many issues differs from the summary for one on ' || n || ' issue(s)';
  ASSERT (SELECT count(*) FROM watch.fn_issues_compare_summary(ARRAY(SELECT id FROM watch.publication_issue))) = (SELECT count(*) FROM watch.publication_issue), 'one line for each issue asked for';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0226 TESTS PASSED

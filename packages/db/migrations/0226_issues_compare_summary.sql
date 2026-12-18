-- 0226: the console's Verify marks list, second step (the Founder's timing of 18 Dec 2026 after 0225: 18.5 s, of which
-- the counts 1.4 s and "what comparing produced" 17 s). The summary was asked issue by issue, and each time it counted
-- the watched trademarks of the registry again, one question per trademark: a hundred issues of one registry asked it
-- a hundred times. One function now answers for all the issues of the list at once and counts the watched trademarks
-- once per registry. The figures are the same as watch.fn_issue_compare_summary gives (0081), which stays for one issue.
BEGIN;

CREATE FUNCTION watch.fn_issues_compare_summary(p_issue_ids uuid[])
RETURNS TABLE (issue_id uuid, verified integer, compared integer, matches integer, alerts integer, held integer, own integer,
               waiting_jobs integer, low integer, watched integer, may_show boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
  WITH iss AS (
    SELECT i.id AS issue_id, s.registry_id
      FROM watch.publication_issue i JOIN watch.publication_source s ON s.id = i.source_id
     WHERE i.id = ANY(p_issue_ids)
  ), ver AS (
    SELECT m.issue_id, count(*)::int AS n FROM watch.published_mark m
     WHERE m.issue_id = ANY(p_issue_ids) AND m.verify_state <> 'ai_extracted' GROUP BY m.issue_id
  ), jobs AS MATERIALIZED (
    SELECT j.payload ->> 'mark_id' AS mark_id FROM platform.job j WHERE j.kind = 'watch.compare' AND j.status IN ('queued', 'running')
  ), busy AS (
    SELECT m.issue_id, count(*)::int AS jobs, (count(DISTINCT m.id) FILTER (WHERE m.verify_state <> 'ai_extracted'))::int AS marks
      FROM jobs j JOIN watch.published_mark m ON m.id::text = j.mark_id
     WHERE m.issue_id = ANY(p_issue_ids) GROUP BY m.issue_id
  ), c AS (
    SELECT r.issue_id, COALESCE((c.explanation ->> 'own')::boolean, false) AS own, c.explanation ->> 'band' AS band,
           (SELECT count(*)::int FROM watch.alert a WHERE a.candidate_id = c.id) AS alerts
      FROM watch.candidate c JOIN watch.comparison_run r ON r.id = c.run_id
     WHERE r.issue_id = ANY(p_issue_ids)
  ), cs AS (
    SELECT c.issue_id, count(*)::int AS matches, COALESCE(sum(c.alerts), 0)::int AS alerts,
           (count(*) FILTER (WHERE NOT c.own AND c.band <> 'low' AND c.alerts = 0))::int AS held,
           (count(*) FILTER (WHERE c.own))::int AS own,
           (count(*) FILTER (WHERE NOT c.own AND c.band = 'low'))::int AS low
      FROM c GROUP BY c.issue_id
  ), w AS (
    -- the watched trademarks of each registry of the list, all accounts together (a number only): counted once
    SELECT s.registry_id, count(*)::int AS n FROM core.record_registry_scope s
     WHERE s.registry_id IN (SELECT registry_id FROM iss) AND core.fn_record_watched(s.record_id) GROUP BY s.registry_id
  )
  SELECT i.issue_id, COALESCE(v.n, 0), COALESCE(v.n, 0) - COALESCE(b.marks, 0), COALESCE(cs.matches, 0), COALESCE(cs.alerts, 0),
         COALESCE(cs.held, 0), COALESCE(cs.own, 0), COALESCE(b.jobs, 0), COALESCE(cs.low, 0), COALESCE(w.n, 0), u.may_show IS TRUE
    FROM iss i
    LEFT JOIN ver v ON v.issue_id = i.issue_id
    LEFT JOIN busy b ON b.issue_id = i.issue_id
    LEFT JOIN cs ON cs.issue_id = i.issue_id
    LEFT JOIN w ON w.registry_id = i.registry_id
    LEFT JOIN watch.reuse_register u ON u.registry_id = i.registry_id
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_issues_compare_summary(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_issues_compare_summary(uuid[]) TO meesam_staff, meesam_admin;

COMMIT;

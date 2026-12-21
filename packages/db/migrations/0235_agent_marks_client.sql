-- 0235: marks an agency adds from the bulletins: one client printed several ways becomes one client, and a name printed
-- with a "?" is not taken as it is where a source bears its reading out (Founder, 15 Dec 2026, scenario 8 step 5: the
-- same applicant printed as three spellings, one with the registry's "?"; plan row 146).
-- For each mark of watch.fn_agent_marks() this gives the name to write in the import file's Client column:
--   1. the agency's own client of the same name (compared as watch.fn_applicant_key compares names: spaces, dots,
--      letter case and Arabic letter forms apart), as the agency wrote it;
--   2. else the spelling the registry's bulletins print whole most often for that name;
--   3. else the reading in use (applicant_read is set only where a source bears it out: "no source, no correction",
--      0176), else the name as printed.
-- Nothing printed changes (rule 13): this is only the name proposed for the agency's own client list, which the agency
-- still reviews before it loads the file. The agency's own marks only, as fn_agent_marks gives them.
BEGIN;

CREATE FUNCTION watch.fn_agent_marks_client() RETURNS TABLE (mark_id uuid, client text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  WITH x AS MATERIALIZED (
    SELECT f.mark_id, m.registry_id,
           COALESCE(NULLIF(btrim(m.applicant_read), ''), NULLIF(btrim(m.applicant_name), '')) AS nm,
           watch.fn_applicant_key(COALESCE(m.applicant_read, m.applicant_name)) AS k
      FROM watch.fn_agent_marks() f JOIN watch.published_mark m ON m.id = f.mark_id),
  mine AS (
    SELECT DISTINCT ON (c.kk) c.kk, c.name
      FROM (SELECT watch.fn_applicant_key(c.name) AS kk, c.name, c.created_at FROM core.client c WHERE c.account_id = platform.current_account_id()) c
     WHERE c.kk IS NOT NULL ORDER BY c.kk, c.created_at),
  keys AS (SELECT DISTINCT x.registry_id, x.k FROM x WHERE x.k IS NOT NULL),
  best AS (
    SELECT keys.registry_id, keys.k,
           (SELECT mode() WITHIN GROUP (ORDER BY btrim(COALESCE(p.applicant_read, p.applicant_name)))
              FROM watch.published_mark p
             WHERE p.registry_id = keys.registry_id AND p.applicant_name IS NOT NULL
               AND watch.fn_applicant_key(COALESCE(p.applicant_read, p.applicant_name)) = keys.k
               AND NOT watch.fn_print_damaged(COALESCE(p.applicant_read, p.applicant_name))) AS name
      FROM keys)
  SELECT x.mark_id, COALESCE(mine.name, best.name, x.nm)
    FROM x LEFT JOIN mine ON mine.kk = x.k LEFT JOIN best ON best.registry_id = x.registry_id AND best.k = x.k
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_marks_client() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_marks_client() TO meesam_app;

COMMIT;

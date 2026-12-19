-- 0228: the Figures page, second step (the Founder's timing of 19 Dec 2026 after 0227: 9 s; the log's figures=4059 ms,
-- names=2198 ms). The copy saved the reading of the marks, but the page still folded every mark's agent name twice more
-- on each opening (is it a registered agent, did the applicant file for itself), and the name proposals counted the
-- marks under each name anew. Both are now part of the copy: each mark carries its folded name and whether it was filed
-- by its own applicant, and a second, small copy holds one line per printed name with its number of marks.
BEGIN;

DROP MATERIALIZED VIEW watch.figures_mark;
CREATE MATERIALIZED VIEW watch.figures_mark AS
  SELECT m.registry_id, m.issue_id, m.publication_date, m.agent_name, m.applicant_name, m.applicant_country, m.verify_state,
         (m.extraction ->> 'part' = 'madrid') AS intl, watch.fn_agent_key(m.agent_name) AS raw_key,
         watch.fn_name_fold(watch.fn_agent_key(m.agent_name)) AS raw_fold,
         (watch.fn_agent_compact(m.agent_name) = watch.fn_agent_compact(m.applicant_name)) AS own
    FROM watch.published_mark m;
CREATE INDEX figures_mark_registry ON watch.figures_mark (registry_id, raw_key);
REVOKE ALL ON watch.figures_mark FROM PUBLIC;
GRANT SELECT ON watch.figures_mark TO meesam_staff, meesam_worker, meesam_admin;

-- One line per printed agent name of a registry: the spelling printed most often and its number of marks.
CREATE MATERIALIZED VIEW watch.figures_unit AS
  SELECT f.registry_id, f.raw_key AS agent_key, mode() WITHIN GROUP (ORDER BY btrim(f.agent_name)) AS name, count(*)::int AS marks
    FROM watch.figures_mark f WHERE f.raw_key IS NOT NULL GROUP BY f.registry_id, f.raw_key;
CREATE INDEX figures_unit_registry ON watch.figures_unit (registry_id);
REVOKE ALL ON watch.figures_unit FROM PUBLIC;
GRANT SELECT ON watch.figures_unit TO meesam_staff, meesam_worker, meesam_admin;

CREATE OR REPLACE FUNCTION watch.fn_figures_refresh(p_force boolean DEFAULT false) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
DECLARE v_marks bigint; v_waiting bigint; s watch.figures_state;
BEGIN
  SELECT count(*), count(*) FILTER (WHERE verify_state = 'ai_extracted') INTO v_marks, v_waiting FROM watch.published_mark;
  SELECT * INTO s FROM watch.figures_state WHERE one FOR UPDATE;
  IF NOT COALESCE(p_force, false) AND s.marks = v_marks AND s.waiting = v_waiting AND s.counted_at > now() - interval '1 day' THEN RETURN false; END IF;
  REFRESH MATERIALIZED VIEW watch.figures_mark;
  REFRESH MATERIALIZED VIEW watch.figures_unit;
  UPDATE watch.figures_state SET counted_at = now(), marks = v_marks, waiting = v_waiting WHERE one;
  RETURN true;
END $$;

-- The marks printed under each agent name: read from the small copy while the copy holds as many marks as are published.
CREATE OR REPLACE FUNCTION watch.fn_agent_units(p_registry_id uuid) RETURNS TABLE (agent_key text, name text, marks integer) LANGUAGE sql STABLE AS $$
  WITH f AS MATERIALIZED (SELECT (SELECT s.marks FROM watch.figures_state s) = (SELECT count(*) FROM watch.published_mark) AS ok,
                                 EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = p_registry_id AND u.may_derive IS TRUE) AS may)
  SELECT u.agent_key, u.name, u.marks
    FROM watch.figures_unit u
   WHERE (SELECT f.ok AND f.may FROM f) AND u.registry_id = p_registry_id
  UNION ALL
  SELECT watch.fn_agent_key(m.agent_name), mode() WITHIN GROUP (ORDER BY btrim(m.agent_name)), count(*)::int
    FROM watch.published_mark m
   WHERE (SELECT f.may AND NOT f.ok FROM f) AND m.registry_id = p_registry_id AND watch.fn_agent_key(m.agent_name) IS NOT NULL
   GROUP BY 1
$$;

UPDATE watch.figures_state SET counted_at = now(), marks = (SELECT count(*) FROM watch.published_mark),
       waiting = (SELECT count(*) FROM watch.published_mark WHERE verify_state = 'ai_extracted') WHERE one;

COMMIT;

-- 0227: the console's Figures page (the page timing of 18 Dec 2026: 24 s; the Founder's timing of 19 Dec: 17 s, the log's
-- figures=9968 ms and names=3387 ms). Every opening read all the published marks of the registry six times over, each
-- time opening every mark's whole reading to learn whether it is an international one and folding every agent name anew.
-- The figures are counts for the staff, not a live list: they are now counted from a narrow copy of the published marks
-- (the nine things the counts need, the agent name already folded), kept by Meesam itself. The worker asks every ten
-- minutes; the copy is made anew only when the number of marks or of waiting marks has changed, or once a day. The
-- decisions about names, the re-use register and the registered agents are still read as they stand at the moment.
BEGIN;

CREATE MATERIALIZED VIEW watch.figures_mark AS
  SELECT m.registry_id, m.issue_id, m.publication_date, m.agent_name, m.applicant_name, m.applicant_country, m.verify_state,
         (m.extraction ->> 'part' = 'madrid') AS intl, watch.fn_agent_key(m.agent_name) AS raw_key
    FROM watch.published_mark m;
CREATE INDEX figures_mark_registry ON watch.figures_mark (registry_id, raw_key);
REVOKE ALL ON watch.figures_mark FROM PUBLIC;
GRANT SELECT ON watch.figures_mark TO meesam_staff, meesam_worker, meesam_admin;

-- When the copy was last made, and what the table held then (one row).
CREATE TABLE watch.figures_state (
  one        boolean PRIMARY KEY DEFAULT true CHECK (one),
  counted_at timestamptz NOT NULL DEFAULT now(),
  marks      bigint NOT NULL DEFAULT 0,
  waiting    bigint NOT NULL DEFAULT 0
);
INSERT INTO watch.figures_state (marks, waiting)
  SELECT count(*), count(*) FILTER (WHERE verify_state = 'ai_extracted') FROM watch.published_mark;
REVOKE ALL ON watch.figures_state FROM PUBLIC;
GRANT SELECT ON watch.figures_state TO meesam_staff, meesam_worker, meesam_admin;

-- Makes the copy anew when the published marks have changed since it was made, or when it is a day old, or when asked
-- to whatever the state (p_force). Says whether it did.
CREATE FUNCTION watch.fn_figures_refresh(p_force boolean DEFAULT false) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
DECLARE v_marks bigint; v_waiting bigint; s watch.figures_state;
BEGIN
  SELECT count(*), count(*) FILTER (WHERE verify_state = 'ai_extracted') INTO v_marks, v_waiting FROM watch.published_mark;
  SELECT * INTO s FROM watch.figures_state WHERE one FOR UPDATE;
  IF NOT COALESCE(p_force, false) AND s.marks = v_marks AND s.waiting = v_waiting AND s.counted_at > now() - interval '1 day' THEN RETURN false; END IF;
  REFRESH MATERIALIZED VIEW watch.figures_mark;
  UPDATE watch.figures_state SET counted_at = now(), marks = v_marks, waiting = v_waiting WHERE one;
  RETURN true;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_figures_refresh(boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_figures_refresh(boolean) TO meesam_worker, meesam_admin;

-- The marks printed under each agent name (0132): counted from the copy while it holds as many marks as are published;
-- in the minutes between a change and the next copy, from the marks themselves as before (only one of the two is run).
CREATE OR REPLACE FUNCTION watch.fn_agent_units(p_registry_id uuid) RETURNS TABLE (agent_key text, name text, marks integer) LANGUAGE sql STABLE AS $$
  WITH f AS MATERIALIZED (SELECT (SELECT s.marks FROM watch.figures_state s) = (SELECT count(*) FROM watch.published_mark) AS ok,
                                 EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = p_registry_id AND u.may_derive IS TRUE) AS may)
  SELECT m.raw_key, mode() WITHIN GROUP (ORDER BY btrim(m.agent_name)), count(*)::int
    FROM watch.figures_mark m
   WHERE (SELECT f.ok AND f.may FROM f) AND m.registry_id = p_registry_id AND m.raw_key IS NOT NULL
   GROUP BY 1
  UNION ALL
  SELECT watch.fn_agent_key(m.agent_name), mode() WITHIN GROUP (ORDER BY btrim(m.agent_name)), count(*)::int
    FROM watch.published_mark m
   WHERE (SELECT f.may AND NOT f.ok FROM f) AND m.registry_id = p_registry_id AND watch.fn_agent_key(m.agent_name) IS NOT NULL
   GROUP BY 1
$$;

COMMIT;

-- 0134: names that are one office although their wording differs by a real word are joined by a person, by naming them
-- (Founder, 1 Dec 2026: two printed names of one agency, one with the word for "legal" and one without, "are the same
-- agency"). Meesam's proposals (0132) cannot see such a pair; the watch operations lead or a System Administrator
-- pastes the names as printed and they are counted on one line of the staff's Figures page. The printed name on a
-- mark never changes.
BEGIN;

CREATE FUNCTION watch.fn_agent_names_join(p_registry_code text, p_names text[]) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; v_missing text; v_set text[]; v_canon text;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL THEN RAISE EXCEPTION 'registry is required' USING ERRCODE = '22023'; END IF;
  -- every name must be one a bulletin prints, so that a mistyped name is refused at once
  SELECT min(x) INTO v_missing FROM unnest(COALESCE(p_names, '{}')) x
   WHERE watch.fn_agent_key(x) IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM watch.published_mark m WHERE m.registry_id = v_reg AND watch.fn_agent_key(m.agent_name) = watch.fn_agent_key(x));
  IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'no bulletin of this registry prints this name: %', left(v_missing, 200) USING ERRCODE = 'P0002'; END IF;
  -- the names as they are counted after 'spelling', and the names they already count under at 'wording'
  WITH k AS (SELECT DISTINCT COALESCE(d.counts_as, watch.fn_agent_key(x)) AS u
               FROM unnest(COALESCE(p_names, '{}')) x
               LEFT JOIN watch.agent_name_decision d ON d.registry_id = v_reg AND d.level = 'spelling' AND d.agent_key = watch.fn_agent_key(x)
              WHERE watch.fn_agent_key(x) IS NOT NULL)
  SELECT array_agg(DISTINCT v.u) INTO v_set
    FROM (SELECT k.u FROM k
          UNION SELECT w.counts_as FROM k JOIN watch.agent_name_decision w ON w.registry_id = v_reg AND w.level = 'wording' AND w.agent_key = k.u) v;
  IF v_set IS NULL OR cardinality(v_set) < 2 THEN RAISE EXCEPTION 'two different names are needed' USING ERRCODE = '22023'; END IF;
  -- counted under the one with most marks
  SELECT s.u INTO v_canon
    FROM (SELECT COALESCE(d.counts_as, x.agent_key) AS u, sum(x.marks) AS mk
            FROM watch.fn_agent_units(v_reg) x
            LEFT JOIN watch.agent_name_decision d ON d.registry_id = v_reg AND d.level = 'spelling' AND d.agent_key = x.agent_key
           GROUP BY 1) s
   WHERE s.u = ANY (v_set) ORDER BY s.mk DESC, s.u LIMIT 1;
  IF v_canon IS NULL THEN v_canon := v_set[1]; END IF;
  INSERT INTO watch.agent_name_decision (registry_id, agent_key, level, counts_as, decided_by_user_id)
    SELECT v_reg, u, 'wording', v_canon, v_me FROM unnest(v_set) u
  ON CONFLICT (registry_id, agent_key, level) DO UPDATE SET counts_as = EXCLUDED.counts_as, decided_by_user_id = EXCLUDED.decided_by_user_id, decided_at = now();
  -- names that counted under one of these follow it, so that no name is counted through two steps
  UPDATE watch.agent_name_decision SET counts_as = v_canon, decided_by_user_id = v_me, decided_at = now()
   WHERE registry_id = v_reg AND level = 'wording' AND counts_as = ANY (v_set) AND counts_as <> v_canon;
  RETURN cardinality(v_set);
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_names_join(text, text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_names_join(text, text[]) TO meesam_staff, meesam_admin;

COMMIT;

-- 0135: names that are nearly the same (one letter more or less, or one word more or less) are looked for across the
-- whole list and shown for a person's decision (Founder, 1 Dec 2026: one agency printed four ways in two groups; "do
-- this checking again for the whole list to avoid any duplications"). The look-alikes are worked out by the console
-- from the names this function returns; "same" joins them with watch.fn_agent_names_join (0134), "different" is kept
-- here so that the pair is not asked about again. Staff only; the printed name on a mark never changes.
BEGIN;

CREATE TABLE watch.agent_name_apart (
  registry_id        uuid NOT NULL REFERENCES registry.registry(id),
  core_a             text NOT NULL CHECK (core_a <> ''),   -- a name without its company words, written together (as the console works it out)
  core_b             text NOT NULL CHECK (core_b <> ''),
  decided_by_user_id uuid NULL REFERENCES core.app_user(id),
  decided_at         timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (registry_id, core_a, core_b),
  CHECK (core_a < core_b)
);
ALTER TABLE watch.agent_name_apart ENABLE ROW LEVEL SECURITY;
CREATE POLICY agent_name_apart_staff_read ON watch.agent_name_apart FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.agent_name_apart TO meesam_staff, meesam_admin;

-- Every printed agent name of a registry with its marks, the name it is counted under, and its folded form.
CREATE FUNCTION watch.fn_agent_names_all(p_registry_code text)
RETURNS TABLE (agent_key text, name text, marks integer, counts_as text, fold text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE v_reg uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL THEN RAISE EXCEPTION 'registry is required' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  SELECT x.agent_key, x.name, x.marks, COALESCE(d2.counts_as, d1.counts_as, x.agent_key), watch.fn_name_fold(x.agent_key)
    FROM watch.fn_agent_units(v_reg) x
    LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = v_reg AND d1.level = 'spelling' AND d1.agent_key = x.agent_key
    LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = v_reg AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, x.agent_key);
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_names_all(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_names_all(text) TO meesam_staff, meesam_admin;

-- Pairs a person has decided are different offices: [["a","b"], ...]. Not asked about again.
CREATE FUNCTION watch.fn_agent_names_apart(p_registry_code text, p_pairs jsonb) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; n integer;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR p_pairs IS NULL OR jsonb_typeof(p_pairs) <> 'array' THEN RAISE EXCEPTION 'registry and pairs are required' USING ERRCODE = '22023'; END IF;
  WITH ins AS (
    INSERT INTO watch.agent_name_apart (registry_id, core_a, core_b, decided_by_user_id)
      SELECT DISTINCT v_reg, least(p ->> 0, p ->> 1), greatest(p ->> 0, p ->> 1), v_me
        FROM jsonb_array_elements(p_pairs) p
       WHERE jsonb_typeof(p) = 'array' AND COALESCE(p ->> 0, '') <> '' AND COALESCE(p ->> 1, '') <> '' AND p ->> 0 <> p ->> 1
    ON CONFLICT DO NOTHING RETURNING 1)
  SELECT count(*)::int INTO n FROM ins;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_names_apart(text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_names_apart(text, jsonb) TO meesam_staff, meesam_admin;

COMMIT;

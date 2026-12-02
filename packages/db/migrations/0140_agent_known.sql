-- 0140: a name the watch operations lead knows to be an agent although it is not on the registry's own list of
-- registered agents is marked by hand on the staff's Figures page (Founder, 2 Dec 2026: "some of the names I know
-- that they are agents but not in the MoET list, give me an option to add it"). Kept apart from the registry's list
-- (watch.registered_agent, which is replaced whole when a newer list is loaded), and shown with its own star so that
-- the two are never mistaken for each other. Staff only (rule 13); no contact is made from it.
BEGIN;

CREATE TABLE watch.agent_known (
  registry_id      uuid NOT NULL REFERENCES registry.registry(id),
  agent_key        text NOT NULL CHECK (agent_key <> ''),   -- the key the name is counted under on Figures
  added_by_user_id uuid NULL REFERENCES core.app_user(id),
  added_at         timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (registry_id, agent_key)
);
ALTER TABLE watch.agent_known ENABLE ROW LEVEL SECURITY;
CREATE POLICY agent_known_staff_read ON watch.agent_known FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.agent_known TO meesam_staff, meesam_admin;

-- The mark is put on a name, or taken off it. The watch operations lead or a System Administrator only.
CREATE FUNCTION watch.fn_agent_known_set(p_registry_code text, p_agent_key text, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; v_key text := NULLIF(btrim(p_agent_key), '');
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR v_key IS NULL OR p_on IS NULL THEN RAISE EXCEPTION 'registry, name and choice are required' USING ERRCODE = '22023'; END IF;
  IF NOT p_on THEN DELETE FROM watch.agent_known WHERE registry_id = v_reg AND agent_key = v_key; RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.published_mark m WHERE m.registry_id = v_reg AND watch.fn_agent_key(m.agent_name) = v_key)
     AND NOT EXISTS (SELECT 1 FROM watch.agent_name_decision d WHERE d.registry_id = v_reg AND d.counts_as = v_key) THEN
    RAISE EXCEPTION 'no bulletin of this registry prints this name' USING ERRCODE = 'P0002';
  END IF;
  INSERT INTO watch.agent_known (registry_id, agent_key, added_by_user_id) VALUES (v_reg, v_key, v_me) ON CONFLICT DO NOTHING;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_known_set(text, text, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_known_set(text, text, boolean) TO meesam_staff, meesam_admin;

COMMIT;

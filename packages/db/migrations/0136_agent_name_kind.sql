-- 0136: on the staff's Figures page the names printed in the "agent" field are shown in two lists, agents and owners
-- (an owner who filed its own marks is printed there too), each grouped by its number of marks (Founder, 1 Dec 2026:
-- "agents and owners each has separate group with option of moving from and to agents and owners"). Meesam sorts a
-- name first (on the registry's list of registered agents, or filing for other applicants: agent; the applicant of
-- its own marks: owner); this table holds only the names a person has moved. Staff only (rule 13).
BEGIN;

CREATE TABLE watch.agent_name_kind (
  registry_id        uuid NOT NULL REFERENCES registry.registry(id),
  agent_key          text NOT NULL CHECK (agent_key <> ''),   -- the key the name is counted under on Figures
  kind               text NOT NULL CHECK (kind IN ('agent', 'owner')),
  decided_by_user_id uuid NULL REFERENCES core.app_user(id),
  decided_at         timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (registry_id, agent_key)
);
ALTER TABLE watch.agent_name_kind ENABLE ROW LEVEL SECURITY;
CREATE POLICY agent_name_kind_staff_read ON watch.agent_name_kind FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.agent_name_kind TO meesam_staff, meesam_admin;

-- A person moves a name to the agents or to the owners. The watch operations lead or a System Administrator only.
CREATE FUNCTION watch.fn_agent_kind_set(p_registry_code text, p_agent_key text, p_kind text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; v_key text := NULLIF(btrim(p_agent_key), '');
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR v_key IS NULL OR p_kind IS NULL OR p_kind NOT IN ('agent', 'owner') THEN RAISE EXCEPTION 'registry, name and kind are required' USING ERRCODE = '22023'; END IF;
  -- the name must be one a bulletin prints (as its own key or the key other spellings are counted under)
  IF NOT EXISTS (SELECT 1 FROM watch.published_mark m WHERE m.registry_id = v_reg AND watch.fn_agent_key(m.agent_name) = v_key)
     AND NOT EXISTS (SELECT 1 FROM watch.agent_name_decision d WHERE d.registry_id = v_reg AND d.counts_as = v_key) THEN
    RAISE EXCEPTION 'no bulletin of this registry prints this name' USING ERRCODE = 'P0002';
  END IF;
  INSERT INTO watch.agent_name_kind (registry_id, agent_key, kind, decided_by_user_id) VALUES (v_reg, v_key, p_kind, v_me)
  ON CONFLICT (registry_id, agent_key) DO UPDATE SET kind = EXCLUDED.kind, decided_by_user_id = EXCLUDED.decided_by_user_id, decided_at = now();
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_kind_set(text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_kind_set(text, text, text) TO meesam_staff, meesam_admin;

COMMIT;

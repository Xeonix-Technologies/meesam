-- 0131 — The ministry's list of registered agents, to mark them on the Figures page
-- Founder, 1 Dec 2026: "attached excel file I received from MoET for all registered agencies, link it to the Agents,
-- by marks published, and put a coloured star in front of the name to show that they are agent". This is his ruling
-- on the use of that list, which was to be loaded nowhere until he ruled: it is used on the staff's Figures page only.
--   * Names only. The list also carries e-mail addresses; they are not stored (rule 13: no contact lists).
--   * The list is loaded by the watch operations lead or a System Administrator in the console, as pasted names;
--     it is data, not part of this repository. A new load replaces the registry's list.
--   * A printed agent name is "registered" when it equals a name of the list after folding: letter case, spacing,
--     punctuation, Arabic diacritics, the forms of alef, final ya and ta marbuta. A different wording is not matched;
--     nothing is merged (the Founder's "ask me first").
BEGIN;

CREATE FUNCTION watch.fn_name_fold(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(btrim(regexp_replace(
           translate(regexp_replace(lower(p), '[' || U&'\064B-\0655\0640' || ']', '', 'g'),
                     U&'\0623\0625\0622\0671\0649\0629\0624\0626', U&'\0627\0627\0627\0627\064A\0647\0648\064A'),
           '[[:space:].,;:' || U&'\060C\061B' || '()"''`&/\\_-]+', ' ', 'g')), '')
$$;

CREATE TABLE watch.registered_agent (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  registry_id       uuid NOT NULL REFERENCES registry.registry(id),
  name              text NOT NULL,                      -- as the registry's list writes it
  name_key          text NOT NULL CHECK (name_key <> ''),
  loaded_by_user_id uuid NULL REFERENCES core.app_user(id),
  loaded_at         timestamptz NOT NULL DEFAULT now(),
  UNIQUE (registry_id, name_key)
);
ALTER TABLE watch.registered_agent ENABLE ROW LEVEL SECURITY;
CREATE POLICY registered_agent_staff_read ON watch.registered_agent FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.registered_agent TO meesam_staff, meesam_admin;

-- The registry's list is replaced by the names given. Returns how many names it now holds.
CREATE FUNCTION watch.fn_registered_agents_load(p_registry_code text, p_names text[]) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; n integer;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL THEN RAISE EXCEPTION 'unknown registry' USING ERRCODE = '22023'; END IF;
  DELETE FROM watch.registered_agent WHERE registry_id = v_reg;
  INSERT INTO watch.registered_agent (registry_id, name, name_key, loaded_by_user_id)
    SELECT DISTINCT ON (watch.fn_name_fold(x)) v_reg, left(regexp_replace(btrim(x), '\s+', ' ', 'g'), 400), watch.fn_name_fold(x), v_me
      FROM unnest(COALESCE(p_names, '{}')) x WHERE watch.fn_name_fold(x) IS NOT NULL
     ORDER BY watch.fn_name_fold(x), x;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_registered_agents_load(text, text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_registered_agents_load(text, text[]) TO meesam_staff, meesam_admin;

COMMIT;

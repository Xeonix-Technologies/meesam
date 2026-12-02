-- 0141: the contact details of a name printed in the agent field, on the staff page "Marks printed under one name"
-- (Founder, 2 Dec 2026: "the agency or the owner contact details, fill what is available in the bulletin and I can
-- add what's not"). Two parts, kept apart (rule 13: what a registry published is never mixed with what is added):
--   printed: the address, P.O. box, telephone and e-mail the bulletins print in the address of a name that filed for
--            itself, read at the moment of asking, stored nowhere new;
--   added:   what the watch operations lead or a System Administrator types in (watch.agent_contact).
-- Shown to the lead and System Administrators only: the table has no policy and no grant, it is reached through the
-- two functions below. Never shown to an account, never sold, and Meesam itself makes no contact from it.
-- This widens the ruling of the same morning, under which a telephone or e-mail was compared only and never shown.
BEGIN;

-- The telephone number as written after a word for telephone (for showing; watch.fn_text_phone gives the form for comparing).
CREATE FUNCTION watch.fn_text_phone_raw(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(btrim((regexp_match(translate(lower(COALESCE(p, '')), U&'\0660\0661\0662\0663\0664\0665\0666\0667\0668\0669', '0123456789'),
            U&'(?:\0647\0627\062A\0641|\062A\0644\0641\0648\0646|\062A\0644\064A\0641\0648\0646|\0645\0648\0628\0627\064A\0644|\062C\0648\0627\0644|tel|telephone|phone|mobile|mob)[\\s:.,\060C-]*(\\+?[0-9][0-9 ()-]{5,18})'))[1], ' -('), '')
$$;

CREATE TABLE watch.agent_contact (
  registry_id        uuid NOT NULL REFERENCES registry.registry(id),
  agent_key          text NOT NULL CHECK (agent_key <> ''),   -- the key the name is counted under on Figures
  address            text NULL, phone text NULL, email text NULL, website text NULL, person text NULL, note text NULL,
  updated_by_user_id uuid NULL REFERENCES core.app_user(id),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (registry_id, agent_key)
);
ALTER TABLE watch.agent_contact ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON watch.agent_contact FROM PUBLIC;

-- The key a printed name (or a key) is counted under, after the decisions on names.
CREATE FUNCTION watch.fn_agent_counted_key(p_registry_id uuid, p_name text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT COALESCE(d2.counts_as, d1.counts_as, k.k)
    FROM (SELECT watch.fn_agent_key(p_name) AS k) k
    LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = p_registry_id AND d1.level = 'spelling' AND d1.agent_key = k.k
    LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = p_registry_id AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, k.k)
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_counted_key(uuid, text) FROM PUBLIC;

CREATE FUNCTION watch.fn_agent_contact(p_registry_code text, p_name text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_reg uuid; v_key text; v_keys text[]; v_printed jsonb; v_added jsonb;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR watch.fn_agent_key(p_name) IS NULL THEN RAISE EXCEPTION 'registry and name are required' USING ERRCODE = '22023'; END IF;
  v_key := watch.fn_agent_counted_key(v_reg, p_name);
  -- every printed spelling counted under that key
  SELECT array_agg(DISTINCT u.k) INTO v_keys
    FROM (SELECT v_key AS k
          UNION SELECT d.agent_key FROM watch.agent_name_decision d WHERE d.registry_id = v_reg AND d.counts_as = v_key
          UNION SELECT s.agent_key FROM watch.agent_name_decision w JOIN watch.agent_name_decision s ON s.registry_id = w.registry_id AND s.level = 'spelling' AND s.counts_as = w.agent_key
                 WHERE w.registry_id = v_reg AND w.level = 'wording' AND w.counts_as = v_key) u;
  WITH mine AS (
    SELECT btrim(m.extraction ->> 'applicant_address') AS a
      FROM watch.published_mark m
     WHERE m.registry_id = v_reg AND m.agent_name IS NOT NULL AND m.applicant_name IS NOT NULL
       AND watch.fn_agent_key(m.agent_name) = ANY (v_keys)
       AND watch.fn_agent_compact(m.agent_name) = watch.fn_agent_compact(m.applicant_name)
       AND NULLIF(btrim(m.extraction ->> 'applicant_address'), '') IS NOT NULL
       AND EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = v_reg AND u.may_derive IS TRUE))
  SELECT jsonb_build_object('marks', count(*),
           'address', mode() WITHIN GROUP (ORDER BY mine.a),
           'box',     mode() WITHIN GROUP (ORDER BY watch.fn_po_box(mine.a)) FILTER (WHERE watch.fn_po_box(mine.a) IS NOT NULL),
           'phone',   mode() WITHIN GROUP (ORDER BY watch.fn_text_phone_raw(mine.a)) FILTER (WHERE watch.fn_text_phone_raw(mine.a) IS NOT NULL),
           'email',   mode() WITHIN GROUP (ORDER BY watch.fn_text_email(mine.a)) FILTER (WHERE watch.fn_text_email(mine.a) IS NOT NULL))
    INTO v_printed FROM mine;
  SELECT jsonb_build_object('address', c.address, 'phone', c.phone, 'email', c.email, 'website', c.website, 'person', c.person, 'note', c.note, 'updated_at', c.updated_at)
    INTO v_added FROM watch.agent_contact c WHERE c.registry_id = v_reg AND c.agent_key = v_key;
  RETURN jsonb_build_object('key', v_key, 'printed', v_printed, 'added', COALESCE(v_added, '{}'::jsonb));
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_contact(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_contact(text, text) TO meesam_staff, meesam_admin;

-- What a person adds or corrects. Empty fields are kept empty; a card with nothing in it is removed.
CREATE FUNCTION watch.fn_agent_contact_set(p_registry_code text, p_name text, p_data jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; v_key text;
        a text := NULLIF(left(btrim(COALESCE(p_data ->> 'address', '')), 600), ''); ph text := NULLIF(left(btrim(COALESCE(p_data ->> 'phone', '')), 60), '');
        em text := NULLIF(left(btrim(COALESCE(p_data ->> 'email', '')), 200), ''); w text := NULLIF(left(btrim(COALESCE(p_data ->> 'website', '')), 200), '');
        pe text := NULLIF(left(btrim(COALESCE(p_data ->> 'person', '')), 200), ''); n text := NULLIF(left(btrim(COALESCE(p_data ->> 'note', '')), 1000), '');
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR watch.fn_agent_key(p_name) IS NULL THEN RAISE EXCEPTION 'registry and name are required' USING ERRCODE = '22023'; END IF;
  v_key := watch.fn_agent_counted_key(v_reg, p_name);
  IF NOT EXISTS (SELECT 1 FROM watch.published_mark m WHERE m.registry_id = v_reg AND watch.fn_agent_key(m.agent_name) = v_key)
     AND NOT EXISTS (SELECT 1 FROM watch.agent_name_decision d WHERE d.registry_id = v_reg AND d.counts_as = v_key) THEN
    RAISE EXCEPTION 'no bulletin of this registry prints this name' USING ERRCODE = 'P0002';
  END IF;
  IF em IS NOT NULL AND em !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN RAISE EXCEPTION 'that is not an e-mail address' USING ERRCODE = '22023'; END IF;
  IF COALESCE(a, ph, em, w, pe, n) IS NULL THEN DELETE FROM watch.agent_contact WHERE registry_id = v_reg AND agent_key = v_key; RETURN; END IF;
  INSERT INTO watch.agent_contact (registry_id, agent_key, address, phone, email, website, person, note, updated_by_user_id)
    VALUES (v_reg, v_key, a, ph, em, w, pe, n, v_me)
  ON CONFLICT (registry_id, agent_key) DO UPDATE SET address = EXCLUDED.address, phone = EXCLUDED.phone, email = EXCLUDED.email, website = EXCLUDED.website,
    person = EXCLUDED.person, note = EXCLUDED.note, updated_by_user_id = EXCLUDED.updated_by_user_id, updated_at = now();
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_contact_set(text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_contact_set(text, text, jsonb) TO meesam_staff, meesam_admin;

COMMIT;

-- 0129 — An agency sees the marks the bulletins print under its own name, and can add them
-- Founder, 30 Nov 2026: "add in the search from bulletins for agencies, one button that shows all marks with the
-- details in one vertical line and tick before the mark to select it; the purpose is to show the agency and remind
-- him of the marks, to encourage him to add the mark in Meesam". His three answers the same day:
--   * which marks: "its own only": the marks whose printed agent is this agency, and that its account does not hold
--     yet. It is not a search of the bulletins (rule 13), and one account's records are not used for another.
--   * how Meesam knows which printed names are the agency's: "you link them". Staff tie an agency account to a
--     name as the bulletin prints it; an agency cannot claim a name itself, so it cannot see a competitor's marks.
--     A printed name belongs to one account at a time.
--   * on adding: "not active, client filled": done by the bulk import the agency already has (the web application
--     stages the chosen marks as an import file, the applicant as printed in the Client column), so the same checks,
--     duplicates and number rules apply. Nothing is created here.
-- Shown only where the re-use register allows showing, and only marks that are verified or accepted.
BEGIN;

CREATE FUNCTION watch.fn_agent_key(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(lower(regexp_replace(btrim(p), '\s+', ' ', 'g')), '')
$$;
CREATE INDEX published_mark_agent_key ON watch.published_mark (watch.fn_agent_key(agent_name)) WHERE agent_name IS NOT NULL;

CREATE TABLE watch.agent_link (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id         uuid NOT NULL REFERENCES core.account(id),
  registry_id        uuid NOT NULL REFERENCES registry.registry(id),
  agent_key          text NOT NULL CHECK (agent_key <> ''),      -- watch.fn_agent_key of the printed name
  agent_name         text NOT NULL,                              -- the name as printed, for the staff page
  created_by_user_id uuid NULL REFERENCES core.app_user(id),
  created_at         timestamptz NOT NULL DEFAULT now(),
  removed_at         timestamptz NULL
);
CREATE UNIQUE INDEX agent_link_one_holder ON watch.agent_link (registry_id, agent_key) WHERE removed_at IS NULL;
CREATE INDEX agent_link_account ON watch.agent_link (account_id) WHERE removed_at IS NULL;
ALTER TABLE watch.agent_link ENABLE ROW LEVEL SECURITY;
CREATE POLICY agent_link_staff_read ON watch.agent_link FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.agent_link TO meesam_staff, meesam_admin;

-- Staff tie an agency account to a name as printed. System Administrators and the watch operations lead only.
CREATE FUNCTION watch.fn_agent_link_add(p_account_id uuid, p_registry_code text, p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; v_key text := watch.fn_agent_key(p_name); v_id uuid; v_printed text;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM core.account a WHERE a.id = p_account_id AND a.kind = 'agency_office') THEN RAISE EXCEPTION 'not an agency account' USING ERRCODE = '22023'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR v_key IS NULL THEN RAISE EXCEPTION 'registry and name are required' USING ERRCODE = '22023'; END IF;
  -- the name must be one a bulletin prints, so that a mistyped name is refused at once
  SELECT mode() WITHIN GROUP (ORDER BY btrim(m.agent_name)) INTO v_printed FROM watch.published_mark m WHERE m.registry_id = v_reg AND watch.fn_agent_key(m.agent_name) = v_key;
  IF v_printed IS NULL THEN RAISE EXCEPTION 'no bulletin of this registry prints this name' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO watch.agent_link (account_id, registry_id, agent_key, agent_name, created_by_user_id) VALUES (p_account_id, v_reg, v_key, v_printed, v_me) RETURNING id INTO v_id;
  RETURN v_id;
END $$;
CREATE FUNCTION watch.fn_agent_link_remove(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE watch.agent_link SET removed_at = now() WHERE id = p_id AND removed_at IS NULL;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_link_add(uuid, text, text), watch.fn_agent_link_remove(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_link_add(uuid, text, text), watch.fn_agent_link_remove(uuid) TO meesam_staff, meesam_admin;

-- The agency's own list: the marks printed under a name tied to its account, that it does not hold yet.
CREATE FUNCTION watch.fn_agent_marks()
RETURNS TABLE (mark_id uuid, registry_code text, application_no text, mark_text_ar text, mark_text_en text, classes smallint[], publication_date date, issue_no text,
               applicant text, filing_date date, goods text, agent_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT DISTINCT ON (m.registry_id, core.fn_number_key(m.application_no))
         m.id, g.code::text, m.application_no, NULLIF(btrim(m.mark_text ->> 'ar'), ''), NULLIF(btrim(m.mark_text ->> 'en'), ''), m.classes, m.publication_date, i.issue_no::text,
         m.applicant_name, CASE WHEN m.extraction ->> 'filing_date' ~ '^\d{4}-\d{2}-\d{2}$' THEN (m.extraction ->> 'filing_date')::date END,
         NULLIF(btrim(left(m.extraction ->> 'goods', 4000)), ''), m.agent_name
    FROM watch.agent_link l
    JOIN core.account a ON a.id = l.account_id AND a.kind = 'agency_office'
    JOIN registry.registry g ON g.id = l.registry_id
    JOIN watch.published_mark m ON m.registry_id = l.registry_id AND m.agent_name IS NOT NULL AND watch.fn_agent_key(m.agent_name) = l.agent_key
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE l.account_id = platform.current_account_id() AND l.removed_at IS NULL
     AND m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = l.registry_id) IS TRUE
     AND NOT EXISTS (SELECT 1 FROM core.record r
                      WHERE r.registry_id = m.registry_id AND r.removed_at IS NULL
                        AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
                        AND core.fn_can_access(r.id, platform.current_account_id()))
   ORDER BY m.registry_id, core.fn_number_key(m.application_no), m.publication_date DESC
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_marks() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_marks() TO meesam_app;

COMMIT;

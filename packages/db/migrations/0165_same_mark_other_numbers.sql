-- 0165 — The other applications of the same mark (Founder rulings 7 Dec 2026)
-- He saw "Oro Selekt" printed in several bulletins, each time under another class and number, while his account held
-- one of them: "how can we show the owner these and ask him if he wants to add the other classes?" His rulings:
--   1. who sees it: owners and agencies, both.
--   2. what is "the same mark": the same applicant name as printed and the same wording, at the same registry: enough,
--      no staff step. It starts from a number the account already holds: the bulletin entry of that number names the
--      applicant. Never a search, never another applicant's marks (rule 13).
--   3. telling: a Dashboard note and an e-mail when a new one is printed.
--   4. price: a reduced one as part of the same mark family, "for now"; the amount is open and the pilot is free, so
--      nothing changes in the price list here.
-- One number at one registry is one record: each of these is added as its own trademark, not active, through the
-- bulk import the account already has (the web application stages the chosen ones), so the same checks apply.
-- Shown only where the re-use register allows showing, and only marks that are verified or accepted.
BEGIN;

CREATE INDEX published_mark_applicant_key ON watch.published_mark (registry_id, watch.fn_agent_key(applicant_name)) WHERE applicant_name IS NOT NULL;

-- "Not mine": the account hides a number for good.
CREATE TABLE watch.same_mark_dismissed (
  account_id  uuid NOT NULL REFERENCES core.account(id),
  registry_id uuid NOT NULL REFERENCES registry.registry(id),
  number_key  text NOT NULL CHECK (number_key <> ''),
  by_user_id  uuid NULL REFERENCES core.app_user(id),
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (account_id, registry_id, number_key)
);
ALTER TABLE watch.same_mark_dismissed ENABLE ROW LEVEL SECURITY;     -- no policy for the app role: written and read through the functions below
CREATE POLICY same_mark_dismissed_staff ON watch.same_mark_dismissed FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.same_mark_dismissed TO meesam_staff, meesam_admin;

-- The pairs behind everything here: a record, the bulletin entry that carries its own number ("own"), and another
-- entry of the same registry with the same printed applicant and the same wording under another number ("m").
-- p_account_id: whose records; p_record_id: one record only (or NULL); p_mark_id: one other entry only (or NULL).
CREATE FUNCTION watch.fn_same_mark_pairs(p_account_id uuid, p_record_id uuid, p_mark_id uuid)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_id uuid, number_key text, publication_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT DISTINCT ON (m.registry_id, core.fn_number_key(m.application_no))
         r.id, m.id, m.registry_id, core.fn_number_key(m.application_no), m.publication_date
    FROM core.v_record_access v
    JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL
    JOIN watch.published_mark own ON own.registry_id = r.registry_id AND own.verify_state <> 'ai_extracted'
         AND core.fn_number_key(own.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
         AND watch.fn_agent_key(own.applicant_name) IS NOT NULL
         AND COALESCE(own.mark_text_norm ->> 'en', '') || COALESCE(own.mark_text_norm ->> 'ar', '') <> ''
    JOIN watch.published_mark m ON m.registry_id = own.registry_id AND m.applicant_name IS NOT NULL
         AND watch.fn_agent_key(m.applicant_name) = watch.fn_agent_key(own.applicant_name)
         AND (m.mark_text_norm ->> 'en') IS NOT DISTINCT FROM (own.mark_text_norm ->> 'en')
         AND (m.mark_text_norm ->> 'ar') IS NOT DISTINCT FROM (own.mark_text_norm ->> 'ar')
         AND m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
         AND core.fn_number_key(m.application_no) IS DISTINCT FROM core.fn_number_key(own.application_no)
   WHERE v.account_id = p_account_id
     AND (p_record_id IS NULL OR r.id = p_record_id) AND (p_mark_id IS NULL OR m.id = p_mark_id)
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
     AND NOT EXISTS (SELECT 1 FROM watch.same_mark_dismissed d
                      WHERE d.account_id = p_account_id AND d.registry_id = m.registry_id AND d.number_key = core.fn_number_key(m.application_no))
     AND NOT EXISTS (SELECT 1 FROM core.record r2
                      WHERE r2.registry_id = m.registry_id AND r2.removed_at IS NULL
                        AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r2.application_no), core.fn_number_key(r2.registration_no))
                        AND core.fn_can_access(r2.id, p_account_id))
   ORDER BY m.registry_id, core.fn_number_key(m.application_no), m.publication_date DESC, r.created_at
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_same_mark_pairs(uuid, uuid, uuid) FROM PUBLIC;

-- The account's own list: for all of its trademarks, or for one.
CREATE FUNCTION watch.fn_same_mark_others(p_record_id uuid DEFAULT NULL)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_code text, application_no text, mark_text_ar text, mark_text_en text, classes smallint[],
               publication_date date, issue_no text, applicant text, filing_date date, goods text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT p.record_id, m.id, g.code::text, m.application_no, NULLIF(btrim(m.mark_text ->> 'ar'), ''), NULLIF(btrim(m.mark_text ->> 'en'), ''), m.classes,
         m.publication_date, i.issue_no::text, m.applicant_name,
         CASE WHEN m.extraction ->> 'filing_date' ~ '^\d{4}-\d{2}-\d{2}$' THEN (m.extraction ->> 'filing_date')::date END,
         NULLIF(btrim(left(m.extraction ->> 'goods', 4000)), '')
    FROM watch.fn_same_mark_pairs(platform.current_account_id(), p_record_id, NULL) p
    JOIN watch.published_mark m ON m.id = p.mark_id
    JOIN registry.registry g ON g.id = m.registry_id
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE platform.current_account_id() IS NOT NULL
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_same_mark_others(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_same_mark_others(uuid) TO meesam_app;

-- "Not mine": only a number that is on the account's own list can be hidden.
CREATE FUNCTION watch.fn_same_mark_dismiss(p_mark_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id(); x record;
BEGIN
  IF v_account IS NULL THEN RAISE EXCEPTION 'no account' USING ERRCODE = '42501'; END IF;
  IF p_mark_id IS NULL THEN RAISE EXCEPTION 'which number is not said' USING ERRCODE = 'P0002'; END IF;
  SELECT p.registry_id, p.number_key INTO x FROM watch.fn_same_mark_pairs(v_account, NULL, p_mark_id) p LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'not on this account''s list' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO watch.same_mark_dismissed (account_id, registry_id, number_key, by_user_id)
  VALUES (v_account, x.registry_id, x.number_key, platform.current_user_id()) ON CONFLICT DO NOTHING;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_same_mark_dismiss(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_same_mark_dismiss(uuid) TO meesam_app;

-- Telling (ruling 3): when a mark of a current issue is accepted, each account that holds another number of the same
-- mark and applicant is told once: a line among the record's bulletin news (the e-mail of 0116 carries it) and an
-- in-app notification. A past issue's marks are listed, not announced (as 0118).
CREATE FUNCTION watch.fn_same_mark_tell(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE a record; p record; v_id uuid; n integer := 0;
BEGIN
  IF (SELECT i.past FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id WHERE m.id = p_mark_id) IS NOT FALSE THEN RETURN 0; END IF;
  FOR a IN
    SELECT DISTINCT v.account_id
      FROM watch.published_mark m
      JOIN watch.published_mark own ON own.registry_id = m.registry_id AND own.applicant_name IS NOT NULL
           AND watch.fn_agent_key(own.applicant_name) = watch.fn_agent_key(m.applicant_name) AND own.id <> m.id
      JOIN core.record r ON r.registry_id = own.registry_id AND r.removed_at IS NULL
           AND core.fn_number_key(own.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
      JOIN core.v_record_access v ON v.record_id = r.id AND v.account_id IS NOT NULL
     WHERE m.id = p_mark_id AND m.applicant_name IS NOT NULL
  LOOP
    SELECT * INTO p FROM watch.fn_same_mark_pairs(a.account_id, NULL, p_mark_id) LIMIT 1;
    CONTINUE WHEN NOT FOUND;
    INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, mark_id, told)
    VALUES (p.record_id, a.account_id, p.registry_id, p.publication_date, 'same_mark', p.number_key, p.mark_id, true)
    ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NOT NULL THEN
      n := n + 1;
      INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
      VALUES (a.account_id, 'in_app', 'registry_news', p.record_id,
              jsonb_build_object('news_id', v_id, 'part', 'same_mark', 'registry_id', p.registry_id, 'publication_date', p.publication_date), 'registry_news:' || v_id);
    END IF;
    v_id := NULL;
  END LOOP;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_same_mark_tell(uuid) FROM PUBLIC;

CREATE FUNCTION watch.trg_mark_same_mark() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
BEGIN
  IF NEW.verify_state <> 'ai_extracted' AND NEW.applicant_name IS NOT NULL THEN PERFORM watch.fn_same_mark_tell(NEW.id); END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER mark_same_mark AFTER INSERT OR UPDATE OF verify_state, application_no, mark_text, applicant_name ON watch.published_mark
  FOR EACH ROW EXECUTE FUNCTION watch.trg_mark_same_mark();

COMMIT;

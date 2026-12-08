-- 0178: the e-mail a registry prints with a mark (Founder rulings 8 Dec 2026: "add the emails with each mark, if
-- available in the bulletins"; "stored as its own field; updated, corrected by staff and admin; never exported by other
-- than me; shown to owners or agencies can only see what they used to create Meesam account; when a different e-mail
-- is used for the same mark it is linked in Meesam, so the owners or agencies can't see it").
--   printed:   the e-mail in the address the entry prints, as printed (never rewritten, rule 13);
--   corrected: what the watch operations lead or a System Administrator types, kept beside it, each change logged.
-- Staff see it through two functions; the table has no policy and no grant. An account is shown the e-mail of a mark
-- it holds only when it is the e-mail its own account was created with; any other e-mail stays linked to the mark and
-- is not shown to it. There is no export: none is built here.
-- This widens the ruling of 2 Dec 2026, under which a printed e-mail was read when asked and stored nowhere new.
-- RULING NEEDED: how Meesam knows the Founder when an export is built (no role names him today).
-- RULING NEEDED: "staff" is taken as the watch operations lead and System Administrators, the two who see contact
-- details today; whether a publication reviewer may correct an e-mail too.
BEGIN;

CREATE INDEX IF NOT EXISTS published_mark_id ON watch.published_mark (id);

CREATE TABLE watch.mark_email (
  mark_id              uuid PRIMARY KEY,                       -- watch.published_mark.id (partitioned: no foreign key)
  registry_id          uuid NOT NULL REFERENCES registry.registry(id),
  printed              text NULL,
  corrected            text NULL,
  corrected_by_user_id uuid NULL REFERENCES core.app_user(id),
  corrected_at         timestamptz NULL,
  created_at           timestamptz NOT NULL DEFAULT now(),
  CHECK (printed IS NOT NULL OR corrected IS NOT NULL)
);
CREATE INDEX mark_email_value ON watch.mark_email (lower(COALESCE(corrected, printed)));
ALTER TABLE watch.mark_email ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON watch.mark_email FROM PUBLIC;

CREATE TABLE watch.mark_email_change (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  mark_id    uuid NOT NULL,
  was        text NULL,
  now_is     text NULL,
  by_user_id uuid NULL REFERENCES core.app_user(id),
  at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON watch.mark_email_change (mark_id, at DESC);
ALTER TABLE watch.mark_email_change ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON watch.mark_email_change FROM PUBLIC;

-- The printed e-mail of one entry is taken when the entry is stored or read again, only where the re-use register
-- allows deriving. A correction is never touched by a new reading of the print.
CREATE FUNCTION watch.trg_mark_email() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v text;
BEGIN
  IF strpos(COALESCE(NEW.extraction ->> 'applicant_address', ''), '@') = 0 THEN
    UPDATE watch.mark_email SET printed = NULL WHERE mark_id = NEW.id AND corrected IS NOT NULL AND printed IS NOT NULL;
    DELETE FROM watch.mark_email WHERE mark_id = NEW.id AND corrected IS NULL;
    RETURN NULL;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = NEW.registry_id AND u.may_derive IS TRUE) THEN RETURN NULL; END IF;
  v := watch.fn_text_email(NEW.extraction ->> 'applicant_address');
  IF v IS NULL THEN RETURN NULL; END IF;
  INSERT INTO watch.mark_email (mark_id, registry_id, printed) VALUES (NEW.id, NEW.registry_id, v)
  ON CONFLICT (mark_id) DO UPDATE SET printed = EXCLUDED.printed WHERE watch.mark_email.printed IS DISTINCT FROM EXCLUDED.printed;
  RETURN NULL;
END $$;
REVOKE EXECUTE ON FUNCTION watch.trg_mark_email() FROM PUBLIC;
CREATE TRIGGER mark_email AFTER INSERT OR UPDATE OF extraction ON watch.published_mark
  FOR EACH ROW EXECUTE FUNCTION watch.trg_mark_email();

-- what is already held
INSERT INTO watch.mark_email (mark_id, registry_id, printed)
SELECT m.id, m.registry_id, watch.fn_text_email(m.extraction ->> 'applicant_address')
  FROM watch.published_mark m
 WHERE strpos(COALESCE(m.extraction ->> 'applicant_address', ''), '@') > 0
   AND watch.fn_text_email(m.extraction ->> 'applicant_address') IS NOT NULL
   AND EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = m.registry_id AND u.may_derive IS TRUE)
ON CONFLICT (mark_id) DO NOTHING;

-- Staff: the e-mail of one printed mark, printed and corrected kept apart.
CREATE FUNCTION watch.fn_mark_email(p_mark_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN COALESCE((SELECT jsonb_build_object('printed', e.printed, 'corrected', e.corrected, 'corrected_at', e.corrected_at)
                     FROM watch.mark_email e WHERE e.mark_id = p_mark_id), '{}'::jsonb);
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_mark_email(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_mark_email(uuid) TO meesam_staff, meesam_admin;

-- Staff: add or correct it. An empty value takes the correction away and leaves the print.
CREATE FUNCTION watch.fn_mark_email_set(p_mark_id uuid, p_email text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_reg uuid; v text := NULLIF(lower(btrim(COALESCE(p_email, ''))), ''); v_was text;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF v IS NOT NULL AND v !~ '^[a-z0-9._%+-]+@[a-z0-9-]+(\.[a-z0-9-]+)+$' THEN RAISE EXCEPTION 'not an e-mail address' USING ERRCODE = '22023'; END IF;
  SELECT m.registry_id INTO v_reg FROM watch.published_mark m WHERE m.id = p_mark_id;
  IF v_reg IS NULL THEN RAISE EXCEPTION 'no such mark' USING ERRCODE = 'P0002'; END IF;
  SELECT e.corrected INTO v_was FROM watch.mark_email e WHERE e.mark_id = p_mark_id;
  IF v_was IS NOT DISTINCT FROM v THEN RETURN; END IF;
  IF v IS NULL THEN
    UPDATE watch.mark_email SET corrected = NULL, corrected_by_user_id = NULL, corrected_at = NULL WHERE mark_id = p_mark_id AND printed IS NOT NULL;
    DELETE FROM watch.mark_email WHERE mark_id = p_mark_id AND printed IS NULL;
  ELSE
    INSERT INTO watch.mark_email (mark_id, registry_id, corrected, corrected_by_user_id, corrected_at)
    VALUES (p_mark_id, v_reg, v, platform.current_user_id(), now())
    ON CONFLICT (mark_id) DO UPDATE SET corrected = EXCLUDED.corrected, corrected_by_user_id = EXCLUDED.corrected_by_user_id, corrected_at = EXCLUDED.corrected_at;
  END IF;
  INSERT INTO watch.mark_email_change (mark_id, was, now_is, by_user_id) VALUES (p_mark_id, v_was, v, platform.current_user_id());
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_mark_email_set(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_mark_email_set(uuid, text) TO meesam_staff, meesam_admin;

-- An account: the e-mail printed with a mark it holds, only when it is the e-mail the account was created with
-- (its first user's). Any other e-mail is not given.
CREATE FUNCTION watch.fn_record_mark_email(p_record_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT COALESCE(e.corrected, e.printed)
    FROM core.record r
    JOIN watch.published_mark m ON m.registry_id = r.registry_id AND m.verify_state <> 'ai_extracted'
         AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
    JOIN watch.mark_email e ON e.mark_id = m.id
   WHERE r.id = p_record_id AND r.removed_at IS NULL AND platform.current_account_id() IS NOT NULL
     AND core.fn_can_access(r.id, platform.current_account_id())
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
     AND lower(COALESCE(e.corrected, e.printed)) = (SELECT lower(u.email::text) FROM core.app_user u
                                                     WHERE u.account_id = platform.current_account_id() ORDER BY u.created_at, u.id LIMIT 1)
   ORDER BY m.publication_date DESC LIMIT 1
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_record_mark_email(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_record_mark_email(uuid) TO meesam_app;

COMMIT;

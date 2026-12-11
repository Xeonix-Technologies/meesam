-- 0196: a backup e-mail address for each login (Founder rulings 11 Dec 2026).
--   1. Every login has its own (each user of an account, staff logins too).
--   2. Asked at sign-up and on Settings; not required. Until it is given, the Dashboard asks for it.
--   3. It must differ from the main address.
--   4. It is used only after its own confirmation link was pressed.
--   5. It is used only when the main address bounces: Meesam's notices and alerts then go to the backup, a note in
--      Meesam says so, until the main address works again.
--   6. Option B: while Meesam itself has recorded that the main address bounces, the reset link and the sign-in code go
--      to the confirmed backup as well. In every other case the backup is never used for signing in.
-- How a bounce is known: the worker asks the e-mail service for the addresses it has stopped delivering to
-- (platform.mail_bounce keeps each one once); a send the service refuses for that reason marks the address at once.
BEGIN;

ALTER TABLE core.app_user
  ADD COLUMN backup_email            citext NULL,
  ADD COLUMN backup_confirmed_at     timestamptz NULL,
  ADD COLUMN backup_token_hash       bytea NULL,
  ADD COLUMN backup_token_expires_at timestamptz NULL,
  ADD COLUMN email_bounced_at        timestamptz NULL,
  ADD COLUMN email_bounce_note       text NULL,
  ADD COLUMN email_bounce_id         bigint NULL,
  ADD CONSTRAINT app_user_backup_differs CHECK (backup_email IS NULL OR backup_email <> email);
COMMENT ON COLUMN core.app_user.backup_email IS 'a second address of this login, used for notices and alerts only while the main address bounces (0196)';
COMMENT ON COLUMN core.app_user.email_bounced_at IS 'when Meesam recorded that the main address does not receive (0196); NULL while it does';

CREATE TABLE platform.mail_bounce (
  bounce_id  bigint PRIMARY KEY,
  email      citext NOT NULL,
  kind       text NOT NULL,
  bounced_at timestamptz NOT NULL,
  detail     text NULL,
  seen_at    timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE platform.mail_bounce ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT ON platform.mail_bounce TO meesam_worker;
GRANT SELECT ON platform.mail_bounce TO meesam_staff, meesam_admin;
CREATE POLICY mail_bounce_staff ON platform.mail_bounce FOR SELECT TO meesam_staff, meesam_admin USING (true);

-- The signed-in user's own backup address: set, changed or (with an empty value) taken away. A new address waits for
-- its confirmation link; the hash of that link's token comes from the web app.
CREATE FUNCTION core.fn_backup_email_set(p_email text, p_token_hash bytea) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE u core.app_user; v text := lower(btrim(COALESCE(p_email, '')));
BEGIN
  SELECT * INTO u FROM core.app_user WHERE id = platform.current_user_id() AND account_id = platform.current_account_id() AND status = 'active' FOR UPDATE;
  IF u.id IS NULL THEN RAISE EXCEPTION 'no signed-in user' USING ERRCODE = '42501'; END IF;
  IF v = '' THEN
    UPDATE core.app_user SET backup_email = NULL, backup_confirmed_at = NULL, backup_token_hash = NULL, backup_token_expires_at = NULL WHERE id = u.id;
    RETURN 'removed';
  END IF;
  IF v !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' OR length(v) > 254 THEN RAISE EXCEPTION 'not an e-mail address' USING ERRCODE = '22023'; END IF;
  IF v = u.email::text THEN RAISE EXCEPTION 'the backup address must differ from the main address' USING ERRCODE = '23514'; END IF;
  IF u.backup_email::text = v AND u.backup_confirmed_at IS NOT NULL THEN RETURN 'same'; END IF;
  UPDATE core.app_user SET backup_email = v::citext, backup_confirmed_at = NULL, backup_token_hash = p_token_hash, backup_token_expires_at = now() + interval '7 days' WHERE id = u.id;
  RETURN 'set';
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_backup_email_set(text, bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_backup_email_set(text, bytea) TO meesam_app;

-- At sign-up, before the login is active: the backup address typed on the sign-up form. Only for a login just made.
CREATE FUNCTION core.sp_backup_email_init(p_user_id uuid, p_email text, p_token_hash bytea) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v text := lower(btrim(COALESCE(p_email, '')));
BEGIN
  IF v = '' OR v !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' OR length(v) > 254 THEN RETURN false; END IF;
  UPDATE core.app_user SET backup_email = v::citext, backup_token_hash = p_token_hash, backup_token_expires_at = now() + interval '7 days'
   WHERE id = p_user_id AND status = 'invited' AND backup_email IS NULL AND created_at > now() - interval '10 minutes' AND email::text <> v;
  RETURN FOUND;
END $$;
REVOKE EXECUTE ON FUNCTION core.sp_backup_email_init(uuid, text, bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.sp_backup_email_init(uuid, text, bytea) TO meesam_app;

-- The confirmation link of a backup address: single use, seven days.
CREATE FUNCTION core.sp_backup_email_confirm(p_token_hash bytea) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
BEGIN
  UPDATE core.app_user SET backup_confirmed_at = now(), backup_token_hash = NULL, backup_token_expires_at = NULL
   WHERE backup_token_hash = p_token_hash AND backup_token_expires_at >= now() AND backup_email IS NOT NULL AND status <> 'removed';
  RETURN FOUND;
END $$;
REVOKE EXECUTE ON FUNCTION core.sp_backup_email_confirm(bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.sp_backup_email_confirm(bytea) TO meesam_app;

-- What the signed-in user's own Settings and Dashboard show.
CREATE FUNCTION core.fn_backup_email_mine() RETURNS TABLE (backup_email text, confirmed boolean, bounced_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT u.backup_email::text, u.backup_confirmed_at IS NOT NULL, u.email_bounced_at
    FROM core.app_user u WHERE u.id = platform.current_user_id() AND u.account_id = platform.current_account_id()
$$;
REVOKE EXECUTE ON FUNCTION core.fn_backup_email_mine() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_backup_email_mine() TO meesam_app;

-- Where an e-mail for a login's main address goes: the confirmed backup while the main address bounces, else the
-- address itself. An address that is no login's is given back as it is.
CREATE FUNCTION core.fn_mail_to(p_email text) RETURNS TABLE (send_to text, via_backup boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT COALESCE((SELECT u.backup_email::text FROM core.app_user u
                    WHERE u.email = p_email::citext AND u.status <> 'removed' AND u.email_bounced_at IS NOT NULL AND u.backup_email IS NOT NULL AND u.backup_confirmed_at IS NOT NULL), p_email),
         EXISTS (SELECT 1 FROM core.app_user u
                  WHERE u.email = p_email::citext AND u.status <> 'removed' AND u.email_bounced_at IS NOT NULL AND u.backup_email IS NOT NULL AND u.backup_confirmed_at IS NOT NULL)
$$;
REVOKE EXECUTE ON FUNCTION core.fn_mail_to(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_mail_to(text) TO meesam_app, meesam_worker;

-- The main address of a login bounced. Marks it once and says whom to tell at the backup address; nothing is given
-- back when it was already marked, when no login has the address, or when there is no confirmed backup.
CREATE FUNCTION core.sp_email_bounced(p_email text, p_at timestamptz, p_note text, p_bounce_id bigint DEFAULT NULL)
RETURNS TABLE (user_id uuid, name text, locale text, backup text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE u core.app_user;
BEGIN
  SELECT * INTO u FROM core.app_user x WHERE x.email = p_email::citext AND x.status <> 'removed' FOR UPDATE;
  IF u.id IS NULL OR u.email_bounced_at IS NOT NULL THEN RETURN; END IF;
  UPDATE core.app_user x SET email_bounced_at = COALESCE(p_at, now()), email_bounce_note = left(p_note, 300), email_bounce_id = p_bounce_id WHERE x.id = u.id;
  IF u.backup_email IS NOT NULL AND u.backup_confirmed_at IS NOT NULL THEN
    RETURN QUERY SELECT u.id, u.name, u.locale, u.backup_email::text;
  END IF;
END $$;
REVOKE EXECUTE ON FUNCTION core.sp_email_bounced(text, timestamptz, text, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.sp_email_bounced(text, timestamptz, text, bigint) TO meesam_app, meesam_worker;

-- "My main address works again": the signed-in user takes the mark off. The e-mail service's own number of the
-- bounce is given back so that the web app can ask the service to deliver to the address again.
CREATE FUNCTION core.fn_email_works_again() RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v bigint;
BEGIN
  SELECT email_bounce_id INTO v FROM core.app_user WHERE id = platform.current_user_id() AND account_id = platform.current_account_id() AND email_bounced_at IS NOT NULL;
  UPDATE core.app_user SET email_bounced_at = NULL, email_bounce_note = NULL, email_bounce_id = NULL
   WHERE id = platform.current_user_id() AND account_id = platform.current_account_id() AND email_bounced_at IS NOT NULL;
  RETURN v;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_email_works_again() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_email_works_again() TO meesam_app;

-- Staff: the logins whose main address does not receive, and whether a backup has taken over.
CREATE FUNCTION platform.fn_staff_bouncing() RETURNS TABLE (account_name jsonb, user_name text, email text, bounced_at timestamptz, note text, has_backup boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
  SELECT a.name, u.name, u.email::text, u.email_bounced_at, u.email_bounce_note, u.backup_email IS NOT NULL AND u.backup_confirmed_at IS NOT NULL
    FROM core.app_user u JOIN core.account a ON a.id = u.account_id
   WHERE u.email_bounced_at IS NOT NULL AND u.status <> 'removed' ORDER BY u.email_bounced_at DESC
$$;
REVOKE EXECUTE ON FUNCTION platform.fn_staff_bouncing() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_staff_bouncing() TO meesam_staff, meesam_admin;

COMMIT;

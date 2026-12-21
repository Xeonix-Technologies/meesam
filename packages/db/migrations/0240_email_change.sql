-- 0240: a user changes the main e-mail address of his own login (Founder, 14 Dec 2026: "Add it"; plan row 86).
--   1. The signed-in user asks on Account Settings, with his current password (checked by the web application).
--   2. The new address is used only after its own confirmation link was pressed (single use, 24 hours).
--   3. The old address is told when the change is asked for and again when it is made.
--   4. An address another live login already has cannot be taken; the page says the same either way, so that nobody
--      learns from it which addresses have a login.
--   5. On the change: the mark "this address does not receive" comes off, and a backup address equal to the new main
--      address is taken away (the two must differ, 0196). Sessions, the password and two-step sign-in stay as they are.
BEGIN;

ALTER TABLE core.app_user
  ADD COLUMN new_email            citext NULL,
  ADD COLUMN new_email_token_hash bytea NULL,
  ADD COLUMN new_email_expires_at timestamptz NULL;
COMMENT ON COLUMN core.app_user.new_email IS 'an address this login asked to change to, waiting for its confirmation link (0240)';

-- The signed-in user asks. Returns 'sent' (a link is to be sent), 'same' (it is the address already), or 'quiet'
-- (another login has it: nothing is kept and nothing is to be sent, and the page says what it says for 'sent').
CREATE FUNCTION core.fn_email_change_request(p_email text, p_token_hash bytea) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE u core.app_user; v text := lower(btrim(COALESCE(p_email, '')));
BEGIN
  SELECT * INTO u FROM core.app_user WHERE id = platform.current_user_id() AND account_id = platform.current_account_id() AND status = 'active' FOR UPDATE;
  IF u.id IS NULL THEN RAISE EXCEPTION 'no signed-in user' USING ERRCODE = '42501'; END IF;
  IF v = '' OR v !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' OR length(v) > 254 THEN RAISE EXCEPTION 'not an e-mail address' USING ERRCODE = '22023'; END IF;
  IF v = lower(u.email::text) THEN RETURN 'same'; END IF;
  IF EXISTS (SELECT 1 FROM core.app_user x WHERE x.email = v::citext AND x.status <> 'removed' AND x.id <> u.id) THEN
    UPDATE core.app_user SET new_email = NULL, new_email_token_hash = NULL, new_email_expires_at = NULL WHERE id = u.id;
    RETURN 'quiet';
  END IF;
  UPDATE core.app_user SET new_email = v::citext, new_email_token_hash = p_token_hash, new_email_expires_at = now() + interval '24 hours' WHERE id = u.id;
  RETURN 'sent';
END $$;

-- The confirmation link of the new address. Gives back whom to tell at the old address; nothing when the link is
-- used, too old, or the address was taken by another login meanwhile.
CREATE FUNCTION core.sp_email_change_confirm(p_token_hash bytea) RETURNS TABLE (old_email text, new_email text, name text, locale text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE u core.app_user;
BEGIN
  SELECT * INTO u FROM core.app_user x WHERE x.new_email_token_hash = p_token_hash AND x.new_email_expires_at >= now() AND x.new_email IS NOT NULL AND x.status = 'active' FOR UPDATE;
  IF u.id IS NULL THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM core.app_user x WHERE x.email = u.new_email AND x.status <> 'removed' AND x.id <> u.id) THEN
    UPDATE core.app_user x SET new_email = NULL, new_email_token_hash = NULL, new_email_expires_at = NULL WHERE x.id = u.id;
    RETURN;
  END IF;
  -- the backup must differ from the main address: one that equals the new main address is taken away first
  UPDATE core.app_user x SET backup_email = NULL, backup_confirmed_at = NULL, backup_token_hash = NULL, backup_token_expires_at = NULL
   WHERE x.id = u.id AND x.backup_email = u.new_email;
  UPDATE core.app_user x SET email = u.new_email, new_email = NULL, new_email_token_hash = NULL, new_email_expires_at = NULL,
                             email_bounced_at = NULL, email_bounce_note = NULL, email_bounce_id = NULL
   WHERE x.id = u.id;
  RETURN QUERY SELECT u.email::text, u.new_email::text, u.name, u.locale::text;
END $$;

-- What Account Settings shows: the address waiting for its link, if any.
CREATE FUNCTION core.fn_email_change_mine() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT u.new_email::text FROM core.app_user u
   WHERE u.id = platform.current_user_id() AND u.account_id = platform.current_account_id() AND u.new_email IS NOT NULL AND u.new_email_expires_at >= now()
$$;

REVOKE EXECUTE ON FUNCTION core.fn_email_change_request(text, bytea), core.sp_email_change_confirm(bytea), core.fn_email_change_mine() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_email_change_request(text, bytea), core.sp_email_change_confirm(bytea), core.fn_email_change_mine() TO meesam_app;

COMMIT;

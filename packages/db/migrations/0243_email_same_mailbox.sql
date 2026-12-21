-- 0243: two addresses that one mail provider delivers to the same mailbox are one address for Meesam
-- (Founder ruling 21 Dec 2026: "B", for Gmail only; found while he tried the e-mail change of 0240 on staging:
-- one login held name.surname@gmail.com and another namesurname@gmail.com, and Gmail delivered both to one mailbox).
--   1. Which providers ignore dots before the "@" is data (core.email_dotless_domain): gmail.com, and googlemail.com,
--      which is the same service under its older name. Nothing else is folded: not a "+tag", not another provider.
--   2. core.fn_email_key gives the address Meesam compares by. Addresses are still stored and shown as typed.
--   3. A live login cannot take an address whose key another live login already has: a trigger on core.app_user
--      refuses it the way an equal address is refused (unique_violation), at sign-up, at an invitation and anywhere
--      else; the e-mail change of 0240 stays quiet about it, as for an equal address.
--   4. Logins that already differ only by dots are left as they are; the rule applies from now on.
BEGIN;

CREATE TABLE core.email_dotless_domain (
  domain citext PRIMARY KEY,
  note   text NOT NULL
);
COMMENT ON TABLE core.email_dotless_domain IS 'mail providers that ignore dots before the "@": two such addresses are one for Meesam (0243)';
INSERT INTO core.email_dotless_domain (domain, note) VALUES
  ('gmail.com', 'Founder ruling 21 Dec 2026: "B", Gmail only'),
  ('googlemail.com', 'Gmail under its older name');
REVOKE ALL ON core.email_dotless_domain FROM PUBLIC;

CREATE FUNCTION core.fn_email_key(p_email text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
  SELECT CASE
    WHEN v !~ '^[^@]+@[^@]+$' THEN v
    WHEN EXISTS (SELECT 1 FROM core.email_dotless_domain d WHERE d.domain = split_part(v, '@', 2)::citext)
      THEN replace(split_part(v, '@', 1), '.', '') || '@' || split_part(v, '@', 2)
    ELSE v END
  FROM (SELECT lower(btrim(COALESCE(p_email, ''))) AS v) s
$$;

CREATE FUNCTION core.trg_app_user_email_key() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
BEGIN
  IF NEW.status = 'removed' THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NEW.email IS NOT DISTINCT FROM OLD.email AND OLD.status <> 'removed' THEN RETURN NEW; END IF;
  IF EXISTS (SELECT 1 FROM core.app_user x
              WHERE x.id <> NEW.id AND x.status <> 'removed'
                AND split_part(lower(x.email::text), '@', 2) = split_part(lower(NEW.email::text), '@', 2)
                AND core.fn_email_key(x.email::text) = core.fn_email_key(NEW.email::text)) THEN
    RAISE EXCEPTION 'email already registered' USING ERRCODE = 'unique_violation';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER app_user_email_key BEFORE INSERT OR UPDATE OF email, status ON core.app_user
  FOR EACH ROW EXECUTE FUNCTION core.trg_app_user_email_key();

-- The e-mail change of 0240: the same quiet answer for an address that is another login's by its key.
CREATE OR REPLACE FUNCTION core.fn_email_change_request(p_email text, p_token_hash bytea) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE u core.app_user; v text := lower(btrim(COALESCE(p_email, '')));
BEGIN
  SELECT * INTO u FROM core.app_user WHERE id = platform.current_user_id() AND account_id = platform.current_account_id() AND status = 'active' FOR UPDATE;
  IF u.id IS NULL THEN RAISE EXCEPTION 'no signed-in user' USING ERRCODE = '42501'; END IF;
  IF v = '' OR v !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' OR length(v) > 254 THEN RAISE EXCEPTION 'not an e-mail address' USING ERRCODE = '22023'; END IF;
  IF v = lower(u.email::text) THEN RETURN 'same'; END IF;
  IF EXISTS (SELECT 1 FROM core.app_user x WHERE x.status <> 'removed' AND x.id <> u.id
                AND (x.email = v::citext OR core.fn_email_key(x.email::text) = core.fn_email_key(v))) THEN
    UPDATE core.app_user SET new_email = NULL, new_email_token_hash = NULL, new_email_expires_at = NULL WHERE id = u.id;
    RETURN 'quiet';
  END IF;
  UPDATE core.app_user SET new_email = v::citext, new_email_token_hash = p_token_hash, new_email_expires_at = now() + interval '24 hours' WHERE id = u.id;
  RETURN 'sent';
END $$;

CREATE OR REPLACE FUNCTION core.sp_email_change_confirm(p_token_hash bytea) RETURNS TABLE (old_email text, new_email text, name text, locale text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE u core.app_user;
BEGIN
  SELECT * INTO u FROM core.app_user x WHERE x.new_email_token_hash = p_token_hash AND x.new_email_expires_at >= now() AND x.new_email IS NOT NULL AND x.status = 'active' FOR UPDATE;
  IF u.id IS NULL THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM core.app_user x WHERE x.status <> 'removed' AND x.id <> u.id
                AND (x.email = u.new_email OR core.fn_email_key(x.email::text) = core.fn_email_key(u.new_email::text))) THEN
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

REVOKE EXECUTE ON FUNCTION core.fn_email_key(text), core.trg_app_user_email_key() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_email_key(text) TO meesam_app, meesam_staff;

COMMIT;

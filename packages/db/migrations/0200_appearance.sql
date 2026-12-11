-- 0200: the page background each login prefers (Founder, 11 Dec 2026: "option of changing the background colour for
-- the user to select either the current default or normal white"; per login, staff pages too).
-- 'default' is Meesam's own warm background; 'white' is a white page with light grey panels. Nothing else changes.
BEGIN;

ALTER TABLE core.app_user ADD COLUMN appearance text NOT NULL DEFAULT 'default' CHECK (appearance IN ('default', 'white'));

CREATE FUNCTION core.fn_appearance_mine() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT u.appearance FROM core.app_user u WHERE u.id = platform.current_user_id() AND u.account_id = platform.current_account_id()
$$;
REVOKE EXECUTE ON FUNCTION core.fn_appearance_mine() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_appearance_mine() TO meesam_app;

CREATE FUNCTION core.fn_appearance_set(p_appearance text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
BEGIN
  IF p_appearance NOT IN ('default', 'white') THEN RAISE EXCEPTION 'appearance is default or white' USING ERRCODE = '22023'; END IF;
  UPDATE core.app_user SET appearance = p_appearance WHERE id = platform.current_user_id() AND account_id = platform.current_account_id();
  IF NOT FOUND THEN RAISE EXCEPTION 'no signed-in user' USING ERRCODE = '42501'; END IF;
  RETURN p_appearance;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_appearance_set(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_appearance_set(text) TO meesam_app;

COMMIT;

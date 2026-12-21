-- 0237: an agency joins two clients of its own list that are one client (Founder ruling 21 Dec 2026, plan row 146:
-- "B. Yes", and "why not earlier?": built before the pilot). The trademarks filed under the first move under the
-- second, the first name is kept as a spelling of the second (core.client_alias, 0236) so that a later file that
-- names it files under the same client, and the first entry leaves the list (its row stays in the audit history).
-- The agency's own list only; nothing printed by a registry changes; nothing is joined by itself.
BEGIN;

CREATE FUNCTION core.fn_client_join(p_from uuid, p_into uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id(); f core.client%ROWTYPE; i core.client%ROWTYPE; n integer;
BEGIN
  IF v_account IS NULL OR NOT EXISTS (SELECT 1 FROM core.account a WHERE a.id = v_account AND a.kind = 'agency_office' AND NOT a.is_staff) THEN
    RAISE EXCEPTION 'only an agency office keeps a client list' USING ERRCODE = 'insufficient_privilege';
  END IF;
  SELECT * INTO f FROM core.client WHERE id = p_from AND account_id = v_account FOR UPDATE;
  SELECT * INTO i FROM core.client WHERE id = p_into AND account_id = v_account FOR UPDATE;
  IF f.id IS NULL OR i.id IS NULL THEN RAISE EXCEPTION 'both clients must be in this account''s list' USING ERRCODE = 'P0002'; END IF;
  IF f.id = i.id THEN RAISE EXCEPTION 'two different clients are required' USING ERRCODE = '22023'; END IF;
  UPDATE core.mark_family SET client_id = i.id WHERE client_id = f.id AND owner_account_id = v_account;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE core.client_alias SET client_id = i.id WHERE client_id = f.id AND account_id = v_account;
  DELETE FROM core.client_apart WHERE account_id = v_account AND key_a = least(f.name_key, i.name_key) AND key_b = greatest(f.name_key, i.name_key);
  DELETE FROM core.client WHERE id = f.id;
  INSERT INTO core.client_alias (account_id, name_key, name, client_id, created_by_user_id)
  VALUES (v_account, f.name_key, f.name, i.id, platform.current_user_id())
  ON CONFLICT (account_id, name_key) DO UPDATE SET client_id = EXCLUDED.client_id;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_client_join(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_client_join(uuid, uuid) TO meesam_app;

COMMIT;

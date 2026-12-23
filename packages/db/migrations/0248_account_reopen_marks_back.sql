-- 0248: a reopened account gets all its trademarks back (Founder's test of 23 Dec 2026: "Round 2 failed, the mark lost").
-- Seen on staging: an account with one trademark was closed and reopened, and came back with none. Its trademark's
-- number is on an active trademark of another account (a copy that was not active, which the number rule of 0111
-- allows to stay), and the reopening of 0247 left out every trademark whose number is active elsewhere, because that
-- rule refuses to "enter" such a number. A reopening enters nothing: it puts back what was there.
-- Now, as the Founder ruled on 22 Dec ("the reopened copy stays but cannot be activated"):
--   * every trademark the closing removed comes back;
--   * one that was active, and whose number another account activated while the account was closed, comes back as a
--     copy that is not active (two active trademarks never share a number); the staff are told how many;
--   * the number rule lets a removed trademark be put back unchanged; it still refuses a second live copy of one
--     number inside the same account.
-- The trademarks the first reopenings left out are put back here.
BEGIN;

CREATE OR REPLACE FUNCTION core.trg_record_number_rule() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v_owner uuid; v_back boolean := false;
BEGIN
  IF NEW.application_no IS NULL OR NEW.removed_at IS NOT NULL THEN RETURN NULL; END IF;
  IF TG_OP = 'UPDATE' AND NEW.registry_id = OLD.registry_id AND NEW.application_no IS NOT DISTINCT FROM OLD.application_no
     AND NEW.mark_family_id = OLD.mark_family_id THEN
    IF OLD.removed_at IS NULL THEN RETURN NULL; END IF;
    v_back := true;   -- a removed trademark put back unchanged (0248): it enters no number
  END IF;
  -- one writer at a time for one number at one registry
  PERFORM pg_advisory_xact_lock(hashtextextended('record_number:' || NEW.registry_id::text || ':' || NEW.application_no, 0));
  IF NOT v_back AND NEW.activated_at IS NULL AND EXISTS (SELECT 1 FROM core.record o WHERE o.registry_id = NEW.registry_id AND o.application_no = NEW.application_no
                                             AND o.id <> NEW.id AND o.removed_at IS NULL AND o.activated_at IS NOT NULL) THEN
    RAISE EXCEPTION 'this number is on an active trademark in Meesam' USING ERRCODE = 'unique_violation', CONSTRAINT = 'record_number_active';
  END IF;
  v_owner := core.fn_family_owner(NEW.mark_family_id);
  IF EXISTS (SELECT 1 FROM core.record o JOIN core.mark_family f ON f.id = o.mark_family_id
              WHERE o.registry_id = NEW.registry_id AND o.application_no = NEW.application_no AND o.id <> NEW.id AND o.removed_at IS NULL
                AND f.owner_account_id = v_owner) THEN
    RAISE EXCEPTION 'this number is already in this account' USING ERRCODE = 'unique_violation', CONSTRAINT = 'record_number_account';
  END IF;
  RETURN NULL;
END $$;

-- Puts back the trademarks one closing removed. Returns how many came back as a copy that is not active because
-- their number is now on an active trademark of another account. Not granted: used by the reopening and below.
CREATE FUNCTION core.fn_account_marks_back(p_closing_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE r record; v_taken boolean; v_n integer := 0;
BEGIN
  FOR r IN SELECT x.id, x.registry_id, x.application_no, x.activated_at
             FROM platform.account_closing c, jsonb_array_elements_text(c.undo -> 'records') e JOIN core.record x ON x.id = e::uuid
            WHERE c.id = p_closing_id AND x.removed_at IS NOT NULL LOOP
    v_taken := r.application_no IS NOT NULL AND r.activated_at IS NOT NULL
               AND EXISTS (SELECT 1 FROM core.record o WHERE o.registry_id = r.registry_id AND o.application_no = r.application_no
                              AND o.id <> r.id AND o.removed_at IS NULL AND o.activated_at IS NOT NULL);
    IF v_taken THEN
      v_n := v_n + 1;
      UPDATE core.record SET removed_at = NULL, removed_by_user_id = NULL, removed_by_account_id = NULL,
             activated_at = NULL, activation_requested_at = NULL, activation_requested_by = NULL WHERE id = r.id;
    ELSE
      UPDATE core.record SET removed_at = NULL, removed_by_user_id = NULL, removed_by_account_id = NULL WHERE id = r.id;
    END IF;
  END LOOP;
  RETURN v_n;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_account_marks_back(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION platform.fn_staff_account_reopen(p_account_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); c platform.account_closing; u record; v_out integer := 0;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO c FROM platform.account_closing WHERE account_id = p_account_id AND reopened_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'this account is not closed' USING ERRCODE = 'P0002'; END IF;
  IF c.closed_at < now() - make_interval(days => (SELECT reopen_days FROM platform.account_close_rule)) THEN
    RAISE EXCEPTION 'too late to reopen' USING ERRCODE = '22023';
  END IF;
  -- an address another login took meanwhile cannot come back
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(c.undo -> 'users') e JOIN core.app_user mine ON mine.id = (e ->> 'id')::uuid
              JOIN core.app_user o ON o.id <> mine.id AND o.status <> 'removed'
                   AND (o.email = mine.email OR core.fn_email_key(o.email::text) = core.fn_email_key(mine.email::text))) THEN
    RAISE EXCEPTION 'an address of this account now has another login' USING ERRCODE = 'unique_violation';
  END IF;
  UPDATE core.account SET removed_at = NULL, removed_reason = NULL WHERE id = p_account_id;
  FOR u IN SELECT (e ->> 'id')::uuid AS id, e ->> 'status' AS status FROM jsonb_array_elements(c.undo -> 'users') e LOOP
    UPDATE core.app_user SET status = u.status::core.user_status WHERE id = u.id AND status = 'removed';
  END LOOP;
  v_out := core.fn_account_marks_back(c.id);
  UPDATE platform.account_closing SET reopened_at = now(), reopened_by_user_id = v_me, left_out = v_out WHERE id = c.id;
  RETURN v_out;
END $$;
COMMENT ON COLUMN platform.account_closing.left_out IS 'how many trademarks came back as a copy that is not active, their number being active in another account by then (0248; under 0247 they stayed out)';

-- the trademarks the first reopenings left out come back now
DO $$ DECLARE c record; BEGIN
  FOR c IN SELECT id FROM platform.account_closing WHERE reopened_at IS NOT NULL AND COALESCE(left_out, 0) > 0 LOOP
    UPDATE platform.account_closing SET left_out = core.fn_account_marks_back(c.id) WHERE id = c.id;
  END LOOP;
END $$;

COMMIT;

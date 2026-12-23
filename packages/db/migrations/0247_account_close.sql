-- 0247: closing an account (Founder rulings 22 Dec 2026: "A" on plan row 129, then "I think option C", then
-- "A. Yes, at once").
-- Until now no confirmed account could be closed by anyone. Ruled:
--   * a closed account leaves every page: its logins stop working and their addresses are free again; its
--     trademarks stop being watched and reminded and leave every page; the rows and the audit history are kept;
--   * the number of an activated trademark of a closed account is free again at once;
--   * a System Administrator may close an account, with a written reason, and may reopen it within 30 days;
--     staff still see accounts only, never an account's trademarks;
--   * (the account's own administrator closing it after an e-mail confirmation: the next migration.)
-- How: the same marks Meesam already uses. An account is marked removed (0201), its logins removed (0012), its
-- live trademarks removed (0110), its open appointments ended (which takes their trademarks off them, 0246), and
-- the other party of each appointment gets the notice it gets today when an appointment ends. What the closing
-- changed is kept in platform.account_closing so that a reopening puts back exactly that and nothing else.
-- Narrowest reading where the ruling is silent:
--   * a reopening does not bring appointments back: the two parties appoint each other again;
--   * RULING NEEDED: a trademark whose number another account activated meanwhile stays out on reopening. The
--     ruling says the reopened copy "stays but cannot be activated"; the number rule (0111) refuses to put back a
--     trademark whose number is on an active trademark, so it is left out and counted for the staff.
BEGIN;

CREATE TABLE platform.account_close_rule (
  one          boolean PRIMARY KEY DEFAULT true CHECK (one),
  reopen_days  integer NOT NULL DEFAULT 30 CHECK (reopen_days BETWEEN 1 AND 365)
);
INSERT INTO platform.account_close_rule DEFAULT VALUES;
COMMENT ON TABLE platform.account_close_rule IS 'how long a closed account can be reopened by staff (0247); configuration, not a literal';
REVOKE ALL ON platform.account_close_rule FROM PUBLIC;

CREATE TABLE platform.account_closing (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id           uuid NOT NULL REFERENCES core.account (id),
  closed_at            timestamptz NOT NULL DEFAULT now(),
  closed_by            text NOT NULL CHECK (closed_by IN ('staff', 'administrator')),
  closed_by_user_id    uuid NULL REFERENCES core.app_user (id),
  reason               text NULL,
  undo                 jsonb NOT NULL,
  reopened_at          timestamptz NULL,
  reopened_by_user_id  uuid NULL REFERENCES core.app_user (id),
  left_out             integer NULL
);
CREATE UNIQUE INDEX account_closing_one_open ON platform.account_closing (account_id) WHERE reopened_at IS NULL;
COMMENT ON TABLE platform.account_closing IS 'each closing of an account: who, why, and what it changed (logins, trademarks, appointments), so that a reopening puts back exactly that (0247)';
ALTER TABLE platform.account_closing ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON platform.account_closing FROM PUBLIC;

-- The closing itself. Not granted to any role: reached through the functions below.
CREATE FUNCTION core.fn_account_close(p_account_id uuid, p_by text, p_user_id uuid, p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v_acc core.account; v_users jsonb; v_records jsonb; v_apps jsonb; v_id uuid; a record;
BEGIN
  SELECT * INTO v_acc FROM core.account WHERE id = p_account_id FOR UPDATE;
  IF NOT FOUND OR v_acc.is_staff OR v_acc.removed_at IS NOT NULL THEN RAISE EXCEPTION 'no such open account' USING ERRCODE = 'P0002'; END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object('id', u.id, 'status', u.status)), '[]'::jsonb) INTO v_users
    FROM core.app_user u WHERE u.account_id = p_account_id AND u.status <> 'removed';
  SELECT COALESCE(jsonb_agg(r.id), '[]'::jsonb) INTO v_records
    FROM core.record r JOIN core.mark_family f ON f.id = r.mark_family_id WHERE f.owner_account_id = p_account_id AND r.removed_at IS NULL;
  SELECT COALESCE(jsonb_agg(x.id), '[]'::jsonb) INTO v_apps
    FROM core.appointment x WHERE p_account_id IN (x.owner_account_id, x.agency_account_id) AND x.status IN ('requested', 'accepted');

  -- its appointments end; the other party is told as it is told today when an appointment ends
  FOR a IN SELECT x.id, x.owner_account_id, x.agency_account_id FROM core.appointment x
            WHERE p_account_id IN (x.owner_account_id, x.agency_account_id) AND x.status IN ('requested', 'accepted') LOOP
    UPDATE core.appointment SET status = 'ended', ended_at = now(),
           ended_by = CASE WHEN a.owner_account_id = p_account_id THEN 'owner' ELSE 'agency' END::core.party_side
     WHERE id = a.id;
    INSERT INTO platform.notification (account_id, channel, kind, payload)
    VALUES (CASE WHEN a.owner_account_id = p_account_id THEN a.agency_account_id ELSE a.owner_account_id END, 'in_app', 'appointment_ended',
            jsonb_build_object('appointment_id', a.id, 'by', CASE WHEN a.owner_account_id = p_account_id THEN 'owner' ELSE 'agency' END, 'account_closed', true));
  END LOOP;

  -- its own trademarks leave every page; an activated one frees its number at once
  UPDATE core.record r SET removed_at = now(), removed_by_user_id = p_user_id, removed_by_account_id = p_account_id
    FROM core.mark_family f WHERE f.id = r.mark_family_id AND f.owner_account_id = p_account_id AND r.removed_at IS NULL;

  -- its logins stop working and their addresses are free again
  UPDATE core.app_user SET status = 'removed' WHERE account_id = p_account_id AND status <> 'removed';

  UPDATE core.account SET removed_at = now(), removed_reason = CASE p_by WHEN 'staff' THEN 'closed by Meesam''s staff' ELSE 'closed by its administrator' END
   WHERE id = p_account_id;

  INSERT INTO platform.account_closing (account_id, closed_by, closed_by_user_id, reason, undo)
  VALUES (p_account_id, p_by, p_user_id, NULLIF(btrim(COALESCE(p_reason, '')), ''),
          jsonb_build_object('users', v_users, 'records', v_records, 'appointments', v_apps))
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_account_close(uuid, text, uuid, text) FROM PUBLIC;

-- A System Administrator closes an account, with a written reason.
CREATE FUNCTION platform.fn_staff_account_close(p_account_id uuid, p_reason text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id();
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF length(btrim(COALESCE(p_reason, ''))) < 5 THEN RAISE EXCEPTION 'a reason is needed' USING ERRCODE = '22023'; END IF;
  RETURN core.fn_account_close(p_account_id, 'staff', v_me, left(btrim(p_reason), 500));
END $$;
REVOKE EXECUTE ON FUNCTION platform.fn_staff_account_close(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_staff_account_close(uuid, text) TO meesam_staff, meesam_admin;

-- A System Administrator reopens a closed account within the days of the rule. Returns how many of its trademarks
-- stayed out because their number is now on an active trademark of another account.
CREATE FUNCTION platform.fn_staff_account_reopen(p_account_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); c platform.account_closing; u record; r record; v_out integer := 0;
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
  FOR r IN SELECT x.id, x.registry_id, x.application_no FROM jsonb_array_elements_text(c.undo -> 'records') e JOIN core.record x ON x.id = e::uuid WHERE x.removed_at IS NOT NULL LOOP
    IF r.application_no IS NOT NULL AND EXISTS (SELECT 1 FROM core.record o WHERE o.registry_id = r.registry_id AND o.application_no = r.application_no
                                                   AND o.id <> r.id AND o.removed_at IS NULL AND o.activated_at IS NOT NULL) THEN
      v_out := v_out + 1;
    ELSE
      UPDATE core.record SET removed_at = NULL, removed_by_user_id = NULL, removed_by_account_id = NULL WHERE id = r.id;
    END IF;
  END LOOP;
  UPDATE platform.account_closing SET reopened_at = now(), reopened_by_user_id = v_me, left_out = v_out WHERE id = c.id;
  RETURN v_out;
END $$;
REVOKE EXECUTE ON FUNCTION platform.fn_staff_account_reopen(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_staff_account_reopen(uuid) TO meesam_staff, meesam_admin;

-- What System Admin shows: the accounts closed and still inside the days of the rule. Names and counts only.
CREATE FUNCTION platform.fn_staff_accounts_closed()
RETURNS TABLE (account_id uuid, name jsonb, kind text, closed_at timestamptz, closed_by text, by_name text, reason text, marks integer, reopen_until timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT c.account_id, a.name, a.kind::text, c.closed_at, c.closed_by, u.name, c.reason, jsonb_array_length(c.undo -> 'records'),
         c.closed_at + make_interval(days => (SELECT reopen_days FROM platform.account_close_rule))
    FROM platform.account_closing c JOIN core.account a ON a.id = c.account_id LEFT JOIN core.app_user u ON u.id = c.closed_by_user_id
   WHERE c.reopened_at IS NULL AND c.closed_at > now() - make_interval(days => (SELECT reopen_days FROM platform.account_close_rule))
   ORDER BY c.closed_at DESC;
END $$;
REVOKE EXECUTE ON FUNCTION platform.fn_staff_accounts_closed() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_staff_accounts_closed() TO meesam_staff, meesam_admin;

COMMIT;

-- 0211: the calendar rearranged (Founder, 13 Dec 2026: "I think we should rearrange the calendar feature, it's
-- critical for the reminders"; "Yes I do. And the feed carry the reminder dates as well").
-- 1. Each login keeps the calendar it uses (`core.app_user.calendar_kind`), chosen once on Account Settings; every
--    "add to calendar" in Meesam then follows it.
-- 2. The feed carries Meesam's reminder dates beside the registry's dates (families statutory and reminder; still only
--    open dates of active trademarks the reader may see).
-- 3. `core.fn_calendar_mine()` tells the pages whether the feed is on, when the calendar last read it and which
--    calendar the login chose. Meesam knows nothing else about the calendar.
BEGIN;

ALTER TABLE core.app_user ADD COLUMN calendar_kind text
  CONSTRAINT app_user_calendar_kind_ck CHECK (calendar_kind IN ('google', 'apple', 'outlook_com', 'office365', 'other'));

CREATE FUNCTION core.fn_calendar_kind_set(p_kind text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
BEGIN
  IF p_kind IS NOT NULL AND p_kind NOT IN ('google', 'apple', 'outlook_com', 'office365', 'other') THEN
    RAISE EXCEPTION 'unknown calendar' USING ERRCODE = '22023';
  END IF;
  UPDATE core.app_user SET calendar_kind = p_kind
   WHERE id = platform.current_user_id() AND account_id = platform.current_account_id() AND status = 'active';
  IF NOT FOUND THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
END $$;

CREATE FUNCTION core.fn_calendar_mine(OUT kind text, OUT created_at timestamptz, OUT last_read_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT u.calendar_kind, f.created_at, f.last_read_at
    FROM core.app_user u LEFT JOIN core.calendar_feed f ON f.user_id = u.id
   WHERE u.id = platform.current_user_id() AND u.account_id = platform.current_account_id()
$$;

CREATE OR REPLACE FUNCTION core.fn_calendar_events(p_token_hash bytea)
RETURNS TABLE (locale text, account_id uuid, timer_id uuid, record_id uuid, timer_type text, due_date date, timezone text,
               mark_text jsonb, number text, registry_code text, updated_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, registry, public, pg_temp AS $$
DECLARE u core.app_user;
BEGIN
  SELECT au.* INTO u FROM core.calendar_feed f JOIN core.app_user au ON au.id = f.user_id JOIN core.account a ON a.id = au.account_id
   WHERE f.token_hash = p_token_hash AND au.status = 'active' AND au.role <> 'viewer' AND a.verified_at IS NOT NULL;
  IF u.id IS NULL THEN RETURN; END IF;
  UPDATE core.calendar_feed f SET last_read_at = now() WHERE f.user_id = u.id;
  -- a first row with no date carries the reader's language even when there is nothing to show
  RETURN QUERY SELECT u.locale, u.account_id, NULL::uuid, NULL::uuid, NULL::text, NULL::date, NULL::text, NULL::jsonb, NULL::text, NULL::text, NULL::timestamptz;
  RETURN QUERY
    SELECT u.locale, u.account_id, t.id, t.record_id, t.timer_type, t.due_date, COALESCE(p.rules -> 'calendar' ->> 'timezone', 'UTC'),
           r.mark_text, COALESCE(r.registration_no, r.application_no), g.code::text, t.updated_at
      FROM core.timer t
      JOIN core.record r ON r.id = t.record_id AND NOT r.terminal AND r.activated_at IS NOT NULL   -- 0104
      JOIN registry.registry g ON g.id = r.registry_id
      LEFT JOIN registry.registry_profile p ON p.registry_id = r.registry_id
     WHERE t.state = 'open' AND t.due_date IS NOT NULL AND t.family IN ('statutory', 'reminder')   -- 0211: reminders too
       AND core.fn_can_access(t.record_id, u.account_id)
     ORDER BY t.due_date;
END $$;

REVOKE EXECUTE ON FUNCTION core.fn_calendar_kind_set(text), core.fn_calendar_mine() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_calendar_kind_set(text), core.fn_calendar_mine() TO meesam_app;

COMMIT;

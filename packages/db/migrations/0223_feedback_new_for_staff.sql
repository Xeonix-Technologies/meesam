-- 0223: System Admin, Feedback: each System Administrator is told how many messages arrived since he or she last opened
-- the page (Founder, 17 Dec 2026, scenario 9 step 2: "how many unviewed feedback messages should be there").
-- Kept per login: one administrator reading the page does not hide a message from another.
-- RULING NEEDED: per login (as built, the narrowest reading) or one shared "read" mark for all administrators?
BEGIN;

CREATE TABLE platform.feedback_seen (
  user_id uuid PRIMARY KEY REFERENCES core.app_user(id),
  seen_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE platform.feedback_seen ENABLE ROW LEVEL SECURITY;     -- no policy: reached only through the two functions below
COMMENT ON TABLE platform.feedback_seen IS 'when each System Administrator last opened System Admin, Feedback (0223)';

-- How many messages are newer than the login's last visit (all of them before a first visit).
CREATE FUNCTION platform.fn_feedback_new_count(p_user_id uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
  SELECT count(*)::int FROM platform.feedback f
   WHERE f.created_at > COALESCE((SELECT s.seen_at FROM platform.feedback_seen s WHERE s.user_id = p_user_id), '-infinity'::timestamptz)
$$;

-- Opening the page: gives the time of the visit before this one (NULL at a first visit) and records this one.
CREATE FUNCTION platform.fn_feedback_seen(p_user_id uuid) RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_before timestamptz;
BEGIN
  SELECT s.seen_at INTO v_before FROM platform.feedback_seen s WHERE s.user_id = p_user_id;
  INSERT INTO platform.feedback_seen (user_id, seen_at) VALUES (p_user_id, now())
    ON CONFLICT (user_id) DO UPDATE SET seen_at = now();
  RETURN v_before;
END $$;

REVOKE EXECUTE ON FUNCTION platform.fn_feedback_new_count(uuid), platform.fn_feedback_seen(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_feedback_new_count(uuid), platform.fn_feedback_seen(uuid) TO meesam_staff, meesam_admin;

COMMIT;

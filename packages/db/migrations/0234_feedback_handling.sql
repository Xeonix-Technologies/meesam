-- 0234: System Admin, Feedback: each message is managed (Founder, 17 Dec 2026: "manage it by best practice"; his word
-- on the proposal, 20 Dec 2026: "agreed"). A message has a state (new, being handled, done), a kind staff give it
-- (fault, wish, question, praise), the administrator who took it, and a private staff note. The writer is told nothing
-- more than the acknowledgement of 17 Dec: never an individual reply.
-- Kept in a table of its own, not on platform.feedback: an account may read and change its own feedback rows (0001),
-- and the staff's note and state are not the account's to see or set.
BEGIN;

CREATE TABLE platform.feedback_handling (
  feedback_id     uuid PRIMARY KEY REFERENCES platform.feedback(id) ON DELETE CASCADE,
  state           text NOT NULL DEFAULT 'new' CHECK (state IN ('new', 'handling', 'done')),
  sort            text NULL CHECK (sort IN ('fault', 'wish', 'question', 'praise')),
  handler_user_id uuid NULL REFERENCES core.app_user(id),
  staff_note      text NULL CHECK (staff_note IS NULL OR char_length(staff_note) <= 2000),
  changed_at      timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE platform.feedback_handling ENABLE ROW LEVEL SECURITY;
CREATE POLICY feedback_handling_staff_read ON platform.feedback_handling FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON platform.feedback_handling TO meesam_staff, meesam_admin;
COMMENT ON TABLE platform.feedback_handling IS 'how staff handle a feedback or contact message: state, kind, handler, private note (0234); a message with no row is new';

-- A System Administrator sets a message's state, kind and note. Taking a message out of "new" records who did.
CREATE FUNCTION platform.fn_feedback_handle(p_feedback_id uuid, p_state text, p_sort text, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_sort text := NULLIF(btrim(COALESCE(p_sort, '')), ''); v_note text := NULLIF(btrim(left(COALESCE(p_note, ''), 2000)), '');
BEGIN
  IF v_me IS NULL OR NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_state IS NULL OR p_state NOT IN ('new', 'handling', 'done') THEN RAISE EXCEPTION 'unknown state' USING ERRCODE = '22023'; END IF;
  IF v_sort IS NOT NULL AND v_sort NOT IN ('fault', 'wish', 'question', 'praise') THEN RAISE EXCEPTION 'unknown kind' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM platform.feedback f WHERE f.id = p_feedback_id) THEN RAISE EXCEPTION 'no such message' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO platform.feedback_handling (feedback_id, state, sort, handler_user_id, staff_note, changed_at)
    VALUES (p_feedback_id, p_state, v_sort, CASE WHEN p_state = 'new' THEN NULL ELSE v_me END, v_note, now())
    ON CONFLICT (feedback_id) DO UPDATE
      SET state = EXCLUDED.state, sort = EXCLUDED.sort, staff_note = EXCLUDED.staff_note, changed_at = now(),
          -- the one who took it stays its handler while it is being handled or done; back to "new" frees it
          handler_user_id = CASE WHEN EXCLUDED.state = 'new' THEN NULL ELSE COALESCE(platform.feedback_handling.handler_user_id, v_me) END;
END $$;
REVOKE EXECUTE ON FUNCTION platform.fn_feedback_handle(uuid, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_feedback_handle(uuid, text, text, text) TO meesam_staff, meesam_admin;

COMMIT;

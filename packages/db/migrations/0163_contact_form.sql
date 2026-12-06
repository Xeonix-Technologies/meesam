-- 0163 — The public Contact form (Founder ruling 6 Dec 2026, option (a): "Contact" opens Meesam's own form, not an
-- e-mail program; signed-out visitors no longer meet a sign-in page behind "Feedback"). A visitor leaves a name, an
-- e-mail address, a topic (technical, payment, something else; human support covers technical and payment only,
-- rule 11) and a message. It is kept beside signed-in feedback in platform.feedback, read by staff only in System
-- Admin → Feedback. Written through one closed function; the web limits how often (platform.fn_rate_hit).
BEGIN;

ALTER TABLE platform.feedback
  ADD COLUMN kind          text NOT NULL DEFAULT 'feedback' CHECK (kind IN ('feedback', 'contact')),
  ADD COLUMN topic         text NULL CHECK (topic IS NULL OR topic IN ('technical', 'payment', 'other')),
  ADD COLUMN contact_name  text NULL,
  ADD COLUMN contact_email text NULL,
  ADD CONSTRAINT feedback_contact_whole CHECK (kind <> 'contact' OR (topic IS NOT NULL AND contact_name IS NOT NULL AND contact_email IS NOT NULL));

CREATE FUNCTION platform.fn_contact_add(p_name text, p_email text, p_topic text, p_body text, p_locale text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v uuid; n text := btrim(COALESCE(p_name, '')); e text := lower(btrim(COALESCE(p_email, ''))); b text := btrim(COALESCE(p_body, ''));
BEGIN
  IF char_length(n) < 2 OR char_length(n) > 120 THEN RAISE EXCEPTION 'a name of 2 to 120 characters is needed' USING ERRCODE = '22023'; END IF;
  IF char_length(e) > 254 OR e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN RAISE EXCEPTION 'a valid e-mail address is needed' USING ERRCODE = '22023'; END IF;
  IF p_topic IS NULL OR p_topic NOT IN ('technical', 'payment', 'other') THEN RAISE EXCEPTION 'unknown topic' USING ERRCODE = '22023'; END IF;
  IF char_length(b) < 5 OR char_length(b) > 4000 THEN RAISE EXCEPTION 'the message is between 5 and 4000 characters' USING ERRCODE = '22023'; END IF;
  INSERT INTO platform.feedback (kind, topic, contact_name, contact_email, body, locale, account_id, user_id)
  VALUES ('contact', p_topic, n, e, b, NULLIF(left(COALESCE(p_locale, ''), 5), ''),
          platform.current_account_id(), platform.current_user_id())
  RETURNING id INTO v;
  RETURN v;
END $$;
REVOKE EXECUTE ON FUNCTION platform.fn_contact_add(text, text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_contact_add(text, text, text, text, text) TO meesam_app;

COMMIT;

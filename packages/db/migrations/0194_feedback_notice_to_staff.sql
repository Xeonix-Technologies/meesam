-- 0194: whom to tell when a Contact message or a feedback note arrives (Founder, 11 Dec 2026: "build both"): the
-- Contact form sent no e-mail to anyone, so a message waited until someone opened System Admin → Feedback. Now the
-- visitor gets an acknowledgement and Meesam's System Administrators get a notice that a message arrived (the topic
-- and a link to Feedback; never the visitor's name, address or message, which stay in Meesam).
-- This function gives the web app the System Administrators to tell. It answers only while a message of the last two
-- minutes stands, so it is no way to read the staff's addresses at other times.
BEGIN;

CREATE FUNCTION platform.fn_feedback_notify_list() RETURNS TABLE (email text, name text, locale text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
  SELECT u.email::text, u.name, u.locale
    FROM core.app_user u JOIN core.account a ON a.id = u.account_id AND a.is_staff
   WHERE u.status = 'active'
     AND EXISTS (SELECT 1 FROM platform.staff_role s WHERE s.user_id = u.id AND s.role = 'system_admin')
     AND EXISTS (SELECT 1 FROM platform.feedback f WHERE f.created_at > now() - interval '2 minutes')
$$;
REVOKE EXECUTE ON FUNCTION platform.fn_feedback_notify_list() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_feedback_notify_list() TO meesam_app;

COMMIT;

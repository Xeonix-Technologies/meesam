-- 0215 (Founder, 14 Dec 2026, scenario 7 step 1: "agency account is created, but no email to staff to activate it"):
-- an agency office that has confirmed its e-mail waits for Meesam's staff under Account verification, and nobody was
-- told: it waited until someone opened System Admin. Meesam's System Administrators are now told by e-mail that an
-- account waits (its kind and a link to System Admin; the account's details stay in Meesam).
-- This function gives the web app the System Administrators to tell. It answers only for a login whose confirmation
-- link was used in the last five minutes and whose account waits for review, so it is no way to read the staff's
-- addresses at other times.
BEGIN;

CREATE FUNCTION platform.fn_review_notify_list(p_user_id uuid) RETURNS TABLE (email text, name text, locale text, account_kind text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
  SELECT u.email::text, u.name, u.locale::text, w.kind::text
    FROM core.app_user u JOIN core.account a ON a.id = u.account_id AND a.is_staff
   CROSS JOIN (SELECT acc.kind FROM core.app_user nu JOIN core.account acc ON acc.id = nu.account_id
                WHERE nu.id = p_user_id AND acc.verification_status = 'pending_review' AND acc.verified_at IS NULL AND NOT acc.is_staff
                  AND EXISTS (SELECT 1 FROM core.verification_token t WHERE t.user_id = nu.id AND t.purpose = 'email_verify'
                                AND t.used_at > now() - interval '5 minutes')) w
   WHERE u.status = 'active'
     AND EXISTS (SELECT 1 FROM platform.staff_role s WHERE s.user_id = u.id AND s.role = 'system_admin')
$$;
REVOKE EXECUTE ON FUNCTION platform.fn_review_notify_list(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_review_notify_list(uuid) TO meesam_app;

COMMIT;

-- 0195: whose link is this? (Founder's test of 11 Dec 2026, scenario 2 step 8: a password-reset link for account B
-- opened in a browser signed in as account A showed the reset form, changed B's password and then opened A.)
-- core.fn_token_user tells the web app which login a link that is still good belongs to, without using it up, so the
-- reset page can say "This link is for another account" before anything is changed. It answers only for a link
-- that is unused and in date; its caller already holds the link itself.
BEGIN;

CREATE FUNCTION core.fn_token_user(p_token_hash bytea, p_purpose core.token_purpose) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
  SELECT t.user_id FROM core.verification_token t
   WHERE t.token_hash = p_token_hash AND t.purpose = p_purpose AND t.used_at IS NULL AND t.expires_at >= now()
$$;
REVOKE EXECUTE ON FUNCTION core.fn_token_user(bytea, core.token_purpose) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_token_user(bytea, core.token_purpose) TO meesam_app;

COMMIT;

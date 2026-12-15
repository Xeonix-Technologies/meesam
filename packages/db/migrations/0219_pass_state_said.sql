-- 0219 (Founder, 15 Dec 2026, scenario 7 step 12a: he opened the link of a pass he had declined and read "This pass is
-- not valid, has already been used or has expired", one sentence for three different cases).
-- The pass page now says which case it is. The holder of a code learns only what became of that one pass.
BEGIN;

CREATE FUNCTION core.fn_pass_state(p_code text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT CASE WHEN p.declined_at IS NOT NULL THEN 'declined'
              WHEN p.redeemed_at IS NOT NULL THEN 'used'
              WHEN p.expires_at <= now() THEN 'ended'
              ELSE 'live' END
    FROM core.owner_pass p WHERE p.token_hash = digest(core.fn_pass_normalise(p_code), 'sha256')
$$;
REVOKE EXECUTE ON FUNCTION core.fn_pass_state(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_pass_state(text) TO meesam_app;

COMMIT;

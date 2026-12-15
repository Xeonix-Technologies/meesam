-- 0218 (Founder, 15 Dec 2026, scenario 7 step 12: "How meesam can minimize the mistakes"; ruled "All 1-3", and for 1:
-- "a way to know the name of the account holder and link it to the email if he is a client with the agency").
-- An owner pass sent to the wrong address hands a trademark to the wrong account. Three guards:
--   1. Before issuing, the agency is told whose address it typed, but only when that address is a login of an owner
--      account the agency already acts for (an accepted appointment that has not ended). For any other address Meesam
--      says nothing about it: an agency must not learn from this who has an account.
--   2. The pass page shows the owner as the trademark's certificate names it, so the person who opens the pass can see
--      whether the trademark is theirs.
--   3. The person who opens the pass can say "This is not my trademark": the pass stops working at once and the
--      agency's administrators and agents are told.
BEGIN;

ALTER TABLE core.owner_pass ADD COLUMN declined_at timestamptz NULL;
COMMENT ON COLUMN core.owner_pass.declined_at IS 'the person who opened the pass said the trademark is not theirs (0218); the pass no longer works';

-- 1. Whose address this is, for an agency about to issue a pass: only one of its own clients, else nothing.
CREATE FUNCTION core.fn_pass_client_of_mine(p_email citext, OUT account_name jsonb, OUT user_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT a.name, u.name
    FROM core.app_user u JOIN core.account a ON a.id = u.account_id
   WHERE u.email = btrim(p_email::text)::citext AND u.status = 'active'
     AND a.kind IN ('owner_individual', 'owner_company') AND a.removed_at IS NULL
     AND EXISTS (SELECT 1 FROM core.account me WHERE me.id = platform.current_account_id() AND me.kind = 'agency_office' AND me.verified_at IS NOT NULL)
     AND EXISTS (SELECT 1 FROM core.appointment ap
                  WHERE ap.owner_account_id = a.id AND ap.agency_account_id = platform.current_account_id()
                    AND ap.status = 'accepted' AND ap.ended_at IS NULL)
   LIMIT 1
$$;
REVOKE EXECUTE ON FUNCTION core.fn_pass_client_of_mine(citext) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_pass_client_of_mine(citext) TO meesam_app;

-- 2. The owner as the certificate of the pass's trademark names it (the latest reading that made a name out).
CREATE FUNCTION core.fn_pass_owner_named(p_code text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT k.owner_name
    FROM core.owner_pass p JOIN core.certificate_reading k ON k.record_id = p.record_id
   WHERE p.token_hash = digest(core.fn_pass_normalise(p_code), 'sha256') AND p.redeemed_at IS NULL AND p.expires_at > now()
     AND NULLIF(btrim(k.owner_name), '') IS NOT NULL
   ORDER BY k.read_at DESC LIMIT 1
$$;
REVOKE EXECUTE ON FUNCTION core.fn_pass_owner_named(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_pass_owner_named(text) TO meesam_app;

-- 3. "This is not my trademark": the pass stops working; returns the agency's people to tell by e-mail.
CREATE FUNCTION core.fn_pass_decline(p_code text)
RETURNS TABLE (email text, name text, locale text, account_id uuid, record_id uuid, mark_text jsonb, number text, registry_code text, sent_to text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, registry, public, pg_temp AS $$
#variable_conflict use_column
DECLARE p core.owner_pass;
BEGIN
  SELECT op.* INTO p FROM core.owner_pass op WHERE op.token_hash = digest(core.fn_pass_normalise(p_code), 'sha256') FOR UPDATE;
  IF p.id IS NULL OR p.redeemed_at IS NOT NULL OR p.expires_at <= now() THEN
    RAISE EXCEPTION 'pass is invalid, used or expired' USING ERRCODE = '22023';
  END IF;
  UPDATE core.owner_pass op SET declined_at = now(), expires_at = now() WHERE op.id = p.id;
  RETURN QUERY
    SELECT u.email::text, u.name, u.locale::text, u.account_id, r.id, r.mark_text, COALESCE(r.registration_no, r.application_no)::text, g.code::text, p.sent_to::text
      FROM core.app_user u JOIN core.record r ON r.id = p.record_id JOIN registry.registry g ON g.id = r.registry_id
     WHERE u.account_id = p.issued_by_account_id AND u.status = 'active' AND u.role IN ('agency_admin', 'agent');
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_pass_decline(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_pass_decline(text) TO meesam_app;

COMMIT;

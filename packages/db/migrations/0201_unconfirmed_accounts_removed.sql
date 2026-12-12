-- 0201: an account whose e-mail was not confirmed in time is removed (Founder ruling 12 Dec 2026: "if not confirmed
-- within the time mentioned in the e-mail the account is deleted").
-- "In time" is the life of the link Meesam sent (24 hours today; a link sent again starts its own time): the account
-- goes when it still waits for its e-mail confirmation and none of its links is still good. Removed as Meesam
-- removes everything else: the account leaves every page and its address is free to sign up again; the rows are
-- kept (removed_at, removed_reason), as a removed user's row is kept (migration 0012).
BEGIN;

ALTER TABLE core.account ADD COLUMN removed_at timestamptz NULL, ADD COLUMN removed_reason text NULL;

CREATE FUNCTION core.fn_sweep_unconfirmed_accounts() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  WITH gone AS (
    UPDATE core.account a SET removed_at = now(), removed_reason = 'e-mail address not confirmed in time'
     WHERE a.verification_status = 'pending_email' AND NOT a.is_staff AND a.removed_at IS NULL
       AND a.created_at < now() - interval '1 hour'
       AND NOT EXISTS (SELECT 1 FROM core.verification_token t JOIN core.app_user u ON u.id = t.user_id
                        WHERE u.account_id = a.id AND t.used_at IS NULL AND t.expires_at > now())
       AND NOT EXISTS (SELECT 1 FROM core.mark_family f WHERE f.owner_account_id = a.id)
    RETURNING a.id)
  UPDATE core.app_user u SET status = 'removed' FROM gone WHERE u.account_id = gone.id AND u.status <> 'removed';
  SELECT count(*) INTO n FROM core.account WHERE removed_at > now() - interval '5 seconds' AND removed_reason = 'e-mail address not confirmed in time';
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_sweep_unconfirmed_accounts() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_sweep_unconfirmed_accounts() TO meesam_worker, meesam_admin;

-- staff no longer see a removed account
CREATE OR REPLACE VIEW platform.v_admin_account AS
  SELECT a.id, a.kind, a.name, a.country, a.city, a.registration_ref, a.licence_no, a.contact, a.verification_status,
         a.verified_at, a.verification_method, a.review_note, a.created_at,
         (SELECT jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'email', u.email, 'role', u.role, 'status', u.status) ORDER BY u.created_at)
            FROM core.app_user u WHERE u.account_id = a.id) AS users,
         (SELECT jsonb_agg(jsonb_build_object('registry', g.code, 'ref', l.licence_ref, 'verified_at', l.verified_at) ORDER BY g.code)
            FROM core.agency_licence l JOIN registry.registry g ON g.id = l.registry_id WHERE l.account_id = a.id) AS licences,
         (SELECT count(*)::int FROM core.mark_family f JOIN core.record r ON r.mark_family_id = f.id
           WHERE f.owner_account_id = a.id AND r.removed_at IS NULL) AS records
    FROM core.account a WHERE NOT a.is_staff AND a.removed_at IS NULL;

COMMIT;

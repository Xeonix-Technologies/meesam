-- 0164 — System Admin → Accounts counted removed trademarks (Founder, 6 Dec 2026: two accounts he had cleared still
-- showed 5 and 1 under "Records"). A removed record keeps its row and audit history (0110, 0114) but is no longer a
-- trademark of the account: the count now leaves it out. Nothing else in the view changes.
BEGIN;

CREATE OR REPLACE VIEW platform.v_admin_account AS
  SELECT a.id, a.kind, a.name, a.country, a.city, a.registration_ref, a.licence_no, a.contact, a.verification_status,
         a.verified_at, a.verification_method, a.review_note, a.created_at,
         (SELECT jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'email', u.email, 'role', u.role, 'status', u.status) ORDER BY u.created_at)
            FROM core.app_user u WHERE u.account_id = a.id) AS users,
         (SELECT jsonb_agg(jsonb_build_object('registry', g.code, 'ref', l.licence_ref, 'verified_at', l.verified_at) ORDER BY g.code)
            FROM core.agency_licence l JOIN registry.registry g ON g.id = l.registry_id WHERE l.account_id = a.id) AS licences,
         (SELECT count(*)::int FROM core.mark_family f JOIN core.record r ON r.mark_family_id = f.id
           WHERE f.owner_account_id = a.id AND r.removed_at IS NULL) AS records
    FROM core.account a WHERE NOT a.is_staff;

COMMIT;

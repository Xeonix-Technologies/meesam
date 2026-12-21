-- 0238: an agency's own client list counted 0 trademarks for a client whose trademark the owner had attached with an
-- owner pass (found by the Founder, 21 Dec 2026, scenario 14: "Salim Saeed, 0 trademark(s)" while the agency still
-- manages PASS TEST TWO). The count looked only at trademarks the agency's account owns; after a pass the trademark
-- belongs to the owner's account and the agency goes on managing it. The count now takes every trademark filed under
-- the client that the agency can still see (row-level security decides that, as on every page): it stays counted
-- while the appointment is in force and leaves the count when the agency loses access.
BEGIN;

CREATE OR REPLACE FUNCTION core.fn_clients() RETURNS TABLE (id uuid, name text, marks integer, created_at timestamptz)
LANGUAGE sql STABLE AS $$
  SELECT c.id, c.name, (SELECT count(*)::int FROM core.mark_family f JOIN core.record r ON r.mark_family_id = f.id
                         WHERE f.client_id = c.id), c.created_at
    FROM core.client c ORDER BY c.name
$$;

COMMIT;

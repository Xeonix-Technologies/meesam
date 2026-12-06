-- Test for migration 0164: the staff's account list counts only trademarks that were not removed.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT pg_get_viewdef('platform.v_admin_account'::regclass) LIKE '%removed_at IS NULL%', 'the count leaves removed records out';
  ASSERT NOT EXISTS (
    SELECT 1 FROM platform.v_admin_account v
     WHERE v.records <> (SELECT count(*) FROM core.mark_family f JOIN core.record r ON r.mark_family_id = f.id
                          WHERE f.owner_account_id = v.id AND r.removed_at IS NULL)), 'each count is the live records';
END $$;
ROLLBACK;
\echo ALL 0164 TESTS PASSED

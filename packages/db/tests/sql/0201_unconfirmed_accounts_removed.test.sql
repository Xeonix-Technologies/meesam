-- Tests for migration 0201: an unconfirmed account goes when its link has run out, and only then.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE t201 (tag text, account_id uuid, user_id uuid);
DO $$ DECLARE r record; BEGIN
  SELECT * INTO r FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Late 201"}, "country": "AE", "user": {"email": "late@x201.test", "name": "L", "locale": "en", "password_hash": "x"}}'::jsonb);
  INSERT INTO t201 VALUES ('late', r.account_id, r.user_id);
  SELECT * INTO r FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Fresh 201"}, "country": "AE", "user": {"email": "fresh@x201.test", "name": "F", "locale": "en", "password_hash": "x"}}'::jsonb);
  INSERT INTO t201 VALUES ('fresh', r.account_id, r.user_id);
  -- "late" was created two days ago and its link ran out; "fresh" was created two days ago but holds a link sent again
  UPDATE core.account SET created_at = now() - interval '2 days', verification_status = 'pending_email' WHERE id IN (SELECT account_id FROM t201);
  INSERT INTO core.verification_token (user_id, purpose, token_hash, expires_at) SELECT user_id, 'email_verify', '\x01'::bytea, now() - interval '1 day' FROM t201 WHERE tag = 'late';
  INSERT INTO core.verification_token (user_id, purpose, token_hash, expires_at) SELECT user_id, 'email_verify', '\x02'::bytea, now() + interval '1 hour' FROM t201 WHERE tag = 'fresh';
  PERFORM core.fn_sweep_unconfirmed_accounts();
  ASSERT (SELECT removed_at IS NOT NULL FROM core.account WHERE id = (SELECT account_id FROM t201 WHERE tag = 'late')), 'the late account is removed';
  ASSERT (SELECT status = 'removed' FROM core.app_user WHERE id = (SELECT user_id FROM t201 WHERE tag = 'late')), 'and its login with it';
  ASSERT (SELECT removed_at IS NULL FROM core.account WHERE id = (SELECT account_id FROM t201 WHERE tag = 'fresh')), 'an account with a good link stays';
  ASSERT NOT EXISTS (SELECT 1 FROM platform.v_admin_account WHERE id = (SELECT account_id FROM t201 WHERE tag = 'late')), 'staff no longer see it';
  -- the address is free again
  SELECT * INTO r FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Again 201"}, "country": "AE", "user": {"email": "late@x201.test", "name": "L", "locale": "en", "password_hash": "x"}}'::jsonb);
  ASSERT r.account_id IS NOT NULL, 'the same address signs up again';
END $$;
ROLLBACK;
\echo ALL 0201 TESTS PASSED

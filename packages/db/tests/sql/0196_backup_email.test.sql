-- Tests for migration 0196: a backup address is set, confirmed, and used only while the main address bounces.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE t196 AS SELECT * FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Owner 196"}, "country": "AE", "user": {"email": "main@x196.test", "name": "O", "locale": "en", "password_hash": "scrypt$x"}}'::jsonb);
GRANT SELECT ON t196 TO meesam_app, meesam_worker;
DO $$ DECLARE r record; BEGIN
  SELECT * INTO r FROM t196;
  ASSERT core.sp_backup_email_init(r.user_id, 'main@x196.test', '\x01') IS FALSE, 'the backup must differ from the main address';
  ASSERT core.sp_backup_email_init(r.user_id, 'Backup@x196.test ', '\x019601') IS TRUE, 'given at sign-up';
  ASSERT (SELECT backup_email::text FROM core.app_user WHERE id = r.user_id) = 'backup@x196.test', 'kept in lower case';
  ASSERT (SELECT send_to FROM core.fn_mail_to('main@x196.test')) = 'main@x196.test', 'the main address is used while it receives';
  -- a bounce before the backup is confirmed marks the address but names nobody to tell
  ASSERT (SELECT count(*) FROM core.sp_email_bounced('main@x196.test', now(), 'Mailbox not found', 77)) = 0, 'unconfirmed backup: nobody to tell';
  ASSERT (SELECT send_to FROM core.fn_mail_to('main@x196.test')) = 'main@x196.test', 'an unconfirmed backup is never used';
  ASSERT core.sp_backup_email_confirm('\x00') IS FALSE AND core.sp_backup_email_confirm('\x019601') IS TRUE, 'the link confirms it';
  ASSERT core.sp_backup_email_confirm('\x019601') IS FALSE, 'the link works once';
  ASSERT (SELECT send_to || '|' || via_backup FROM core.fn_mail_to('MAIN@x196.test')) = 'backup@x196.test|true', 'bounced and confirmed: mail goes to the backup';
  ASSERT (SELECT count(*) FROM core.sp_email_bounced('main@x196.test', now(), 'again', 78)) = 0, 'marked once';
  ASSERT (SELECT send_to FROM core.fn_mail_to('stranger@x196.test')) = 'stranger@x196.test', 'an address that is no login''s is given back';
  UPDATE core.app_user SET status = 'active' WHERE id = r.user_id;
END $$;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE r record; m record; refused boolean := false; BEGIN
  SELECT * INTO r FROM t196;
  PERFORM set_config('meesam.account_id', r.account_id::text, true); PERFORM set_config('meesam.user_id', r.user_id::text, true);
  SELECT * INTO m FROM core.fn_backup_email_mine();
  ASSERT m.backup_email = 'backup@x196.test' AND m.confirmed AND m.bounced_at IS NOT NULL, 'the user sees the backup, confirmed, and the bounce';
  ASSERT core.fn_email_works_again() = 77, 'the mark comes off and the service''s number is given back';
  ASSERT (SELECT send_to FROM core.fn_mail_to('main@x196.test')) = 'main@x196.test', 'the main address is used again';
  ASSERT core.fn_backup_email_set('backup@x196.test', '\x02') = 'same', 'the same confirmed address is left alone';
  BEGIN PERFORM core.fn_backup_email_set('main@x196.test', '\x03'); EXCEPTION WHEN check_violation THEN refused := true; END;
  ASSERT refused, 'the main address is refused as its own backup';
  ASSERT core.fn_backup_email_set('other@x196.test', '\x019604') = 'set', 'a new address is set';
  ASSERT NOT (SELECT confirmed FROM core.fn_backup_email_mine()), 'and waits for its own confirmation';
  ASSERT core.fn_backup_email_set('', NULL) = 'removed', 'taken away';
  ASSERT (SELECT backup_email FROM core.fn_backup_email_mine()) IS NULL, 'and no backup address is left';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_worker;
DO $$ BEGIN
  PERFORM core.fn_backup_email_set('x@x196.test', '\x09');
  RAISE EXCEPTION 'the worker must not set a backup address';
EXCEPTION WHEN insufficient_privilege THEN NULL; END $$;
DO $$ BEGIN
  ASSERT (SELECT send_to FROM core.fn_mail_to('main@x196.test')) = 'main@x196.test', 'the worker asks where to send';
  INSERT INTO platform.mail_bounce (bounce_id, email, kind, bounced_at) VALUES (196001, 'main@x196.test', 'HardBounce', now());
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0196 TESTS PASSED

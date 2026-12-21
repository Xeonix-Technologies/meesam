-- Tests for migration 0243: addresses one mail provider delivers to one mailbox are one address.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000243a00', 'owner_company', '{"en": "Owner 243"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000243c00', '00000000-0000-0000-0000-000000243a00', 'first.last243@gmail.com', 'One', 'tm_manager', 'active', 'en'),
  ('00000000-0000-0000-0000-000000243c01', '00000000-0000-0000-0000-000000243a00', 'first.last243@x243.test', 'Two', 'company_admin', 'active', 'en'),
  ('00000000-0000-0000-0000-000000243c02', '00000000-0000-0000-0000-000000243a00', 'mover243@x243.test', 'Three', 'tm_manager', 'active', 'en');
DO $$ DECLARE code text := ''; BEGIN
  ASSERT core.fn_email_key(' First.Last243@Gmail.com ') = 'firstlast243@gmail.com', 'Gmail: dots before the @ do not count';
  ASSERT core.fn_email_key('f.l@googlemail.com') = 'fl@googlemail.com', 'the same under its older name';
  ASSERT core.fn_email_key('first.last243@x243.test') = 'first.last243@x243.test', 'another provider is left as typed';
  ASSERT core.fn_email_key('a.b+tag@gmail.com') = 'ab+tag@gmail.com', 'a +tag is not folded';
  BEGIN
    INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
      ('00000000-0000-0000-0000-000000243c03', '00000000-0000-0000-0000-000000243a00', 'firstlast243@gmail.com', 'Dup', 'tm_manager', 'active', 'en');
  EXCEPTION WHEN unique_violation THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'a new login cannot take the same Gmail mailbox without the dot: ' || code;
  INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
    ('00000000-0000-0000-0000-000000243c04', '00000000-0000-0000-0000-000000243a00', 'firstlast243@x243.test', 'Ok', 'tm_manager', 'active', 'en');
  code := '';
  BEGIN UPDATE core.app_user SET email = 'f.irstlast243@gmail.com' WHERE id = '00000000-0000-0000-0000-000000243c02';
  EXCEPTION WHEN unique_violation THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'nor may an existing login move onto it: ' || code;
  UPDATE core.app_user SET name = 'One again' WHERE id = '00000000-0000-0000-0000-000000243c00';
  UPDATE core.app_user SET email = 'firstlast243@gmail.com' WHERE id = '00000000-0000-0000-0000-000000243c00';
END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000243a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000243c02', true);
DO $$ BEGIN
  ASSERT core.fn_email_change_request('First.Last.243@gmail.com', '\x01'::bytea) = 'quiet', 'the e-mail change stays quiet about a mailbox another login has';
  ASSERT core.fn_email_change_mine() IS NULL, 'and nothing waits';
  ASSERT core.fn_email_change_request('free.243@gmail.com', '\x02'::bytea) = 'sent', 'a free Gmail address waits for its link';
END $$;
RESET ROLE;
DO $$ DECLARE n int; BEGIN
  UPDATE core.app_user SET status = 'removed' WHERE id = '00000000-0000-0000-0000-000000243c00';
  INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
    ('00000000-0000-0000-0000-000000243c05', '00000000-0000-0000-0000-000000243a00', 'first.last243@gmail.com', 'After', 'tm_manager', 'active', 'en');
  SELECT count(*) INTO n FROM core.app_user WHERE id = '00000000-0000-0000-0000-000000243c05';
  ASSERT n = 1, 'a removed login frees its mailbox';
END $$;
ROLLBACK;
\echo ALL 0243 TESTS PASSED

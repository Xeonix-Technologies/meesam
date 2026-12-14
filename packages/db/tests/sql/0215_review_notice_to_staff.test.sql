-- Tests for migration 0215: the System Administrators are given to the web app only for an account that has just
-- confirmed its e-mail and waits for review.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.app_user (id, account_id, email, name, role, status)
  SELECT '00000000-0000-0000-0000-000000215c01', a.id, 'sys@x215.test', 'Sys', 'company_admin', 'active' FROM core.account a WHERE a.is_staff LIMIT 1;
-- where the test database has no staff account, no staff user was made and the checks on them are passed over
INSERT INTO platform.staff_role (user_id, role) SELECT u.id, 'system_admin' FROM core.app_user u WHERE u.email = 'sys@x215.test';
CREATE TEMP TABLE t215 AS SELECT count(*) AS n FROM core.app_user WHERE email = 'sys@x215.test';
GRANT SELECT ON t215 TO meesam_app;
INSERT INTO core.account (id, kind, name, country, verification_status) VALUES
  ('00000000-0000-0000-0000-000000215a01', 'agency_office', '{"en": "Agency 215"}', 'AE', 'pending_email');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000215c02', '00000000-0000-0000-0000-000000215a01', 'agency@x215.test', 'Ag', 'agency_admin', 'invited');
INSERT INTO core.verification_token (user_id, purpose, token_hash, expires_at) VALUES
  ('00000000-0000-0000-0000-000000215c02', 'email_verify', sha256('t215'::bytea), now() + interval '1 day');
SET LOCAL ROLE meesam_app;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM platform.fn_review_notify_list('00000000-0000-0000-0000-000000215c02')) = 0, 'e-mail not confirmed yet: nobody is given';
  ASSERT core.sp_consume_token(sha256('t215'::bytea), 'email_verify') = '00000000-0000-0000-0000-000000215c02', 'the link is used';
  ASSERT (SELECT count(*) FROM platform.fn_review_notify_list('00000000-0000-0000-0000-000000215c02') WHERE email = 'sys@x215.test' AND account_kind = 'agency_office') = (SELECT n FROM t215),
         'an agency that has just confirmed and waits for review: the System Administrator is given, with the kind of account';
  ASSERT (SELECT count(*) FROM platform.fn_review_notify_list(gen_random_uuid())) = 0, 'an unknown login: nobody is given';
END $$;
RESET ROLE;
UPDATE core.verification_token SET used_at = now() - interval '1 hour' WHERE user_id = '00000000-0000-0000-0000-000000215c02';
SET LOCAL ROLE meesam_app;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM platform.fn_review_notify_list('00000000-0000-0000-0000-000000215c02')) = 0, 'an hour later: nobody is given';
END $$;
RESET ROLE;
\echo ALL 0215 TESTS PASSED
ROLLBACK;

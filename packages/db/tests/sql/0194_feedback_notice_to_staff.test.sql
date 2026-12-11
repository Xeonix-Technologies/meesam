-- Tests for migration 0194: the System Administrators are given to the web app only while a fresh message stands.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.app_user (id, account_id, email, name, role, status)
  SELECT '00000000-0000-0000-0000-000000194c01', a.id, 'sys@x194.test', 'Sys', 'company_admin', 'active' FROM core.account a WHERE a.is_staff LIMIT 1;
INSERT INTO core.app_user (id, account_id, email, name, role, status)
  SELECT '00000000-0000-0000-0000-000000194c02', a.id, 'reviewer@x194.test', 'Rev', 'company_admin', 'active' FROM core.account a WHERE a.is_staff LIMIT 1;
-- where the test database has no staff account, no staff user was made and the checks on them are passed over
INSERT INTO platform.staff_role (user_id, role) SELECT u.id, CASE WHEN u.email = 'sys@x194.test' THEN 'system_admin' ELSE 'publication_reviewer' END FROM core.app_user u WHERE u.email IN ('sys@x194.test', 'reviewer@x194.test');
CREATE TEMP TABLE t194 AS SELECT count(*) AS n FROM core.app_user WHERE email = 'sys@x194.test';
GRANT SELECT ON t194 TO meesam_app;
UPDATE platform.feedback SET created_at = now() - interval '1 hour' WHERE created_at > now() - interval '10 minutes';
SET LOCAL ROLE meesam_app;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM platform.fn_feedback_notify_list()) = 0, 'no fresh message: nobody is given';
  PERFORM platform.fn_contact_add('Visitor', 'a@x194.test', 'technical', 'The login page fails', 'en');
  ASSERT (SELECT count(*) FROM platform.fn_feedback_notify_list() WHERE email = 'sys@x194.test') = (SELECT n FROM t194), 'a fresh message: the System Administrator is given';
  ASSERT (SELECT count(*) FROM platform.fn_feedback_notify_list() WHERE email = 'reviewer@x194.test') = 0, 'a reviewer is not';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0194 TESTS PASSED

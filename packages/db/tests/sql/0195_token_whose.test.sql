-- Tests for migration 0195: a good link names its login without being used up; a used or unknown one names nobody.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE r record; tok bytea := '\x0195aa'; BEGIN
  SELECT * INTO r FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Owner 195"}, "country": "AE", "user": {"email": "o@x195.test", "name": "O", "locale": "en", "password_hash": "scrypt$x"}}'::jsonb);
  PERFORM core.sp_issue_token(r.user_id, 'password_reset', tok, interval '1 hour');
  ASSERT core.fn_token_user(tok, 'password_reset') = r.user_id, 'a good link names its login';
  ASSERT core.fn_token_user(tok, 'password_reset') = r.user_id, 'and is not used up by the question';
  ASSERT core.fn_token_user(tok, 'email_verify') IS NULL, 'a link of another kind names nobody';
  ASSERT core.fn_token_user('\x00', 'password_reset') IS NULL, 'an unknown link names nobody';
  ASSERT core.sp_consume_token(tok, 'password_reset') = r.user_id, 'the link still works once';
  ASSERT core.fn_token_user(tok, 'password_reset') IS NULL, 'a used link names nobody';
END $$;
ROLLBACK;
\echo ALL 0195 TESTS PASSED

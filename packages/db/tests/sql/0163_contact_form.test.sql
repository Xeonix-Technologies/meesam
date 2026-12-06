-- Tests for migration 0163: a signed-out visitor leaves a contact message; it is checked; staff read it; no account sees it.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method) VALUES
  ('00000000-0000-0000-0000-0000000163a1', 'owner_individual', '{"en": "Owner OneSixThree"}', 'AE', now(), 'staff');
SET LOCAL ROLE meesam_app;
DO $$ DECLARE refused integer := 0; BEGIN
  BEGIN PERFORM platform.fn_contact_add('A', 'a@x163.test', 'technical', 'The login page fails', 'en'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  BEGIN PERFORM platform.fn_contact_add('Visitor', 'not-an-address', 'technical', 'The login page fails', 'en'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  BEGIN PERFORM platform.fn_contact_add('Visitor', 'a@x163.test', 'sales', 'The login page fails', 'en'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  BEGIN PERFORM platform.fn_contact_add('Visitor', 'a@x163.test', 'payment', ' hi ', 'en'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  ASSERT refused = 4, 'name, e-mail, topic and message are checked';
  PERFORM platform.fn_contact_add(' Visitor ', ' A@X163.test ', 'payment', ' My card was charged twice ', 'ar');
  PERFORM set_config('meesam.account_id', '00000000-0000-0000-0000-0000000163a1', true);
  ASSERT (SELECT count(*) FROM platform.feedback WHERE kind = 'contact') = 0, 'an account does not see contact messages';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_staff;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM platform.feedback WHERE kind = 'contact' AND contact_name = 'Visitor' AND contact_email = 'a@x163.test'
          AND topic = 'payment' AND body = 'My card was charged twice' AND account_id IS NULL AND locale = 'ar') = 1, 'staff read the message as written';
END $$;
RESET ROLE;
DO $$ BEGIN
  BEGIN INSERT INTO platform.feedback (kind, body) VALUES ('contact', 'no name'); ASSERT false, 'a contact message needs its details';
  EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
ROLLBACK;
\echo ALL 0163 TESTS PASSED

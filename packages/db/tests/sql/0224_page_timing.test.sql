-- Tests for migration 0224: a slow page is kept without identifiers, told of once within the gap, and listed for staff.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE bad boolean := false; BEGIN
  ASSERT platform.fn_page_expected_ms() = 3000, 'three seconds to begin with';
  ASSERT platform.fn_page_slow_add('/dashboard', 4200, 'open'), 'a slow page is kept';
  ASSERT platform.fn_page_slow_add('/records/:id', 9100, 'move'), 'an address with its identifier taken out is kept';
  ASSERT platform.fn_page_slow_add('/dashboard', 5200, 'move'), 'a second time is kept';
  ASSERT NOT platform.fn_page_slow_add('/dashboard', 1200, 'open'), 'a page inside the expected time is not kept';
  ASSERT NOT platform.fn_page_slow_add('/records/3f2a9c1e-0000-4000-8000-000000000001', 9000, 'open'), 'an identifier never reaches the table';
  ASSERT NOT platform.fn_page_slow_add('/records/489254', 9000, 'open'), 'nor a number';
  ASSERT NOT platform.fn_page_slow_add('/dashboard?x=1', 9000, 'open'), 'nor a query';
  ASSERT NOT platform.fn_page_slow_add('/dashboard', 9000, 'other'), 'only the two ways of reaching a page';
  BEGIN PERFORM * FROM platform.fn_page_slow_notices_take(); EXCEPTION WHEN insufficient_privilege THEN bad := true; END;
  ASSERT bad, 'an account cannot take the notices';
  bad := false;
  BEGIN PERFORM * FROM platform.fn_page_slow_list(7); EXCEPTION WHEN insufficient_privilege THEN bad := true; END;
  ASSERT bad, 'an account cannot read the list of slow pages';
END $$;
RESET ROLE;
-- one System Administrator to be told
DO $$ DECLARE v_acc uuid; BEGIN
  SELECT id INTO v_acc FROM core.account WHERE is_staff;      -- there is one staff account at most (0025)
  IF v_acc IS NULL THEN
    v_acc := '00000000-0000-0000-0000-000000224a00';
    INSERT INTO core.account (id, kind, name, country, is_staff, verified_at, verification_method, verification_status)
      VALUES (v_acc, 'owner_company', '{"en": "Staff 224"}', 'AE', true, now(), 'staff', 'verified');
  END IF;
  INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES ('00000000-0000-0000-0000-000000224c00', v_acc, 'admin@x224.test', 'Admin', 'company_admin', 'active');
  INSERT INTO platform.staff_role (user_id, role) VALUES ('00000000-0000-0000-0000-000000224c00', 'system_admin');
END $$;
SET LOCAL ROLE meesam_staff;
DO $$ DECLARE r record; BEGIN
  SELECT * INTO r FROM platform.fn_page_slow_list(7) WHERE path = '/dashboard';
  ASSERT r.times = 2 AND r.worst_ms = 5200 AND r.opened = 1, 'the list gives each page its times, worst time and how often it was opened: ' || r.times || '/' || r.worst_ms || '/' || r.opened;
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_worker;
DO $$ DECLARE n integer; r record; BEGIN
  SELECT count(*) INTO n FROM platform.fn_page_slow_notices_take() WHERE email = 'admin@x224.test';
  ASSERT n = 2, 'one line for each slow page, for the administrator: ' || n;
  ASSERT (SELECT count(*) FROM platform.fn_page_slow_notices_take()) = 0, 'what was told is not told again';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_app;
SELECT platform.fn_page_slow_add('/dashboard', 7000, 'open');
SELECT platform.fn_page_slow_add('/portfolio', 7000, 'open');
RESET ROLE;
SET LOCAL ROLE meesam_worker;
DO $$ DECLARE v text; BEGIN
  SELECT string_agg(path, ',' ORDER BY path) INTO v FROM platform.fn_page_slow_notices_take() WHERE email = 'admin@x224.test';
  ASSERT v = '/portfolio', 'a page told of within the hour waits; another page is told at once: ' || COALESCE(v, 'none');
END $$;
RESET ROLE;
-- the hour has passed: the waiting one is told with what gathered meanwhile
UPDATE platform.page_slow SET told_at = told_at - interval '61 minutes' WHERE told_at IS NOT NULL;
SET LOCAL ROLE meesam_worker;
DO $$ DECLARE r record; BEGIN
  SELECT * INTO r FROM platform.fn_page_slow_notices_take() WHERE email = 'admin@x224.test';
  ASSERT r.path = '/dashboard' AND r.times = 1 AND r.worst_ms = 7000 AND r.expected_ms = 3000, 'after the gap the page is told again';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0224 TESTS PASSED

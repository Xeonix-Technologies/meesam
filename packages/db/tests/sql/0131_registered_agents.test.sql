-- Tests for migration 0131: the registry's list of registered agents, loaded by staff, matched to printed names by folding.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_name_fold(U&'  \0623\0628\0648  \063A\0632\0627\0644\0629  \0644\0644\0645\0644\0643\064A\0629\060C \0627\0644\0641\0643\0631\064A\0651\0629. ') = watch.fn_name_fold(U&'\0627\0628\0648 \063A\0632\0627\0644\0647 \0644\0644\0645\0644\0643\064A\0647 \0627\0644\0641\0643\0631\064A\0647'), 'alef, ta marbuta, diacritics, punctuation and spacing fold away';
  ASSERT watch.fn_name_fold('Abu-Ghazaleh  Intellectual Property (TMP Agents)') = 'abu ghazaleh intellectual property tmp agents', 'latin: ' || watch.fn_name_fold('Abu-Ghazaleh  Intellectual Property (TMP Agents)');
  ASSERT watch.fn_name_fold(' .,- ') IS NULL, 'nothing left is null';
  ASSERT watch.fn_name_fold('Alpha Marks') <> watch.fn_name_fold('Alpha Mark'), 'a different wording is a different name';
END $$;
SELECT set_config('t131.lead', platform.fn_staff_invite('lead@x131.test', 'Lead OneThirtyOne', 'watch_lead')::text, false);
SELECT set_config('t131.rev', platform.fn_staff_invite('rev@x131.test', 'Reviewer OneThirtyOne', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x131.test', 'rev@x131.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t131.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_registered_agents_load('AE', ARRAY['Alpha Marks']); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer loads nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t131.lead'), true);
DO $$ DECLARE n integer; code text := ''; BEGIN
  n := watch.fn_registered_agents_load('ae', ARRAY['Alpha Marks', '  alpha   MARKS. ', 'Beta IP', '', ' - ', NULL]);
  ASSERT n = 2, 'two names, the repeated spelling once: ' || n;
  ASSERT (SELECT count(*) FROM watch.registered_agent a JOIN registry.registry g ON g.id = a.registry_id WHERE g.code = 'AE') = 2, 'staff read the list';
  n := watch.fn_registered_agents_load('AE', ARRAY['Gamma Agents']);
  ASSERT n = 1 AND (SELECT array_agg(a.name) FROM watch.registered_agent a JOIN registry.registry g ON g.id = a.registry_id WHERE g.code = 'AE') = ARRAY['Gamma Agents'], 'a new load replaces the list';
  BEGIN PERFORM watch.fn_registered_agents_load('ZZ', ARRAY['x']); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'unknown registry: ' || code;
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM 1 FROM watch.registered_agent; EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account does not read the list: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0131 TESTS PASSED

-- Tests for migration 0141: the contact details of a printed name: what the bulletins print, and what a person adds.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_text_phone_raw(U&'\0647\0627\062A\0641: 04 123 4567 , \0641\0627\0643\0633:') = '04 123 4567', 'the number as written';
  ASSERT watch.fn_text_phone_raw('P.O. Box 81363') IS NULL, 'a P.O. box is not a telephone';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T141', current_date - 5, 'AE/national_bulletin/T141_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "m"}'::jsonb, ARRAY[9]::smallint[], x.applicant, x.agent, 'waived'::watch.verify_state, jsonb_build_object('applicant_address', x.address)
    FROM _t, (VALUES ('1410001', 'Hobby141 Sportz LLC', 'Hobby141 Sportz LLC', 'Deira, P.O. Box 81363, Dubai, Tel: 04 123 4567, email: info@hobby141.test'),
                     ('1410002', 'Hobby141 Sportz L.L.C', 'Hobby141 Sportz L.L.C.', 'Deira, P.O. Box 81363, Dubai, Tel: 04 123 4567, email: info@hobby141.test'),
                     ('1410003', 'A Client', 'Agent141 IP', 'Paris, Tel: 01 99 88 77 66, x@client.test')) x(no, applicant, agent, address);
SELECT set_config('t141.lead', platform.fn_staff_invite('lead@x141.test', 'Lead OneFortyOne', 'watch_lead')::text, false);
SELECT set_config('t141.rev', platform.fn_staff_invite('rev@x141.test', 'Reviewer OneFortyOne', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x141.test', 'rev@x141.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t141.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_agent_contact('AE', 'Hobby141 Sportz LLC'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer does not see contact details: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_agent_contact_set('AE', 'Hobby141 Sportz LLC', '{"phone": "1"}'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'nor adds any: ' || code;
  code := '';
  BEGIN PERFORM 1 FROM watch.agent_contact; EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'the table is not read directly, even by staff: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t141.lead'), true);
DO $$ DECLARE c jsonb; code text := ''; BEGIN
  PERFORM watch.fn_agent_names_join('AE', ARRAY['Hobby141 Sportz LLC', 'Hobby141 Sportz L.L.C.']);
  c := watch.fn_agent_contact('AE', 'Hobby141 Sportz L.L.C.');
  ASSERT (c -> 'printed' ->> 'marks')::int = 2, 'the marks of every spelling counted under the name: ' || c::text;
  ASSERT c -> 'printed' ->> 'box' = '81363' AND c -> 'printed' ->> 'phone' = '04 123 4567' AND c -> 'printed' ->> 'email' = 'info@hobby141.test', 'what the bulletins print: ' || c::text;
  ASSERT c -> 'printed' ->> 'address' LIKE 'Deira, P.O. Box 81363%', 'and the address as printed';
  ASSERT c -> 'added' = '{}'::jsonb, 'nothing added yet';
  c := watch.fn_agent_contact('AE', 'Agent141 IP');
  ASSERT (c -> 'printed' ->> 'marks')::int = 0 AND c -> 'printed' ->> 'phone' IS NULL, 'an agent does not take its client''s details: ' || c::text;
  PERFORM watch.fn_agent_contact_set('AE', 'Agent141 IP', '{"phone": " +971 4 000 0000 ", "person": "Office manager", "website": "", "email": "office@agent141.test"}');
  c := watch.fn_agent_contact('ae', 'agent141 ip');
  ASSERT c -> 'added' ->> 'phone' = '+971 4 000 0000' AND c -> 'added' ->> 'person' = 'Office manager' AND c -> 'added' ->> 'website' IS NULL AND c -> 'added' ->> 'email' = 'office@agent141.test', 'what a person added: ' || c::text;
  BEGIN PERFORM watch.fn_agent_contact_set('AE', 'Agent141 IP', '{"email": "not an address"}'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'a wrong e-mail is refused: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_agent_contact_set('AE', 'Never Printed 141', '{"phone": "1"}'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a name no bulletin prints is refused: ' || code;
  PERFORM watch.fn_agent_contact_set('AE', 'Agent141 IP', '{}');
  ASSERT watch.fn_agent_contact('AE', 'Agent141 IP') -> 'added' = '{}'::jsonb, 'an emptied card is removed';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0141 TESTS PASSED

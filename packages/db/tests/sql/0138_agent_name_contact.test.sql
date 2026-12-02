-- Tests for migration 0138: the telephone, the e-mail and the address of a name that filed for itself, as fingerprints.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_text_email('Bur Dubai, Email: Info@Example-Co.ae , UAE') = 'info@example-co.ae', 'an e-mail, in small letters';
  ASSERT watch.fn_text_email(U&'\062F\0628\064A \0627\064A\0645\064A\0644: a.b@x.com') = 'a.b@x.com', 'after the Arabic word';
  ASSERT watch.fn_text_email('no mail here') IS NULL AND watch.fn_text_email(NULL) IS NULL, 'none';
  ASSERT watch.fn_text_phone(U&'\0647\0627\062A\0641: 04 123 4567 , \0641\0627\0643\0633:') = '41234567', 'after the Arabic word for telephone';
  ASSERT watch.fn_text_phone('Tel +971 4 123 4567') = watch.fn_text_phone(U&'\0647\0627\062A\0641 009714-1234567'), 'one number, however its country code is written';
  ASSERT watch.fn_text_phone(U&'\0647\0627\062A\0641 \0660\0664\0661\0662\0663\0664\0665\0666\0667') = '41234567', 'Arabic-Indic digits';
  ASSERT watch.fn_text_phone('P.O. Box 81363 Dubai') IS NULL, 'a P.O. box is not a telephone';
  ASSERT watch.fn_text_phone('Tel: 12') IS NULL, 'too short to be a number';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T138', current_date - 5, 'AE/national_bulletin/T138_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "m"}'::jsonb, ARRAY[9]::smallint[], x.applicant, x.agent, 'waived'::watch.verify_state, jsonb_build_object('applicant_address', x.address)
    FROM _t, (VALUES ('1380001', 'Hobby138 Sportz LLC', 'Hobby138 Sportz LLC', 'Port Saeed, Deira, P.O. Box 81363, Dubai, Tel: 04 123 4567, email: info@hobby138.test'),
                     ('1380002', 'Hobi138 Sports', 'Hobi138 Sports', 'Deira Dubai Tel +971 4 1234567 E-mail: INFO@hobby138.test'),
                     ('1380003', 'Plain138 Trading', 'Plain138 Trading', 'Dubai'),
                     ('1380004', 'A Client', 'Agent138 IP', 'Paris, Tel: 01 99 88 77 66, x@client.test')) x(no, applicant, agent, address);
SELECT set_config('t138.lead', platform.fn_staff_invite('lead@x138.test', 'Lead OneThirtyEight', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x138.test';
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t138.lead'), true);
DO $$ DECLARE a record; b record; c record; d record; BEGIN
  SELECT * INTO a FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'hobby138 sportz llc';
  SELECT * INTO b FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'hobi138 sports';
  SELECT * INTO c FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'plain138 trading';
  SELECT * INTO d FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'agent138 ip';
  ASSERT a.box = '81363' AND b.box IS NULL, 'the P.O. box as before';
  ASSERT a.phone IS NOT NULL AND a.phone = b.phone, 'the same telephone gives the same fingerprint';
  ASSERT a.email IS NOT NULL AND a.email = b.email, 'the same e-mail, whatever its capitals';
  ASSERT a.phone ~ '^[0-9a-f]{32}$' AND a.email ~ '^[0-9a-f]{32}$' AND a.email NOT LIKE '%@%', 'only fingerprints leave the database';
  ASSERT a.addr IS NOT NULL AND a.addr <> b.addr, 'another wording of the address is another fingerprint';
  ASSERT c.phone IS NULL AND c.email IS NULL AND c.addr IS NULL AND c.box IS NULL, 'a bare city says nothing';
  ASSERT d.phone IS NULL AND d.email IS NULL AND d.addr IS NULL, 'an agent does not take its client''s telephone or e-mail';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0138 TESTS PASSED

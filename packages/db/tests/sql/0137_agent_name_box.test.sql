-- Tests for migration 0137: the P.O. box of a name that filed for itself.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_po_box(U&'\0635 \0628 81363 \062F\0628\064A') = '81363', 'the Arabic short form';
  ASSERT watch.fn_po_box(U&'\0635.\0628: 4455') = '4455', 'with dots and a colon';
  ASSERT watch.fn_po_box(U&'\0635\0646\062F\0648\0642 \0627\0644\0628\0631\064A\062F: , 81363') = '81363', 'the long form, with a stray comma';
  ASSERT watch.fn_po_box('Deira, P.O. Box 12345, Dubai') = '12345', 'English';
  ASSERT watch.fn_po_box('PO BOX-778') = '778', 'English, no dots';
  ASSERT watch.fn_po_box(U&'\0635 \0628 \0668\0661\0663\0666\0663') = '81363', 'Arabic-Indic digits';
  ASSERT watch.fn_po_box('Building 12, Street 5') IS NULL AND watch.fn_po_box(NULL) IS NULL, 'no box, no number';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T137', current_date - 5, 'AE/national_bulletin/T137_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "m"}'::jsonb, ARRAY[9]::smallint[], x.applicant, x.agent, 'waived'::watch.verify_state, jsonb_build_object('applicant_address', x.address)
    FROM _t, (VALUES ('1370001', 'Hob137 Sports LLC', 'Hob137 Sports L.L.C', 'P.O. Box 81363, Dubai'),
                     ('1370002', 'A Client Far Away', 'Agent137 IP', 'P.O. Box 999, Paris')) x(no, applicant, agent, address);
SELECT set_config('t137.lead', platform.fn_staff_invite('lead@x137.test', 'Lead OneThirtySeven', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x137.test';
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t137.lead'), true);
DO $$ BEGIN
  ASSERT (SELECT x.box FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'hob137 sports l.l.c') = '81363', 'a name that filed for itself carries its P.O. box';
  ASSERT (SELECT x.box FROM watch.fn_agent_names_all('AE') x WHERE x.agent_key = 'agent137 ip') IS NULL, 'an agent does not take its client''s box';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0137 TESTS PASSED

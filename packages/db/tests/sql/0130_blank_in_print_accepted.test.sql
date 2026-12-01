-- Tests for migration 0130: a mark whose classes the registry itself left blank is accepted with a note; one without classes otherwise still waits.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t130.lead', platform.fn_staff_invite('lead@x130.test', 'Lead OneThirty', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x130.test';
DO $$ BEGIN
  ASSERT (SELECT bool_and(s.fetch_spec -> 'read' ->> 'accept' = 'complete') FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id
           WHERE g.code = 'AE' AND s.stream = 'national_bulletin'), 'the UAE bulletin carries the setting';
  ASSERT (SELECT bool_and(s.fetch_spec -> 'read' ->> 'accept' = 'complete_and_listed') FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id
           WHERE g.code = 'TR' AND s.stream = 'national_bulletin' AND s.fetch_spec -> 'read' ->> 'method' = 'codes'), 'Türkiye keeps its own';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T130', current_date - 5, 'AE/national_bulletin/T130_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t130.lead'), true);
SELECT set_config('t130.run', watch.fn_read_run_request((SELECT issue_id FROM _t), 'x')::text, false);
RESET ROLE;
SET LOCAL ROLE meesam_worker;
DO $$ DECLARE v uuid := current_setting('t130.run')::uuid; n integer; BEGIN
  ASSERT NOT (SELECT past FROM watch.publication_issue WHERE id = (SELECT issue_id FROM _t)), 'a current issue';
  UPDATE watch.read_run SET status = 'done' WHERE id = v;
  PERFORM watch.fn_read_mark_store(v, '{"page":3,"page_to":3,"application_no":"1300001","mark_text_en":"ondo","classes":[43],"applicant_name":"A","confidence":1,"read_by":"labels"}');
  PERFORM watch.fn_read_mark_store(v, '{"page":4,"page_to":4,"application_no":"1300002","mark_text_en":"half","classes":[],"applicant_name":"B","confidence":0.5,"read_by":"labels","notes":"not found in the entry: classes"}');
  -- the registry printed the class label and left it blank: the reader says so, and the reading is certain
  PERFORM watch.fn_read_mark_store(v, '{"page":5,"page_to":5,"application_no":"IR 1300003","classes":[],"applicant_name":"C","confidence":1,"read_by":"labels","not_printed":["classes","goods"],"notes":"left blank by the registry: classes, goods"}');
  -- the reader found no classes where the registry may have printed them: confidence is not full
  PERFORM watch.fn_read_mark_store(v, '{"page":6,"page_to":6,"application_no":"1300004","classes":[],"applicant_name":"D","confidence":1,"read_by":"labels"}');
  n := watch.fn_read_run_accept(v);
  ASSERT n = 2, 'the complete mark and the one the registry left blank: ' || n;
END $$;
RESET ROLE;
DO $$ DECLARE i uuid := (SELECT issue_id FROM _t); BEGIN
  ASSERT (SELECT verify_state = 'waived' FROM watch.published_mark WHERE issue_id = i AND core.fn_number_key(application_no) = core.fn_number_key('1300001')), 'accepted';
  ASSERT (SELECT verify_state = 'ai_extracted' FROM watch.published_mark WHERE issue_id = i AND core.fn_number_key(application_no) = core.fn_number_key('1300002')), 'the incomplete one waits for a person';
  ASSERT (SELECT verify_state = 'waived' AND extraction -> 'not_printed' ? 'classes' AND extraction ->> 'notes' LIKE 'left blank by the registry%' FROM watch.published_mark WHERE issue_id = i AND core.fn_number_key(application_no) = core.fn_number_key('IR 1300003')), 'blank in print: accepted, and it carries the note';
  ASSERT (SELECT verify_state = 'ai_extracted' FROM watch.published_mark WHERE issue_id = i AND core.fn_number_key(application_no) = core.fn_number_key('1300004')), 'no classes and no word from the reader that the registry left them blank: it waits';
END $$;
-- an account's look-up now finds the accepted one
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000130a00', 'owner_company', '{"en": "Owner 130"}', 'AE', now(), 'staff', 'verified');
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000130a00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_published_for('AE', '1300001')) = 1, 'found by its number';
  ASSERT (SELECT count(*) FROM watch.fn_published_for('AE', '1300002')) = 0, 'the waiting one is not shown';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0130 TESTS PASSED

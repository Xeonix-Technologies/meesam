-- Tests for migration 0182: the view of what a looser rule would accept; it changes nothing.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T182', current_date - 5, 'AE/national_bulletin/T182_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT registry_id, current_date - 5, issue_id, '1820001', '{"en": "Goods"}', ARRAY[1]::smallint[], 'Applicant Co',
         jsonb_build_object('goods', 'أنتي?ون، كربون وأنتي?ون، أنتي?ون زقزقزق'), 'waived' FROM _t;
SELECT set_config('t182.m', (SELECT id::text FROM watch.published_mark WHERE application_no = '1820001'), false);
SELECT set_config('t182.lead', platform.fn_staff_invite('lead@x182.test', 'Lead OneEightTwo', 'watch_lead')::text, false);
SELECT set_config('t182.rev', platform.fn_staff_invite('rev@x182.test', 'Rev OneEightTwo', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x182.test', 'rev@x182.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t182.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_print_goods_trial(current_setting('t182.m')::uuid, 'أنتي?ون', 'أنتيمون'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'not for a reviewer: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t182.lead'), true);
DO $$ DECLARE j jsonb; BEGIN
  j := watch.fn_print_goods_trial(current_setting('t182.m')::uuid, 'أنتي?ون', 'أنتيمون');
  ASSERT jsonb_array_length(j) = 3, 'one entry for each item printed with a ?: ' || j::text;
  ASSERT (j -> 0 ->> 'item')::boolean AND (j -> 0 ->> 'words')::boolean, 'an item of the list: ' || (j -> 0)::text;
  ASSERT NOT (j -> 1 ->> 'item')::boolean, 'two items run together are not an item of the list: ' || (j -> 1)::text;
  ASSERT NOT (j -> 2 ->> 'item')::boolean AND NOT (j -> 2 ->> 'words')::boolean AND (j -> 2 -> 'missing') ? 'زقزقزق', 'a word no list has is named: ' || (j -> 2)::text;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0182 TESTS PASSED

-- Tests for migration 0160: UAE pairs judged by the watch team, word pairs, frequent words.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T160', current_date - 5, 'AE/national_bulletin/T160_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.en, 'ar', x.ar), ARRAY[9]::smallint[], 'Client', 'waived'::watch.verify_state,
         jsonb_build_object('meaning', jsonb_build_object('en', x.mean), 'image_key', 'AE/T160.marks/' || x.no || '.png')
    FROM _t, (VALUES ('1600001', 'Zahra Gold', 'زهرة ذهب', 'flower gold'), ('1600002', 'Zahran Gulf', 'زهران الخليج', 'gulf'),
                     ('1600003', 'Noor Gold', 'نور ذهب', 'light gold'), ('1600004', 'Kareem', 'كريم', 'generous')) x(no, en, ar, mean);
UPDATE watch.published_mark SET siglip_embedding = ('[1' || repeat(',0', 767) || ']')::vector WHERE application_no IN ('1600001', '1600002') AND issue_id = (SELECT issue_id FROM _t);
UPDATE watch.published_mark SET siglip_embedding = ('[0,1' || repeat(',0', 766) || ']')::vector WHERE application_no IN ('1600003', '1600004') AND issue_id = (SELECT issue_id FROM _t);
SELECT set_config('t160.lead', platform.fn_staff_invite('lead@x160.test', 'Lead OneSixty', 'watch_lead')::text, false);
SELECT set_config('t160.other', platform.fn_staff_invite('admin@x160.test', 'Admin OneSixty', 'system_admin')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x160.test', 'admin@x160.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t160.other'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_label_draw('AE', 'words', 10); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'only the watch team judges: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t160.lead'), true);
DO $$ DECLARE n integer; l uuid; b record; BEGIN
  n := watch.fn_label_draw('AE', 'words', 8);       ASSERT n >= 1, 'words drawn: ' || n;
  n := watch.fn_label_draw('AE', 'picture', 4);     ASSERT n >= 1, 'pictures drawn: ' || n;
  n := watch.fn_label_draw('AE', 'meaning', 4);     ASSERT n >= 1, 'meanings drawn (shared word gold): ' || n;
  n := watch.fn_label_draw('AE', 'bilingual', 4);   ASSERT n >= 1, 'bilingual drawn: ' || n;
  SELECT id INTO l FROM watch.label_pair WHERE kind = 'picture' LIMIT 1;
  PERFORM watch.fn_label_answer(l, 'alike');
  SELECT * INTO b FROM watch.bench_pair WHERE source = 'uae' AND ref = 'label:' || l;
  ASSERT b.expected = 'alert' AND b.a_image_key LIKE 'AE/T160.marks/%' AND EXISTS (SELECT 1 FROM watch.bench_image WHERE key = b.a_image_key), 'an alike picture pair is a bench pair with its pictures';
  PERFORM watch.fn_label_answer(l, 'unsure');
  ASSERT NOT EXISTS (SELECT 1 FROM watch.bench_pair WHERE ref = 'label:' || l), 'can''t tell leaves the bench';
  SELECT id INTO l FROM watch.label_pair WHERE kind = 'bilingual' LIMIT 1;
  PERFORM watch.fn_label_answer(l, 'sound');
  n := watch.fn_word_equiv_harvest('AE');           ASSERT n >= 4, 'word pairs: ' || n;
  PERFORM watch.fn_word_equiv_decide('AE', 'kareem', (SELECT arabic FROM watch.word_equiv WHERE latin = 'kareem' LIMIT 1), 'sound');
  ASSERT (SELECT decided FROM watch.word_equiv WHERE latin = 'kareem' LIMIT 1) = 'sound', 'decided';
  ASSERT EXISTS (SELECT 1 FROM watch.fn_frequent_words('AE', 50) WHERE word = 'gold' AND marks >= 2), 'frequent words';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0160 TESTS PASSED

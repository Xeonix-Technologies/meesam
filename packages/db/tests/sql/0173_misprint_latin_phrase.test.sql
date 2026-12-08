-- Tests for migration 0173: a damaged word is read from the Latin name the same entry prints, when the word beside it
-- fits the Latin word beside that one; a long list of goods offers no chance fit.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_print_latin_phrase('سي? ايرث تيكنولجيز ليميتد', 'the words SAVE EARTH TECHNOLOGIES LIMITED in Latin letters') = 'سيڤ ايرث تيكنولجيز ليميتد',
    'beside its neighbour: ' || watch.fn_print_latin_phrase('سي? ايرث تيكنولجيز ليميتد', 'the words SAVE EARTH TECHNOLOGIES LIMITED in Latin letters');
  ASSERT watch.fn_print_latin_phrase('سي? ايرث تيكنولجيز', 'soap; we save paper; cups') = 'سي? ايرث تيكنولجيز', 'no neighbour fits: nothing is read';
  ASSERT watch.fn_print_latin_phrase('سي? ايرث تيكنولجيز', 'SAVE EARTH and SAGE EARTH') = 'سي? ايرث تيكنولجيز', 'two letters fit: nothing is read';
  ASSERT watch.fn_print_latin_phrase('هانغزو بوكسي لي?ينج هوم', 'HANGZHOU BOXY LIVING HOME CO') = 'هانغزو بوكسي ليڤينج هوم', 'the neighbour before it: ' || watch.fn_print_latin_phrase('هانغزو بوكسي لي?ينج هوم', 'HANGZHOU BOXY LIVING HOME CO');
  ASSERT watch.fn_print_latin_fits('ايرث', 'earth') AND NOT watch.fn_print_latin_fits('ايرث', 'water') AND NOT watch.fn_print_latin_fits('او', 'oh'), 'a neighbour needs two consonants that fit';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T173', current_date - 5, 'AE/national_bulletin/T173_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Green Leaf"}', ARRAY[35]::smallint[], x.applicant, x.extraction::jsonb, 'waived'
    FROM _t, (VALUES ('1730001', 'سي? ايرثزق تيكنولجيز ليميتد', '{"image_description": "The words SAVE EARTHZK TECHNOLOGIES LIMITED beside a green leaf"}'),
                     ('1730002', 'سي? ايرثزق تيكنولجيز ليميتد', '{"goods": "Paper; soap; advertising services for SAVE EARTHZK TECHNOLOGIES LIMITED"}'),
                     ('1730003', 'سي? ايرثزق تيكنولجيز ليميتد', '{"goods": "Paper; soap; advertising"}')) x(no, applicant, extraction);
DO $$ DECLARE f record; BEGIN
  SELECT p.*, m.applicant_name INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1730001';
  ASSERT f.state IN ('accepted', 'proposed') AND f.how = 'latin' AND f.reading = 'سيڤ ايرثزق تيكنولجيز ليميتد' AND f.applicant_name = 'سي? ايرثزق تيكنولجيز ليميتد', 'from what the entry says of the picture: ' || f.reading || ' ' || COALESCE(f.how, '-');
  ASSERT (SELECT p.state IN ('accepted', 'proposed') AND p.how = 'latin' FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1730002'), 'from the goods, beside its neighbour';
  ASSERT (SELECT p.state FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1730003') = 'waiting', 'nothing on the entry spells it: it waits';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.print_word WHERE damaged = 'سي?'), 'a short word read beside its neighbour is not remembered for other names';
END $$;
ROLLBACK;
\echo ALL 0173 TESTS PASSED

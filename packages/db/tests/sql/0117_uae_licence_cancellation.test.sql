-- Tests for migration 0117: the UAE source tells a cancellation of a licence from a licence.
BEGIN;
DO $$ DECLARE forms jsonb; BEGIN
  SELECT s.fetch_spec #> '{read,forms}' INTO forms FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin';
  ASSERT (SELECT count(*) FROM jsonb_array_elements(forms) f WHERE f ->> 'key' = 'licence_cancellation' AND f ->> 'kind' = 'notices' AND f ->> 'like' = 'change_of_mark') = 1, 'the part is known';
  ASSERT (SELECT count(*) FROM jsonb_array_elements(forms) f WHERE 'نموذجإعلانالنشرعنالغاءالترخيص' ~ (f ->> 'title')) = 1, 'its title is told by one form only';
  ASSERT (SELECT f ->> 'key' FROM jsonb_array_elements(forms) f WHERE 'نموذجإعلانالنشرعنإلغاءالترخيص' ~ (f ->> 'title')) = 'licence_cancellation', 'in either spelling';
  ASSERT (SELECT f ->> 'key' FROM jsonb_array_elements(forms) f WHERE 'نموذجإعلانالنشرعنالترخيص' ~ (f ->> 'title')) = 'licence', 'a licence is still a licence';
  ASSERT (SELECT count(*) FROM jsonb_array_elements(forms) f, jsonb_array_elements(f -> 'labels') l WHERE f ->> 'key' = 'change_of_mark' AND l ->> 'label' = 'تاريخ الغاء الترخيص' AND l ->> 'field' = 'changed_on') = 1, 'the date the licence ended is read';
  ASSERT (SELECT count(DISTINCT f ->> 'key') = count(*) FROM jsonb_array_elements(forms) f), 'no form twice';
END $$;
ROLLBACK;
\echo ALL 0117 TESTS PASSED

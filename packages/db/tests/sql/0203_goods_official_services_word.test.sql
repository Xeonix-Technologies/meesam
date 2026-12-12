-- Tests for migration 0203: "خدمات" before a list item; an older edition's wording reaches today's.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE j jsonb; old text; BEGIN
  j := watch.fn_goods_official('للفئة : 35 - خدمات الدعاية والإعلان؛ الدعاية والإعلان', ARRAY[35], 'en');
  ASSERT j -> 1 ->> 'no' = '350039' AND (j -> 1 ->> 's')::boolean IS FALSE, 'the list item as written: ' || j::text;
  ASSERT j -> 0 ->> 'no' = '350039' AND (j -> 0 ->> 's')::boolean, 'the same item behind the word for services: ' || j::text;
  ASSERT j -> 0 ->> 't' IS NOT NULL AND j -> 0 ->> 'p' = 'خدمات الدعاية والإعلان', 'the item is still shown as written beside the list''s wording';
  ASSERT watch.fn_goods_official('خدمات', ARRAY[35], 'en') -> 0 ->> 't' IS NULL, 'the word alone is nothing';
  -- an item worded as the 10th edition words it, and not as the 2026 list does, still reaches today's wording
  SELECT a.ar INTO old FROM watch.nice_list_alt a
   WHERE a.list_code = 'AE-NCL10' AND a.basic_number ~ '^[0-9]{6}$' AND a.ar !~ '[،,;؛?]'
     AND NOT EXISTS (SELECT 1 FROM watch.nice_list_alt b WHERE b.key = a.key AND b.list_code = 'AE-NCL13-2026')
     AND EXISTS (SELECT 1 FROM registry.nice_term t WHERE t.basic_number = a.basic_number AND t.term ? 'en' AND t.in_force_from <= current_date AND (t.in_force_until IS NULL OR t.in_force_until > current_date))
   LIMIT 1;
  IF old IS NOT NULL THEN
    ASSERT watch.fn_goods_official(old, NULL, 'en') -> 0 ->> 't' IS NOT NULL, 'an older wording reaches the list in force: ' || old;
  END IF;
END $$;
ROLLBACK;
\echo ALL 0203 TESTS PASSED

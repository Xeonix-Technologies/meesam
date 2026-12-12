-- Tests for migration 0202: the label before the goods is left out; the class heading is given in a language.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE j jsonb; BEGIN
  j := watch.fn_goods_official('للفئة : 35 - خدمات الدعاية والإعلان؛ الأعمال المكتبية.', ARRAY[35], 'en');
  ASSERT jsonb_array_length(j) = 2, 'two items';
  ASSERT j -> 0 ->> 'p' NOT LIKE '%فئة%', 'the label is not part of the first item: ' || (j -> 0 ->> 'p');
  ASSERT (j -> 0) ? 'h', 'each item says whether it is a heading part';
  ASSERT registry.fn_class_heading(35, 'en') ILIKE '%advertising%', 'the heading of class 35 in English';
  ASSERT registry.fn_class_heading(35, 'es') IS NOT NULL AND registry.fn_class_heading(35, 'fr') IS NOT NULL, 'and in Spanish and French';
  ASSERT registry.fn_class_heading(35, 'x1') IS NULL, 'a language that is not a language gives nothing';
END $$;
ROLLBACK;
\echo ALL 0202 TESTS PASSED

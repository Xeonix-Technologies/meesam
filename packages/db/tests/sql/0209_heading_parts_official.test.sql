-- Tests for migration 0209: an approved rendering of a heading part shows the same part of that edition's official heading.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE j jsonb; BEGIN
  ASSERT (SELECT count(*) FROM registry.nice_heading_edition WHERE edition = 'NCL 11-2018') = 42, 'the 2018 headings held';
  j := watch.fn_goods_official('للفئة : 35 - خدمات الدعاية والإعلان؛ إدارة الأعمال التجارية؛ إدارة الأنشطة التجارية؛ الأعمال المكتبية.', ARRAY[35], 'fr');
  ASSERT jsonb_array_length(j) = 4, 'four parts: ' || j::text;
  ASSERT j -> 0 ->> 'no' = '350039' AND j -> 1 ->> 't' = 'gestion des affaires commerciales' AND j -> 2 ->> 't' = 'administration commerciale' AND j -> 3 ->> 't' = 'travaux de bureau',
    'the first is the list''s own item, the others stand beside the same part of the official French heading: ' || j::text;
  ASSERT j -> 2 ->> 'e' = 'NCL 11-2018' AND j -> 2 ->> 'no' IS NULL AND j -> 2 ->> 'p' = 'إدارة الأنشطة التجارية', 'with the edition named and the part kept as written';
  ASSERT watch.fn_goods_official('إدارة الأعمال التجارية', ARRAY[35], 'es') -> 0 ->> 't' = 'gestión de negocios comerciales', 'in Spanish too';
  ASSERT watch.fn_goods_official('الأعمال المكتبية', ARRAY[35], 'en') -> 0 ->> 't' = 'office functions', 'and in English';
  -- only in its own class; elsewhere the list decides as before
  j := watch.fn_goods_official('خدمات الدعاية والإعلان؛ إدارة الأنشطة التجارية', ARRAY[36], 'fr');
  ASSERT j -> 0 ->> 'no' = '350039' AND j -> 0 ->> 'e' IS NULL, 'in another class the item is the list''s: ' || j::text;
  ASSERT j -> 1 ->> 't' IS NULL, 'and a heading part of class 35 is not shown for class 36';
  -- an item that is not an approved rendering is untouched
  ASSERT watch.fn_goods_official('الدعاية والإعلان', ARRAY[35], 'fr') -> 0 ->> 'no' = '350039', 'the list item as before';
  ASSERT watch.fn_goods_official('خدمات لم يوافق عليها أحد', ARRAY[35], 'fr') -> 0 ->> 't' IS NULL, 'nothing is worked out by Meesam';
END $$;
ROLLBACK;
\echo ALL 0209 TESTS PASSED

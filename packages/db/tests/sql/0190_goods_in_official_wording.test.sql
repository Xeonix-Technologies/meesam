-- Tests for migration 0190: an item of the published goods that is an item of the list is given in the list's own
-- wording of another language; an item of no list is given back as published.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE j jsonb; BEGIN
  j := watch.fn_goods_official('الفئة 1: أنتيمون؛ حمض الكربونيك، شيء زقزقزق غير معروف', ARRAY[1], 'fr');
  ASSERT jsonb_array_length(j) = 3, 'one entry per item, the class label set aside: ' || j::text;
  ASSERT j -> 0 ->> 'no' = '010074' AND lower(j -> 0 ->> 't') = 'antimoine', 'antimony in French, from WIPO''s list: ' || (j -> 0)::text;
  ASSERT lower(j -> 1 ->> 't') = 'acide carbonique', 'carbonic acid in French: ' || (j -> 1)::text;
  ASSERT j -> 2 ->> 't' IS NULL AND j -> 2 ->> 'p' = 'شيء زقزقزق غير معروف', 'an item of no list is given back as published: ' || (j -> 2)::text;
  ASSERT lower(watch.fn_goods_official('أنتيمون', ARRAY[1], 'en') -> 0 ->> 't') = 'antimony', 'English';
  ASSERT lower(watch.fn_goods_official('أنتيمون', ARRAY[1], 'es') -> 0 ->> 't') = 'antimonio', 'Spanish';
  ASSERT watch.fn_goods_official('ا?دارة العقارات', ARRAY[36], 'en') -> 0 ->> 'no' = '360032', 'an item printed with a ? is first written as the list writes it: ' || watch.fn_goods_official('ا?دارة العقارات', ARRAY[36], 'en')::text;
  ASSERT watch.fn_goods_official('', ARRAY[1], 'fr') = '[]'::jsonb AND watch.fn_goods_official('أنتيمون', ARRAY[1], 'french') = '[]'::jsonb, 'nothing asked, nothing given';
END $$;
ROLLBACK;
\echo ALL 0190 TESTS PASSED

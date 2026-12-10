-- Tests for migration 0186: the 45 class headings are held in Arabic and a goods text that is a part of a heading
-- is written as the heading writes it.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM registry.nice_class WHERE heading_text ->> 'ar' IS NOT NULL) = 45, 'every class has its heading';
  ASSERT (SELECT heading_text ->> 'ar' FROM registry.nice_class WHERE number = 25) = 'الملابس، لباس القدم، غطاء للرأس.', 'class 25 as the ministry writes it';
  ASSERT (SELECT heading ->> 'en' FROM registry.nice_class WHERE number = 25) = 'Class 25', 'the short label is unchanged';
  ASSERT (SELECT heading_text ->> 'ar' FROM registry.nice_class WHERE number = 30) LIKE '%الملح، التوابل، البهارات، الأعشاب المحفوظة%', 'class 30';
  ASSERT watch.fn_goods_item_from_list('المركبات وا?جهزة النقل البري أو الجوي أو المائي') = 'المركبات وأجهزة النقل البري أو الجوي أو المائي', 'a part of a heading printed with a ?: ' || COALESCE(watch.fn_goods_item_from_list('المركبات وا?جهزة النقل البري أو الجوي أو المائي'), 'null');
  ASSERT watch.fn_goods_word_from_list('والم?حية', 'وأجهزة') = 'والملاحية', 'a word of a heading, as the heading writes it: ' || COALESCE(watch.fn_goods_word_from_list('والم?حية', 'وأجهزة'), 'null');
END $$;
ROLLBACK;
\echo ALL 0186 TESTS PASSED

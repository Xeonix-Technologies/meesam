-- Tests for migration 0188: the class texts are held for 2026 and for 2027, and the general remarks for 2027.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM registry.nice_class_version WHERE version = '2026' AND heading ?& ARRAY['ar', 'en', 'fr', 'es']) = 45, '2026: 45 classes, four languages';
  ASSERT (SELECT count(*) FROM registry.nice_class_version WHERE version = '2027' AND heading ?& ARRAY['en', 'fr', 'es'] AND note ?& ARRAY['en', 'fr', 'es'] AND NOT heading ? 'ar') = 45, '2027: 45 classes, three languages, no Arabic';
  ASSERT (SELECT heading ->> 'en' FROM registry.nice_class_version WHERE version = '2027' AND number = 25) = 'Clothing, footwear, headwear.', '2027, class 25';
  ASSERT (SELECT jsonb_array_length(heading_items -> 'en') FROM registry.nice_class_version WHERE version = '2027' AND number = 1) = 8, 'the heading''s items are kept';
  ASSERT (SELECT note ->> 'fr' FROM registry.nice_class_version WHERE version = '2027' AND number = 1) LIKE '%Cette classe ne comprend pas notamment :%', 'the note with WIPO''s own labels';
  ASSERT (SELECT heading ->> 'en' FROM registry.nice_class_version WHERE version = '2027' AND number = 9) IS DISTINCT FROM (SELECT heading ->> 'en' FROM registry.nice_class_version WHERE version = '2026' AND number = 9), 'class 9 is worded anew in 2027';
  ASSERT (SELECT body ?& ARRAY['en', 'fr', 'es'] AND char_length(body ->> 'en') > 3000 FROM registry.nice_general_remarks WHERE version = '2027'), 'the general remarks';
  ASSERT (SELECT heading_text ->> 'en' FROM registry.nice_class WHERE number = 25) = 'Clothing, footwear, headwear.', 'the class table itself is unchanged';
END $$;
ROLLBACK;
\echo ALL 0188 TESTS PASSED

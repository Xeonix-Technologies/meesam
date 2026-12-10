-- Tests for migration 0187: every class has its heading in four languages and its explanatory note in three.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM registry.nice_class WHERE heading_text ?& ARRAY['ar', 'en', 'fr', 'es'] AND note ?& ARRAY['en', 'fr', 'es']) = 45, 'all 45 classes, all languages';
  ASSERT (SELECT heading_text ->> 'en' FROM registry.nice_class WHERE number = 25) = 'Clothing, footwear, headwear.', 'English, class 25';
  ASSERT (SELECT heading_text ->> 'fr' FROM registry.nice_class WHERE number = 25) = 'Vêtements, articles chaussants, chapellerie.', 'French, class 25';
  ASSERT (SELECT heading_text ->> 'es' FROM registry.nice_class WHERE number = 38) = 'Servicios de telecomunicaciones.', 'Spanish, class 38';
  ASSERT (SELECT heading_text ->> 'ar' FROM registry.nice_class WHERE number = 25) = 'الملابس، لباس القدم، غطاء للرأس.', 'the Arabic heading is kept';
  ASSERT (SELECT note ->> 'en' FROM registry.nice_class WHERE number = 1) LIKE 'Class 1 includes mainly chemical products%', 'the note, English';
  ASSERT (SELECT min(char_length(note ->> 'es')) FROM registry.nice_class) > 300, 'no empty note';
END $$;
ROLLBACK;
\echo ALL 0187 TESTS PASSED

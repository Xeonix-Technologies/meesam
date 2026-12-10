-- Tests for migration 0189: Türkiye's groups of goods and services by class are held for 2026 and 2024.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026') = 336, 'the 2026 list: ' || (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026');
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2024') = 335, 'the 2024 list';
  ASSERT (SELECT count(DISTINCT class_number) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026') = 45, 'every class';
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 25 AND seq = 2) = 'Ayak giysileri: ayakkabılar, terlikler, sandaletler.', 'Turkish letters are kept';
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 25) = 4 AND (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2024' AND class_number = 25) = 3, 'class 25 gained a group in 2026';
END $$;
ROLLBACK;
\echo ALL 0189 TESTS PASSED

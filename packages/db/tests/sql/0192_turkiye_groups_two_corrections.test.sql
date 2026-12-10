-- Tests for migration 0192: class 12's first group is whole. Its change to class 41 was taken back by 0193, which tests that class.
BEGIN;
DO $$ DECLARE n integer; a text; BEGIN
  SELECT count(*) INTO n FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND lang = 'tr';
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12) = 19, 'class 12 has 19 groups';
  SELECT body INTO a FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 1;
  ASSERT a ~ '^Motorlu kara taşıtları' AND a ~ 'fren disk ve balataları' AND a ~ 'çekme olanlar dahil\)\.$', 'class 12, group 1 is whole: ' || right(a, 60);
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 2) ~ '^Bisikletler', 'class 12, group 2 is the bicycles';
  ASSERT (SELECT count(*) FROM (SELECT class_number, seq FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' GROUP BY 1, 2 HAVING count(*) > 1) x) = 0, 'no place is held twice';
END $$;
ROLLBACK;
\echo ALL 0192 TESTS PASSED

-- Tests for migration 0192: class 12's first group is whole, class 41's first two groups are two, the count is unchanged.
BEGIN;
DO $$ DECLARE n integer; a text; BEGIN
  SELECT count(*) INTO n FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND lang = 'tr';
  ASSERT n = 337, 'the 2026 list still has 337 groups: ' || n;
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12) = 19, 'class 12 has 19 groups';
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41) = 8, 'class 41 has 8 groups';
  SELECT body INTO a FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 1;
  ASSERT a ~ '^Motorlu kara taşıtları' AND a ~ 'fren disk ve balataları' AND a ~ 'çekme olanlar dahil\)\.$', 'class 12, group 1 is whole: ' || right(a, 60);
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 2) ~ '^Bisikletler', 'class 12, group 2 is the bicycles';
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 1) ~ 'yaşam koçluğu \(eğitim\) hizmetleri,$', 'class 41, group 1 ends where the office ends it';
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 2) ~ '^Sempozyum, konferans', 'class 41, group 2 is the symposiums';
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 3) ~ '^Spor, kültür', 'class 41, group 3 is sport and culture';
  ASSERT (SELECT count(*) FROM (SELECT class_number, seq FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' GROUP BY 1, 2 HAVING count(*) > 1) x) = 0
     AND (SELECT max(seq) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number IN (12, 41)) = 19, 'the places run on without a gap';
END $$;
ROLLBACK;
\echo ALL 0192 TESTS PASSED

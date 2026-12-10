-- Tests for migration 0193: class 41 of the 2026 list has the 7 groups the office's page shows; class 12 keeps its 19.
BEGIN;
DO $$ DECLARE a text; BEGIN
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026') = 336, 'the 2026 list has 336 groups';
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41) = 7, 'class 41 has 7 groups';
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12) = 19, 'class 12 has 19 groups';
  ASSERT (SELECT count(*) FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number IN (32, 35, 37, 45) GROUP BY class_number ORDER BY class_number LIMIT 1) = 4, 'class 32 has 4 groups';
  ASSERT (SELECT array_agg(n ORDER BY c) FROM (SELECT class_number c, count(*) n FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number IN (1, 2, 9, 35, 37, 45) GROUP BY 1) x) = ARRAY[5, 3, 16, 5, 13, 10]::bigint[],
    'classes 1, 2, 9, 35, 37 and 45 have the numbers of groups the office''s page shows';
  SELECT body INTO a FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 1;
  ASSERT a = 'Eğitim ve öğretim hizmetleri, yaşam koçluğu (eğitim) hizmetleri, Sempozyum, konferans, kongre ve seminer düzenleme, idare hizmetleri.', '41.01 as the office shows it: ' || a;
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 2) ~ '^Spor, kültür', '41.02 is sport and culture';
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 7) = 'Tercüme hizmetleri.', '41.07 is translation';
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 9 AND seq = 12) = 'Yangın söndürme aletleri ve cihazları (yangın söndürme hortumları dahil).', '09.12 as the office shows it';
  ASSERT (SELECT body FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 45 AND seq = 10) = 'Astroloji danışmanlığı hizmetleri, ruhsal (spiritüel) danışmanlık hizmetleri.', '45.10 as the office shows it';
END $$;
ROLLBACK;
\echo ALL 0193 TESTS PASSED

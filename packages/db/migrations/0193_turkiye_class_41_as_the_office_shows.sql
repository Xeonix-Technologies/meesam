-- 0193: Türkiye, class 41 of the 2026 list as the office itself shows it. Migration 0192 made the first group two
-- groups, on the strength of the office's 2024 file. The office's own page for the 2026 list
-- (turkpatent.gov.tr/marka-nice-siniflandirma, seen by the Founder on 10 Dec 2026) shows class 41 with 7 groups, the
-- first being "Eğitim ve öğretim hizmetleri, yaşam koçluğu (eğitim) hizmetleri, Sempozyum, konferans, kongre ve
-- seminer düzenleme, idare hizmetleri." as one group (41.01). The 2026 list is the authority for 2026: the two are one
-- again. The class 12 correction of 0192 stands. The 2026 list has 336 groups.
BEGIN;

DO $$ DECLARE a text; b text; BEGIN
  SELECT body INTO a FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 1 AND lang = 'tr';
  SELECT body INTO b FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 2 AND lang = 'tr';
  IF a IS NOT NULL AND b ~ '^Sempozyum, ' AND a !~ 'Sempozyum' THEN
    UPDATE registry.nice_list_group SET body = a || ' ' || b WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 1 AND lang = 'tr';
    DELETE FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 2 AND lang = 'tr';
    UPDATE registry.nice_list_group SET seq = seq + 999 WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq > 2 AND lang = 'tr';
    UPDATE registry.nice_list_group SET seq = seq - 1000 WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq > 999 AND lang = 'tr';
  END IF;
END $$;

COMMIT;

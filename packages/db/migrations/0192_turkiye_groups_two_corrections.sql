-- 0192: two corrections to Türkiye's 2026 groups as loaded by 0189 (found 10 Dec 2026 by comparing them with the
-- list of the Founder's Turkish agent, then with the office's own file):
--   * class 12: the first group was cut in two where the office's PDF turns the page; it is one group (12.01);
--   * class 41: the first two groups were joined, because the PDF sets them on following lines; the office's 2024
--     file prints them as two groups (41.01 education, 41.02 symposiums), the first ending with a comma as issued.
-- The wording is the office's, unchanged. The count stays 337: class 12 has 19 groups, class 41 has 8.
BEGIN;

DO $$ DECLARE a text; b text; BEGIN
  -- class 12: 1 and 2 are one group
  SELECT body INTO a FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 1 AND lang = 'tr';
  SELECT body INTO b FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 2 AND lang = 'tr';
  IF a IS NOT NULL AND b IS NOT NULL AND b ~ '^balataları' THEN
    UPDATE registry.nice_list_group SET body = a || ' ' || b WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 1 AND lang = 'tr';
    DELETE FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq = 2 AND lang = 'tr';
    UPDATE registry.nice_list_group SET seq = seq + 999 WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq > 2 AND lang = 'tr';
    UPDATE registry.nice_list_group SET seq = seq - 1000 WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 12 AND seq > 999 AND lang = 'tr';
  END IF;
  -- class 41: the first group is two
  SELECT body INTO a FROM registry.nice_list_group WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 1 AND lang = 'tr';
  IF a IS NOT NULL AND strpos(a, ' Sempozyum, ') > 0 THEN
    UPDATE registry.nice_list_group SET seq = seq + 1001 WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq > 1 AND lang = 'tr';
    UPDATE registry.nice_list_group SET seq = seq - 1000 WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq > 1000 AND lang = 'tr';
    UPDATE registry.nice_list_group SET body = left(a, strpos(a, ' Sempozyum, ') - 1) WHERE list_code = 'TR-TEBLIG-2026' AND class_number = 41 AND seq = 1 AND lang = 'tr';
    INSERT INTO registry.nice_list_group (list_code, class_number, seq, lang, body) VALUES ('TR-TEBLIG-2026', 41, 2, 'tr', substr(a, strpos(a, ' Sempozyum, ') + 1));
  END IF;
END $$;

COMMIT;

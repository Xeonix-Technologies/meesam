-- 0180: the AI readings may run on every issue (Founder, 9 Dec 2026: "run wider", after the cost of the first issue
-- was reported to him: UAE issue 355 with Haiku 5.5, words inside 855 pictures 159,790 tokens sent and 85,697
-- received, about USD 0.06; meanings of 1,114 wordings 24,211 sent and 139,764 received, about USD 0.07).
-- His word is recorded as a new engine_config version (rule 7): rules.logo_words.wider and rules.meaning.wider.
-- Nothing else changes: a reading is still started only by the watch operations lead, one issue at a time, and each
-- run still stops itself at its size ceiling.
BEGIN;

INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         jsonb_set(jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{logo_words,wider}', 'true'::jsonb, true), '{meaning,wider}', 'true'::jsonb, true)
    FROM watch.engine_config;

COMMIT;

-- 0231: a likeness of meaning alerts only when the whole meaning is alike (Founder ruling 19 Dec 2026, option B, after the
-- meanings of UAE issue 354 sent account A nine Medium alerts because "oro" is read as "gold": ASMACO GOLD and GOLD BULL
-- POINT GOLD against Oro Selekt). The figure of a likeness of meaning is the words' figure times rules.meaning.weight. At
-- 0.75 one shared word (80% as the first word of both) reached 60, the first figure of Medium, and was e-mailed. At 0.70 it
-- is 56: Low, listed on the trademark's Watch tab only. A whole meaning (100%) is 70: still Medium, still an alert.
-- A new version of the settings, as every change of a level is; alerts already raised stay until an issue is compared again.
BEGIN;

INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{meaning,weight}', '0.70'::jsonb, true)
    FROM watch.engine_config;

COMMIT;

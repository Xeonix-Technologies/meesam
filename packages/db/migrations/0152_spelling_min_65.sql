-- 0152: the least likeness of spelling that alerts on its own is 65% (Founder ruling 4 Dec 2026; was 70%, his ruling of
-- 22 Nov 2026). Measured on the Test bench before the ruling: US board decisions caught 667 → 675 of 875, false alerts on
-- 19,990 random pairs of unrelated real marks unchanged (22). A new engine_config version; nothing else changes.
BEGIN;
INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         (array_agg(rules ORDER BY version DESC))[1] || '{"spelling_alert_min": 0.65}'::jsonb
    FROM watch.engine_config;
COMMIT;

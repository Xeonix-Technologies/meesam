-- Tests for migration 0158: the US translation pairs, the bench's meanings and their scoring.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE v uuid; s jsonb; r record; BEGIN
  ASSERT (SELECT count(*) FROM watch.bench_pair WHERE source = 'ustr' AND expected = 'alert') = 2000, 'should-alert pairs';
  ASSERT (SELECT count(*) FROM watch.bench_pair WHERE source = 'ustr' AND expected = 'no_alert') = 2000, 'should-not pairs';
  ASSERT watch.fn_bench_wording('{"en": " Terrazza ", "ar": ""}') = 'Terrazza', 'the wording shown to the reader';
  DELETE FROM watch.bench_pair WHERE source <> 'ustr' OR ref NOT IN ('T158', 'T158/x');
  INSERT INTO watch.bench_pair (source, ref, a_text, b_text, expected) VALUES
    ('ustr', 'T158', '{"en": "Terrazzazz"}', '{"en": "veranda deck"}', 'alert'),
    ('ustr', 'T158/x', '{"en": "Terrazzazz"}', '{"en": "lemon"}', 'no_alert');
  INSERT INTO watch.bench_meaning (wording, meaning, model) VALUES
    ('Terrazzazz', '{"en": "veranda deck", "ar": null}', 'test'), ('veranda deck', '{"en": "veranda deck", "ar": null}', 'test'),
    ('lemon', '{"en": "lemon", "ar": null}', 'test');
  INSERT INTO watch.bench_run DEFAULT VALUES RETURNING id INTO v;
  s := watch.fn_bench_run_do(v);
  SELECT * INTO r FROM watch.bench_result WHERE run_id = v AND pair_id = (SELECT id FROM watch.bench_pair WHERE ref = 'T158');
  ASSERT r.mean_band = 'medium' AND r.mean_score = 0.70, 'same meaning reaches Medium at the 0.70 weight (0231): ' || row_to_json(r)::text;
  ASSERT r.band IN ('none', 'low'), 'the words alone do not: ' || r.band;
  SELECT * INTO r FROM watch.bench_result WHERE run_id = v AND pair_id = (SELECT id FROM watch.bench_pair WHERE ref = 'T158/x');
  ASSERT r.mean_band IN ('none', 'low'), 'another meaning does not: ' || row_to_json(r)::text;
  ASSERT (s -> 'ustr:alert' ->> 'mean_alerted')::int = 1 AND (s -> 'ustr:alert' ->> 'mean_either')::int = 1 AND (s -> 'ustr:no_alert' ->> 'mean_alerted')::int = 0, 'summary: ' || s::text;
END $$;
ROLLBACK;
\echo ALL 0158 TESTS PASSED

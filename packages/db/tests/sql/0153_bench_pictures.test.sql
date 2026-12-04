-- Tests for migration 0153: the picture test bench — pictures with vectors, picture-only pairs, scoring by the watch's levels.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t153.lead', platform.fn_staff_invite('lead@x153.test', 'Lead 153', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x153.test';
DELETE FROM watch.bench_pair;
DELETE FROM platform.job WHERE kind = 'watch.bench_pictures';
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t153.lead'), true);
DO $$ BEGIN PERFORM watch.fn_bench_pictures_request('cmad'); END $$;
RESET ROLE;
DO $$ BEGIN ASSERT (SELECT priority FROM platform.job WHERE kind = 'watch.bench_pictures') = 200, 'background work'; END $$;

SET LOCAL ROLE meesam_worker;
DO $$ DECLARE v text := '[' || array_to_string(array_fill(0.1::float8, ARRAY[767]), ',') || ',1]';
              w text := '[' || array_to_string(array_fill(0.1::float8, ARRAY[767]), ',') || ',-5]'; n integer; BEGIN
  -- a pair with wording and pictures, a pair with pictures only, a pair without wording or pictures (left out)
  n := watch.fn_bench_import_rows('cmad', '[{"ref": "p1", "a": {"en": "LOBO"}, "b": {"en": "LOBOX"}, "a_image_key": "bench/cmad/1.png", "b_image_key": "bench/cmad/2.png"},
                                           {"ref": "p2", "a": {}, "b": {}, "a_image_key": "bench/cmad/3.png", "b_image_key": "bench/cmad/4.png"},
                                           {"ref": "p3", "a": {}, "b": {}}]');
  ASSERT n = 2, 'pictures-only pairs come in: ' || n;
  ASSERT watch.fn_bench_import_rows('cmad', '[{"ref": "p1", "a": {"en": "LOBO"}, "b": {"en": "LOBOX"}, "a_image_key": "bench/cmad/1b.png", "b_image_key": "bench/cmad/2.png"}]') = 1, 'a held pair takes its pictures';
  ASSERT watch.fn_bench_image_add(ARRAY['bench/cmad/1b.png', 'bench/cmad/2.png', 'bench/cmad/3.png', 'bench/cmad/4.png', 'elsewhere/x.png']) = 4, 'only the bench''s own keys';
  ASSERT (SELECT count(*) FROM watch.fn_bench_images_pending(false, 100)) = 4, 'four waiting';
  PERFORM watch.fn_bench_image_set('bench/cmad/1b.png', 'siglip2', v, 'siglip2-x', 'aaaa');
  PERFORM watch.fn_bench_image_set('bench/cmad/2.png', 'siglip2', v, 'siglip2-x', 'bbbb');   -- the same vector: alike
  PERFORM watch.fn_bench_image_set('bench/cmad/3.png', 'siglip2', v, 'siglip2-x', 'cccc');
  PERFORM watch.fn_bench_image_set('bench/cmad/4.png', 'siglip2', w, 'siglip2-x', 'dddd');   -- another picture
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_bench_images_pending(false, 100)), 'none waiting';
  ASSERT (SELECT count(*) FROM watch.fn_bench_images_pending(true, 100)) = 4, 'DINOv3 still wanted where the service has it';
  PERFORM watch.fn_bench_image_set('bench/cmad/4.png', 'siglip2', NULL, NULL, NULL, 'cannot open');
  PERFORM watch.fn_bench_image_set('bench/cmad/4.png', 'siglip2', w, 'siglip2-x', 'dddd');
END $$;
RESET ROLE;
DO $$ DECLARE r uuid; s jsonb; BEGIN
  ASSERT (SELECT held || '/' || ready || '/' || failed FROM watch.fn_bench_images_state()) = '4/4/1', 'state: ' || (SELECT held || '/' || ready || '/' || failed FROM watch.fn_bench_images_state());
  UPDATE watch.bench_image SET failed = NULL WHERE key = 'bench/cmad/4.png';
  INSERT INTO watch.bench_run DEFAULT VALUES RETURNING id INTO r;
  s := watch.fn_bench_run_do(r) -> 'cmad:alert';
  ASSERT (s ->> 'pairs')::int = 1 AND (s ->> 'pic_pairs')::int = 2 AND (s ->> 'all_pairs')::int = 2, 'one pair scored by words, two by pictures: ' || s::text;
  ASSERT (s ->> 'pic_very_high')::int = 1 AND (s ->> 'pic_none')::int = 1, 'alike pictures Very high, others none: ' || s::text;
  ASSERT (SELECT pic_band FROM watch.bench_result x JOIN watch.bench_pair p ON p.id = x.pair_id WHERE x.run_id = r AND p.ref = 'p2') = 'none', 'the other picture';
  ASSERT (SELECT band IS NULL FROM watch.bench_result x JOIN watch.bench_pair p ON p.id = x.pair_id WHERE x.run_id = r AND p.ref = 'p2'), 'no words: no word band';
  ASSERT (s ->> 'either_alerted')::int >= 1, 'caught by words or pictures';
  ASSERT watch.fn_picture_band(0.99, NULL, false, (SELECT rules -> 'picture' FROM watch.engine_config ORDER BY version DESC LIMIT 1)) = 'very_high', 'the watch''s own levels';
END $$;
ROLLBACK;
\echo ALL 0153 TESTS PASSED

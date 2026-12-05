-- 0161 (Founder, 5 Dec 2026: "the images are MoET logo in all its bulletins"): pictures that are the page's, not a mark's.
-- Some issues print the ministry's heading (the emblem and "وزارة الاقتصاد") at a size the source's emblem rule did not
-- name, and the cutter took it as the picture of marks printed without one. Such a picture is the same in many marks.
-- * A sweep, per registry, finds pictures shared by many marks (the same perceptual hash in `page_image.min_marks` marks
--   or more, and pictures nearly identical to them by SigLIP 2, `page_image.siglip`), keeps their fingerprints
--   (watch.page_image), and takes them off the marks: the picture's key moves to `image_rejected`, its vectors are
--   cleared, so it is never compared again. The cutter (worker, now also skipping an image the file shows on three
--   pages or more) cuts those marks once more; a mark refused twice keeps no picture.
-- * What was built on them goes too: a picture match kept for such a mark is cleared and a picture-only alert nobody
--   acted on is withdrawn; a trademark's image taken from such a picture is set aside (not compared) and its account is
--   asked for its own; UAE picture pairs and bench pairs with such pictures are removed.
-- The sweep runs after each issue's pictures get their vectors (worker, before comparing) and once here for all.
BEGIN;

INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{picture,page_image}', '{"min_marks": 5, "siglip": 0.97}'::jsonb, true)
    FROM watch.engine_config;

CREATE TABLE watch.page_image (
  registry_id uuid NOT NULL REFERENCES registry.registry (id),
  phash       text NOT NULL,
  marks       integer NOT NULL,
  found_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (registry_id, phash)
);
ALTER TABLE watch.page_image ENABLE ROW LEVEL SECURITY;
CREATE POLICY page_image_read ON watch.page_image FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.page_image TO meesam_staff, meesam_admin;

CREATE FUNCTION watch.fn_page_images_sweep(p_registry_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
DECLARE cfg jsonb; v_min integer; v_sim float8; n integer := 0;
BEGIN
  SELECT rules -> 'picture' -> 'page_image' INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  v_min := GREATEST(2, COALESCE((cfg ->> 'min_marks')::int, 5));
  v_sim := LEAST(0.999, GREATEST(0.9, COALESCE((cfg ->> 'siglip')::float8, 0.97)));

  -- the fingerprints shared by many marks of the registry
  INSERT INTO watch.page_image (registry_id, phash, marks)
  SELECT p_registry_id, m.extraction ->> 'image_phash', count(*)::int FROM watch.published_mark m
   WHERE m.registry_id = p_registry_id AND m.extraction ->> 'image_phash' ~ '^[0-9a-f]{16}$'
   GROUP BY m.extraction ->> 'image_phash' HAVING count(*) >= v_min
  ON CONFLICT (registry_id, phash) DO UPDATE SET marks = GREATEST(watch.page_image.marks, EXCLUDED.marks);

  CREATE TEMP TABLE IF NOT EXISTS _page_hit (id uuid PRIMARY KEY, image_key text) ON COMMIT DROP;
  TRUNCATE _page_hit;
  -- the marks that carry one of them, and those whose picture is nearly identical to one of them
  INSERT INTO _page_hit (id, image_key)
  SELECT m.id, m.extraction ->> 'image_key' FROM watch.published_mark m JOIN watch.page_image p ON p.registry_id = m.registry_id AND p.phash = m.extraction ->> 'image_phash'
   WHERE m.registry_id = p_registry_id AND m.extraction ? 'image_key'
  ON CONFLICT DO NOTHING;
  INSERT INTO _page_hit (id, image_key)
  SELECT near.id, near.image_key
    FROM (SELECT DISTINCT ON (p.phash) m.siglip_embedding AS v FROM watch.page_image p JOIN watch.published_mark m ON m.registry_id = p.registry_id AND m.extraction ->> 'image_phash' = p.phash
           WHERE p.registry_id = p_registry_id AND m.siglip_embedding IS NOT NULL ORDER BY p.phash, m.id) r
    CROSS JOIN LATERAL (SELECT x.id, x.extraction ->> 'image_key' AS image_key, x.siglip_embedding <=> r.v AS dist FROM watch.published_mark x
                         WHERE x.registry_id = p_registry_id AND x.siglip_embedding IS NOT NULL ORDER BY x.siglip_embedding <=> r.v LIMIT 2000) near
   WHERE near.dist <= 1 - v_sim
  ON CONFLICT DO NOTHING;

  -- the picture leaves the mark; its key is kept as refused, and how often
  UPDATE watch.published_mark m
     SET extraction = (m.extraction - 'image_key' - 'image_w' - 'image_h' - 'has_image' - 'image_phash' - 'siglip_engine' - 'dino_engine')
                      || jsonb_build_object('image_rejected', jsonb_build_object('key', h.image_key, 'reason', 'page_image', 'at', now(),
                                            'times', COALESCE((m.extraction #>> '{image_rejected,times}')::int, 0) + 1)),
         siglip_embedding = NULL, dino_embedding = NULL
    FROM _page_hit h WHERE m.id = h.id AND m.registry_id = p_registry_id;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RETURN 0; END IF;

  -- what was built on them
  UPDATE watch.candidate c SET picture = NULL, score_image = NULL WHERE c.published_mark_id IN (SELECT id FROM _page_hit) AND c.picture IS NOT NULL;
  DELETE FROM watch.alert a USING watch.candidate c
   WHERE c.id = a.candidate_id AND a.status = 'new' AND c.published_mark_id IN (SELECT id FROM _page_hit)
     AND COALESCE(c.explanation ->> 'by', 'words') = 'picture';
  PERFORM watch.fn_alerts_settle();
  DELETE FROM watch.label_pair l WHERE l.kind = 'picture' AND (l.a_mark_id IN (SELECT id FROM _page_hit) OR l.b_mark_id IN (SELECT id FROM _page_hit));
  DELETE FROM watch.bench_pair b WHERE b.source = 'uae' AND (b.a_image_key IN (SELECT image_key FROM _page_hit) OR b.b_image_key IN (SELECT image_key FROM _page_hit));
  DELETE FROM watch.bench_image i WHERE i.key IN (SELECT image_key FROM _page_hit WHERE image_key IS NOT NULL);
  -- a trademark's image taken from such a picture is not compared; the account is asked for its own
  UPDATE core.record_image ri SET failed = 'page_image', siglip_embedding = NULL, dino_embedding = NULL, updated_at = now()
   WHERE encode(ri.phash, 'hex') IN (SELECT phash FROM watch.page_image WHERE registry_id = p_registry_id) AND ri.failed IS DISTINCT FROM 'page_image';
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_page_images_sweep(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_page_images_sweep(uuid) TO meesam_worker;

-- once now, for every registry, and the marks that lost a page picture are cut again with the corrected cutter
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT DISTINCT registry_id FROM watch.published_mark WHERE extraction ? 'image_phash' LOOP
    PERFORM watch.fn_page_images_sweep(r.registry_id);
  END LOOP;
  PERFORM platform.enqueue_job('watch.mark_pictures', jsonb_build_object('issue_id', i.issue_id), now(), 'watch.mark_pictures:recut0161:' || i.issue_id)
     FROM (SELECT DISTINCT issue_id FROM watch.published_mark WHERE extraction ? 'image_rejected' AND issue_id IS NOT NULL) i;
END $$;

COMMIT;

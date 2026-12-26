-- 0257 — the pictures of MoET's form since 7 Dec 2026
-- Found 26 Dec 2026 on the Founder's own files of issues 357 to 373. The new form's notices share their pages and
-- the file uses one image for every mark of an applicant that files the same logo, so three things went wrong with
-- the cutter made for the old form:
--   * the ministry's heading on page 1 (2881 x 547) was taken as the picture of each issue's first mark;
--   * a notice that begins on the page where the notice before it ends took that notice's picture;
--   * a logo used by three marks or more of one applicant was dropped as "the page's", and the sweep of 0161 would
--     refuse it again as a picture shared by five marks.
-- What changes:
--   * the form `accepted_2026` carries a picture rule of its own (`forms[].picture`): by position, the image that
--     stands inside the notice, nearest the line of its field "mark"; never the heading's size. Settings, data.
--   * the sweep counts a fingerprint as the page's only where the marks of `page_image.min_marks` different
--     applicants carry it. Nothing else of the sweep changes.
--   * once: the pictures the new form's marks were given are taken off with what was built on them (the same steps
--     as the sweep's), the fingerprints found since 7 Dec 2026 are forgotten, and each such issue is cut again.
-- No mark, wording or alert raised by words is touched.
BEGIN;

UPDATE watch.publication_source s
   SET fetch_spec = jsonb_set(s.fetch_spec, '{read,forms}', (
         SELECT jsonb_agg(CASE WHEN f ->> 'key' = 'accepted_2026'
                  THEN f || '{"picture": {"by": "position", "at": "mark", "min": 24, "not": [[2881, 547]]}}'::jsonb
                  ELSE f END ORDER BY ord)
           FROM jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') WITH ORDINALITY AS x(f, ord))), updated_at = now()
  FROM registry.registry g
 WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin'
   AND EXISTS (SELECT 1 FROM jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') f WHERE f ->> 'key' = 'accepted_2026');

CREATE OR REPLACE FUNCTION watch.fn_page_images_sweep(p_registry_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
DECLARE cfg jsonb; v_min integer; v_sim float8; n integer := 0;
BEGIN
  SELECT rules -> 'picture' -> 'page_image' INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  v_min := GREATEST(2, COALESCE((cfg ->> 'min_marks')::int, 5));
  v_sim := LEAST(0.999, GREATEST(0.9, COALESCE((cfg ->> 'siglip')::float8, 0.97)));

  -- the fingerprints shared by the marks of many applicants of the registry: one applicant's own logo, filed many times,
  -- is that applicant's mark and not the page's (0257); a mark with no applicant name counts as an applicant of its own
  INSERT INTO watch.page_image (registry_id, phash, marks)
  SELECT p_registry_id, m.extraction ->> 'image_phash', count(*)::int FROM watch.published_mark m
   WHERE m.registry_id = p_registry_id AND m.extraction ->> 'image_phash' ~ '^[0-9a-f]{16}$'
   GROUP BY m.extraction ->> 'image_phash'
  HAVING count(DISTINCT COALESCE(watch.fn_applicant_key(m.applicant_name), m.id::text)) >= v_min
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

-- once: the new form's marks start again without a picture
CREATE FUNCTION watch.fn_pictures_again_0257() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
DECLARE n integer := 0;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS _again (id uuid PRIMARY KEY, issue_id uuid, registry_id uuid, image_key text) ON COMMIT DROP;
  TRUNCATE _again;
  INSERT INTO _again
  SELECT m.id, m.issue_id, m.registry_id, COALESCE(m.extraction ->> 'image_key', m.extraction #>> '{image_rejected,key}')
    FROM watch.published_mark m
   WHERE m.extraction ->> 'part' = 'accepted_2026' AND (m.extraction ? 'image_key' OR m.extraction ? 'image_rejected');
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE watch.published_mark m
     SET extraction = m.extraction - 'image_key' - 'image_w' - 'image_h' - 'has_image' - 'image_phash' - 'siglip_engine' - 'dino_engine' - 'image_rejected',
         siglip_embedding = NULL, dino_embedding = NULL
    FROM _again h WHERE m.id = h.id AND m.registry_id = h.registry_id;
  UPDATE watch.candidate c SET picture = NULL, score_image = NULL WHERE c.published_mark_id IN (SELECT id FROM _again) AND c.picture IS NOT NULL;
  DELETE FROM watch.alert a USING watch.candidate c
   WHERE c.id = a.candidate_id AND a.status = 'new' AND c.published_mark_id IN (SELECT id FROM _again)
     AND COALESCE(c.explanation ->> 'by', 'words') = 'picture';
  PERFORM watch.fn_alerts_settle();
  DELETE FROM watch.label_pair l WHERE l.kind = 'picture' AND (l.a_mark_id IN (SELECT id FROM _again) OR l.b_mark_id IN (SELECT id FROM _again));
  DELETE FROM watch.bench_pair b WHERE b.source = 'uae' AND (b.a_image_key IN (SELECT image_key FROM _again) OR b.b_image_key IN (SELECT image_key FROM _again));
  DELETE FROM watch.bench_image i WHERE i.key IN (SELECT image_key FROM _again WHERE image_key IS NOT NULL);
  -- the fingerprints the sweep kept since the new form began were counted the old way
  DELETE FROM watch.page_image p WHERE p.found_at >= DATE '2026-12-07' AND p.registry_id IN (SELECT DISTINCT registry_id FROM _again);
  -- half an hour later, so that the worker that cuts them is the one that knows the form's own rule
  PERFORM platform.enqueue_job('watch.mark_pictures', jsonb_build_object('issue_id', i.issue_id), now() + interval '30 minutes', 'watch.mark_pictures:recut0257:' || i.issue_id)
     FROM (SELECT DISTINCT issue_id FROM _again WHERE issue_id IS NOT NULL) i;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_pictures_again_0257() FROM PUBLIC;
SELECT watch.fn_pictures_again_0257();

COMMIT;

-- 0260 — a picture found inside its own notice is never taken off as "the page's"
-- Seen on staging 26 Dec 2026: issue 359 of MoET's new form kept 51 pictures of 56, and the worker did not try the
-- five again, which is what happens to a mark whose picture the sweep of page pictures refused twice. The file gives
-- all 56 their picture, and none of them shares a fingerprint with another applicant's. The fingerprints the sweep
-- holds were collected under the old rule (five marks, whoever filed them), so they hold real logos of applicants
-- that file often, and a new mark with such a logo, or one the model sees as nearly the same, lost its picture.
-- In a form that finds its pictures by position (`forms[].picture.by = "position"`) the picture stands between the
-- notice's own first and last line and the heading's size is refused by the form's rule, so the sweep now leaves the
-- marks of such a form alone: they are not counted, not taken off, and nothing is measured against them.
-- Once: the refusals written on new-form marks are removed and their issues are cut again. The old form is as before.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_page_images_sweep(p_registry_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
DECLARE cfg jsonb; v_min integer; v_sim float8; n integer := 0; v_placed text[];
BEGIN
  SELECT rules -> 'picture' -> 'page_image' INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  v_min := GREATEST(2, COALESCE((cfg ->> 'min_marks')::int, 5));
  v_sim := LEAST(0.999, GREATEST(0.9, COALESCE((cfg ->> 'siglip')::float8, 0.97)));
  -- the forms whose pictures are found by where they stand inside the notice: such a picture is never the page's (0260)
  SELECT COALESCE(array_agg(DISTINCT f ->> 'key'), '{}') INTO v_placed
    FROM watch.publication_source s
    CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.fetch_spec -> 'read' -> 'forms') = 'array' THEN s.fetch_spec -> 'read' -> 'forms' ELSE '[]'::jsonb END) f
   WHERE s.registry_id = p_registry_id AND f -> 'picture' ->> 'by' = 'position';

  -- the fingerprints shared by the marks of many applicants of the registry: one applicant's own logo, filed many times,
  -- is that applicant's mark and not the page's (0257); a mark with no applicant name counts as an applicant of its own
  INSERT INTO watch.page_image (registry_id, phash, marks)
  SELECT p_registry_id, m.extraction ->> 'image_phash', count(*)::int FROM watch.published_mark m
   WHERE m.registry_id = p_registry_id AND m.extraction ->> 'image_phash' ~ '^[0-9a-f]{16}$' AND NOT (COALESCE(m.extraction ->> 'part', '') = ANY (v_placed))
   GROUP BY m.extraction ->> 'image_phash'
  HAVING count(DISTINCT COALESCE(watch.fn_applicant_key(m.applicant_name), m.id::text)) >= v_min
  ON CONFLICT (registry_id, phash) DO UPDATE SET marks = GREATEST(watch.page_image.marks, EXCLUDED.marks);

  CREATE TEMP TABLE IF NOT EXISTS _page_hit (id uuid PRIMARY KEY, image_key text) ON COMMIT DROP;
  TRUNCATE _page_hit;
  -- the marks that carry one of them, and those whose picture is nearly identical to one of them
  INSERT INTO _page_hit (id, image_key)
  SELECT m.id, m.extraction ->> 'image_key' FROM watch.published_mark m JOIN watch.page_image p ON p.registry_id = m.registry_id AND p.phash = m.extraction ->> 'image_phash'
   WHERE m.registry_id = p_registry_id AND m.extraction ? 'image_key' AND NOT (COALESCE(m.extraction ->> 'part', '') = ANY (v_placed))
  ON CONFLICT DO NOTHING;
  INSERT INTO _page_hit (id, image_key)
  SELECT near.id, near.image_key
    FROM (SELECT DISTINCT ON (p.phash) m.siglip_embedding AS v FROM watch.page_image p JOIN watch.published_mark m ON m.registry_id = p.registry_id AND m.extraction ->> 'image_phash' = p.phash
           WHERE p.registry_id = p_registry_id AND m.siglip_embedding IS NOT NULL ORDER BY p.phash, m.id) r
    CROSS JOIN LATERAL (SELECT x.id, x.extraction ->> 'image_key' AS image_key, x.siglip_embedding <=> r.v AS dist FROM watch.published_mark x
                         WHERE x.registry_id = p_registry_id AND x.siglip_embedding IS NOT NULL AND NOT (COALESCE(x.extraction ->> 'part', '') = ANY (v_placed)) ORDER BY x.siglip_embedding <=> r.v LIMIT 2000) near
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

UPDATE watch.published_mark m SET extraction = m.extraction - 'image_rejected'
 WHERE m.extraction ->> 'part' = 'accepted_2026' AND m.extraction ? 'image_rejected';
SELECT watch.fn_pictures_missing_0259();

COMMIT;

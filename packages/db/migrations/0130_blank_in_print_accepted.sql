-- 0130 — A mark whose classes the registry itself left blank is accepted, with a note
-- Founder ruling 1 Dec 2026 ("yes accept with the note"). In the international section of the UAE bulletin the ministry
-- prints some entries with "Class(es) :" and "Goods and Services:" and nothing after them (seen: IR 1833106, the last
-- entry of issue 348; one such mark was left waiting in almost every issue). The reading is certain; the notice is
-- incomplete. The reader now says which labels were printed blank (extraction.not_printed, written by the worker), and
-- such a mark counts as complete for acceptance: the class is information only, never a gate (ruling of 22 Nov 2026).
-- Everything else is as before: a number, full confidence, read by rules, and the source's own setting. A mark whose
-- classes the reader could not find where the registry did print them still waits for a person.
-- The function is 0120's with one condition widened. No schema change.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_read_run_accept(p_run_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE r record; n integer;
BEGIN
  -- a past issue (0118): what is read complete is accepted without a person, whatever the source's own setting
  SELECT u.id, u.issue_id, u.from_page, CASE WHEN i.past THEN 'complete' ELSE s.fetch_spec -> 'read' ->> 'accept' END AS accept INTO r
    FROM watch.read_run u JOIN watch.publication_issue i ON i.id = u.issue_id JOIN watch.publication_source s ON s.id = i.source_id
   WHERE u.id = p_run_id AND u.model = 'rules';
  IF r.id IS NULL OR r.accept IS NULL OR r.accept NOT IN ('complete_and_listed', 'complete') THEN RETURN 0; END IF;
  PERFORM set_config('meesam.bulk_compare', 'on', true);
  WITH idx AS (
    SELECT DISTINCT core.fn_number_key(x ->> 'application_no') AS k
      FROM watch.read_part p, jsonb_array_elements(CASE WHEN jsonb_typeof(p.result -> 'rows') = 'array' THEN p.result -> 'rows' ELSE '[]'::jsonb END) x
     WHERE p.run_id = p_run_id AND p.kind = 'index' AND p.status = 'done'),
  done AS (
    UPDATE watch.published_mark m
       SET verify_state = 'waived', extraction = m.extraction || jsonb_build_object('accepted', 'rules', 'accepted_at', now()), updated_at = now()
     WHERE m.issue_id = r.issue_id AND m.verify_state = 'ai_extracted' AND m.extraction ->> 'run_id' = p_run_id::text AND m.extraction ->> 'read_by' IN ('codes', 'labels')
       AND m.extraction ->> 'confidence' = '1' AND m.application_no IS NOT NULL
       -- its classes, or the registry's own blank where it printed the label and nothing after it (0130)
       AND (cardinality(m.classes) > 0 OR COALESCE(m.extraction -> 'not_printed' ? 'classes', false))
       -- "complete_and_listed", a whole issue: the number must be in the office's own list; some pages only, or "complete": completeness decides
       AND (r.accept = 'complete' OR r.from_page IS NOT NULL OR core.fn_number_key(m.application_no) IN (SELECT k FROM idx))
    RETURNING 1)
  SELECT count(*)::int INTO n FROM done;
  PERFORM set_config('meesam.bulk_compare', '', true);
  IF n > 0 THEN PERFORM platform.enqueue_job('watch.compare_issue', jsonb_build_object('issue_id', r.issue_id), now(), 'watch.compare_issue:' || r.issue_id); END IF;
  -- a past issue whose file was replaced (0120): what the full set does not carry is taken out
  BEGIN
    PERFORM watch.fn_issue_sweep(p_run_id);
  EXCEPTION WHEN OTHERS THEN
    UPDATE watch.publication_issue SET recovery_log = recovery_log || jsonb_build_object('at', now(), 'step', 'swept', 'outcome', 'not swept: ' || left(SQLERRM, 200)) WHERE id = r.issue_id;
  END;
  RETURN n;
END $$;

COMMIT;

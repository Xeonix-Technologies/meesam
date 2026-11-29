-- 0123 — A reading counts the marks it met again, not only the ones it stored
-- Found 29 Nov 2026: the UAE issue 348, completed and read again, showed "2274 entries found, 1 marks read". The
-- marks accepted by the first reading are kept as they are and only stamped by the new one (0120), and the count
-- looked at the marks the reading itself had stored. The count now takes the stamp too (as 0067 otherwise).
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_read_run_outcome(p_run_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, core, public, pg_temp AS $$
  WITH run AS (SELECT u.id, u.issue_id, u.entries_found FROM watch.read_run u WHERE u.id = p_run_id),
  idx AS (
    SELECT DISTINCT ON (core.fn_number_key(x ->> 'application_no')) core.fn_number_key(x ->> 'application_no') AS k, x ->> 'application_no' AS no,
           CASE WHEN x ->> 'class' ~ '^\d{1,2}$' THEN (x ->> 'class')::int END AS class, x ->> 'page' AS page
      FROM watch.read_part p, jsonb_array_elements(CASE WHEN jsonb_typeof(p.result -> 'rows') = 'array' THEN p.result -> 'rows' ELSE '[]'::jsonb END) x
     WHERE p.run_id = p_run_id AND p.kind = 'index' AND p.status = 'done' AND core.fn_number_key(x ->> 'application_no') IS NOT NULL
     ORDER BY core.fn_number_key(x ->> 'application_no')),
  got AS (
    SELECT core.fn_number_key(m.application_no) AS k, m.application_no AS no, m.classes, m.extraction ->> 'page' AS page
      FROM watch.published_mark m JOIN run ON m.issue_id = run.issue_id
     WHERE COALESCE(m.extraction ->> 'seen_run', m.extraction ->> 'run_id') = p_run_id::text)
  SELECT jsonb_build_object(
    'index_read', EXISTS (SELECT 1 FROM watch.read_part p WHERE p.run_id = p_run_id AND p.kind = 'index'),
    'index_rows', (SELECT count(*) FROM idx),
    'marks', (SELECT count(*) FROM got),
    'without_number', (SELECT count(*) FROM got WHERE k IS NULL),
    'entry_pages', (SELECT entries_found FROM run),
    'missing', COALESCE((SELECT jsonb_agg(jsonb_build_object('no', i.no, 'class', i.class, 'page', i.page) ORDER BY i.no)
                           FROM idx i WHERE NOT EXISTS (SELECT 1 FROM got g WHERE g.k = i.k)), '[]'::jsonb),
    'not_in_index', COALESCE((SELECT jsonb_agg(jsonb_build_object('no', g.no, 'page', g.page) ORDER BY g.no)
                                FROM got g WHERE g.k IS NOT NULL AND EXISTS (SELECT 1 FROM idx) AND NOT EXISTS (SELECT 1 FROM idx i WHERE i.k = g.k)), '[]'::jsonb),
    'class_differs', COALESCE((SELECT jsonb_agg(jsonb_build_object('no', g.no, 'index', i.class, 'read', to_jsonb(g.classes)) ORDER BY g.no)
                                 FROM got g JOIN idx i ON i.k = g.k WHERE i.class IS NOT NULL AND NOT (i.class = ANY (g.classes))), '[]'::jsonb),
    'pages_not_read', COALESCE((SELECT jsonb_agg(jsonb_build_object('from', p.from_page, 'to', p.to_page, 'kind', p.kind, 'why', left(p.error, 200)) ORDER BY p.seq)
                                  FROM watch.read_part p WHERE p.run_id = p_run_id AND p.status <> 'done'), '[]'::jsonb))
$$;

COMMIT;

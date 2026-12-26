-- 0254 — Telling an account of another application of its mark: the look-up goes by the indexes
-- Found on staging 25 and 26 Dec 2026 with the first issues of MoET's new form (358, 359): accepting the marks of
-- an issue never came back (more than twelve minutes for 27 marks; stopped at three minutes for 56). The place was
-- watch.fn_same_mark_tell, at its first query: one statement joined the accepted mark to every mark of the same
-- applicant, those to the trademark records by number, and those to the accounts, and with some 145,000 marks
-- held the planner walked it the slow way for each mark. 0222 cured the same fault in fn_same_mark_pairs; this
-- query was left as it was. It is now taken in steps, each of which has its index:
--   1. the accepted mark's own registry and applicant key (one row);
--   2. the numbers the registry printed under that applicant (published_mark_applicant_fold);
--   3. the trademark records that carry one of those numbers (record_application_key, record_registration_key);
--   4. the accounts that hold those records.
-- What is told, to whom and when is unchanged; only the way of finding the accounts.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_same_mark_tell(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp SET jit = off AS $$
DECLARE a record; p record; v_id uuid; n integer := 0; v_registry uuid; v_key text;
BEGIN
  IF (SELECT i.past FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id WHERE m.id = p_mark_id) IS NOT FALSE THEN RETURN 0; END IF;
  SELECT m.registry_id, watch.fn_applicant_key(COALESCE(m.applicant_read, m.applicant_name)) INTO v_registry, v_key
    FROM watch.published_mark m WHERE m.id = p_mark_id AND m.applicant_name IS NOT NULL;
  IF v_key IS NULL THEN RETURN 0; END IF;
  FOR a IN
    WITH own AS MATERIALIZED (
      SELECT DISTINCT core.fn_number_key(o.application_no) AS k
        FROM watch.published_mark o
       WHERE o.registry_id = v_registry AND o.applicant_name IS NOT NULL
         AND watch.fn_applicant_key(COALESCE(o.applicant_read, o.applicant_name)) = v_key
         AND o.id <> p_mark_id AND o.application_no IS NOT NULL
      OFFSET 0),
    held AS MATERIALIZED (
      SELECT r.id FROM own JOIN core.record r
          ON r.registry_id = v_registry AND r.application_no IS NOT NULL AND core.fn_number_key(r.application_no) = own.k
       WHERE own.k IS NOT NULL AND r.removed_at IS NULL
      UNION
      SELECT r.id FROM own JOIN core.record r
          ON r.registry_id = v_registry AND r.registration_no IS NOT NULL AND core.fn_number_key(r.registration_no) = own.k
       WHERE own.k IS NOT NULL AND r.removed_at IS NULL)
    SELECT DISTINCT v.account_id FROM held h JOIN core.v_record_access v ON v.record_id = h.id AND v.account_id IS NOT NULL
  LOOP
    SELECT * INTO p FROM watch.fn_same_mark_pairs(a.account_id, NULL, p_mark_id) LIMIT 1;
    CONTINUE WHEN NOT FOUND;
    INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, mark_id, told)
    VALUES (p.record_id, a.account_id, p.registry_id, p.publication_date, 'same_mark', p.number_key, p.mark_id, true)
    ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NOT NULL THEN
      n := n + 1;
      INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
      VALUES (a.account_id, 'in_app', 'registry_news', p.record_id,
              jsonb_build_object('news_id', v_id, 'part', 'same_mark', 'registry_id', p.registry_id, 'publication_date', p.publication_date), 'registry_news:' || v_id);
    END IF;
    v_id := NULL;
  END LOOP;
  RETURN n;
END $$;

COMMIT;

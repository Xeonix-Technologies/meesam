-- 0205: no watch alert for the account's own other application (Founder ruling 12 Dec 2026, option A).
-- Scenario 5: Oro Selekt 462101 was alerted, Very high, against Oro Selekt 468891, which the registry printed with the
-- same applicant and the same wording: the owner's own mark in another class. Such a number already has its place, on
-- "Other applications of your marks" (0165). The compare functions already raise no alert for the record's own number
-- or where the printed applicant is the record's owner as typed; this adds the case the registry itself shows: the
-- published mark has the same applicant as printed (or as read, 0169) and the same wording as the published mark that
-- carries the record's own number. Only that: another applicant, or another wording, alerts as before.
CREATE FUNCTION watch.fn_same_applicant_mark(p_record_id uuid, p_mark_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1
      FROM core.record r
      JOIN watch.published_mark own ON own.registry_id = r.registry_id AND own.verify_state <> 'ai_extracted'
           AND core.fn_number_key(own.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
      JOIN watch.published_mark m ON m.id = p_mark_id AND m.registry_id = own.registry_id AND m.id <> own.id
           AND watch.fn_applicant_key(COALESCE(m.applicant_read, m.applicant_name)) = watch.fn_applicant_key(COALESCE(own.applicant_read, own.applicant_name))
           AND (watch.fn_wording_key(m.mark_text_norm ->> 'en') = watch.fn_wording_key(own.mark_text_norm ->> 'en')
                OR watch.fn_wording_key(m.mark_text_norm ->> 'ar') = watch.fn_wording_key(own.mark_text_norm ->> 'ar'))
     WHERE r.id = p_record_id)
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_same_applicant_mark(uuid, uuid) FROM PUBLIC;

-- One place for every way an alert is made (words, pictures, words in a logo, meaning): the row is not written.
CREATE FUNCTION watch.trg_alert_same_applicant() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_mark uuid;
BEGIN
  SELECT c.published_mark_id INTO v_mark FROM watch.candidate c WHERE c.id = NEW.candidate_id ORDER BY c.created_at LIMIT 1;
  IF v_mark IS NOT NULL AND watch.fn_same_applicant_mark(NEW.record_id, v_mark) THEN
    INSERT INTO watch.own_filing_suppression (record_id, published_mark_id) VALUES (NEW.record_id, v_mark) ON CONFLICT DO NOTHING;
    RETURN NULL;
  END IF;
  RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION watch.trg_alert_same_applicant() FROM PUBLIC;
-- named to run before the other BEFORE INSERT triggers of the table
CREATE TRIGGER alert_a_same_applicant BEFORE INSERT ON watch.alert FOR EACH ROW EXECUTE FUNCTION watch.trg_alert_same_applicant();

-- The alerts of this kind already raised and not yet dealt with leave the list (as 0121 did for its own case).
WITH mine AS (
  SELECT a.id, a.record_id, c.published_mark_id FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id
   WHERE a.status = 'new' AND watch.fn_same_applicant_mark(a.record_id, c.published_mark_id)
     AND NOT EXISTS (SELECT 1 FROM core.timer t WHERE t.alert_id = a.id) AND NOT EXISTS (SELECT 1 FROM watch.alert_feedback f WHERE f.alert_id = a.id)),
kept AS (
  INSERT INTO watch.own_filing_suppression (record_id, published_mark_id) SELECT DISTINCT record_id, published_mark_id FROM mine ON CONFLICT DO NOTHING),
gone AS (
  DELETE FROM watch.alert a USING mine WHERE a.id = mine.id RETURNING a.id)
DELETE FROM platform.notification n USING gone WHERE n.kind = 'alert_new' AND n.payload ->> 'alert_id' = gone.id::text;

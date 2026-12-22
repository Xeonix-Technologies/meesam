-- 0246: the Timeline's lines about an agency's appointment (Founder, 22 Dec 2026: "fix the appointment lines").
-- Seen on Oro Selekt after scenario 14: two identical lines "an agency now manages this trademark", no agency named,
-- and no line when the appointment with the second agency was ended. Three causes, three changes:
--   1. The audit writes one edit line per counterparty of a trademark, so a trademark with two agencies showed every
--      edit twice. The Timeline now shows one (apps/web/lib/records.ts); nothing is changed in what is stored.
--   2. The line did not say which agency. core.fn_timeline_agency gives the agency's name to the appointment's own two
--      parties only, so the owner reads the name and an agency is shown nothing of another agency's appointment
--      (ruling of 21 Dec 2026, "One trademark, several agencies").
--   3. Ending an appointment changed the appointment alone, so the trademarks it covered said nothing. Its trademarks
--      are now taken off it at that moment, which writes the line "no longer manages this trademark" on each.
BEGIN;

CREATE FUNCTION core.fn_timeline_agency(p_appointment_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT c.name FROM core.appointment a JOIN core.account c ON c.id = a.agency_account_id
   WHERE a.id = p_appointment_id AND platform.current_account_id() IN (a.owner_account_id, a.agency_account_id)
$$;
REVOKE EXECUTE ON FUNCTION core.fn_timeline_agency(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_timeline_agency(uuid) TO meesam_app;

CREATE FUNCTION core.trg_appointment_ended_records() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
BEGIN
  IF NEW.status = 'ended' AND OLD.status IS DISTINCT FROM 'ended' THEN
    UPDATE core.appointment_record SET removed_at = now() WHERE appointment_id = NEW.id AND removed_at IS NULL;
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER appointment_ended_records AFTER UPDATE OF status ON core.appointment
  FOR EACH ROW EXECUTE FUNCTION core.trg_appointment_ended_records();

-- Appointments ended before this migration: their trademarks get the line they missed, dated when the appointment
-- ended and under the party that ended it. (No account is set here, so the audit itself writes no line for the update.)
INSERT INTO core.record_edit (record_id, user_id, account_id, table_name, changed, created_at)
SELECT ar.record_id, NULL, CASE a.ended_by WHEN 'owner' THEN a.owner_account_id ELSE a.agency_account_id END, 'appointment_record',
       jsonb_build_object('op', 'UPDATE', 'before', to_jsonb(ar), 'after', to_jsonb(ar) || jsonb_build_object('removed_at', a.ended_at)), a.ended_at
  FROM core.appointment_record ar JOIN core.appointment a ON a.id = ar.appointment_id
 WHERE a.status = 'ended' AND a.ended_at IS NOT NULL AND ar.removed_at IS NULL;
UPDATE core.appointment_record ar SET removed_at = a.ended_at
  FROM core.appointment a WHERE a.id = ar.appointment_id AND a.status = 'ended' AND a.ended_at IS NOT NULL AND ar.removed_at IS NULL;

COMMIT;

-- Tests for migration 0246: ending an appointment writes a line on its trademarks; the agency is named to the parties only.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000246a00', 'owner_company', '{"en": "Owner 246"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000246a01', 'agency_office', '{"en": "Agency One 246"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000246a02', 'agency_office', '{"en": "Agency Two 246"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000246f01', '00000000-0000-0000-0000-000000246a00', '{"en": "Shared 246"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000246e01', '00000000-0000-0000-0000-000000246f01', g.id, '2460001', 'bulk_import', 'free_loaded', '{"en": "Shared 246"}' FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.appointment (id, owner_account_id, agency_account_id, status, requested_by, accepted_at) VALUES
  ('00000000-0000-0000-0000-000000246b01', '00000000-0000-0000-0000-000000246a00', '00000000-0000-0000-0000-000000246a01', 'accepted', 'owner', now()),
  ('00000000-0000-0000-0000-000000246b02', '00000000-0000-0000-0000-000000246a00', '00000000-0000-0000-0000-000000246a02', 'accepted', 'owner', now());
INSERT INTO core.appointment_record (appointment_id, record_id) VALUES
  ('00000000-0000-0000-0000-000000246b01', '00000000-0000-0000-0000-000000246e01'),
  ('00000000-0000-0000-0000-000000246b02', '00000000-0000-0000-0000-000000246e01');
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000246a00', true);
DO $$ BEGIN
  ASSERT core.fn_timeline_agency('00000000-0000-0000-0000-000000246b02') ->> 'en' = 'Agency Two 246', 'the owner reads the agency''s name';
  PERFORM core.fn_appointment_end('00000000-0000-0000-0000-000000246b02');
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000246a01', true);
DO $$ BEGIN
  ASSERT core.fn_timeline_agency('00000000-0000-0000-0000-000000246b01') ->> 'en' = 'Agency One 246', 'an agency reads its own appointment';
  ASSERT core.fn_timeline_agency('00000000-0000-0000-0000-000000246b02') IS NULL, 'and nothing of another agency''s appointment';
END $$;
RESET ROLE;
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM core.appointment_record WHERE appointment_id = '00000000-0000-0000-0000-000000246b02' AND removed_at IS NOT NULL;
  ASSERT n = 1, 'ending the appointment takes its trademark off it';
  SELECT count(*) INTO n FROM core.appointment_record WHERE appointment_id = '00000000-0000-0000-0000-000000246b01' AND removed_at IS NULL;
  ASSERT n = 1, 'the other agency keeps the trademark';
  SELECT count(DISTINCT (e.created_at, e.changed)) INTO n FROM core.record_edit e
   WHERE e.record_id = '00000000-0000-0000-0000-000000246e01' AND e.table_name = 'appointment_record'
     AND e.changed -> 'after' ->> 'appointment_id' = '00000000-0000-0000-0000-000000246b02' AND e.changed -> 'after' ->> 'removed_at' IS NOT NULL;
  ASSERT n = 1, 'and the trademark''s Timeline has the line of its ending: ' || n;
END $$;
ROLLBACK;
\echo ALL 0246 TESTS PASSED

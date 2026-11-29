-- Tests for migration 0115: a vault name in use anywhere is seen by any account, by name only.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000115a00', 'owner_company', '{"en": "A 115"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000115b00', 'owner_company', '{"en": "B 115"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000115f01', '00000000-0000-0000-0000-000000115a00', '{"en": "M"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000115e01', '00000000-0000-0000-0000-000000115f01', g.id, 'V115', 'bulk_import', 'free_loaded', '{"en": "M"}' FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.document (record_id, doc_type, object_key, file_name, content_type, size_bytes, sha256, uploaded_by_account_id) VALUES
  ('00000000-0000-0000-0000-000000115e01', 'ORC', 'AE/_V115_291126_ORC.pdf', 'c.pdf', 'application/pdf', 10, decode('06', 'hex'), '00000000-0000-0000-0000-000000115a00');
UPDATE core.record SET removed_at = now() WHERE id = '00000000-0000-0000-0000-000000115e01';
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000115b00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM core.document WHERE object_key = 'AE/_V115_291126_ORC.pdf') = 0, 'another account does not see the document';
  ASSERT (SELECT count(*) FROM core.fn_vault_names_taken('AE/_V115_291126_ORC') x WHERE x.object_key = 'AE/_V115_291126_ORC.pdf' AND x.on_document) = 1, 'but its name is known to be taken, even after the record was removed';
  ASSERT (SELECT count(*) FROM core.fn_vault_names_taken('AE/_')) = 0, 'a short stem lists nothing';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0115 TESTS PASSED

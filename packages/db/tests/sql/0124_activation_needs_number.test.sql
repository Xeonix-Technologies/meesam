-- Tests for migration 0124: a mark is ready for activation only once it carries a number.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000124a00', 'owner_company', '{"en": "Owner 124"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000124f01', '00000000-0000-0000-0000-000000124a00', '{"en": "pending"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000124e01', '00000000-0000-0000-0000-000000124f01', g.id, 'existing', 'paid', '{"en": "pending"}' FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.document (id, record_id, doc_type, object_key, file_name, content_type, size_bytes, sha256, uploaded_by_account_id)
  VALUES ('00000000-0000-0000-0000-000000124d01', '00000000-0000-0000-0000-000000124e01', 'IMG', 't124/img.png', 'img.png', 'image/png', 10, decode('aa124001', 'hex'), '00000000-0000-0000-0000-000000124a00');
UPDATE core.record SET mark_image_doc_id = '00000000-0000-0000-0000-000000124d01' WHERE id = '00000000-0000-0000-0000-000000124e01';
DO $$ DECLARE n record; BEGIN
  -- as the application adds it: not active (set-up data written by the database's owner keeps what it says, 0105)
  UPDATE core.record SET activated_at = NULL WHERE id = '00000000-0000-0000-0000-000000124e01';
  SELECT * INTO n FROM core.fn_activation_needs('00000000-0000-0000-0000-000000124e01');
  ASSERT n.has_image AND NOT n.needs_certificate AND n.has_number = false AND NOT n.ready, 'not registered, with its image, but no number: not ready';
  ASSERT NOT core.fn_activation_ready('00000000-0000-0000-0000-000000124e01'), 'and the basket does not take it';
  UPDATE core.record SET application_no = 'T124-0001' WHERE id = '00000000-0000-0000-0000-000000124e01';
  SELECT * INTO n FROM core.fn_activation_needs('00000000-0000-0000-0000-000000124e01');
  ASSERT n.has_number AND n.ready, 'with its application number an unregistered mark is ready: no certificate is asked';
END $$;
ROLLBACK;
\echo ALL 0124 TESTS PASSED

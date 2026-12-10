-- Tests for migration 0191: the certificate of a number bears out the reading of what the registry printed with a "?"
-- under that number; where a whole proposal says something else, the line goes to the lead with what the certificate says.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_print_word_from_text('ني?ين', 'شركة نيڤين زقزقزق') = 'نيڤين', 'one word of the text fits';
  ASSERT watch.fn_print_word_from_text('ا?دارة', 'خدمات إدارة الأعمال') = 'إدارة', 'a ? standing for nothing (the alef''s hamza): ' || COALESCE(watch.fn_print_word_from_text('ا?دارة', 'خدمات إدارة الأعمال'), '-');
  ASSERT watch.fn_print_word_from_text('ل?ستثمار', 'واحات للاستثمار') = 'للاستثمار', 'a ? standing for two letters (lam-alef)';
  ASSERT watch.fn_print_word_from_text('ني?ين', 'نيڤين ونيفين') IS NULL, 'two different words fit: no answer';
  ASSERT watch.fn_print_word_from_text('ني?ين', 'قزقزقز') IS NULL, 'no word fits: no answer';
  ASSERT watch.fn_print_line_from_text('ني?ين زقزقزق ل?ستثمار', 'نيڤين زقزقزق للاستثمار ش.ذ.م.م') = 'نيڤين زقزقزق للاستثمار', 'a whole line, every damaged word found';
  ASSERT watch.fn_print_line_from_text('ني?ين زقزقزق ل?ستثمار', 'نيڤين زقزقزق') IS NULL, 'one damaged word not found: the line is not read from the text';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000191a00', 'owner_company', '{"en": "Owner 191"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T191', current_date - 5, 'AE/national_bulletin/T191_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000191f01', '00000000-0000-0000-0000-000000191a00', '{"en": "Niveen A"}', 'word'),
  ('00000000-0000-0000-0000-000000191f02', '00000000-0000-0000-0000-000000191a00', '{"en": "Niveen B"}', 'word'),
  ('00000000-0000-0000-0000-000000191f03', '00000000-0000-0000-0000-000000191a00', '{"en": "Third"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT x.id::uuid, x.fam::uuid, registry_id, x.no, 'bulk_import', 'free_loaded', '{"en": "X"}' FROM _t,
    (VALUES ('00000000-0000-0000-0000-000000191e01', '00000000-0000-0000-0000-000000191f01', '1910001'),
            ('00000000-0000-0000-0000-000000191e02', '00000000-0000-0000-0000-000000191f02', '1910002'),
            ('00000000-0000-0000-0000-000000191e03', '00000000-0000-0000-0000-000000191f03', '1910003')) x(id, fam, no);
INSERT INTO core.document (id, record_id, doc_type, object_key, file_name, content_type, size_bytes, sha256, uploaded_by_account_id) VALUES
  ('00000000-0000-0000-0000-000000191d01', '00000000-0000-0000-0000-000000191e01', 'ORC', 'AE/x191_1.pdf', 'c1.pdf', 'application/pdf', 10, decode('a1', 'hex'), '00000000-0000-0000-0000-000000191a00'),
  ('00000000-0000-0000-0000-000000191d02', '00000000-0000-0000-0000-000000191e02', 'ORC', 'AE/x191_2.pdf', 'c2.pdf', 'application/pdf', 10, decode('a2', 'hex'), '00000000-0000-0000-0000-000000191a00'),
  ('00000000-0000-0000-0000-000000191d03', '00000000-0000-0000-0000-000000191e03', 'ORC', 'AE/x191_3.pdf', 'c3.pdf', 'application/pdf', 10, decode('a3', 'hex'), '00000000-0000-0000-0000-000000191a00');
-- the third number's certificate is held before the bulletin is read
INSERT INTO core.certificate_reading (document_id, record_id, state, expiry_date, application_no, owner_name)
  VALUES ('00000000-0000-0000-0000-000000191d03', '00000000-0000-0000-0000-000000191e03', 'read', current_date + 900, '1910003', 'مؤسسة زقزقدد قزدزق التجارية');
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.en), ARRAY[35]::smallint[], x.applicant, NULL, 'waived'
    FROM _t, (VALUES ('1910001', 'Delicado By Niveen', 'ني?ين زقزقزق انترناشونال'),
                     ('1910002', 'Niveen Qzqz', 'ني?ين قزقزقزق انترناشونال'),
                     ('1910003', 'Third', 'م?سسة زقزقدد قزدزق التجارية')) x(no, en, applicant);
DO $$ DECLARE f record; BEGIN
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1910001';
  ASSERT f.state = 'proposed' AND f.reading = 'نيڤين زقزقزق انترناشونال', 'before the certificate: a proposal: ' || f.state || ' ' || f.reading;
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1910003';
  ASSERT f.state = 'accepted' AND f.source = 'certificate' AND f.applicant_read = 'مؤسسة زقزقدد قزدزق التجارية',
    'a certificate already held bears out a line as soon as the bulletin is read: ' || f.state || ' ' || COALESCE(f.source, '-') || ' ' || f.reading;
END $$;
-- the first number's certificate says what Meesam proposed; the second's says something else
INSERT INTO core.certificate_reading (document_id, record_id, state, expiry_date, application_no, owner_name) VALUES
  ('00000000-0000-0000-0000-000000191d01', '00000000-0000-0000-0000-000000191e01', 'read', current_date + 900, '1910001', 'نيڤين زقزقزق انترناشونال ش.ذ.م.م'),
  ('00000000-0000-0000-0000-000000191d02', '00000000-0000-0000-0000-000000191e02', 'read', current_date + 900, '1910002', 'نيفين قزقزقزق انترناشونال');
DO $$ DECLARE f record; n integer; BEGIN
  n := watch.fn_print_fix_from_certificate('00000000-0000-0000-0000-000000191e01');
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1910001';
  ASSERT n = 1 AND f.state = 'accepted' AND f.source = 'certificate' AND f.applicant_read = 'نيڤين زقزقزق انترناشونال', 'the certificate bears the proposal out: ' || n || ' ' || f.state || ' ' || COALESCE(f.source, '-');
  n := watch.fn_print_fix_from_certificate('00000000-0000-0000-0000-000000191e02');
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1910002';
  ASSERT n = 0 AND f.state = 'waiting' AND f.source IS NULL AND f.certificate_says = 'نيفين قزقزقزق انترناشونال' AND f.applicant_read IS NULL,
    'the certificate says something else: the line goes to the lead: ' || f.state || ' ' || COALESCE(f.certificate_says, '-');
  ASSERT f.reading = 'نيڤين قزقزقزق انترناشونال', 'and the proposal is kept for the lead to see: ' || f.reading;
  -- a second look changes nothing
  PERFORM watch.fn_print_fix_from_certificate('00000000-0000-0000-0000-000000191e02');
  ASSERT (SELECT p.state FROM watch.print_fix p WHERE p.id = f.id) = 'waiting', 'still with the lead';
  -- a certificate of another number is not this record's
  UPDATE watch.print_fix SET state = 'proposed', certificate_says = NULL WHERE id = f.id;
  ASSERT (SELECT p.state FROM watch.print_fix p WHERE p.id = f.id) = 'waiting', 'a proposal put again is put to the certificate again';
  UPDATE core.certificate_reading SET application_no = '9999999' WHERE document_id = '00000000-0000-0000-0000-000000191d02';
  UPDATE watch.print_fix SET state = 'proposed', certificate_says = NULL WHERE id = f.id;
  ASSERT (SELECT p.state FROM watch.print_fix p WHERE p.id = f.id) = 'proposed', 'a certificate with another number bears nothing out';
END $$;
ROLLBACK;
\echo ALL 0191 TESTS PASSED

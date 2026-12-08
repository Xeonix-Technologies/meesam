-- Tests for migration 0176: a reading is in use only with a source (the name printed whole in a bulletin, a member of
-- staff, the holder); every other reading is a proposal, shown to the holder, whose "right" confirms it.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000176a00', 'owner_company', '{"en": "Owner 176"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T176', current_date - 5, 'AE/national_bulletin/T176_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000176f01', '00000000-0000-0000-0000-000000176a00', '{"en": "Niveen"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000176e01', '00000000-0000-0000-0000-000000176f01', registry_id, '1760003', 'bulk_import', 'free_loaded', '{"en": "Niveen"}' FROM _t;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.en), ARRAY[35]::smallint[], x.applicant, x.agent, 'waived'
    FROM _t, (VALUES ('1760001', 'Whole', 'واحاتزق للاستثمار ش.ذ.م.م', 'مكتب زدقزق للملكية الفكرية'),
                     ('1760002', 'Damaged', 'واحاتزق ل?ستثمار ش.ذ.م.م', 'مكتب زدقزق للملك?ة الفكرية'),
                     ('1760003', 'Delicado By Niveen', 'ني?ين زقزقزق انترناشونال', NULL)) x(no, en, applicant, agent);
DO $$ DECLARE f record; BEGIN
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1760002' AND p.field = 'applicant';
  ASSERT f.state = 'accepted' AND f.source = 'bulletin' AND f.reading = 'واحاتزق للاستثمار ش.ذ.م.م' AND f.applicant_read = f.reading, 'the name printed whole in a bulletin bears it out: ' || f.state || ' ' || COALESCE(f.source, '-');
  SELECT p.*, m.agent_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1760002' AND p.field = 'agent';
  ASSERT f.state = 'accepted' AND f.source = 'bulletin' AND f.agent_read = 'مكتب زدقزق للملكية الفكرية', 'an agent''s name printed whole too: ' || f.state || ' ' || f.reading;
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1760003';
  ASSERT f.state = 'proposed' AND f.source IS NULL AND f.reading = 'نيڤين زقزقزق انترناشونال' AND f.applicant_read IS NULL, 'worked out from the Latin spelling: a proposal, not in use: ' || f.state || ' ' || f.reading;
  ASSERT (SELECT count(*) FROM watch.record_news WHERE account_id = '00000000-0000-0000-0000-000000176a00' AND part = 'misprint' AND number_key = '1760003') = 1, 'the holder is asked about the proposal';
END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000176a00', true);
DO $$ DECLARE f record; BEGIN
  SELECT * INTO f FROM watch.fn_record_print_fixes('00000000-0000-0000-0000-000000176e01');
  ASSERT f.reading = 'نيڤين زقزقزق انترناشونال' AND f.answer IS NULL, 'the holder sees the proposal';
  PERFORM watch.fn_print_fix_answer('00000000-0000-0000-0000-000000176e01', f.fix_id, 'right', NULL);
END $$;
RESET ROLE;
DO $$ DECLARE f record; BEGIN
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1760003';
  ASSERT f.state = 'accepted' AND f.source = 'owner' AND f.applicant_read = 'نيڤين زقزقزق انترناشونال', 'confirmed by the holder: now in use';
END $$;
-- read again, a confirmed line stands
UPDATE watch.published_mark SET verify_state = 'human_verified' WHERE application_no = '1760003';
DO $$ BEGIN
  ASSERT (SELECT p.state = 'accepted' AND p.source = 'owner' FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1760003'), 'the holder''s confirmation is kept';
END $$;
ROLLBACK;
\echo ALL 0176 TESTS PASSED

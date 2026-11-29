-- Tests for migration 0118: the lead loads a past issue; it is read without a person and announced to nobody.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t118.lead', platform.fn_staff_invite('lead@x118.test', 'Lead OneEighteen', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x118.test';
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000118a00', 'owner_company', '{"en": "Owner 118"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES ('00000000-0000-0000-0000-000000118a01', '00000000-0000-0000-0000-000000118a00', 'own@x118.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000118f01', '00000000-0000-0000-0000-000000118a00', '{"en": "W"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000118e01', '00000000-0000-0000-0000-000000118f01', g.id, 'P118-1', 'bulk_import', 'paid', '{"en": "W"}' FROM registry.registry g WHERE g.code = 'AE';
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000118e01';
CREATE TEMP TABLE _t AS SELECT s.id AS source_id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin';
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
DELETE FROM platform.notification WHERE kind = 'registry_news';
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t118.lead'), true);
DO $$ DECLARE v uuid; code text := ''; BEGIN
  BEGIN PERFORM watch.fn_past_issue_add((SELECT source_id FROM _t), 'P-NEW', current_date - 3, 'AE/national_bulletin/PNEW.zip', decode('aa01', 'hex'), 50000, 'zip', 'new.zip');
  EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22008', 'an issue whose time to oppose may still run is not loaded as past: ' || code;
  v := watch.fn_past_issue_add((SELECT source_id FROM _t), 'P-310', current_date - 600, 'AE/national_bulletin/P310.zip', decode('aa02', 'hex'), 50000, 'zip', 'Trademark Bulletin No. 310.zip');
  PERFORM set_config('t118.issue', v::text, false);
  code := '';
  BEGIN PERFORM watch.fn_past_issue_add((SELECT source_id FROM _t), 'P-310', current_date - 600, 'AE/national_bulletin/P310b.zip', decode('aa03', 'hex'), 50000, 'zip', 'again.zip');
  EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'an issue is held once: ' || code;
END $$;
RESET ROLE;
DO $$ DECLARE v uuid := current_setting('t118.issue')::uuid; BEGIN
  ASSERT (SELECT past AND intake = 'manual' AND container = 'zip' FROM watch.publication_issue WHERE id = v), 'held as a past issue';
  ASSERT (SELECT count(*) FROM watch.read_run WHERE issue_id = v AND model = 'rules') = 1, 'its reading was asked for at once';
  -- a notice of the past issue about a watched mark: linked and shown, announced to nobody
  INSERT INTO watch.published_notice (issue_id, registry_id, publication_date, part, application_no, fields, source)
    SELECT v, registry_id, current_date - 600, 'renewed', 'P118-1', '{}'::jsonb, '{}'::jsonb FROM _t;
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000118e01' AND NOT told AND mailed_at IS NOT NULL) = 1, 'linked, not announced';
  ASSERT (SELECT count(*) FROM platform.notification WHERE kind = 'registry_news' AND account_id = '00000000-0000-0000-0000-000000118a00') = 0, 'no notice';
  ASSERT (SELECT count(*) FROM watch.fn_news_mails_take() WHERE email = 'own@x118.test') = 0, 'and no e-mail';
END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000118a00', true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_past_issue_add((SELECT source_id FROM _t), 'P-X', current_date - 600, 'x', decode('aa09', 'hex'), 50000, 'zip', 'x.zip'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'an account loads nothing: ' || code;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0118 TESTS PASSED

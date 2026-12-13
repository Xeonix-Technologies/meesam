-- Tests for migration 0210: an item is shown in the wording of the office of the language; the office of the account's own country comes first.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE j jsonb; BEGIN
  ASSERT (SELECT count(*) FROM registry.nice_office_term WHERE office = 'DE') = 10124 AND (SELECT count(*) FROM registry.nice_office_term WHERE office = 'JP') = 10123, 'both lists held whole';
  ASSERT (SELECT count(*) FROM registry.nice_office_heading WHERE office = 'DE') = 45, 'the German class headings';
  j := watch.fn_goods_official('الدعاية والإعلان', ARRAY[35], 'de');
  ASSERT j -> 0 ->> 't' = 'Werbung' AND j -> 0 ->> 'no' = '350039', 'German: ' || j::text;
  j := watch.fn_goods_official('الدعاية والإعلان', ARRAY[35], 'ja');
  ASSERT j -> 0 ->> 't' = '広告' AND j -> 0 ->> 'no' = '350039', 'Japanese: ' || j::text;
  ASSERT watch.fn_goods_official('خدمات الدعاية والإعلان', ARRAY[35], 'de') -> 0 ->> 't' = 'Werbung', 'behind the word for services too';
  ASSERT watch.fn_goods_official('الدعاية والإعلان', ARRAY[35], 'fr') -> 0 ->> 'no' = '350039', 'WIPO''s languages as before';
  ASSERT watch.fn_goods_official('إدارة الأنشطة التجارية', ARRAY[35], 'de') -> 0 ->> 't' IS NULL, 'a heading part has no German wording yet';
  ASSERT watch.fn_goods_official('الدعاية والإعلان', ARRAY[35], 'it') = '[{"e": null, "h": false, "p": "الدعاية والإعلان", "s": false, "t": null, "no": null}]'::jsonb, 'a language Meesam does not hold gives no wording';
  ASSERT registry.fn_class_heading(35, 'de') = 'Werbung; Geschäftsführung, -organisation und -verwaltung; Büroarbeiten', 'the German heading: ' || COALESCE(registry.fn_class_heading(35, 'de'), 'none');
  ASSERT registry.fn_class_heading(35, 'fr') LIKE 'Publicité;%', 'the French heading as before';
  ASSERT registry.fn_nice_source('ja') LIKE 'Japan Patent Office%' AND registry.fn_nice_source('de') LIKE 'German Patent and Trade Mark Office%' AND registry.fn_nice_source('fr') LIKE 'World Intellectual Property Organization%', 'each wording names its source';
END $$;
-- option B: the office of the account's own country comes before the language's default office
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000210a00', 'owner_company', '{"en": "Owner in Austria"}', 'AT', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000210b00', 'owner_company', '{"en": "Owner in the UAE"}', 'AE', now(), 'staff', 'verified');
INSERT INTO registry.nice_office_list (office, lang, edition, office_name, source) VALUES ('AT', 'de', 'NCL 13-2026', 'Test office', 'Test office, test list');
INSERT INTO registry.nice_office_term (office, lang, edition, basic_number, term) VALUES ('AT', 'de', 'NCL 13-2026', '350039', 'Werbung (Test)');
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000210a00', true);
DO $$ BEGIN
  ASSERT watch.fn_goods_official('الدعاية والإعلان', ARRAY[35], 'de') -> 0 ->> 't' = 'Werbung (Test)', 'the account''s own country''s office first';
  ASSERT registry.fn_nice_source('de') = 'Test office, test list', 'and its source named';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000210b00', true);
DO $$ BEGIN
  ASSERT watch.fn_goods_official('الدعاية والإعلان', ARRAY[35], 'de') -> 0 ->> 't' = 'Werbung', 'otherwise the language''s default office';
END $$;
ROLLBACK;
\echo ALL 0210 TESTS PASSED

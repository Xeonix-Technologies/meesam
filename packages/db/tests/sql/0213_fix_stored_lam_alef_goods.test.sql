-- Tests for migration 0213: stored goods read with "امآ" for "الأ" are corrected, the earlier text kept.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key)
             SELECT s.id, 'T213', current_date - 400, 'AE/national_bulletin/T213.zip' FROM s RETURNING id, published_on)
  SELECT i.id AS issue_id, i.published_on, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, published_on, issue_id, x.no, '{"en": "T213"}', '{35}', 'Holder 213 LLC', 'waived'::watch.verify_state, jsonb_build_object('goods', x.goods)
    FROM _t, (VALUES ('2130001', 'خدمات الدعاية والإعلان؛ إدارة امآعمال التجارية؛ إدارة امآنشطة التجارية؛ امآعمال المكتبية'),
                     ('2130002', 'خدمات الدعاية والإعلان')) x(no, goods);
DO $$ BEGIN
  ASSERT watch.fn_fix_lam_alef_goods() = 1, 'one mark carried the fault';
  ASSERT (SELECT extraction ->> 'goods' = 'خدمات الدعاية والإعلان؛ إدارة الأعمال التجارية؛ إدارة الأنشطة التجارية؛ الأعمال المكتبية'
            FROM watch.published_mark WHERE application_no = '2130001'), 'the goods are read as the registry printed them';
  ASSERT (SELECT extraction ->> 'goods_before_0213' LIKE '%امآعمال%' FROM watch.published_mark WHERE application_no = '2130001'), 'the earlier text is kept';
  ASSERT (SELECT NOT extraction ? 'goods_before_0213' FROM watch.published_mark WHERE application_no = '2130002'), 'a mark without the fault is not touched';
  ASSERT (SELECT count(*) FROM jsonb_array_elements(watch.fn_goods_official((SELECT extraction ->> 'goods' FROM watch.published_mark WHERE application_no = '2130001'), ARRAY[35], 'fr')) e
           WHERE e ->> 't' IS NOT NULL) = 4, 'all four items of class 35 now find their official French wording';
  ASSERT watch.fn_fix_lam_alef_goods() = 0, 'a second run changes nothing';
END $$;
\echo ALL 0213 TESTS PASSED
ROLLBACK;

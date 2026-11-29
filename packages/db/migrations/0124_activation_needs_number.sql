-- 0124 — A mark is activated only once it carries a number
-- Founder rulings 29 Nov 2026: the form that prepares an application to a registry is set aside for now (hidden in
-- the product, `FILING_REQUEST`), and adding a mark that is not registered yet stays, by the same entry as a
-- registered one. He answered "yes" to: must such a mark have an application number? Saving is never blocked
-- (rule 6: the entry warns); the number is asked at activation, where a mark begins to hold its number in all of
-- Meesam (0111). `fn_activation_needs` gains `has_number` and is ready only with it (as 0113 otherwise).
BEGIN;

DROP FUNCTION core.fn_activation_needs(uuid);
CREATE FUNCTION core.fn_activation_needs(p_record_id uuid, OUT has_image boolean, OUT needs_certificate boolean, OUT has_certificate boolean,
                                         OUT certificate_state text, OUT certificate_expiry date, OUT record_expiry date,
                                         OUT certificate_filing date, OUT record_filing date, OUT expiry_agrees boolean, OUT filing_agrees boolean,
                                         OUT certificate_number text, OUT number_agrees boolean,
                                         OUT certificate_office text, OUT record_office text, OUT office_agrees boolean,
                                         OUT certificate_classes smallint[], OUT record_classes smallint[], OUT classes_agree boolean,
                                         OUT certificate_name text, OUT name_agrees boolean, OUT number_taken boolean,
                                         OUT certificate_confirmed boolean, OUT corrections_open integer, OUT ready boolean, OUT has_number boolean)
LANGUAGE sql STABLE AS $$
  SELECT z.has_image, z.registered, z.has_certificate,
         CASE WHEN NOT z.registered THEN NULL ELSE z.cert_state END,
         z.cert_expiry, z.record_expiry, z.cert_filing, z.record_filing, z.expiry_ok, z.filing_ok, z.cert_number, z.number_ok,
         z.cert_office, z.record_office, z.office_ok, z.cert_classes, z.record_classes, z.classes_ok, z.cert_name, z.name_ok, z.taken, z.confirmed, z.open_corrections,
         z.has_image AND (NOT z.registered OR (z.cert_state = 'match' AND z.confirmed AND z.open_corrections = 0)) AND NOT z.taken AND z.has_number,
         z.has_number
    FROM (SELECT y.*,
                 CASE WHEN NOT y.has_certificate THEN 'none'
                      WHEN y.cert_expiry IS NOT NULL AND y.cert_number IS NULL THEN CASE WHEN y.has_unread THEN 'unread' ELSE 'unclear' END
                      WHEN y.cert_expiry IS NOT NULL THEN CASE WHEN y.expiry_ok AND y.filing_ok AND y.number_ok AND y.office_ok AND y.classes_ok THEN 'match' ELSE 'mismatch' END
                      WHEN y.has_unread THEN 'unread'
                      ELSE 'unclear' END AS cert_state
            FROM (SELECT x.has_image, x.has_number, x.registered, x.has_certificate, x.has_unread, x.record_expiry, x.record_filing, x.record_office, x.record_classes, x.taken, x.open_corrections, COALESCE(c.confirmed, false) AS confirmed,
                         c.expiry_date AS cert_expiry, c.filing_date AS cert_filing,
                         COALESCE(c.application_no, c.registration_no) AS cert_number,
                         c.expiry_date IS NOT NULL AND c.expiry_date IS NOT DISTINCT FROM x.record_expiry AS expiry_ok,
                         c.filing_date IS NULL OR c.filing_date IS NOT DISTINCT FROM x.record_filing AS filing_ok,
                         COALESCE(c.application_no, c.registration_no) IS NOT NULL
                           AND (c.application_no IS NULL OR core.fn_number_key(c.application_no) IN (core.fn_number_key(x.application_no), core.fn_number_key(x.registration_no)))
                           AND (c.registration_no IS NULL OR core.fn_number_key(c.registration_no) IN (core.fn_number_key(x.application_no), core.fn_number_key(x.registration_no))) AS number_ok,
                         c.office_code AS cert_office,
                         c.office_code IS NULL OR c.office_code = x.record_office AS office_ok,
                         c.classes AS cert_classes,
                         c.classes IS NULL OR x.record_classes IS NULL OR c.classes = x.record_classes AS classes_ok,
                         COALESCE(c.mark_text_en, c.mark_text_ar) AS cert_name,
                         CASE WHEN COALESCE(c.key_en, c.key_ar) IS NULL OR COALESCE(x.key_en, x.key_ar) IS NULL THEN NULL
                              ELSE COALESCE(c.key_en IN (x.key_en, x.key_ar), false) OR COALESCE(c.key_ar IN (x.key_en, x.key_ar), false) END AS name_ok
                    FROM (SELECT r.id, r.mark_image_doc_id IS NOT NULL AS has_image, (core.fn_number_key(r.application_no) IS NOT NULL OR core.fn_number_key(r.registration_no) IS NOT NULL) AS has_number, r.expiry_date AS record_expiry, r.filing_date AS record_filing,
                                 r.application_no, r.registration_no, g.code::text AS record_office,
                                 (SELECT array_agg(n.number ORDER BY n.number) FROM core.record_class rc JOIN registry.nice_class n ON n.id = rc.nice_class_id WHERE rc.record_id = r.id) AS record_classes,
                                 NULLIF(core.fn_client_key(r.mark_text ->> 'en'), '') AS key_en, NULLIF(core.fn_client_key(r.mark_text ->> 'ar'), '') AS key_ar,
                                 core.fn_number_taken(r.id) AS taken,
                                 (SELECT count(*)::int FROM core.certificate_correction k WHERE k.record_id = r.id AND k.state IN ('checking', 'held')) AS open_corrections,
                                 (r.registration_no IS NOT NULL OR r.registration_date IS NOT NULL
                                   OR EXISTS (SELECT 1 FROM core.record_event e WHERE e.record_id = r.id AND e.event_type IN ('registered', 'renewed'))) AS registered,
                                 EXISTS (SELECT 1 FROM core.document d WHERE d.record_id = r.id AND d.removed_at IS NULL AND d.doc_type IN ('ORC', 'REN')) AS has_certificate,
                                 EXISTS (SELECT 1 FROM core.document d WHERE d.record_id = r.id AND d.removed_at IS NULL AND d.doc_type IN ('ORC', 'REN')
                                            AND NOT EXISTS (SELECT 1 FROM core.certificate_reading c WHERE c.document_id = d.id)) AS has_unread
                            FROM core.record r JOIN registry.registry g ON g.id = r.registry_id WHERE r.id = p_record_id) x
                    LEFT JOIN LATERAL (SELECT c.expiry_date, c.filing_date, core.fn_number_key(c.application_no) AS application_no, core.fn_number_key(c.registration_no) AS registration_no,
                                              c.office_code, c.classes, c.mark_text_en, c.mark_text_ar, c.confirmed_at IS NOT NULL AS confirmed,
                                              NULLIF(core.fn_client_key(c.mark_text_en), '') AS key_en, NULLIF(core.fn_client_key(c.mark_text_ar), '') AS key_ar
                                         FROM core.certificate_reading c JOIN core.document d ON d.id = c.document_id
                                        WHERE d.record_id = x.id AND d.removed_at IS NULL AND d.doc_type IN ('ORC', 'REN') AND c.state = 'read'
                                        ORDER BY c.expiry_date DESC, c.read_at DESC LIMIT 1) c ON true) y) z
$$;
GRANT EXECUTE ON FUNCTION core.fn_activation_needs(uuid) TO meesam_app;

COMMIT;

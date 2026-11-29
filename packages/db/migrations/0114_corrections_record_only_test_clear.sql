-- 0114 — Held corrections are a record, not a queue; a test environment clears an account's trademarks
-- (Founder rulings 29 Nov 2026).
-- 1. "Meesam staff will not open and verify anything; this is only to keep a record and to see whether it happens
--    more with the same user. The main purpose is avoiding any manipulation of the dates, which affects the
--    pricing." So the two staff functions of 0113 that opened the certificate and settled a correction go, and the
--    staff list becomes a record: every correction the checks did not bear out, whatever became of it, with how
--    many of them the same user has. A held correction ends when the account withdraws it, or by itself when the
--    certificate it is about is removed or a new certificate is read for the record.
-- 2. "Clear my test data" (yes): on an environment that says so, the account's administrator removes all of the
--    account's trademarks at once, active ones included, to start a test from the beginning. The application
--    offers it only where TEST_DATA_CLEAR=on (staging; never production) and says so to the database for that one
--    transaction (meesam.test_clear); without it the function refuses. As with 0110 the rows and their audit
--    history are kept, the marks leave every page and their numbers are free again; a removed mark is also made
--    not active, so that it is no longer watched or reminded.
BEGIN;

DROP FUNCTION platform.fn_certificate_correction_settle(uuid, boolean, text, uuid);
DROP FUNCTION platform.fn_certificate_correction_file(uuid);
DROP FUNCTION platform.fn_certificate_corrections();
CREATE FUNCTION platform.fn_certificate_corrections()
RETURNS TABLE (id uuid, created_at timestamptz, account jsonb, user_name text, user_email text, by_user integer, registry_code text, number text, mark_text jsonb, field text,
               certificate_value text, corrected_value text, certificate_check text, certificate_passage text, published_check text, published_value text, state text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, registry, public, pg_temp AS $$
  SELECT k.id, k.created_at, a.name, u.name, u.email::text, (count(*) OVER (PARTITION BY k.user_id))::int, g.code::text, COALESCE(r.registration_no, r.application_no), r.mark_text, k.field,
         k.certificate_value, k.corrected_value, k.certificate_check, k.certificate_passage, k.published_check, k.published_value, k.state
    FROM core.certificate_correction k JOIN core.record r ON r.id = k.record_id JOIN registry.registry g ON g.id = r.registry_id
    JOIN core.account a ON a.id = k.account_id JOIN core.app_user u ON u.id = k.user_id
   WHERE k.certificate_check IS NOT NULL AND k.state <> 'accepted'
   ORDER BY k.created_at DESC LIMIT 500
$$;
REVOKE EXECUTE ON FUNCTION platform.fn_certificate_corrections() FROM PUBLIC, meesam_app;
GRANT EXECUTE ON FUNCTION platform.fn_certificate_corrections() TO meesam_staff, meesam_admin;

-- a correction is about one certificate: it ends with it
CREATE FUNCTION core.trg_certificate_correction_ends() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
BEGIN
  IF TG_TABLE_NAME = 'document' THEN
    UPDATE core.certificate_correction SET state = 'withdrawn', updated_at = now() WHERE document_id = NEW.id AND state IN ('checking', 'held');
  ELSE
    UPDATE core.certificate_correction SET state = 'withdrawn', updated_at = now() WHERE record_id = NEW.record_id AND document_id <> NEW.document_id AND state IN ('checking', 'held');
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER certificate_correction_ends AFTER UPDATE OF removed_at ON core.document FOR EACH ROW WHEN (NEW.removed_at IS NOT NULL AND OLD.removed_at IS NULL)
  EXECUTE FUNCTION core.trg_certificate_correction_ends();
CREATE TRIGGER certificate_correction_ends AFTER INSERT ON core.certificate_reading FOR EACH ROW EXECUTE FUNCTION core.trg_certificate_correction_ends();

-- Test environments only. Errors: 0A000 not a test environment; 42501 not the account's administrator.
CREATE FUNCTION core.fn_test_data_clear() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id(); u core.app_user; n integer;
BEGIN
  IF COALESCE(current_setting('meesam.test_clear', true), '') <> 'on' THEN
    RAISE EXCEPTION 'test data is cleared on a test environment only' USING ERRCODE = 'feature_not_supported';
  END IF;
  SELECT * INTO u FROM core.app_user WHERE id = platform.current_user_id() AND account_id = v_account;
  IF u.id IS NULL OR u.status <> 'active' OR u.role NOT IN ('company_admin', 'agency_admin') THEN
    RAISE EXCEPTION 'only the account''s administrator clears its test data' USING ERRCODE = '42501';
  END IF;
  UPDATE core.record x SET removed_at = now(), removed_by_user_id = u.id, removed_by_account_id = v_account,
                           activated_at = NULL, activation_requested_at = NULL, activation_requested_by = NULL
    FROM core.mark_family f
   WHERE f.id = x.mark_family_id AND f.owner_account_id = v_account AND x.removed_at IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_test_data_clear() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_test_data_clear() TO meesam_app;

COMMIT;

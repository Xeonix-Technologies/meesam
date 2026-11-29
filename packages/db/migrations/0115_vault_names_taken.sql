-- 0115 — A vault name is never given twice, in all of Meesam
-- Found by the Founder's test of 29 Nov 2026: "Something went wrong" when a trademark was entered again with its
-- certificate on the same day. A stored file is named from the record's numbers, the date and the document type
-- (item 43), and the name was only checked against the files of the same record. Entering the same number again
-- (after a removal, 0110 and 0114, or in a second account, which 0111 now allows) produced the same name: the new
-- file took the old one's place in storage and the record could not be created.
-- The application now asks which names with the same stem are in use anywhere: on any document (removed ones
-- included, any account) and on any open entry draft, and numbers the new file after them (_2, _3). It learns
-- names only, never whose they are.
BEGIN;

-- on_document: the name is on a stored document (final); otherwise it is held by an open entry draft, which may be
-- the caller's own draft keeping its file's name when its record is created.
CREATE FUNCTION core.fn_vault_names_taken(p_stem text) RETURNS TABLE (object_key text, on_document boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT d.object_key, true FROM core.document d
   WHERE platform.current_account_id() IS NOT NULL AND length(p_stem) >= 8 AND starts_with(d.object_key, p_stem)
  UNION
  SELECT u ->> 'object_key', false FROM core.intake_draft t, jsonb_array_elements(t.uploads) u
   WHERE platform.current_account_id() IS NOT NULL AND length(p_stem) >= 8 AND t.status = 'open' AND starts_with(u ->> 'object_key', p_stem)
$$;
REVOKE EXECUTE ON FUNCTION core.fn_vault_names_taken(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_vault_names_taken(text) TO meesam_app;

COMMIT;

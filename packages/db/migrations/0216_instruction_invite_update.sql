-- 0216 (Founder, 14 Dec 2026, scenario 7 step 9: he sent an instruction to an office's e-mail address, then added the
-- power of attorney to the trademark and sent again with it: "the POA selected but not sent, something went wrong").
-- A second sending to the same address for the same trademark was refused while the first invitation waited, so the
-- attachment could only be added by withdrawing the invitation and starting again. Sending again now updates the
-- waiting invitation: what is given this time (message, legal request, power of attorney) replaces what it held, what
-- is left empty keeps what it held. The outcome is 'updated' and no second e-mail is sent to the office.
BEGIN;

CREATE OR REPLACE FUNCTION core.fn_instruction_by_email(p_record_id uuid, p_email citext, p_message text DEFAULT NULL, p_legal_doc uuid DEFAULT NULL, p_poa_doc uuid DEFAULT NULL,
                                             OUT outcome text, OUT instruction_id uuid, OUT invite_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE me core.account := core.fn_instruction_actor(); v_email citext := btrim(p_email::text)::citext; o core.account;
BEGIN
  IF NOT core.fn_holds_record(p_record_id, me.id) THEN
    RAISE EXCEPTION 'only the owner or an office holding the record instructs an office on it' USING ERRCODE = '42501';
  END IF;
  IF v_email::text !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' OR length(v_email::text) > 254 THEN RAISE EXCEPTION 'not an e-mail address' USING ERRCODE = '22023'; END IF;
  SELECT a.* INTO o FROM core.app_user u JOIN core.account a ON a.id = u.account_id WHERE u.email = v_email AND u.status <> 'removed';
  IF o.id IS NOT NULL AND (o.kind <> 'agency_office' OR o.is_staff OR o.id = me.id) THEN
    RAISE EXCEPTION 'the other office is not available' USING ERRCODE = '22023';
  END IF;
  IF o.id IS NOT NULL AND o.verified_at IS NOT NULL AND EXISTS (SELECT 1 FROM core.app_user u WHERE u.email = v_email AND u.status = 'active') THEN
    instruction_id := core.fn_instruction_request(p_record_id, o.id, NULL, p_message, p_legal_doc, p_poa_doc);
    outcome := 'request';
    RETURN;
  END IF;
  IF (p_legal_doc IS NOT NULL AND NOT EXISTS (SELECT 1 FROM core.document d WHERE d.id = p_legal_doc AND d.record_id = p_record_id))
     OR (p_poa_doc IS NOT NULL AND NOT EXISTS (SELECT 1 FROM core.document d WHERE d.id = p_poa_doc AND d.record_id = p_record_id)) THEN
    RAISE EXCEPTION 'an attached document must belong to the record' USING ERRCODE = '22023';
  END IF;
  -- an invitation to this address already waits for this trademark: it takes what is given now (0216)
  UPDATE core.instruction_invite i
     SET message = COALESCE(NULLIF(left(btrim(COALESCE(p_message, '')), 1000), ''), i.message),
         legal_request_doc_id = COALESCE(p_legal_doc, i.legal_request_doc_id),
         poa_doc_id = COALESCE(p_poa_doc, i.poa_doc_id)
   WHERE i.from_account_id = me.id AND i.record_id = p_record_id AND i.email = v_email AND i.status = 'pending'
  RETURNING i.id INTO invite_id;
  IF invite_id IS NOT NULL THEN outcome := 'updated'; RETURN; END IF;
  -- the same limit as invitations to owners (Founder ruling 19 Nov 2026): 50 per account in 24 hours, against bulk mail
  IF (SELECT count(*) FROM core.instruction_invite WHERE from_account_id = me.id AND created_at > now() - interval '24 hours') >= 50 THEN
    RAISE EXCEPTION 'invitation limit reached' USING ERRCODE = '54000';
  END IF;
  INSERT INTO core.instruction_invite (from_account_id, record_id, email, message, legal_request_doc_id, poa_doc_id, invited_by_user_id)
  VALUES (me.id, p_record_id, v_email, NULLIF(left(btrim(COALESCE(p_message, '')), 1000), ''), p_legal_doc, p_poa_doc, platform.current_user_id())
  RETURNING id INTO invite_id;
  outcome := 'invited';
END $$;

COMMIT;

-- 0116 — What a bulletin says about a mark reaches the mark's holder
-- Founder rulings 29 Nov 2026, after the examination of the UAE bulletin 323 (twelve files): "Yes, add it [the
-- cancellation file]. I need to use all information in all 12 files: linking the marks and the information
-- related, regardless of the dates of the issues [or the] registry [that] issued it; as soon as a file is read in
-- Meesam, the related mark's owner [is] notified by the update, as long as the watch for that mark and registry
-- is selected."
-- This settles the question left open in 0087 (what Meesam does with the notices of the parts that do not publish
-- applications: change of the mark, of the goods, of the agent, of the owner's details; licence; transfer;
-- registration; renewal; and now cancellation).
--   * A notice is linked to every trademark record at the same registry that carries its number (as application
--     or registration number), whenever the notice was published. The link never writes to the record (rule 13):
--     what the registry published is shown beside what the account entered, with its source.
--   * The link is made only for a record that is watched (active, and paid or in the free pilot), and only where
--     the re-use register says the registry's data may be shown.
--   * Each account that holds the record (owner, appointed agency, instructed office) gets its own link and is
--     told once, by e-mail and on the trademark's Watch tab; nothing is shared between accounts (rule 7).
--   * A record that becomes watched later is linked to the notices already read; those are shown, not announced.
-- Cancellations need nothing here: the form "نموذج إعلان النشر عن الشطب" has been in the UAE source's settings
-- since 0088 (24 Nov 2026), as has the older wording of the Madrid form. Bulletin 323 has no part Meesam cannot tell.
BEGIN;

-- 1. the link between a notice and a record, one per account that holds the record
CREATE TABLE watch.record_news (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  record_id        uuid NOT NULL REFERENCES core.record(id) ON DELETE CASCADE,
  account_id       uuid NOT NULL REFERENCES core.account(id),
  registry_id      uuid NOT NULL REFERENCES registry.registry(id),
  publication_date date NOT NULL,
  part             text NOT NULL,
  number_key       text NOT NULL,
  notice_id        uuid NULL REFERENCES watch.published_notice(id) ON DELETE SET NULL,   -- a part read again gets new rows; the link stays and is tied to them again
  told             boolean NOT NULL DEFAULT true,     -- false: linked when the record became watched after the notice was read; shown, not announced
  mailed_at        timestamptz NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  UNIQUE (record_id, account_id, part, publication_date, number_key)
);
CREATE INDEX ON watch.record_news (account_id) WHERE mailed_at IS NULL;
CREATE INDEX ON watch.record_news (notice_id);
ALTER TABLE watch.record_news ENABLE ROW LEVEL SECURITY;      -- no policy for the app role: it reads through core.fn_record_news
GRANT SELECT ON watch.record_news TO meesam_staff, meesam_admin;
CREATE POLICY record_news_read ON watch.record_news FOR SELECT TO meesam_staff, meesam_admin USING (true);

-- One notice against the records, or one record against the notices. Returns the links that are new.
CREATE FUNCTION watch.fn_news_link(p_notice_ids uuid[], p_record_id uuid, p_tell boolean) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE x record; a record; v_id uuid; v_new boolean; n integer := 0;
BEGIN
  FOR x IN
    SELECT nt.id AS notice_id, nt.registry_id, nt.publication_date, nt.part, core.fn_number_key(nt.application_no) AS k, r.id AS record_id
      FROM watch.published_notice nt
      JOIN core.record r ON r.registry_id = nt.registry_id AND r.removed_at IS NULL
       AND (core.fn_number_key(r.application_no) = core.fn_number_key(nt.application_no) OR core.fn_number_key(r.registration_no) = core.fn_number_key(nt.application_no))
     WHERE core.fn_number_key(nt.application_no) IS NOT NULL
       AND (p_notice_ids IS NULL OR nt.id = ANY (p_notice_ids)) AND (p_record_id IS NULL OR r.id = p_record_id)
       AND (p_notice_ids IS NOT NULL OR p_record_id IS NOT NULL)
       AND core.fn_record_watched(r.id)
       AND (SELECT g.may_show FROM watch.reuse_register g WHERE g.registry_id = nt.registry_id) IS TRUE
  LOOP
    FOR a IN SELECT DISTINCT v.account_id FROM core.v_record_access v WHERE v.record_id = x.record_id AND v.account_id IS NOT NULL LOOP
      INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, notice_id, told, mailed_at)
      VALUES (x.record_id, a.account_id, x.registry_id, x.publication_date, x.part, x.k, x.notice_id, p_tell, CASE WHEN p_tell THEN NULL ELSE now() END)
      ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO UPDATE SET notice_id = EXCLUDED.notice_id
      RETURNING id, (xmax = 0) INTO v_id, v_new;
      IF v_new THEN
        n := n + 1;
        IF p_tell THEN
          INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
          VALUES (a.account_id, 'in_app', 'registry_news', x.record_id, jsonb_build_object('news_id', v_id, 'part', x.part, 'registry_id', x.registry_id, 'publication_date', x.publication_date), 'registry_news:' || v_id);
        END IF;
      END IF;
    END LOOP;
  END LOOP;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_news_link(uuid[], uuid, boolean) FROM PUBLIC;

-- as soon as a part is stored, its notices are linked and the holders told
CREATE FUNCTION watch.trg_notice_news() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
BEGIN
  PERFORM watch.fn_news_link((SELECT array_agg(f.id) FROM fresh f WHERE f.application_no IS NOT NULL), NULL, true);
  RETURN NULL;
END $$;
CREATE TRIGGER notice_news AFTER INSERT ON watch.published_notice REFERENCING NEW TABLE AS fresh FOR EACH STATEMENT EXECUTE FUNCTION watch.trg_notice_news();

-- a record that becomes watched, or whose number is corrected, is linked to what was already read (shown, not announced)
CREATE FUNCTION core.trg_record_news() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, watch, platform, public, pg_temp AS $$
BEGIN
  IF NEW.removed_at IS NULL AND NEW.activated_at IS NOT NULL
     AND (OLD.activated_at IS NULL OR NEW.application_no IS DISTINCT FROM OLD.application_no OR NEW.registration_no IS DISTINCT FROM OLD.registration_no OR NEW.paid_state IS DISTINCT FROM OLD.paid_state) THEN
    PERFORM watch.fn_news_link(NULL, NEW.id, false);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER record_news AFTER UPDATE OF activated_at, application_no, registration_no, paid_state ON core.record FOR EACH ROW EXECUTE FUNCTION core.trg_record_news();

-- 2. what the bulletin said about one trademark, for the account that is looking (newest first)
CREATE FUNCTION core.fn_record_news(p_record_id uuid)
RETURNS TABLE (id uuid, part text, publication_date date, issue_no text, registry_code text, fields jsonb, file text, page integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, watch, registry, platform, public, pg_temp AS $$
  SELECT w.id, w.part, w.publication_date, i.issue_no::text, g.code::text, COALESCE(nt.fields, '{}'::jsonb), nt.source ->> 'file',
         CASE WHEN (nt.source ->> 'page') ~ '^\d+$' THEN (nt.source ->> 'page')::int END
    FROM watch.record_news w JOIN registry.registry g ON g.id = w.registry_id
    LEFT JOIN watch.published_notice nt ON nt.id = w.notice_id LEFT JOIN watch.publication_issue i ON i.id = nt.issue_id
   WHERE w.record_id = p_record_id AND w.account_id = platform.current_account_id() AND core.fn_can_access(p_record_id, platform.current_account_id())
     AND (SELECT r.may_show FROM watch.reuse_register r WHERE r.registry_id = w.registry_id) IS TRUE
   ORDER BY w.publication_date DESC, w.created_at DESC LIMIT 100
$$;
REVOKE EXECUTE ON FUNCTION core.fn_record_news(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_record_news(uuid) TO meesam_app;

-- 3. the e-mails: one per user of each account with news not yet sent
CREATE FUNCTION watch.fn_news_mails_take()
RETURNS TABLE (email text, name text, locale text, account_id uuid, news integer, items jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
BEGIN
  RETURN QUERY
  WITH fresh AS (
    UPDATE watch.record_news w SET mailed_at = now() WHERE w.mailed_at IS NULL AND w.told RETURNING w.id, w.account_id, w.record_id, w.registry_id, w.part, w.publication_date
  ), grouped AS (
    SELECT f.account_id, count(*)::int AS n,
           (SELECT jsonb_agg(y.item) FROM (
              SELECT jsonb_build_object('record_id', f2.record_id, 'mark', COALESCE(r.mark_text ->> 'en', r.mark_text ->> 'ar'), 'number', COALESCE(r.registration_no, r.application_no),
                                        'registry', g.code, 'part', f2.part, 'date', f2.publication_date) AS item
                FROM fresh f2 JOIN core.record r ON r.id = f2.record_id JOIN registry.registry g ON g.id = f2.registry_id
               WHERE f2.account_id = f.account_id ORDER BY f2.publication_date DESC LIMIT 20) y) AS items
      FROM fresh f GROUP BY f.account_id
  )
  SELECT u.email::text, u.name, u.locale::text, g.account_id, g.n, g.items
    FROM grouped g JOIN core.app_user u ON u.account_id = g.account_id AND u.status = 'active';
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_news_mails_take() FROM PUBLIC, meesam_app;
GRANT EXECUTE ON FUNCTION watch.fn_news_mails_take() TO meesam_worker;

COMMIT;

-- 0236: a new client name that is nearly the same as a client the agency already has (Founder rulings 21 Dec 2026, on
-- plan row 146: "A. Ask"). On the review page of an import the agency is asked, for each such name, "the same client"
-- or "a different client"; a name it does not answer is added as a new client. Nothing is joined by itself, and only
-- the agency's own list is looked at (rule 13: one account's records never serve another account).
--   core.client_alias  a spelling the agency said is one of its clients: loading that spelling files under that client;
--   core.client_apart  two names the agency said are different clients: the pair is not asked about again.
-- The names are compared by the web application from what core.fn_client_near_data gives (the names folded as the
-- watch folds printed names; the company-form words are data, watch.agent_form_word).
BEGIN;

CREATE TABLE core.client_alias (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id         uuid NOT NULL REFERENCES core.account(id),
  name_key           text NOT NULL CHECK (name_key <> ''),        -- core.fn_client_key of the spelling
  name               text NOT NULL,                               -- the spelling as it was written
  client_id          uuid NOT NULL REFERENCES core.client(id),
  created_by_user_id uuid NULL REFERENCES core.app_user(id),
  created_at         timestamptz NOT NULL DEFAULT now(),
  UNIQUE (account_id, name_key)
);
ALTER TABLE core.client_alias ENABLE ROW LEVEL SECURITY;
CREATE POLICY client_alias_select ON core.client_alias FOR SELECT TO meesam_app USING (account_id = platform.current_account_id());
GRANT SELECT ON core.client_alias TO meesam_app;
GRANT SELECT ON core.client_alias TO meesam_admin, meesam_readonly;
CREATE TRIGGER audit_row AFTER INSERT OR UPDATE OR DELETE ON core.client_alias FOR EACH ROW WHEN (platform.current_user_id() IS NOT NULL) EXECUTE FUNCTION platform.trg_audit_row();

CREATE TABLE core.client_apart (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id         uuid NOT NULL REFERENCES core.account(id),
  key_a              text NOT NULL CHECK (key_a <> ''),
  key_b              text NOT NULL CHECK (key_b <> ''),
  created_by_user_id uuid NULL REFERENCES core.app_user(id),
  created_at         timestamptz NOT NULL DEFAULT now(),
  CHECK (key_a < key_b),
  UNIQUE (account_id, key_a, key_b)
);
ALTER TABLE core.client_apart ENABLE ROW LEVEL SECURITY;
CREATE POLICY client_apart_select ON core.client_apart FOR SELECT TO meesam_app USING (account_id = platform.current_account_id());
GRANT SELECT ON core.client_apart TO meesam_app;
GRANT SELECT ON core.client_apart TO meesam_admin, meesam_readonly;
CREATE TRIGGER audit_row AFTER INSERT OR UPDATE OR DELETE ON core.client_apart FOR EACH ROW WHEN (platform.current_user_id() IS NOT NULL) EXECUTE FUNCTION platform.trg_audit_row();

-- The client with this name in the caller's list: its own entry, else the client the agency said this spelling is,
-- else a new entry. Agency offices only (as 0103).
CREATE OR REPLACE FUNCTION core.fn_client_ensure(p_name text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id(); v_key text := core.fn_client_key(p_name); v_id uuid;
BEGIN
  IF v_account IS NULL OR NOT EXISTS (SELECT 1 FROM core.account a WHERE a.id = v_account AND a.kind = 'agency_office' AND NOT a.is_staff) THEN
    RAISE EXCEPTION 'only an agency office keeps a client list' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF v_key = '' THEN RETURN NULL; END IF;
  SELECT id INTO v_id FROM core.client WHERE account_id = v_account AND name_key = v_key;
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  SELECT client_id INTO v_id FROM core.client_alias WHERE account_id = v_account AND name_key = v_key;
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  INSERT INTO core.client (account_id, name, name_key, created_by_user_id)
  VALUES (v_account, left(btrim(regexp_replace(p_name, '[[:space:]]+', ' ', 'g')), 300), v_key, platform.current_user_id())
  ON CONFLICT (account_id, name_key) DO NOTHING RETURNING id INTO v_id;
  IF v_id IS NULL THEN SELECT id INTO v_id FROM core.client WHERE account_id = v_account AND name_key = v_key; END IF;
  RETURN v_id;
END $$;

-- "The same client": the spelling p_name files under the client p_as from now on (p_as is added when it is new).
-- A spelling that is already a client of its own is left alone (joining two clients is a later, separate step).
CREATE FUNCTION core.fn_client_same(p_name text, p_as text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id(); v_key text := core.fn_client_key(p_name); v_as uuid;
BEGIN
  v_as := core.fn_client_ensure(p_as);   -- refuses any account that is not an agency office
  IF v_key = '' OR v_as IS NULL THEN RAISE EXCEPTION 'two names are required' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM core.client c WHERE c.account_id = v_account AND c.name_key = v_key) THEN RETURN NULL; END IF;
  INSERT INTO core.client_alias (account_id, name_key, name, client_id, created_by_user_id)
  VALUES (v_account, v_key, left(btrim(regexp_replace(p_name, '[[:space:]]+', ' ', 'g')), 300), v_as, platform.current_user_id())
  ON CONFLICT (account_id, name_key) DO UPDATE SET client_id = EXCLUDED.client_id;
  RETURN v_as;
END $$;

-- "A different client": the pair is kept so that it is not asked about again.
CREATE FUNCTION core.fn_client_apart(p_name text, p_other text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id(); a text := core.fn_client_key(p_name); b text := core.fn_client_key(p_other);
BEGIN
  IF v_account IS NULL OR NOT EXISTS (SELECT 1 FROM core.account x WHERE x.id = v_account AND x.kind = 'agency_office' AND NOT x.is_staff) THEN
    RAISE EXCEPTION 'only an agency office keeps a client list' USING ERRCODE = 'insufficient_privilege';
  END IF;
  IF a = '' OR b = '' OR a = b THEN RETURN; END IF;
  INSERT INTO core.client_apart (account_id, key_a, key_b, created_by_user_id)
  VALUES (v_account, least(a, b), greatest(a, b), platform.current_user_id()) ON CONFLICT (account_id, key_a, key_b) DO NOTHING;
END $$;

-- What the review page compares: the caller's own clients, and those of the given names that are new to its list
-- (no client and no spelling of one), each with its key and its folded form. The caller's own list only.
CREATE FUNCTION core.fn_client_near_data(p_names jsonb) RETURNS TABLE (mine boolean, name text, key text, fold text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, watch, platform, public, pg_temp AS $$
  SELECT true, c.name, c.name_key, watch.fn_name_fold(c.name)
    FROM core.client c WHERE c.account_id = platform.current_account_id()
  UNION ALL
  SELECT false, x.n, x.k, watch.fn_name_fold(x.n)
    FROM (SELECT DISTINCT ON (core.fn_client_key(n)) n, core.fn_client_key(n) AS k
            FROM jsonb_array_elements_text(COALESCE(p_names, '[]'::jsonb)) n ORDER BY core.fn_client_key(n), n) x
   WHERE x.k <> '' AND platform.current_account_id() IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM core.client c WHERE c.account_id = platform.current_account_id() AND c.name_key = x.k)
     AND NOT EXISTS (SELECT 1 FROM core.client_alias a WHERE a.account_id = platform.current_account_id() AND a.name_key = x.k)
$$;
-- The words of a company's legal form (data, 0132), for the same comparison.
CREATE FUNCTION core.fn_client_form_words() RETURNS SETOF text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$ SELECT f.word FROM watch.agent_form_word f $$;

REVOKE EXECUTE ON FUNCTION core.fn_client_same(text, text), core.fn_client_apart(text, text), core.fn_client_near_data(jsonb), core.fn_client_form_words() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_client_same(text, text), core.fn_client_apart(text, text), core.fn_client_near_data(jsonb), core.fn_client_form_words() TO meesam_app;

COMMIT;

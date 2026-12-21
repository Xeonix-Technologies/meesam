-- 0245: an invitation to open an account while sign-up is closed (Founder, 21 Dec 2026: "Start now and do A").
-- Production keeps sign-up closed until launch (ruling of 23 Nov 2026). The Founder wants his own agent to open an
-- agency account there before launch, load his marks and pass them to him. So:
--   * a System Administrator invites one e-mail address; Meesam sends it a link (single use, 14 days by default);
--   * with that link, and only for that address, the sign-up pages open although sign-up is closed;
--   * the account then goes the usual way: its e-mail is confirmed, and an agency waits for staff approval;
--   * an invitation can be withdrawn while it waits; nothing else about closed sign-up changes.
BEGIN;

CREATE TABLE platform.signup_invite (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email              citext NOT NULL,
  token_hash         bytea NOT NULL UNIQUE,
  invited_by_user_id uuid NOT NULL REFERENCES core.app_user (id),
  created_at         timestamptz NOT NULL DEFAULT now(),
  expires_at         timestamptz NOT NULL,
  used_at            timestamptz NULL,
  withdrawn_at       timestamptz NULL
);
CREATE UNIQUE INDEX signup_invite_one_waiting ON platform.signup_invite (email) WHERE used_at IS NULL AND withdrawn_at IS NULL;
COMMENT ON TABLE platform.signup_invite IS 'an address a System Administrator invited to open an account while sign-up is closed (0245)';
ALTER TABLE platform.signup_invite ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON platform.signup_invite FROM PUBLIC;

-- Staff invite an address. An invitation still waiting for that address is replaced (its old link stops working).
CREATE FUNCTION platform.fn_signup_invite_create(p_email text, p_token_hash bytea, p_days integer) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v text := lower(btrim(COALESCE(p_email, ''))); v_id uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF v = '' OR v !~ '^[^\s@]+@[^\s@]+\.[^\s@]{2,}$' OR length(v) > 254 THEN RAISE EXCEPTION 'not an e-mail address' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM core.app_user x WHERE x.status <> 'removed' AND (x.email = v::citext OR core.fn_email_key(x.email::text) = core.fn_email_key(v))) THEN
    RAISE EXCEPTION 'that address already has a login' USING ERRCODE = 'unique_violation';
  END IF;
  UPDATE platform.signup_invite SET withdrawn_at = now() WHERE email = v::citext AND used_at IS NULL AND withdrawn_at IS NULL;
  INSERT INTO platform.signup_invite (email, token_hash, invited_by_user_id, expires_at)
  VALUES (v::citext, p_token_hash, v_me, now() + make_interval(days => LEAST(GREATEST(COALESCE(p_days, 14), 1), 60)))
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;

CREATE FUNCTION platform.fn_signup_invite_withdraw(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE platform.signup_invite SET withdrawn_at = now() WHERE id = p_id AND used_at IS NULL AND withdrawn_at IS NULL;
END $$;

-- What System Admin shows: the invitations of the last 60 days, the waiting ones first.
CREATE FUNCTION platform.fn_signup_invites()
RETURNS TABLE (id uuid, email text, by_name text, created_at timestamptz, expires_at timestamptz, state text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
  SELECT i.id, i.email::text, u.name, i.created_at, i.expires_at,
         CASE WHEN i.used_at IS NOT NULL THEN 'used' WHEN i.withdrawn_at IS NOT NULL THEN 'withdrawn' WHEN i.expires_at < now() THEN 'expired' ELSE 'waiting' END
    FROM platform.signup_invite i JOIN core.app_user u ON u.id = i.invited_by_user_id
   WHERE i.created_at > now() - interval '60 days'
   ORDER BY (i.used_at IS NULL AND i.withdrawn_at IS NULL AND i.expires_at >= now()) DESC, i.created_at DESC LIMIT 100
$$;

-- The sign-up pages ask whose link this is: the invited address, or nothing when the link is used, withdrawn or too old.
CREATE FUNCTION platform.fn_signup_invite_peek(p_token_hash bytea) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, public, pg_temp AS $$
  SELECT i.email::text FROM platform.signup_invite i
   WHERE i.token_hash = p_token_hash AND i.used_at IS NULL AND i.withdrawn_at IS NULL AND i.expires_at >= now()
$$;

-- The account was created with the invited address: the link is spent.
CREATE FUNCTION platform.fn_signup_invite_use(p_token_hash bytea, p_email text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  UPDATE platform.signup_invite SET used_at = now()
   WHERE token_hash = p_token_hash AND used_at IS NULL AND withdrawn_at IS NULL AND expires_at >= now() AND email = lower(btrim(p_email))::citext;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n = 1;
END $$;

REVOKE EXECUTE ON FUNCTION platform.fn_signup_invite_create(text, bytea, integer), platform.fn_signup_invite_withdraw(uuid), platform.fn_signup_invites(),
                           platform.fn_signup_invite_peek(bytea), platform.fn_signup_invite_use(bytea, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_signup_invite_create(text, bytea, integer), platform.fn_signup_invite_withdraw(uuid), platform.fn_signup_invites() TO meesam_staff, meesam_admin;
GRANT EXECUTE ON FUNCTION platform.fn_signup_invite_peek(bytea), platform.fn_signup_invite_use(bytea, text) TO meesam_app;

COMMIT;

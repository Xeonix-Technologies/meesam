-- 0217 (Founder ruling 14 Dec 2026, scenario 7 step 9: "what if the agent don't want to create meesam account?";
-- ruled: option 1 "with 3 working days reminder and end after 7 days").
-- An instruction sent to an office that is not on Meesam waited as an invitation with no end, no reminder to the
-- office and no word to the sender. Now: the office is reminded once, on the third working day; the invitation ends
-- by itself seven days after it was sent, and the sender's account is told. Meesam stays the only channel: nothing is
-- handed to an address without a verified agency account.
--   * Both periods and the hour of the reminder are configuration (platform.instruction_invite_rule), never literals.
--   * Working days are those of the trademark's registry (its profile's calendar: weekend and holidays), the registry
--     the instructed office works at; the reminder goes at the rule's hour, registry-local time.
--   * An office that has started its account (a login with that address exists, perhaps still waiting for Meesam's
--     verification) is neither reminded nor ended: the wait is then Meesam's, not the office's.
--   * Sending again to a waiting invitation (0216) does not restart the periods.
--   * Invitations already waiting when this migration runs start their periods now, so none ends unannounced.
BEGIN;

CREATE TABLE platform.instruction_invite_rule (
  only_row            boolean PRIMARY KEY DEFAULT true CHECK (only_row),
  remind_working_days integer NOT NULL CHECK (remind_working_days BETWEEN 1 AND 60),
  remind_hour         integer NOT NULL DEFAULT 9 CHECK (remind_hour BETWEEN 0 AND 23),
  end_days            integer NOT NULL CHECK (end_days BETWEEN 1 AND 365),
  note                text NULL
);
INSERT INTO platform.instruction_invite_rule (remind_working_days, remind_hour, end_days, note)
VALUES (3, 9, 7, 'Founder ruling 14 Dec 2026: reminder after 3 working days, end after 7 days');

-- The date p_days working days after p_from, by the registry's own calendar (profile in force on p_from).
CREATE FUNCTION registry.fn_add_working_days(p_registry_id uuid, p_from date, p_days integer) RETURNS date
LANGUAGE plpgsql STABLE SET search_path = registry, public, pg_temp AS $$
DECLARE cal jsonb; d date := p_from; todo integer := GREATEST(COALESCE(p_days, 0), 0); guard integer := 0;
BEGIN
  SELECT p.rules -> 'calendar' INTO cal FROM registry.registry_profile p
   WHERE p.registry_id = p_registry_id AND p.effective_from <= p_from ORDER BY p.effective_from DESC, p.version DESC LIMIT 1;
  IF cal IS NULL THEN
    SELECT p.rules -> 'calendar' INTO cal FROM registry.registry_profile p
     WHERE p.registry_id = p_registry_id ORDER BY p.effective_from, p.version LIMIT 1;
  END IF;
  WHILE todo > 0 AND guard < 800 LOOP
    d := d + 1; guard := guard + 1;
    CONTINUE WHEN COALESCE(cal -> 'weekend', '[]'::jsonb) @> to_jsonb(EXTRACT(DOW FROM d)::int);
    CONTINUE WHEN COALESCE(cal -> 'holidays', '[]'::jsonb) @> to_jsonb(to_char(d, 'YYYY-MM-DD'));
    todo := todo - 1;
  END LOOP;
  RETURN d;
END $$;

ALTER TABLE core.instruction_invite
  ADD COLUMN remind_at   timestamptz NULL,
  ADD COLUMN ends_at     timestamptz NULL,
  ADD COLUMN reminded_at timestamptz NULL;

-- one more way an invitation closes: 'ended' (its time ran out and the office had not joined)
DO $$
DECLARE c text;
BEGIN
  FOR c IN SELECT conname FROM pg_constraint
            WHERE conrelid = 'core.instruction_invite'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) LIKE '%withdrawn%' LOOP
    EXECUTE format('ALTER TABLE core.instruction_invite DROP CONSTRAINT %I', c);
  END LOOP;
END $$;
ALTER TABLE core.instruction_invite ADD CONSTRAINT instruction_invite_status_check
  CHECK (status IN ('pending', 'converted', 'withdrawn', 'lapsed', 'ended'));

-- When the office is reminded and when the invitation ends, counted from p_at.
CREATE FUNCTION core.fn_instruction_invite_dates(p_record_id uuid, p_at timestamptz, OUT remind_at timestamptz, OUT ends_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = core, platform, registry, public, pg_temp AS $$
DECLARE rule platform.instruction_invite_rule; v_reg uuid; tz text; day date;
BEGIN
  SELECT * INTO rule FROM platform.instruction_invite_rule;
  SELECT r.registry_id INTO v_reg FROM core.record r WHERE r.id = p_record_id;
  SELECT p.rules -> 'calendar' ->> 'timezone' INTO tz FROM registry.registry_profile p
   WHERE p.registry_id = v_reg ORDER BY p.effective_from DESC, p.version DESC LIMIT 1;
  tz := COALESCE(tz, 'UTC');
  day := registry.fn_add_working_days(v_reg, (p_at AT TIME ZONE tz)::date, rule.remind_working_days);
  remind_at := (day + make_time(rule.remind_hour, 0, 0)) AT TIME ZONE tz;
  ends_at := p_at + make_interval(days => rule.end_days);
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_instruction_invite_dates(uuid, timestamptz) FROM PUBLIC;

CREATE FUNCTION core.trg_instruction_invite_dates() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, registry, public, pg_temp AS $$
DECLARE d record;
BEGIN
  SELECT * INTO d FROM core.fn_instruction_invite_dates(NEW.record_id, COALESCE(NEW.created_at, now()));
  NEW.remind_at := COALESCE(NEW.remind_at, d.remind_at);
  NEW.ends_at := COALESCE(NEW.ends_at, d.ends_at);
  RETURN NEW;
END $$;
CREATE TRIGGER instruction_invite_dates BEFORE INSERT ON core.instruction_invite
  FOR EACH ROW EXECUTE FUNCTION core.trg_instruction_invite_dates();

-- invitations already waiting start their periods now
UPDATE core.instruction_invite i SET remind_at = d.remind_at, ends_at = d.ends_at
  FROM core.instruction_invite j CROSS JOIN LATERAL core.fn_instruction_invite_dates(j.record_id, now()) d
 WHERE j.id = i.id AND i.status = 'pending';

-- The reminders now due, each taken once: to the office's address, in the language of the person who invited it.
CREATE FUNCTION core.fn_instruction_invite_reminders_take()
RETURNS TABLE (invite_id uuid, email text, locale text, sender jsonb, mark_text jsonb, number text, registry_code text, note text, ends_at timestamptz)
LANGUAGE sql SECURITY DEFINER SET search_path = core, platform, registry, public, pg_temp AS $$
  WITH due AS (
    UPDATE core.instruction_invite i SET reminded_at = now()
     WHERE i.status = 'pending' AND i.reminded_at IS NULL AND i.remind_at <= now() AND i.ends_at > now()
       AND core.fn_holds_record(i.record_id, i.from_account_id)
       AND NOT EXISTS (SELECT 1 FROM core.app_user x WHERE x.email = i.email AND x.status <> 'removed')
    RETURNING i.id, i.email, i.from_account_id, i.record_id, i.invited_by_user_id, i.message, i.ends_at)
  SELECT d.id, d.email::text, COALESCE(u.locale, 'en')::text, a.name, r.mark_text, COALESCE(r.registration_no, r.application_no)::text, g.code::text, d.message, d.ends_at
    FROM due d JOIN core.account a ON a.id = d.from_account_id
    JOIN core.record r ON r.id = d.record_id JOIN registry.registry g ON g.id = r.registry_id
    LEFT JOIN core.app_user u ON u.id = d.invited_by_user_id
$$;

-- The invitations whose time ran out: closed as 'ended', and the people of the sender's account to tell.
CREATE FUNCTION core.fn_instruction_invites_end_take()
RETURNS TABLE (invite_id uuid, email text, name text, locale text, account_id uuid, office text, mark_text jsonb, number text, registry_code text)
LANGUAGE sql SECURITY DEFINER SET search_path = core, platform, registry, public, pg_temp AS $$
  WITH gone AS (
    UPDATE core.instruction_invite i SET status = 'ended', closed_at = now()
     WHERE i.status = 'pending' AND i.ends_at <= now()
       AND NOT EXISTS (SELECT 1 FROM core.app_user x WHERE x.email = i.email AND x.status <> 'removed')
    RETURNING i.id, i.email, i.from_account_id, i.record_id)
  SELECT z.id, u.email::text, u.name, u.locale::text, u.account_id, z.email::text, r.mark_text, COALESCE(r.registration_no, r.application_no)::text, g.code::text
    FROM gone z JOIN core.app_user u ON u.account_id = z.from_account_id AND u.status = 'active' AND u.role <> 'viewer'
    JOIN core.record r ON r.id = z.record_id JOIN registry.registry g ON g.id = r.registry_id
$$;

REVOKE EXECUTE ON FUNCTION core.fn_instruction_invite_reminders_take(), core.fn_instruction_invites_end_take() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_instruction_invite_reminders_take(), core.fn_instruction_invites_end_take() TO meesam_worker, meesam_admin;

COMMIT;

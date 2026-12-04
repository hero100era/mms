-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION enforce_upload_approved_scanner()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.upload_state in ('clean', 'infected')
     and (tg_op = 'INSERT'
          or old.upload_state is distinct from new.upload_state
          or old.scanner_engine is distinct from new.scanner_engine) then
    if new.scanner_engine is null or not private.is_approved_scanner(new.scanner_engine) then
      raise exception 'unapproved_scanner_engine: %', coalesce(new.scanner_engine, '<null>')
        using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;

REVOKE EXECUTE ON FUNCTION enforce_upload_approved_scanner() FROM PUBLIC;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE OR REPLACE TRIGGER upload_approved_scanner_tr
    BEFORE INSERT OR UPDATE ON upload
    FOR EACH ROW
    EXECUTE FUNCTION private.enforce_upload_approved_scanner();

-- ===== schema: auth  (pgschema 1.14.1) =====

set local search_path = auth;

CREATE OR REPLACE FUNCTION totp_enrol(
    p_user_id uuid,
    p_secret text,
    p_algorithm text DEFAULT 'sha1'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_kind text;
begin
  select kind into v_kind from iam.app_user where id = p_user_id;
  if v_kind is null then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  -- Only external users get a second factor here; staff are covered by the
  -- identity provider's Conditional Access policy (flow A).
  if v_kind <> 'external' then
    raise exception 'totp_is_external_only' using errcode = '22023';
  end if;
  if p_algorithm not in ('sha1', 'sha256', 'sha512') then
    raise exception 'unsupported_totp_algorithm' using errcode = '22023';
  end if;

  -- Refuse re-enrolment while the credential is actively locked out so an attacker
  -- or misconfigured flow cannot clear a 15-minute TOTP lockout by re-enrolling.
  if exists (
    select 1 from iam.totp_credential c
     where c.user_id = p_user_id
       and c.locked_until is not null
       and c.locked_until > now()
  ) then
    raise exception 'totp_locked' using errcode = '42501';
  end if;

  -- Enrolment is intentionally idempotent-by-replacement: re-enrolling replaces the
  -- secret and clears the replay watermark, which is what "reset my authenticator"
  -- means. `confirmed_at` is set on the first successful verification.
  insert into iam.totp_credential (user_id, secret, algorithm, confirmed_at, last_step, failed_attempts)
  values (p_user_id, auth.base32_decode(p_secret), p_algorithm, null, null, 0)
  on conflict (user_id) do update
    set secret = excluded.secret,
        algorithm = excluded.algorithm,
        confirmed_at = null,
        enrolled_at = now(),
        last_step = null,
        failed_attempts = 0,
        locked_until = null;

  perform private.emit_event(
    'auth.mfa.enrolled', 'success', 'user', p_user_id, null, null,
    jsonb_build_object('algorithm', p_algorithm));
end;
$$;

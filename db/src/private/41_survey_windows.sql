-- Survey cycle, HSSC window calculation engine, and schedule event helpers.
-- Regulatory baseline: IMO Resolution A.1207(34) (HSSC 2025), SOLAS I/14, IACS UR Z7 / Z21.

create function private.survey_schedule_event_append_only()
returns trigger
language plpgsql
as $$
begin
  raise exception 'survey_schedule_event_append_only: fleet.survey_schedule_event is append-only'
    using errcode = '42501';
end;
$$;

revoke all on function private.survey_schedule_event_append_only() from public;

-- Compute the anniversary date for a given month/day in a target year without
-- month-end or leap-year drift (e.g. 29 Feb -> 28 Feb in non-leap years, 29 Feb in leap years).
create function private.anniversary_in_year(
  p_month smallint,
  p_day smallint,
  p_year integer
)
returns date
language plpgsql
immutable
strict
as $$
declare
  v_month_end date;
  v_day integer;
begin
  if p_month < 1 or p_month > 12 or p_day < 1 or p_day > 31 then
    raise exception 'invalid_anniversary_date: month=% day=%', p_month, p_day using errcode = '22023';
  end if;
  v_month_end := (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date;
  v_day := least(p_day::integer, extract(day from v_month_end)::integer);
  return make_date(p_year, p_month, v_day);
end;
$$;

revoke all on function private.anniversary_in_year(smallint, smallint, integer) from public;

create function private.infer_obligation_kind(
  p_catalog_code text,
  p_type_code text,
  p_item_kind text
)
returns text
language sql
immutable
as $$
  select case
    when p_catalog_code = 'CL-TS' or p_type_code in ('T', 'T1', 'T2', 'T3', 'T4', 'T5', 'T6') then 'tailshaft'
    when p_catalog_code = 'CL-BO' or p_type_code in ('Bo', 'Bo1', 'Bo2', 'Bo3', 'Bo4', 'Bo5', 'Bo6') then 'boiler'
    when p_catalog_code in ('CL-DS', 'CL-UWILD') or p_type_code in ('B', 'W', 'BOT') then 'bottom'
    when p_item_kind = 'audit' and p_type_code = 'I' then 'audit_initial'
    when p_item_kind = 'audit' and p_type_code in ('In', 'P') then 'audit_intermediate'
    when p_item_kind = 'audit' and p_type_code = 'R' then 'audit_renewal'
    when p_type_code = 'A' then 'annual'
    when p_type_code = 'In' then 'intermediate'
    when p_type_code = 'P' then 'periodical'
    when p_type_code = 'R' then 'renewal'
    else 'other'
  end;
$$;

revoke all on function private.infer_obligation_kind(text, text, text) from public;

-- Resolve cycle kind taking into account flag HSSC implementation (D1/V18) and
-- per-certificate audit cycles (V19: DOC, SMC, ISSC, MLC never share a cycle).
create function private.infer_cycle_kind(
  p_cert_code text,
  p_catalog_code text,
  p_item_kind text,
  p_flag_is_hssc boolean
)
returns text
language sql
immutable
as $$
  select case
    when p_cert_code in ('CL', 'CLASS') or p_catalog_code like 'CL-%' then 'class'
    when p_item_kind = 'audit' or p_cert_code in ('SMC', 'DOC', 'ISSC', 'MLC')
         or p_catalog_code like 'ISM-%' or p_catalog_code like 'ISPS-%' or p_catalog_code like 'MLC-%' then 'certificate'
    when coalesce(p_flag_is_hssc, false) is true then 'hssc'
    else 'certificate'
  end;
$$;

revoke all on function private.infer_cycle_kind(text, text, text, boolean) from public;

-- Per-certificate / per-protocol HSSC eligibility (handles split-protocol flags such as
-- San Marino, which ratified SOLAS Protocol 88 but not Load Lines Protocol 88).
-- Falls back to core.flag.is_hssc when no explicit protocol applicability row is configured.
create function private.is_cert_hssc_eligible(
  p_flag_code text,
  p_cert_code text,
  p_catalog_code text default null
)
returns boolean
language plpgsql
stable
set search_path = ''
as $$
declare
  v_flag_is_hssc boolean := false;
  v_proto_code text := null;
  v_party_status text := null;
begin
  if p_flag_code is null then
    return false;
  end if;

  select coalesce(f.is_hssc, false)
    into v_flag_is_hssc
    from core.flag f
   where f.code = p_flag_code;

  if coalesce(p_cert_code, '') in ('ILL', 'LL', 'ILLC') or coalesce(p_catalog_code, '') like 'LL-%' then
    v_proto_code := 'LL_PROT_88';
  elsif coalesce(p_cert_code, '') in ('SC', 'SE', 'SR', 'PS', 'CSSC', 'SCON', 'SEQU', 'SRAD', 'PSAF', 'SAF')
     or coalesce(p_catalog_code, '') like 'SOLAS-%' then
    v_proto_code := 'SOLAS_PROT_88';
  end if;

  if v_proto_code is not null then
    select fca.party_status
      into v_party_status
      from core.flag_convention_applicability fca
     where fca.flag_code = p_flag_code
       and fca.convention_code = v_proto_code
       and fca.status = 'active'
       and fca.effective_period @> now()
     order by fca.version_no desc
     limit 1;

    if v_party_status is not null then
      return v_party_status in ('party', 'territorial_extension');
    end if;
  end if;

  return coalesce(v_flag_is_hssc, false);
end;
$$;

revoke all on function private.is_cert_hssc_eligible(text, text, text) from public;

-- Single authoritative window calculation function.
-- Data-driven via core.survey_audit_catalog.window_rule (V10) and exposes earliest_commencement (V15).
create function private.survey_window(
  p_cycle_id uuid,
  p_obligation_kind text,
  p_anniversary_index smallint default null,
  p_last_completed_date date default null,
  p_catalog_id integer default null
)
returns table (
  due_date date,
  window_from date,
  window_to date,
  earliest_commencement date
)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_cycle fleet.survey_cycle;
  v_cat core.survey_audit_catalog;
  v_kind text := nullif(btrim(p_obligation_kind), '');
  v_rule text;
  v_exp_year integer;
  v_anniv5 date;
  v_anniv_n date;
  v_anniv2 date;
  v_anniv3 date;
  v_anniv4 date;
  v_idx integer;
  v_due date;
  v_from date;
  v_to date;
  v_earliest date := null;
  v_max_36m date;
begin
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
    if found then
      if v_kind is null then
        v_kind := coalesce(
          v_cat.obligation_kind,
          private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
        );
      end if;
      v_rule := v_cat.window_rule;
    end if;
  end if;

  if v_rule is null then
    v_rule := case
      when v_kind = 'annual' then 'each_anniversary'
      when v_kind in ('intermediate', 'periodical') then 'second_or_third_anniversary'
      when v_kind in ('renewal', 'audit_renewal') then 'renewal_3m'
      when v_kind = 'bottom' then 'bottom_36m'
      when v_kind = 'audit_intermediate' then 'audit_2nd_3rd'
      else 'interval_from_last'
    end;
  end if;

  if p_cycle_id is not null then
    select * into v_cycle from fleet.survey_cycle where id = p_cycle_id;
  end if;

  if v_cycle.id is not null and v_rule <> 'interval_from_last' then
    v_exp_year := extract(year from v_cycle.cycle_expiry_date)::integer;
    v_anniv5 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year);
    if v_anniv5 > v_cycle.cycle_expiry_date then
      v_exp_year := v_exp_year - 1;
    end if;

    if v_rule = 'each_anniversary' then
      v_idx := least(greatest(coalesce(p_anniversary_index::integer, 1), 1), 4);
      v_anniv_n := private.anniversary_in_year(
        v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - (5 - v_idx)
      );
      v_due := v_anniv_n;
      v_from := (v_anniv_n - interval '3 months')::date;
      v_to := (v_anniv_n + interval '3 months')::date;
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'second_or_third_anniversary' then
      -- HSSC Res. A.1207(34): 2nd anniversary - 3 months through 3rd anniversary + 3 months (18 months)
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := case when p_anniversary_index = 2 then v_anniv2 else v_anniv3 end;
      v_from := (v_anniv2 - interval '3 months')::date;
      v_to := (v_anniv3 + interval '3 months')::date;
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'renewal_3m' then
      -- SOLAS I/14(b): within 3 months before expiry.
      -- D-2: Early commencement from 4th annual window (IACS UR Z7) applies to class renewals only;
      -- statutory and audit renewals have no separate early-commencement window (early completion re-dates under I/14(b)(iii)).
      v_anniv4 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 1);
      v_due := v_cycle.cycle_expiry_date;
      v_from := (v_cycle.cycle_expiry_date - interval '3 months')::date;
      v_to := v_cycle.cycle_expiry_date;
      if v_kind = 'audit_renewal' or (v_cat.id is not null and (coalesce(v_cat.is_statutory, false) or v_cat.item_kind = 'audit')) then
        v_earliest := v_from;
      else
        v_earliest := (v_anniv4 - interval '3 months')::date;
      end if;
      return query select v_due, v_from, v_to, v_earliest;
      return;

    elsif v_rule in ('bottom_36m', 'bottom_esp') then
      -- D-1: SOLAS I/10(a)(v) / IACS UR Z3 & Z7: 2 examinations in 5 years, max 36 months interval.
      -- No 3-month lower bound: an intermediate docking may be performed any time after previous bottom (or cycle start) up to due date.
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '36 months')::date
        else v_anniv3
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_to := v_due;
      v_from := least(
        v_to,
        case
          when p_last_completed_date is not null then (p_last_completed_date + interval '1 day')::date
          else coalesce(v_cycle.cycle_start_date, (v_cycle.cycle_expiry_date - interval '5 years')::date)
        end
      );
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'bottom_pax_annual' then
      -- D-1: Passenger ship annual bottom examination (SOLAS I/7 / IACS UR Z3): max 12 months between inspections.
      v_anniv_n := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 4);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '12 months')::date
        else v_anniv_n
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_to := v_due;
      v_from := least(
        v_to,
        case
          when p_last_completed_date is not null then (p_last_completed_date + interval '1 day')::date
          else coalesce(v_cycle.cycle_start_date, (v_cycle.cycle_expiry_date - interval '5 years')::date)
        end
      );
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'audit_2nd_3rd' then
      -- ISM / ISPS / MLC: between 2nd and 3rd anniversary
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := v_anniv3;
      v_from := v_anniv2;
      v_to := v_anniv3;
      return query select v_due, v_from, v_to, v_from;
      return;
    end if;
  end if;

  -- Fallback for non-cycle items (tailshaft, boiler, continuous items, custom catalog entries).
  -- V16: if no baseline completion date exists, return nulls instead of a moving current_date + period.
  if v_cat.id is not null and v_cat.period is not null and p_last_completed_date is not null then
    v_due := (p_last_completed_date + v_cat.period)::date;
    v_from := case
      when v_cat.window_before is not null then (v_due - v_cat.window_before)::date
      else null
    end;
    v_to := case
      when v_cat.window_after is not null then (v_due + v_cat.window_after)::date
      else v_due
    end;
    return query select v_due, v_from, v_to, v_from;
    return;
  end if;

  return query select null::date, null::date, null::date, null::date;
end;
$$;

revoke all on function private.survey_window(uuid, text, smallint, date, integer) from public;

create function private.record_survey_schedule_event(
  p_ship_id uuid,
  p_event_type text,
  p_survey_cycle_id uuid default null,
  p_survey_audit_id uuid default null,
  p_legal_basis text default null,
  p_before_values jsonb default null,
  p_after_values jsonb default null,
  p_job_id uuid default null,
  p_job_report_id uuid default null,
  p_authorisation_document_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_ship_id is null then
    raise exception 'schedule_event_ship_required' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_event_type, '')), '') is null then
    raise exception 'schedule_event_type_required' using errcode = '22023';
  end if;

  insert into fleet.survey_schedule_event (
    ship_id,
    survey_cycle_id,
    survey_audit_id,
    event_type,
    legal_basis,
    before_values,
    after_values,
    job_id,
    job_report_id,
    authorisation_document_id,
    actor_id
  ) values (
    p_ship_id,
    p_survey_cycle_id,
    p_survey_audit_id,
    p_event_type,
    p_legal_basis,
    p_before_values,
    p_after_values,
    p_job_id,
    p_job_report_id,
    p_authorisation_document_id,
    private.uid()
  ) returning id into v_id;

  return v_id;
end;
$$;

revoke all on function private.record_survey_schedule_event(uuid, text, uuid, uuid, text, jsonb, jsonb, uuid, uuid, uuid) from public;

-- Ensure an active survey_cycle exists for the ship/certificate/catalog.
-- V1: Per-certificate cycle by default when certificate expiry does not match an active HSSC cycle.
-- Marks cycles derived from last_held_date + 5y (no certificate expiry) as is_provisional = true.
create function private.ensure_ship_survey_cycle(
  p_ship_id uuid,
  p_certificate_id uuid default null,
  p_catalog_id integer default null,
  p_expiry_date date default null,
  p_last_held_date date default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := false;
  v_cert fleet.certificate;
  v_cat core.survey_audit_catalog;
  v_cycle_kind text;
  v_cycle_id uuid;
  v_hssc_cycle fleet.survey_cycle;
  v_expiry date;
  v_start date;
  v_anniv_month smallint;
  v_anniv_day smallint;
  v_cert_scope_id uuid := null;
  v_provisional boolean := false;
  v_hssc_ref text;
begin
  if p_ship_id is null then
    return null;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return null;
  end if;

  select coalesce(f.is_hssc, false)
    into v_flag_is_hssc
    from core.flag f
   where f.code = v_ship.flag_code;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id;
  end if;
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
  end if;

  v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
  v_cycle_kind := private.infer_cycle_kind(
    coalesce(v_cert.cert_code, v_cat.certificate_type_code),
    v_cat.code,
    v_cat.item_kind,
    private.is_cert_hssc_eligible(
      v_ship.flag_code,
      coalesce(v_cert.cert_code, v_cat.certificate_type_code),
      v_cat.code
    )
  );

  v_expiry := coalesce(p_expiry_date, v_cert.expiry_date);

  -- V1: For statutory HSSC items with a linked certificate, join the shared 'hssc' cycle ONLY if
  -- an active 'hssc' cycle already exists with the exact same expiry_date; otherwise track per-certificate
  -- until harmonisation is confirmed.
  if v_cycle_kind = 'hssc' and p_certificate_id is not null then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;

    if v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date = v_expiry then
      return v_hssc_cycle.id;
    elsif v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date <> v_expiry then
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    elsif v_hssc_cycle.id is null and v_expiry is not null then
      -- First certificate on an HSSC-flag vessel: create per-certificate cycle until harmonised
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    end if;
  elsif v_cycle_kind = 'certificate' then
    if p_certificate_id is not null then
      v_cert_scope_id := p_certificate_id;
    else
      -- No certificate linked yet: use provisional ship-level kind based on item
      v_cycle_kind := case
        when v_cat.code like 'ISM-%' then 'ism'
        when v_cat.code like 'ISPS-%' then 'isps'
        when v_cat.code like 'MLC-%' then 'mlc'
        else 'hssc'
      end;
    end if;
  end if;

  if v_cert_scope_id is not null then
    select id into v_cycle_id
      from fleet.survey_cycle
     where certificate_id = v_cert_scope_id
       and status = 'active'
     limit 1;
  else
    select id into v_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = v_cycle_kind
       and certificate_id is null
       and status = 'active'
     limit 1;
  end if;

  if v_cycle_id is not null then
    return v_cycle_id;
  end if;

  -- If creating a class cycle on an HSSC-flag vessel and an active HSSC cycle exists with matching/no expiry, link it.
  if v_cycle_kind = 'class' and v_flag_is_hssc is true then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;
    if v_hssc_cycle.id is not null and (v_expiry is null or v_expiry = v_hssc_cycle.cycle_expiry_date) then
      v_expiry := v_hssc_cycle.cycle_expiry_date;
      v_start := v_hssc_cycle.cycle_start_date;
      v_anniv_month := v_hssc_cycle.anniversary_month;
      v_anniv_day := v_hssc_cycle.anniversary_day;
    else
      v_hssc_cycle := null;
    end if;
  end if;

  if v_expiry is null then
    v_provisional := true;
    v_expiry := (coalesce(p_last_held_date, current_date) + interval '5 years')::date;
  end if;

  if v_start is null then
    v_start := coalesce(v_cert.issue_date, (v_expiry - interval '5 years')::date);
    if v_start >= v_expiry then
      v_start := (v_expiry - interval '5 years')::date;
    end if;
    v_anniv_month := extract(month from v_expiry)::smallint;
    v_anniv_day := extract(day from v_expiry)::smallint;
  end if;

  insert into fleet.survey_cycle (
    ship_id,
    cycle_kind,
    certificate_id,
    anniversary_month,
    anniversary_day,
    cycle_start_date,
    cycle_expiry_date,
    harmonised_with_id,
    status,
    is_provisional,
    basis_note,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cycle_kind,
    v_cert_scope_id,
    v_anniv_month,
    v_anniv_day,
    v_start,
    v_expiry,
    v_hssc_cycle.id,
    'active',
    v_provisional,
    case
      when v_hssc_cycle.id is not null then 'Initialised harmonised with active HSSC cycle'
      when v_provisional then 'Provisional cycle inferred without certificate expiry'
      when v_cert_scope_id is not null then 'Initialised per-certificate cycle'
      else 'Initialised from vessel/certificate schedule'
    end,
    private.uid(),
    private.uid()
  ) returning id into v_cycle_id;

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_created',
    v_cycle_id,
    null,
    case when v_flag_is_hssc then v_hssc_ref else 'Flag non-HSSC' end,
    null,
    jsonb_build_object(
      'cycle_kind', v_cycle_kind,
      'certificate_id', v_cert_scope_id,
      'is_provisional', v_provisional,
      'anniversary_month', v_anniv_month,
      'anniversary_day', v_anniv_day,
      'cycle_start_date', v_start,
      'cycle_expiry_date', v_expiry,
      'harmonised_with_id', v_hssc_cycle.id
    )
  );

  return v_cycle_id;
end;
$$;

revoke all on function private.ensure_ship_survey_cycle(uuid, uuid, integer, date, date) from public;

-- Recompute due_date, window_from, window_to for all active survey_audit rows attached to a cycle.
-- V3: Propagates STRICTLY ONE-WAY from master cycle to dependent cycles (harmonised_with_id = p_cycle_id).
--     A class cycle NEVER overwrites its master HSSC cycle.
-- V20: Records a window_recomputed event for each row whose dates actually change.
create function private.recompute_cycle_survey_windows(
  p_cycle_id uuid,
  p_include_harmonised boolean default true
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cycle fleet.survey_cycle;
  v_flag_is_hssc boolean := false;
  v_sa record;
  v_win record;
  v_linked record;
  v_updated integer := 0;
begin
  select * into v_cycle from fleet.survey_cycle where id = p_cycle_id for update;
  if not found then
    return 0;
  end if;

  for v_sa in
    select sa.id, sa.ship_id, sa.obligation_kind, sa.cycle_anniversary_index, sa.last_held_date,
           sa.survey_catalog_id, sa.due_date, sa.window_from, sa.window_to
      from fleet.survey_audit sa
     where sa.survey_cycle_id = p_cycle_id
       and sa.is_active is true
     order by sa.id
       for update
  loop
    select w.due_date, w.window_from, w.window_to
      into v_win
      from private.survey_window(
        p_cycle_id,
        v_sa.obligation_kind,
        v_sa.cycle_anniversary_index,
        v_sa.last_held_date,
        v_sa.survey_catalog_id
      ) w;

    if v_win.due_date is distinct from v_sa.due_date
       or v_win.window_from is distinct from v_sa.window_from
       or v_win.window_to is distinct from v_sa.window_to then
      update fleet.survey_audit
         set due_date = v_win.due_date,
             window_from = v_win.window_from,
             window_to = v_win.window_to,
             updated_by = private.uid()
       where id = v_sa.id;

      perform private.record_survey_schedule_event(
        v_sa.ship_id,
        'window_recomputed',
        p_cycle_id,
        v_sa.id,
        'Cycle recomputation',
        jsonb_build_object('due_date', v_sa.due_date, 'window_from', v_sa.window_from, 'window_to', v_sa.window_to),
        jsonb_build_object('due_date', v_win.due_date, 'window_from', v_win.window_from, 'window_to', v_win.window_to)
      );
      v_updated := v_updated + 1;
    end if;
  end loop;

  -- V3: One-way propagation ONLY (from HSSC master to dependent harmonised cycles)
  if p_include_harmonised is true and v_cycle.cycle_kind = 'hssc' then
    select coalesce(f.is_hssc, false)
      into v_flag_is_hssc
      from fleet.ship s
      join core.flag f on f.code = s.flag_code
     where s.id = v_cycle.ship_id;

    if v_flag_is_hssc is true then
      for v_linked in
        select id
          from fleet.survey_cycle
         where status = 'active'
           and harmonised_with_id = p_cycle_id
         order by id
           for update
      loop
        update fleet.survey_cycle
           set anniversary_month = v_cycle.anniversary_month,
               anniversary_day = v_cycle.anniversary_day,
               cycle_start_date = v_cycle.cycle_start_date,
               cycle_expiry_date = v_cycle.cycle_expiry_date,
               updated_by = private.uid()
         where id = v_linked.id;

        v_updated := v_updated + private.recompute_cycle_survey_windows(v_linked.id, false);
      end loop;
    end if;
  end if;

  return v_updated;
end;
$$;

revoke all on function private.recompute_cycle_survey_windows(uuid, boolean) from public;


-- Shared certificate-to-HSSC survey cycle & obligation sync (WS3 / A3).
-- Anchors strictly to active Full-Term ('F') valid certificates issued by own society with real expiry_date.
-- Uses structured losing-society survey history when available, validates harmonized transfer expiry,
-- and deactivates superseded / old-regime un-ordered obligations for the same certificate type.
create function private.sync_certificate_survey_obligations(
  p_ship_id uuid,
  p_certificate_id uuid,
  p_assessment_id uuid default null,
  p_credited_renewal_certs text[] default '{}'::text[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cert fleet.certificate;
  v_own_soc varchar(20) := private.own_society_code();
  v_adm_id uuid := p_assessment_id;
  v_lss_expiry date;
  v_cat record;
  v_obligation_kind text;
  v_anniv_idx smallint;
  v_last_completed date;
  v_cycle_id uuid;
  v_cycle fleet.survey_cycle;
  v_exp_year integer;
  v_anniv_k date;
  v_anniv2 date;
  v_interm_done date;
  v_eff_last_annual date;
  v_completed_for_cycle boolean := false;
  v_max_done_k integer := 0;
  v_k integer;
  v_win record;
  v_sched_status varchar(2);
  v_existing_sa_id uuid;
  v_created integer := 0;
  v_reused integer := 0;
  v_deactivated integer := 0;
  v_has_periodical boolean := false;
begin
  select * into v_cert
    from fleet.certificate
   where id = p_certificate_id
     and ship_id = p_ship_id;

  if not found
     or v_cert.is_active is not true
     or v_cert.status <> 'V'
     or v_cert.validity_type <> 'F'
     or v_cert.expiry_date is null
     or upper(coalesce(v_cert.issuing_society_code, '')) <> upper(v_own_soc) then
    return jsonb_build_object(
      'created', 0,
      'reused', 0,
      'deactivated', 0,
      'skipped', true
    );
  end if;

  if v_adm_id is null then
    select a.id into v_adm_id
      from survey.class_admission_assessment a
     where a.ship_id = p_ship_id
       and a.status in ('scope_approved', 'interim_issued', 'final_entered')
     order by a.assessment_revision desc
     limit 1;
  end if;

  -- Close superseded / old-regime un-ordered obligations for the same certificate type
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
    from fleet.certificate old_c
   where sa.ship_id = p_ship_id
     and sa.certificate_type_code = v_cert.cert_code
     and sa.is_active is true
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false
     and sa.certificate_id = old_c.id
     and old_c.id <> v_cert.id
     and (
       old_c.is_active is not true
       or upper(coalesce(old_c.issuing_society_code, '')) <> upper(v_own_soc)
       or (
         old_c.flag_code_at_issuance is not null
         and v_cert.flag_code_at_issuance is not null
         and old_c.flag_code_at_issuance <> v_cert.flag_code_at_issuance
       )
     );
  get diagnostics v_deactivated = row_count;

  for v_cat in
    select c.id, c.code, c.name, c.description, c.survey_audit_type_code, c.item_kind,
           c.obligation_kind, c.window_rule
      from core.survey_audit_catalog c
     where c.certificate_type_code = v_cert.cert_code
       and c.is_active is true
       and c.is_periodical is true
     order by c.id
  loop
    v_has_periodical := true;

    select sa.id into v_existing_sa_id
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.survey_catalog_id = v_cat.id
       and sa.certificate_id = v_cert.id
       and sa.is_active is true
     limit 1;

    if v_existing_sa_id is not null then
      v_reused := v_reused + 1;
      continue;
    end if;

    v_obligation_kind := coalesce(
      v_cat.obligation_kind,
      private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
    );
    v_anniv_idx := case
      when v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then 1::smallint
      when v_obligation_kind in ('intermediate', 'audit_intermediate')
           or v_cat.window_rule = 'second_or_third_anniversary' then 3::smallint
      when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
      else null
    end;

    -- Look up Form G / Form L prior survey date captured on released (or currently posting) TOCA/COF job report
    v_last_completed := null;
    select ps.last_held_date into v_last_completed
      from survey.job_report_prior_survey ps
      join survey.job_report jr on jr.id = ps.report_id
      join survey.job j on j.id = jr.job_id
     where j.ship_id = p_ship_id
       and ps.survey_catalog_id = v_cat.id
       and (
         jr.status = 'released'
         or jr.id = nullif(current_setting('mms.posting_report_id', true), '')::uuid
       )
     order by coalesce(jr.released_at, jr.updated_at, jr.created_at) desc, ps.updated_at desc
     limit 1;
    if v_last_completed is null then
      select max(sa.last_held_date) into v_last_completed
        from fleet.survey_audit sa
       where sa.ship_id = p_ship_id
         and sa.survey_catalog_id = v_cat.id
         and sa.last_held_date is not null;
    end if;

    v_cycle_id := private.ensure_ship_survey_cycle(
      p_ship_id,
      v_cert.id,
      v_cat.id,
      v_cert.expiry_date,
      v_last_completed
    );

    if v_cycle_id is null then
      continue;
    end if;

    -- Dynamic mid-cycle HSSC/audit anniversary advancement from losing-society / prior survey history
    v_completed_for_cycle := false;
    select * into v_cycle from fleet.survey_cycle where id = v_cycle_id;
    if v_cycle.id is not null and v_cycle.cycle_expiry_date is not null then
      v_exp_year := extract(year from v_cycle.cycle_expiry_date)::integer;
      if private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year) > v_cycle.cycle_expiry_date then
        v_exp_year := v_exp_year - 1;
      end if;

      if v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then
        -- Under HSSC, an Intermediate/Periodical survey credited in Year 2 or 3 also satisfies that year's Annual
        v_interm_done := null;
        select max(ps.last_held_date) into v_interm_done
          from survey.job_report_prior_survey ps
          join survey.job_report jr on jr.id = ps.report_id
          join survey.job j on j.id = jr.job_id
          join core.survey_audit_catalog sc_i on sc_i.id = ps.survey_catalog_id
         where j.ship_id = p_ship_id
           and sc_i.certificate_type_code = v_cert.cert_code
           and (sc_i.obligation_kind in ('intermediate', 'periodical') or sc_i.window_rule = 'second_or_third_anniversary')
           and (
             jr.status = 'released'
             or jr.id = nullif(current_setting('mms.posting_report_id', true), '')::uuid
           );
        v_eff_last_annual := greatest(v_last_completed, v_interm_done);
        if v_eff_last_annual is not null then
          v_max_done_k := 0;
          for v_k in 1..4 loop
            v_anniv_k := private.anniversary_in_year(
              v_cycle.anniversary_month,
              v_cycle.anniversary_day,
              v_exp_year - (5 - v_k)
            );
            if v_eff_last_annual >= (v_anniv_k - interval '3 months')::date then
              v_max_done_k := v_k;
            end if;
          end loop;
          if v_max_done_k >= 4 then
            v_anniv_idx := 4::smallint;
            v_completed_for_cycle := true;
          elsif v_max_done_k >= 1 then
            v_anniv_idx := (v_max_done_k + 1)::smallint;
          else
            v_anniv_idx := 1::smallint;
          end if;
        end if;
      elsif v_obligation_kind in ('intermediate', 'audit_intermediate')
            or v_cat.window_rule in ('second_or_third_anniversary', 'audit_2nd_3rd') then
        v_anniv2 := private.anniversary_in_year(
          v_cycle.anniversary_month,
          v_cycle.anniversary_day,
          v_exp_year - 3
        );
        if v_last_completed is not null and (
          (v_cat.window_rule = 'audit_2nd_3rd' and v_last_completed >= v_anniv2)
          or (coalesce(v_cat.window_rule, '') <> 'audit_2nd_3rd' and v_last_completed >= (v_anniv2 - interval '3 months')::date)
        ) then
          v_completed_for_cycle := true;
        end if;
      end if;
    end if;

    select w.due_date, w.window_from, w.window_to
      into v_win
      from private.survey_window(
        v_cycle_id,
        v_obligation_kind,
        v_anniv_idx,
        v_last_completed,
        v_cat.id
      ) w;

    if v_completed_for_cycle then
      v_sched_status := 'B';
    elsif coalesce(v_win.window_to, v_win.due_date) is not null
       and current_date > coalesce(v_win.window_to, v_win.due_date) then
      v_sched_status := 'O';
    elsif (v_win.window_from is not null and current_date >= v_win.window_from)
          or (v_win.due_date is not null and current_date >= v_win.due_date) then
      v_sched_status := 'D';
    else
      v_sched_status := 'B';
    end if;

    insert into fleet.survey_audit (
      ship_id,
      certificate_type_code,
      certificate_id,
      survey_catalog_id,
      survey_cycle_id,
      obligation_kind,
      cycle_anniversary_index,
      completed_for_cycle,
      description,
      place_held,
      last_held_date,
      due_date,
      window_from,
      window_to,
      schedule_status,
      is_ordered,
      is_active,
      created_by
    ) values (
      p_ship_id,
      v_cert.cert_code,
      v_cert.id,
      v_cat.id,
      v_cycle_id,
      v_obligation_kind,
      v_anniv_idx,
      v_completed_for_cycle,
      left(coalesce(v_cat.name, v_cat.description, v_cat.code), 120),
      coalesce((select s.port_of_registry from fleet.ship s where s.id = p_ship_id), 'TBD'),
      v_last_completed,
      v_win.due_date,
      v_win.window_from,
      v_win.window_to,
      v_sched_status,
      false,
      true,
      private.uid()
    );
    v_created := v_created + 1;
  end loop;

  return jsonb_build_object(
    'created', v_created,
    'reused', v_reused,
    'deactivated', v_deactivated,
    'skipped', (not v_has_periodical)
  );
end;
$$;
revoke all on function private.sync_certificate_survey_obligations(uuid, uuid, uuid, text[]) from public;

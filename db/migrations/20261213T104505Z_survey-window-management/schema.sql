-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION anniversary_in_year(
    p_month smallint,
    p_day smallint,
    p_year integer
)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
STRICT
AS $$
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

CREATE OR REPLACE FUNCTION infer_cycle_kind(
    p_cert_code text,
    p_catalog_code text,
    p_item_kind text,
    p_flag_is_hssc boolean
)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  select case
    when p_cert_code in ('CL', 'CLASS') or p_catalog_code like 'CL-%' then 'class'
    when p_cert_code in ('SMC', 'DOC') or p_catalog_code like 'ISM-%' then 'ism'
    when p_cert_code in ('ISSC') or p_catalog_code like 'ISPS-%' then 'isps'
    when p_cert_code in ('MLC') or p_catalog_code like 'MLC-%' then 'mlc'
    when p_item_kind = 'audit' then 'ism'
    when coalesce(p_flag_is_hssc, true) is true then 'hssc'
    else 'certificate'
  end;
$$;

CREATE OR REPLACE FUNCTION infer_obligation_kind(
    p_catalog_code text,
    p_type_code text,
    p_item_kind text
)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  select case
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

CREATE OR REPLACE FUNCTION record_survey_schedule_event(
    p_ship_id uuid,
    p_event_type text,
    p_survey_cycle_id uuid DEFAULT NULL,
    p_survey_audit_id uuid DEFAULT NULL,
    p_legal_basis text DEFAULT NULL,
    p_before_values jsonb DEFAULT NULL,
    p_after_values jsonb DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_job_report_id uuid DEFAULT NULL,
    p_authorisation_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
begin
  if p_ship_id is null then
    return null;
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

CREATE OR REPLACE FUNCTION ensure_ship_survey_cycle(
    p_ship_id uuid,
    p_certificate_id uuid DEFAULT NULL,
    p_catalog_id integer DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_last_held_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := true;
  v_cert fleet.certificate;
  v_cat core.survey_audit_catalog;
  v_cycle_kind text;
  v_cycle_id uuid;
  v_hssc_cycle_id uuid;
  v_expiry date;
  v_start date;
  v_anniv_month smallint;
  v_anniv_day smallint;
  v_cert_scope_id uuid := null;
begin
  if p_ship_id is null then
    return null;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return null;
  end if;

  select coalesce(f.is_hssc, true)
    into v_flag_is_hssc
    from core.flag f
   where f.code = v_ship.flag_code;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id;
  end if;
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
  end if;

  v_cycle_kind := private.infer_cycle_kind(
    coalesce(v_cert.cert_code, v_cat.certificate_type_code),
    v_cat.code,
    v_cat.item_kind,
    v_flag_is_hssc
  );

  -- Non-HSSC flag statutory certificates track per-certificate cycles when a certificate is linked;
  -- if no certificate is linked yet, fall back to a ship-level 'hssc' cycle until linked.
  if v_cycle_kind = 'certificate' then
    if p_certificate_id is not null then
      v_cert_scope_id := p_certificate_id;
    else
      v_cycle_kind := 'hssc';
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

  -- If creating a class cycle on an HSSC-flag vessel, link to active HSSC cycle when present.
  if v_cycle_kind = 'class' and v_flag_is_hssc is true then
    select id, cycle_expiry_date, cycle_start_date, anniversary_month, anniversary_day
      into v_hssc_cycle_id, v_expiry, v_start, v_anniv_month, v_anniv_day
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;
  end if;

  if v_expiry is null then
    v_expiry := coalesce(
      p_expiry_date,
      v_cert.expiry_date,
      (coalesce(p_last_held_date, current_date) + interval '5 years')::date
    );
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
    v_hssc_cycle_id,
    'active',
    case
      when v_hssc_cycle_id is not null then 'Initialised harmonised with active HSSC cycle'
      when v_cert_scope_id is not null then 'Initialised per-certificate cycle (flag non-HSSC)'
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
    case when v_flag_is_hssc then 'HSSC Res. A.1207(34)' else 'Flag non-HSSC' end,
    null,
    jsonb_build_object(
      'cycle_kind', v_cycle_kind,
      'certificate_id', v_cert_scope_id,
      'anniversary_month', v_anniv_month,
      'anniversary_day', v_anniv_day,
      'cycle_start_date', v_start,
      'cycle_expiry_date', v_expiry,
      'harmonised_with_id', v_hssc_cycle_id
    )
  );

  return v_cycle_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_schedule_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
AS $$
begin
  raise exception 'survey_schedule_event_append_only: fleet.survey_schedule_event is append-only'
    using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION survey_window(
    p_cycle_id uuid,
    p_obligation_kind text,
    p_anniversary_index smallint DEFAULT NULL,
    p_last_completed_date date DEFAULT NULL,
    p_catalog_id integer DEFAULT NULL
)
RETURNS TABLE(due_date date, window_from date, window_to date)
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_cycle fleet.survey_cycle;
  v_cat core.survey_audit_catalog;
  v_kind text := nullif(btrim(p_obligation_kind), '');
  v_exp_year integer;
  v_anniv5 date;
  v_anniv_n date;
  v_anniv2 date;
  v_anniv3 date;
  v_idx integer;
  v_due date;
  v_from date;
  v_to date;
  v_max_36m date;
begin
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
    if v_kind is null and found then
      v_kind := coalesce(
        v_cat.obligation_kind,
        private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
      );
    end if;
  end if;

  if p_cycle_id is not null then
    select * into v_cycle from fleet.survey_cycle where id = p_cycle_id;
  end if;

  if v_cycle.id is not null then
    v_exp_year := extract(year from v_cycle.cycle_expiry_date)::integer;
    v_anniv5 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year);
    if v_anniv5 > v_cycle.cycle_expiry_date then
      v_exp_year := v_exp_year - 1;
    end if;

    if v_kind = 'annual' then
      v_idx := least(greatest(coalesce(p_anniversary_index::integer, 1), 1), 4);
      v_anniv_n := private.anniversary_in_year(
        v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - (5 - v_idx)
      );
      v_due := v_anniv_n;
      v_from := (v_anniv_n - interval '3 months')::date;
      v_to := (v_anniv_n + interval '3 months')::date;
      return query select v_due, v_from, v_to;
      return;

    elsif v_kind in ('intermediate', 'periodical') then
      -- HSSC Res. A.1207(34): 2nd anniversary - 3 months through 3rd anniversary + 3 months (18 months)
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := case when p_anniversary_index = 2 then v_anniv2 else v_anniv3 end;
      v_from := (v_anniv2 - interval '3 months')::date;
      v_to := (v_anniv3 + interval '3 months')::date;
      return query select v_due, v_from, v_to;
      return;

    elsif v_kind in ('renewal', 'audit_renewal') then
      -- SOLAS I/14(b): within 3 months before expiry
      v_due := v_cycle.cycle_expiry_date;
      v_from := (v_cycle.cycle_expiry_date - interval '3 months')::date;
      v_to := v_cycle.cycle_expiry_date;
      return query select v_due, v_from, v_to;
      return;

    elsif v_kind = 'bottom' then
      -- SOLAS I/10(a)(v) / IACS UR Z7: 2 in 5 years, max 36 months between inspections
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '36 months')::date
        else v_anniv3
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_from := (v_due - interval '3 months')::date;
      v_to := v_due;
      return query select v_due, v_from, v_to;
      return;

    elsif v_kind = 'audit_intermediate' then
      -- ISM / ISPS / MLC: between 2nd and 3rd anniversary
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := v_anniv3;
      v_from := v_anniv2;
      v_to := v_anniv3;
      return query select v_due, v_from, v_to;
      return;
    end if;
  end if;

  -- Fallback for non-cycle items (tailshaft, boiler, continuous items, custom catalog entries)
  if v_cat.id is not null and v_cat.period is not null then
    v_due := (coalesce(p_last_completed_date, current_date) + v_cat.period)::date;
    v_from := case
      when v_cat.window_before is not null then (v_due - v_cat.window_before)::date
      else null
    end;
    v_to := case
      when v_cat.window_after is not null then (v_due + v_cat.window_after)::date
      else v_due
    end;
    return query select v_due, v_from, v_to;
    return;
  end if;

  return query select null::date, null::date, null::date;
end;
$$;

CREATE OR REPLACE FUNCTION recompute_cycle_survey_windows(
    p_cycle_id uuid,
    p_include_harmonised boolean DEFAULT true
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cycle fleet.survey_cycle;
  v_flag_is_hssc boolean := true;
  v_sa record;
  v_win record;
  v_linked record;
  v_updated integer := 0;
begin
  select * into v_cycle from fleet.survey_cycle where id = p_cycle_id;
  if not found then
    return 0;
  end if;

  for v_sa in
    select sa.id, sa.obligation_kind, sa.cycle_anniversary_index, sa.last_held_date, sa.survey_catalog_id
      from fleet.survey_audit sa
     where sa.survey_cycle_id = p_cycle_id
       and sa.is_active is true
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

    update fleet.survey_audit
       set due_date = v_win.due_date,
           window_from = v_win.window_from,
           window_to = v_win.window_to,
           updated_by = private.uid()
     where id = v_sa.id;
    v_updated := v_updated + 1;
  end loop;

  if p_include_harmonised is true then
    select coalesce(f.is_hssc, true)
      into v_flag_is_hssc
      from fleet.ship s
      join core.flag f on f.code = s.flag_code
     where s.id = v_cycle.ship_id;

    if v_flag_is_hssc is true then
      for v_linked in
        select id
          from fleet.survey_cycle
         where status = 'active'
           and id <> p_cycle_id
           and (harmonised_with_id = p_cycle_id or id = v_cycle.harmonised_with_id)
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

REVOKE EXECUTE ON FUNCTION anniversary_in_year(p_month smallint, p_day smallint, p_year integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ensure_ship_survey_cycle(p_ship_id uuid, p_certificate_id uuid, p_catalog_id integer, p_expiry_date date, p_last_held_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION infer_cycle_kind(p_cert_code text, p_catalog_code text, p_item_kind text, p_flag_is_hssc boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION infer_obligation_kind(p_catalog_code text, p_type_code text, p_item_kind text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION recompute_cycle_survey_windows(p_cycle_id uuid, p_include_harmonised boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION record_survey_schedule_event(p_ship_id uuid, p_event_type text, p_survey_cycle_id uuid, p_survey_audit_id uuid, p_legal_basis text, p_before_values jsonb, p_after_values jsonb, p_job_id uuid, p_job_report_id uuid, p_authorisation_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_schedule_event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_window(p_cycle_id uuid, p_obligation_kind text, p_anniversary_index smallint, p_last_completed_date date, p_catalog_id integer) FROM PUBLIC;

CREATE OR REPLACE FUNCTION post_released_report(
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_unit_id uuid;
  v_done_date date;
  v_place text;
  v_sl record;
  v_sa fleet.survey_audit;
  v_cat core.survey_audit_catalog;
  v_cycle fleet.survey_cycle;
  v_cycle_id uuid;
  v_new_cycle_id uuid;
  v_obligation_kind text;
  v_next_anniv_idx smallint;
  v_line_done_date date;
  v_completed_advance boolean;
  v_advance_mode text;
  v_new_anniv date;
  v_new_expiry date;
  v_legal_basis text;
  v_flag_is_hssc boolean := true;
  v_flag_amend_expiry boolean := false;
  v_win record;
  v_sibling record;
  v_before jsonb;
  v_fl record;
  v_cl record;
  v_new_fc_id uuid;
  v_new_cert_id uuid;
  v_credited_breakdown int := 0;
  v_posted_surveys int := 0;
  v_posted_findings int := 0;
  v_posted_certs int := 0;
  v_snapshot jsonb;
  v_prev_report_id uuid;
begin
  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id for update;
  v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);

  select coalesce(max(a.attended_to)::date, v_report.last_attendance_date, current_date)
    into v_done_date
    from survey.attendance_record a
   where a.job_id = v_job.id;

  v_place := left(coalesce(nullif(btrim(v_job.location), ''), 'At Sea'), 50);

  if v_job.ship_id is not null then
    select coalesce(f.is_hssc, true), coalesce(f.amend_expiry_on_advance, false)
      into v_flag_is_hssc, v_flag_amend_expiry
      from fleet.ship s
      left join core.flag f on f.code = s.flag_code
     where s.id = v_job.ship_id;
  end if;

  -- 1. Survey lines -> fleet.survey_audit (HSSC Res. A.1207(34) / SOLAS I/14 / IACS UR Z7)
  for v_sl in
    select sl.*
      from survey.survey_line sl
     where sl.job_id = v_job.id
       and sl.survey_audit_id is not null
     order by sl.created_at, sl.id
  loop
    select * into v_sa from fleet.survey_audit where id = v_sl.survey_audit_id;
    v_cat := null;
    if coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id) is not null then
      select * into v_cat
        from core.survey_audit_catalog
       where id = coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id);
    end if;

    v_line_done_date := coalesce(v_sl.completed_date, v_done_date);
    v_obligation_kind := coalesce(
      v_sa.obligation_kind,
      v_cat.obligation_kind,
      case when v_cat.id is not null then private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind) else 'other' end
    );
    v_cycle_id := coalesce(
      v_sa.survey_cycle_id,
      private.ensure_ship_survey_cycle(v_job.ship_id, v_sa.certificate_id, v_cat.id, null, v_sa.last_held_date)
    );
    v_cycle := null;
    if v_cycle_id is not null then
      select * into v_cycle from fleet.survey_cycle where id = v_cycle_id;
    end if;

    v_before := jsonb_build_object(
      'survey_cycle_id', v_sa.survey_cycle_id,
      'last_held_date', v_sa.last_held_date,
      'commenced_date', v_sa.commenced_date,
      'due_date', v_sa.due_date,
      'window_from', v_sa.window_from,
      'window_to', v_sa.window_to,
      'cycle_anniversary_index', v_sa.cycle_anniversary_index
    );

    if v_sl.execution_status = 'completed' and v_sl.credit_periodical is true then
      v_legal_basis := 'HSSC Res. A.1207(34)';
      if v_obligation_kind in ('renewal', 'audit_renewal') and v_cycle.id is not null then
        -- SOLAS I/14(b): explicit threshold against cycle_expiry_date - 3 months
        v_completed_advance := v_line_done_date < (v_cycle.cycle_expiry_date - interval '3 months')::date;
        if v_completed_advance then
          v_new_expiry := (v_line_done_date + interval '5 years')::date;
          v_legal_basis := 'SOLAS I/14(b)(iii)';
        elsif v_line_done_date <= v_cycle.cycle_expiry_date then
          v_new_expiry := (v_cycle.cycle_expiry_date + interval '5 years')::date;
          v_legal_basis := 'SOLAS I/14(b)(i)';
        else
          v_new_expiry := (v_cycle.cycle_expiry_date + interval '5 years')::date;
          v_legal_basis := 'SOLAS I/14(b)(ii)';
        end if;

        update fleet.survey_cycle
           set status = 'superseded',
               updated_by = private.uid()
         where id = v_cycle.id;

        insert into fleet.survey_cycle (
          ship_id, cycle_kind, certificate_id,
          anniversary_month, anniversary_day,
          cycle_start_date, cycle_expiry_date,
          harmonised_with_id, status, supersedes_id, basis_note,
          created_by, updated_by
        ) values (
          v_cycle.ship_id, v_cycle.cycle_kind, v_cycle.certificate_id,
          extract(month from v_new_expiry)::smallint,
          extract(day from v_new_expiry)::smallint,
          v_line_done_date, v_new_expiry,
          v_cycle.harmonised_with_id, 'active', v_cycle.id,
          format('Re-based by renewal survey (%s)', v_legal_basis),
          private.uid(), private.uid()
        ) returning id into v_new_cycle_id;

        update fleet.survey_audit
           set survey_cycle_id = v_new_cycle_id,
               cycle_anniversary_index = case
                 when obligation_kind = 'annual' then 1::smallint
                 when obligation_kind in ('intermediate', 'periodical', 'audit_intermediate') then 3::smallint
                 when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                 else cycle_anniversary_index
               end,
               satisfied_by_survey_audit_id = null,
               updated_by = private.uid()
         where survey_cycle_id = v_cycle.id
           and is_active is true;

        if v_cycle.certificate_id is not null then
          update fleet.certificate
             set expiry_date = v_new_expiry,
                 updated_by = private.uid()
           where id = v_cycle.certificate_id;
        elsif v_sa.certificate_id is not null then
          update fleet.certificate
             set expiry_date = v_new_expiry,
                 updated_by = private.uid()
           where id = v_sa.certificate_id;
        end if;

        v_cycle_id := v_new_cycle_id;
        perform private.recompute_cycle_survey_windows(v_new_cycle_id, true);

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_new_cycle_id, v_obligation_kind, 5::smallint, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_new_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = 5::smallint,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'D',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        perform private.record_survey_schedule_event(
          v_job.ship_id, 'cycle_rebased', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
          v_before,
          jsonb_build_object(
            'survey_cycle_id', v_new_cycle_id,
            'cycle_expiry_date', v_new_expiry,
            'due_date', v_win.due_date,
            'window_from', v_win.window_from,
            'window_to', v_win.window_to
          ),
          v_job.id, p_job_report_id, null
        );
      else
        v_completed_advance :=
          coalesce(v_sl.is_advance_survey, false)
          or (v_sa.window_from is not null and v_line_done_date < v_sa.window_from);

        v_next_anniv_idx := case
          when v_obligation_kind = 'annual' then least(coalesce(v_sa.cycle_anniversary_index, 1) + 1, 4)::smallint
          else v_sa.cycle_anniversary_index
        end;

        if v_completed_advance and v_obligation_kind in ('annual', 'intermediate', 'periodical') and v_cycle.id is not null then
          v_advance_mode := coalesce(v_sl.advance_mode, 'amend_anniversary');
          if v_advance_mode = 'amend_anniversary' then
            v_legal_basis := 'SOLAS I/14(h)(i)';
            v_new_anniv := coalesce(v_sl.amended_anniversary_date, v_line_done_date);
            v_new_expiry := v_cycle.cycle_expiry_date;
            if v_flag_amend_expiry is true then
              v_new_expiry := least(
                v_cycle.cycle_expiry_date,
                private.anniversary_in_year(
                  extract(month from v_new_anniv)::smallint,
                  extract(day from v_new_anniv)::smallint,
                  extract(year from v_cycle.cycle_expiry_date)::integer
                )
              );
            end if;

            update fleet.survey_cycle
               set anniversary_month = extract(month from v_new_anniv)::smallint,
                   anniversary_day = extract(day from v_new_anniv)::smallint,
                   cycle_expiry_date = v_new_expiry,
                   basis_note = format('Anniversary amended on advance survey (%s)', v_legal_basis),
                   updated_by = private.uid()
             where id = v_cycle.id;

            perform private.recompute_cycle_survey_windows(v_cycle.id, true);

            perform private.record_survey_schedule_event(
              v_job.ship_id, 'anniversary_amended', v_cycle.id, v_sl.survey_audit_id, v_legal_basis,
              v_before,
              jsonb_build_object(
                'anniversary_month', extract(month from v_new_anniv)::smallint,
                'anniversary_day', extract(day from v_new_anniv)::smallint,
                'cycle_expiry_date', v_new_expiry,
                'flag_amend_expiry_on_advance', v_flag_amend_expiry
              ),
              v_job.id, p_job_report_id, null
            );
          else
            v_legal_basis := 'SOLAS I/14(h)(ii)';
          end if;
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obligation_kind, v_next_anniv_idx, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = v_next_anniv_idx,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'D',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        if v_obligation_kind in ('intermediate', 'periodical') and v_cycle_id is not null then
          for v_sibling in
            select id
              from fleet.survey_audit
             where survey_cycle_id = v_cycle_id
               and obligation_kind = 'annual'
               and is_active is true
               and id <> v_sl.survey_audit_id
               and (v_sa.certificate_id is null or certificate_id = v_sa.certificate_id)
          loop
            update fleet.survey_audit
               set satisfied_by_survey_audit_id = v_sl.survey_audit_id,
                   cycle_anniversary_index = least(coalesce(cycle_anniversary_index, 2) + 1, 4)::smallint,
                   updated_by = private.uid()
             where id = v_sibling.id;

            perform private.record_survey_schedule_event(
              v_job.ship_id, 'obligation_waived_by_intermediate', v_cycle_id, v_sibling.id, 'HSSC Res. A.1207(34)',
              null,
              jsonb_build_object('satisfied_by_survey_audit_id', v_sl.survey_audit_id),
              v_job.id, p_job_report_id, null
            );
          end loop;
          perform private.recompute_cycle_survey_windows(v_cycle_id, false);
        end if;
      end if;

      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id, 'credited', v_cycle_id, v_sl.survey_audit_id, v_legal_basis,
        v_before,
        jsonb_build_object(
          'last_held_date', v_line_done_date,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode
        ),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format(
          '%s by released report rev %s',
          case when v_completed_advance then 'Credited in advance' else 'Credited' end,
          v_report.revision_no
        ),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode,
          'amended_anniversary_date', v_sl.amended_anniversary_date,
          'advance_reason', v_sl.advance_reason,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to
        )
      );
    elsif v_sl.execution_status = 'partial' then
      -- Split-attendance commencement: record commenced_date without overwriting last_held_date (W9)
      update fleet.survey_audit
         set commenced_date = coalesce(commenced_date, v_line_done_date),
             commenced_job_id = coalesce(commenced_job_id, v_job.id),
             place_held = v_place,
             schedule_status = 'P',
             updated_by = private.uid()
       where id = v_sl.survey_audit_id;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id,
        case when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_commenced' else 'partial_credited' end,
        v_cycle_id, v_sl.survey_audit_id, 'IACS UR Z7',
        v_before,
        jsonb_build_object('commenced_date', coalesce(v_sa.commenced_date, v_line_done_date), 'commenced_job_id', coalesce(v_sa.commenced_job_id, v_job.id)),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Partially held (commenced) by released report rev %s', v_report.revision_no),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'partial', true,
          'advance_survey', coalesce(v_sl.is_advance_survey, false),
          'advance_reason', v_sl.advance_reason
        )
      );
    elsif v_sl.execution_status = 'postponed' and v_sl.postponement_date is not null then
      update fleet.survey_audit
         set postponement_date = v_sl.postponement_date,
             extension_until = coalesce(extension_until, v_sl.postponement_date),
             schedule_status = 'PP',
             updated_by = private.uid()
       where id = v_sl.survey_audit_id;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id, 'postponement_granted', v_cycle_id, v_sl.survey_audit_id, null,
        v_before,
        jsonb_build_object('postponement_date', v_sl.postponement_date),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.postponed', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Postponed by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'postponement_date', v_sl.postponement_date)
      );
    end if;
  end loop;

  -- 2. Finding lines -> fleet.finding_comment
  for v_fl in
    select fl.*
      from survey.finding_line fl
     where fl.job_id = v_job.id
     order by fl.created_at, fl.id
  loop
    if v_fl.finding_comment_id is null then
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, postponed_due_date, mms_reference, subject, body,
        regulatory_reference, severity, raised_by, flag_concurrence_doc_id,
        ship_breakdown_node_id, created_by, updated_by
      ) values (
        v_job.ship_id, v_job.org_id, coalesce(v_fl.finding_type, 'M'), v_fl.is_private,
        coalesce(v_fl.issued_onboard_at::date, v_done_date), v_place,
        v_fl.due_date, coalesce(v_fl.status, 'A'), v_fl.postponed_due_date,
        v_fl.mms_reference, coalesce(v_fl.subject, 'Survey Finding'), coalesce(v_fl.body, ''),
        v_fl.regulatory_reference, v_fl.severity, coalesce(v_fl.raised_by, v_report.prepared_by),
        v_fl.flag_concurrence_doc_id, v_fl.ship_breakdown_node_id,
        private.uid(), private.uid()
      ) returning id into v_new_fc_id;

      update survey.finding_line
         set finding_comment_id = v_new_fc_id,
             updated_by = private.uid()
       where id = v_fl.id;

      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_new_fc_id, v_unit_id,
        format('Raised by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
    elsif v_fl.status = 'C' then
      perform private.finding_comment_apply_close(
        v_fl.finding_comment_id, v_job.id,
        format('Closed by released report rev %s', v_report.revision_no),
        v_fl.flag_concurrence_doc_id
      );
      v_posted_findings := v_posted_findings + 1;
    else
      update fleet.finding_comment
         set due_date = coalesce(v_fl.due_date, due_date),
             postponed_due_date = coalesce(v_fl.postponed_due_date, postponed_due_date),
             status = coalesce(v_fl.status, status),
             subject = coalesce(v_fl.subject, subject),
             body = coalesce(v_fl.body, body),
             severity = coalesce(v_fl.severity, severity),
             regulatory_reference = coalesce(v_fl.regulatory_reference, regulatory_reference),
             ship_breakdown_node_id = coalesce(v_fl.ship_breakdown_node_id, ship_breakdown_node_id),
             updated_by = private.uid()
       where id = v_fl.finding_comment_id;
      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_fl.finding_comment_id, v_unit_id,
        format('Updated by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
    end if;
  end loop;

  -- 3. Certificate lines -> fleet.certificate
  for v_cl in
    select cl.*
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
     order by cl.created_at, cl.id
  loop
    if v_cl.action_code in ('I', 'RI') and v_cl.ref_certificate_id is null then
      insert into fleet.certificate (
        certificate_no, version, ship_id, org_id, certificate_template_code,
        status, issuing_society_code, cert_code, validity_type, category,
        internal_category, description, issue_date, expiry_date, extended_date,
        mlc_declaration_date, mlc_declaration_place, doc_administration,
        cert_document_id, draft_document_id, is_active, created_by, updated_by
      ) values (
        v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
        'V', 'MMS', v_cl.cert_code, v_cl.validity_type, v_cl.category,
        v_cl.internal_category, v_cl.description, coalesce(v_cl.issued_onboard_at::date, v_done_date),
        v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
        v_cl.mlc_declaration_place, v_cl.doc_administration,
        v_cl.cert_document_id, v_cl.draft_document_id, true, private.uid(), private.uid()
      ) returning id into v_new_cert_id;

      update survey.certificate_line
         set ref_certificate_id = v_new_cert_id,
             updated_by = private.uid()
       where id = v_cl.id;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.issued', 'success', 'certificate', v_new_cert_id, v_unit_id,
        format('Issued by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id)
      );
    elsif v_cl.ref_certificate_id is not null then
      if v_cl.action_code = 'W' then
        update fleet.certificate
           set status = 'W',
               is_active = false,
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      elsif v_cl.action_code = 'EX' then
        update fleet.certificate
           set extended_date = coalesce(v_cl.extended_date, extended_date),
               expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      elsif v_cl.action_code in ('EN', 'S') then
        update fleet.certificate
           set expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               remarks = coalesce(v_cl.description, remarks),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      else
        update fleet.certificate
           set expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               extended_date = coalesce(v_cl.extended_date, extended_date),
               description = coalesce(v_cl.description, description),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      end if;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.updated', 'success', 'certificate', v_cl.ref_certificate_id, v_unit_id,
        format('Action %s applied by released report rev %s', v_cl.action_code, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'action_code', v_cl.action_code)
      );
    end if;
  end loop;

  -- 4. Breakdown credits (R3: moved from approve to release, idempotent per job)
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id);

  -- 5. Supersede any previous released revision for this job
  select id into v_prev_report_id
    from survey.job_report
   where job_id = v_job.id
     and status = 'released'
     and id <> p_job_report_id
   for update;

  if v_prev_report_id is not null then
    update survey.job_report
       set status = 'superseded',
           updated_by = private.uid()
     where id = v_prev_report_id;

    insert into survey.job_report_event (
      job_report_id, event_type, from_status, to_status, reason, actor_id
    ) values (
      v_prev_report_id, 'superseded', 'released', 'superseded',
      format('Superseded by revision %s', v_report.revision_no), private.uid()
    );
  end if;

  -- 6. Build and store immutable content snapshot
  v_snapshot := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set content_snapshot = v_snapshot,
         updated_by = private.uid()
   where id = p_job_report_id;

  return jsonb_build_object(
    'postedSurveys', v_posted_surveys,
    'postedFindings', v_posted_findings,
    'postedCertificates', v_posted_certs,
    'creditedBreakdownItems', v_credited_breakdown,
    'supersededReportId', v_prev_report_id
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_build_snapshot(
    p_job_id uuid,
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_ship fleet.ship;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  select * into v_job from survey.job where id = p_job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  return jsonb_build_object(
    'reportId', p_job_report_id,
    'jobId', p_job_id,
    'revisionNo', v_report.revision_no,
    'workflowTypeCode', v_report.workflow_type_code,
    'jobType', v_job.job_type,
    'shipId', v_job.ship_id,
    'shipName', v_ship.name,
    'shipImoNumber', v_ship.imo_number,
    'location', v_job.location,
    'description', v_job.description,
    'amendmentReasonCode', v_report.amendment_reason_code,
    'amendmentReasonText', v_report.amendment_reason_text,
    'lastAttendanceDate', v_report.last_attendance_date,
    'surveyLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'surveyAuditId', sl.survey_audit_id,
        'surveyCatalogId', sl.survey_catalog_id,
        'description', sl.description,
        'executionStatus', sl.execution_status,
        'dueDate', sl.due_date,
        'postponementDate', sl.postponement_date,
        'windowFrom', sl.window_from,
        'windowTo', sl.window_to,
        'completedDate', sl.completed_date,
        'advanceMode', sl.advance_mode,
        'creditPeriodical', sl.credit_periodical,
        'isAdvanceSurvey', sl.is_advance_survey,
        'amendedAnniversaryDate', sl.amended_anniversary_date,
        'advanceReason', sl.advance_reason,
        'onboardLockedAt', sl.onboard_locked_at
      ) order by sl.created_at, sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'jobChecklists', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jc.id,
        'surveyLineId', jc.survey_line_id,
        'templateVersionId', jc.template_version_id,
        'templateCode', jc.template_code,
        'templateVersionNumber', jc.template_version_number,
        'targetFlagCode', jc.target_flag_code,
        'applicabilitySnapshot', jc.applicability_snapshot,
        'generatedAt', jc.generated_at
      ) order by jc.generated_at, jc.id)
      from survey.job_checklist jc
      where jc.job_id = p_job_id
    ), '[]'::jsonb),
    'checklistEntries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'surveyLineId', ce.survey_line_id,
        'jobChecklistId', ce.job_checklist_id,
        'itemId', ce.item_id,
        'isAdHoc', ce.is_ad_hoc,
        'itemCode', coalesce(ce.item_code, ci.code),
        'itemContent', coalesce(ce.item_content, ci.content),
        'regReference', coalesce(ce.reg_reference, ci.reg_reference),
        'sectionCode', coalesce(ce.section_code, cs.code),
        'sectionNumber', coalesce(ce.section_number, cs.section_number),
        'sectionTitle', coalesce(ce.section_title, cs.title),
        'isMandatory', ce.is_mandatory,
        'completionStage', ce.completion_stage,
        'isApplicable', ce.is_applicable,
        'applicableReason', ce.applicable_reason,
        'shipBreakdownNodeId', ce.ship_breakdown_node_id,
        'breakdownNodeCode', sbn.code,
        'breakdownNodeName', sbn.name,
        'result', ce.result,
        'remark', ce.remark,
        'notApplicableReason', ce.not_applicable_reason,
        'findingLineId', ce.finding_line_id,
        'completedBy', ce.completed_by,
        'completedByName', cu.display_name,
        'completedAt', ce.completed_at,
        'carriedFromJobId', ce.carried_from_job_id,
        'carriedFromJobNumber', coalesce(csr.request_no, left(cj.id::text, 8)),
        'carriedFromLocation', cj.location,
        'carriedFromOfficeName', cou.name,
        'rowVersion', ce.row_version,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', cep.id,
            'attrKey', cep.attr_key,
            'attrTitle', cep.attr_title,
            'dataType', cep.data_type,
            'unit', cep.unit,
            'selectionOptions', cep.selection_options,
            'minValue', cep.min_value,
            'maxValue', cep.max_value,
            'isRequired', cep.is_required,
            'attrResult', cep.attr_result,
            'rowVersion', cep.row_version
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', ev.id,
            'documentId', ev.document_id,
            'title', d.title,
            'caption', ev.caption,
            'uploadedAt', ev.uploaded_at
          ) order by ev.sort_order, ev.uploaded_at, ev.id)
          from survey.checklist_entry_evidence ev
          join core.document d on d.id = ev.document_id
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidenceCount', (
          select count(*)::int from survey.checklist_entry_evidence ev where ev.checklist_entry_id = ce.id
        )
      ) order by coalesce(ce.section_number, cs.section_number) nulls last, ce.sort_order, ce.id)
      from survey.checklist_entry ce
      left join core.checklist_item ci on ci.id = ce.item_id
      left join core.checklist_section cs on cs.id = ci.section_id
      left join fleet.ship_breakdown_node sbn on sbn.id = ce.ship_breakdown_node_id
      left join iam.app_user cu on cu.id = ce.completed_by
      left join survey.job cj on cj.id = ce.carried_from_job_id
      left join survey.survey_request csr on csr.id = cj.survey_request_id
      left join core.org_unit cou on cou.id = cj.office_unit_id
      where ce.job_id = p_job_id
    ), '[]'::jsonb),
    'findings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'isPrivate', fl.is_private,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'publicFindings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatoryReference', fl.regulatory_reference,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
        and fl.is_private is false
    ), '[]'::jsonb),
    'certificateLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificateNo', cl.certificate_no,
        'refCertificateId', cl.ref_certificate_id,
        'actionCode', cl.action_code,
        'certCode', cl.cert_code,
        'validityType', cl.validity_type,
        'category', cl.category,
        'description', cl.description,
        'expiryDate', cl.expiry_date,
        'extendedDate', cl.extended_date,
        'issuedOnboardAt', cl.issued_onboard_at,
        'onboardLockedAt', cl.onboard_locked_at,
        'lineStatus', cl.line_status,
        'supersedesLineId', cl.supersedes_line_id,
        'supersededReason', cl.superseded_reason
      ) order by cl.created_at, cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id,
        'attendedFrom', a.attended_from,
        'attendedTo', a.attended_to,
        'attendanceMode', a.attendance_mode,
        'portCode', a.port_code,
        'locationDetail', a.location_detail
      ) order by a.attended_from)
      from survey.attendance_record a
      where a.job_id = p_job_id
    ), '[]'::jsonb)
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_content_hash(
    p_job_id uuid
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_canonical jsonb;
begin
  v_canonical := jsonb_build_object(
    'survey_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'survey_audit_id', sl.survey_audit_id,
        'survey_catalog_id', sl.survey_catalog_id,
        'description', sl.description,
        'execution_status', sl.execution_status,
        'due_date', sl.due_date,
        'postponement_date', sl.postponement_date,
        'window_from', sl.window_from,
        'window_to', sl.window_to,
        'completed_date', sl.completed_date,
        'advance_mode', sl.advance_mode,
        'credit_periodical', sl.credit_periodical,
        'is_advance_survey', sl.is_advance_survey,
        'amended_anniversary_date', sl.amended_anniversary_date,
        'advance_reason', sl.advance_reason
      ) order by sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'checklist_entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'survey_line_id', ce.survey_line_id,
        'job_checklist_id', ce.job_checklist_id,
        'item_id', ce.item_id,
        'is_ad_hoc', ce.is_ad_hoc,
        'section_code', ce.section_code,
        'item_code', ce.item_code,
        'item_content', ce.item_content,
        'reg_reference', ce.reg_reference,
        'is_mandatory', ce.is_mandatory,
        'completion_stage', ce.completion_stage,
        'is_applicable', ce.is_applicable,
        'applicable_reason', ce.applicable_reason,
        'ship_breakdown_node_id', ce.ship_breakdown_node_id,
        'result', ce.result,
        'result_outcome', ce.result_outcome,
        'remark', ce.remark,
        'not_applicable_reason', ce.not_applicable_reason,
        'finding_line_id', ce.finding_line_id,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attr_key', cep.attr_key,
            'attr_title', cep.attr_title,
            'unit', cep.unit,
            'attr_result', cep.attr_result,
            'ship_breakdown_node_id', cep.ship_breakdown_node_id
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence_doc_ids', coalesce((
          select jsonb_agg(ev.document_id order by ev.sort_order, ev.id)
          from survey.checklist_entry_evidence ev
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb)
      ) order by ce.id)
      from survey.checklist_entry ce
      where ce.job_id = p_job_id
        and ce.completion_stage = 'before_approval'
    ), '[]'::jsonb),
    'finding_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'finding_comment_id', fl.finding_comment_id,
        'finding_type', fl.finding_type,
        'is_private', fl.is_private,
        'due_date', fl.due_date,
        'status', fl.status,
        'postponed_due_date', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatory_reference', fl.regulatory_reference,
        'severity', fl.severity,
        'ship_breakdown_node_id', fl.ship_breakdown_node_id,
        'issued_onboard_at', fl.issued_onboard_at
      ) order by fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'certificate_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificate_no', cl.certificate_no,
        'ref_certificate_id', cl.ref_certificate_id,
        'action_code', cl.action_code,
        'cert_code', cl.cert_code,
        'validity_type', cl.validity_type,
        'category', cl.category,
        'internal_category', cl.internal_category,
        'description', cl.description,
        'expiry_date', cl.expiry_date,
        'extended_date', cl.extended_date,
        'issued_onboard_at', cl.issued_onboard_at,
        'line_status', cl.line_status,
        'supersedes_line_id', cl.supersedes_line_id
      ) order by cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb)
  );

  return encode(sha256(convert_to(v_canonical::text, 'UTF8')), 'hex');
end;
$$;

CREATE OR REPLACE FUNCTION sync_notation_survey_schedules(
    p_ship_class_notation_id uuid,
    p_ship_id uuid,
    p_notation_id integer,
    p_effective_date date
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req record;
  v_due date;
  v_created integer := 0;
begin
  for v_req in
    select
      r.survey_catalog_id,
      r.period_months,
      sac.name as catalog_name,
      sac.certificate_type_code,
      sac.period,
      sac.window_before,
      sac.window_after,
      sac.is_periodical
    from core.class_notation_survey_requirement r
    join core.survey_audit_catalog sac on sac.id = r.survey_catalog_id
    where r.notation_id = p_notation_id
      and r.is_active is true
      and (r.period_months is not null or sac.is_periodical is true)
  loop
    if exists (
      select 1
        from fleet.survey_audit sa
       where sa.ship_id = p_ship_id
         and sa.ship_class_notation_id = p_ship_class_notation_id
         and sa.survey_catalog_id = v_req.survey_catalog_id
         and sa.is_active is true
    ) then
      continue;
    end if;

    if v_req.period_months is not null then
      v_due := (p_effective_date + make_interval(months => v_req.period_months))::date;
    elsif v_req.period is not null then
      v_due := (p_effective_date + v_req.period)::date;
    else
      v_due := (p_effective_date + interval '1 year')::date;
    end if;

    insert into fleet.survey_audit (
      ship_id,
      certificate_type_code,
      survey_catalog_id,
      ship_class_notation_id,
      survey_cycle_id,
      description,
      last_held_date,
      place_held,
      due_date,
      schedule_status,
      window_from,
      window_to,
      is_active
    ) values (
      p_ship_id,
      coalesce(v_req.certificate_type_code, 'CL'),
      v_req.survey_catalog_id,
      p_ship_class_notation_id,
      private.ensure_ship_survey_cycle(p_ship_id, null, v_req.survey_catalog_id, null, p_effective_date),
      left(v_req.catalog_name, 120),
      p_effective_date,
      'Notation Assignment',
      v_due,
      'B',
      case when v_req.window_before is not null then (v_due - v_req.window_before)::date else null end,
      case when v_req.window_after is not null then (v_due + v_req.window_after)::date else null end,
      true
    );

    v_created := v_created + 1;
  end loop;

  return v_created;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE flag ADD COLUMN amend_expiry_on_advance boolean DEFAULT false NOT NULL;

ALTER TABLE survey_audit_catalog ADD COLUMN hssc_resolution varchar(30);

ALTER TABLE survey_audit_catalog
ADD COLUMN obligation_kind text CONSTRAINT survey_audit_catalog_obligation_kind_check CHECK (obligation_kind IS NULL OR (obligation_kind IN ('annual'::text, 'intermediate'::text, 'periodical'::text, 'renewal'::text, 'bottom'::text, 'continuous_item'::text, 'audit_initial'::text, 'audit_intermediate'::text, 'audit_renewal'::text, 'tailshaft'::text, 'boiler'::text, 'other'::text)));

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS survey_cycle (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    cycle_kind text NOT NULL,
    certificate_id uuid,
    anniversary_month smallint NOT NULL,
    anniversary_day smallint NOT NULL,
    cycle_start_date date NOT NULL,
    cycle_expiry_date date NOT NULL,
    harmonised_with_id uuid,
    status text DEFAULT 'active' NOT NULL,
    supersedes_id uuid,
    basis_note text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_cycle_pk PRIMARY KEY (id),
    CONSTRAINT survey_cycle_harmonised_fk FOREIGN KEY (harmonised_with_id) REFERENCES survey_cycle (id) ON DELETE SET NULL,
    CONSTRAINT survey_cycle_supersedes_fk FOREIGN KEY (supersedes_id) REFERENCES survey_cycle (id) ON DELETE SET NULL,
    CONSTRAINT survey_cycle_anniv_ck CHECK (anniversary_month >= 1 AND anniversary_month <= 12 AND anniversary_day >= 1 AND anniversary_day <= 31),
    CONSTRAINT survey_cycle_cert_scope_ck CHECK (cycle_kind = 'certificate'::text AND certificate_id IS NOT NULL OR cycle_kind <> 'certificate'::text AND certificate_id IS NULL),
    CONSTRAINT survey_cycle_dates_ck CHECK (cycle_expiry_date > cycle_start_date),
    CONSTRAINT survey_cycle_kind_ck CHECK (cycle_kind IN ('hssc'::text, 'class'::text, 'certificate'::text, 'ism'::text, 'isps'::text, 'mlc'::text, 'tailshaft'::text, 'boiler'::text)),
    CONSTRAINT survey_cycle_status_ck CHECK (status IN ('active'::text, 'superseded'::text))
);

CREATE UNIQUE INDEX IF NOT EXISTS survey_cycle_active_cert_uk ON survey_cycle (certificate_id) WHERE (status = 'active'::text) AND (certificate_id IS NOT NULL);

CREATE UNIQUE INDEX IF NOT EXISTS survey_cycle_active_ship_kind_uk ON survey_cycle (ship_id, cycle_kind) WHERE (status = 'active'::text) AND (certificate_id IS NULL);

CREATE INDEX IF NOT EXISTS survey_cycle_harmonised_ix ON survey_cycle (harmonised_with_id);

CREATE INDEX IF NOT EXISTS survey_cycle_ship_ix ON survey_cycle (ship_id);

ALTER TABLE survey_cycle ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_cycle_ext_read ON survey_cycle FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = survey_cycle.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

CREATE POLICY survey_cycle_staff_read ON survey_cycle FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_schedule_event (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    survey_cycle_id uuid,
    survey_audit_id uuid,
    event_type text NOT NULL,
    legal_basis text,
    before_values jsonb,
    after_values jsonb,
    job_id uuid,
    job_report_id uuid,
    authorisation_document_id uuid,
    actor_id uuid,
    occurred_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT survey_schedule_event_pk PRIMARY KEY (id),
    CONSTRAINT survey_schedule_event_cycle_fk FOREIGN KEY (survey_cycle_id) REFERENCES survey_cycle (id) ON DELETE RESTRICT,
    CONSTRAINT survey_schedule_event_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES survey_audit (id) ON DELETE RESTRICT,
    CONSTRAINT survey_schedule_event_type_ck CHECK (event_type IN ('credited'::text, 'partial_credited'::text, 'renewal_commenced'::text, 'cycle_created'::text, 'cycle_rebased'::text, 'anniversary_amended'::text, 'extension_granted'::text, 'postponement_granted'::text, 'became_overdue'::text, 'overdue_cleared'::text, 'obligation_waived_by_intermediate'::text, 'manual_correction'::text))
);

CREATE INDEX IF NOT EXISTS survey_schedule_event_cycle_ix ON survey_schedule_event (survey_cycle_id, occurred_at DESC);

CREATE INDEX IF NOT EXISTS survey_schedule_event_sa_ix ON survey_schedule_event (survey_audit_id, occurred_at DESC);

CREATE INDEX IF NOT EXISTS survey_schedule_event_ship_ix ON survey_schedule_event (ship_id, occurred_at DESC);

ALTER TABLE survey_schedule_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_schedule_event_ext_read ON survey_schedule_event FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = survey_schedule_event.ship_id) AND (sp.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) AND (sp.valid @> now()))));

CREATE POLICY survey_schedule_event_staff_read ON survey_schedule_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE survey_cycle
ADD CONSTRAINT survey_cycle_certificate_fk FOREIGN KEY (certificate_id) REFERENCES certificate (id) ON DELETE RESTRICT;

ALTER TABLE survey_cycle
ADD CONSTRAINT survey_cycle_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

ALTER TABLE survey_schedule_event
ADD CONSTRAINT survey_schedule_event_actor_fk FOREIGN KEY (actor_id) REFERENCES iam.app_user (id);

ALTER TABLE survey_schedule_event
ADD CONSTRAINT survey_schedule_event_auth_doc_fk FOREIGN KEY (authorisation_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE survey_schedule_event
ADD CONSTRAINT survey_schedule_event_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

CREATE OR REPLACE TRIGGER survey_cycle_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_cycle
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_cycle_stamp
    BEFORE INSERT OR UPDATE ON survey_cycle
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER survey_schedule_event_append_only
    BEFORE UPDATE OR DELETE ON survey_schedule_event
    FOR EACH ROW
    EXECUTE FUNCTION private.survey_schedule_event_append_only();

ALTER TABLE survey_audit DROP COLUMN next_due_date;

ALTER TABLE survey_audit DROP COLUMN range_from_date;

ALTER TABLE survey_audit DROP COLUMN range_to_date;

ALTER TABLE survey_audit
ADD COLUMN survey_cycle_id uuid CONSTRAINT survey_audit_cycle_fk REFERENCES survey_cycle (id) ON DELETE RESTRICT;

ALTER TABLE survey_audit
ADD COLUMN obligation_kind text CONSTRAINT survey_audit_obligation_kind_ck CHECK (obligation_kind IS NULL OR (obligation_kind IN ('annual'::text, 'intermediate'::text, 'periodical'::text, 'renewal'::text, 'bottom'::text, 'continuous_item'::text, 'audit_initial'::text, 'audit_intermediate'::text, 'audit_renewal'::text, 'tailshaft'::text, 'boiler'::text, 'other'::text)));

ALTER TABLE survey_audit
ADD COLUMN cycle_anniversary_index smallint CONSTRAINT survey_audit_anniv_idx_ck CHECK (cycle_anniversary_index IS NULL OR cycle_anniversary_index >= 1 AND cycle_anniversary_index <= 5);

ALTER TABLE survey_audit ADD COLUMN commenced_date date;

ALTER TABLE survey_audit ADD COLUMN commenced_job_id uuid;

ALTER TABLE survey_audit ADD COLUMN last_completed_job_id uuid;

ALTER TABLE survey_audit ADD COLUMN due_date date;

ALTER TABLE survey_audit ADD COLUMN extension_until date;

ALTER TABLE survey_audit
ADD COLUMN extension_basis text CONSTRAINT survey_audit_extension_basis_ck CHECK (extension_basis IS NULL OR (extension_basis IN ('solas_i_14_e'::text, 'solas_i_14_f'::text, 'solas_i_14_g'::text, 'class_postponement'::text, 'other'::text)));

ALTER TABLE survey_audit
ADD COLUMN extension_document_id uuid CONSTRAINT survey_audit_extension_doc_fk REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE survey_audit
ADD COLUMN satisfied_by_survey_audit_id uuid CONSTRAINT survey_audit_satisfied_by_fk REFERENCES survey_audit (id) ON DELETE SET NULL;

ALTER TABLE survey_audit ADD COLUMN window_from date;

ALTER TABLE survey_audit ADD COLUMN window_to date;

ALTER TABLE survey_audit DROP CONSTRAINT survey_audit_certificate_fk;

ALTER TABLE fleet.survey_audit
ADD CONSTRAINT survey_audit_certificate_fk FOREIGN KEY (certificate_id) REFERENCES fleet.certificate (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE fleet.survey_audit VALIDATE CONSTRAINT survey_audit_certificate_fk;

ALTER TABLE survey_audit DROP CONSTRAINT survey_audit_org_fk;

ALTER TABLE fleet.survey_audit
ADD CONSTRAINT survey_audit_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE fleet.survey_audit VALIDATE CONSTRAINT survey_audit_org_fk;

ALTER TABLE survey_audit DROP CONSTRAINT survey_audit_ship_fk;

ALTER TABLE fleet.survey_audit
ADD CONSTRAINT survey_audit_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE fleet.survey_audit VALIDATE CONSTRAINT survey_audit_ship_fk;

ALTER TABLE fleet.survey_audit
ADD CONSTRAINT survey_audit_range_ck CHECK (window_from IS NULL OR window_to IS NULL OR window_to >= window_from) NOT VALID;

ALTER TABLE fleet.survey_audit VALIDATE CONSTRAINT survey_audit_range_ck;







GRANT SELECT ON TABLE survey_cycle TO ext_user;

GRANT SELECT ON TABLE survey_cycle TO int_auditor;

GRANT SELECT ON TABLE survey_cycle TO int_compliance;

GRANT SELECT ON TABLE survey_cycle TO int_coordinator;

GRANT SELECT ON TABLE survey_cycle TO int_finance;

GRANT SELECT ON TABLE survey_cycle TO int_hr;

GRANT SELECT ON TABLE survey_cycle TO int_manager;

GRANT SELECT ON TABLE survey_cycle TO int_surveyor;

GRANT SELECT ON TABLE survey_cycle TO int_sysadmin;

GRANT SELECT ON TABLE survey_cycle TO int_training;

GRANT SELECT ON TABLE survey_cycle TO int_viewer;

GRANT SELECT ON TABLE survey_schedule_event TO ext_user;

GRANT SELECT ON TABLE survey_schedule_event TO int_auditor;

GRANT SELECT ON TABLE survey_schedule_event TO int_compliance;

GRANT SELECT ON TABLE survey_schedule_event TO int_coordinator;

GRANT SELECT ON TABLE survey_schedule_event TO int_finance;

GRANT SELECT ON TABLE survey_schedule_event TO int_hr;

GRANT SELECT ON TABLE survey_schedule_event TO int_manager;

GRANT SELECT ON TABLE survey_schedule_event TO int_surveyor;

GRANT SELECT ON TABLE survey_schedule_event TO int_sysadmin;

GRANT SELECT ON TABLE survey_schedule_event TO int_training;

GRANT SELECT ON TABLE survey_schedule_event TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE survey_line DROP COLUMN next_due_date;

ALTER TABLE survey_line DROP COLUMN range_from_date;

ALTER TABLE survey_line DROP COLUMN range_to_date;

ALTER TABLE survey_line ADD COLUMN due_date date;

ALTER TABLE survey_line ADD COLUMN window_from date;

ALTER TABLE survey_line ADD COLUMN window_to date;

ALTER TABLE survey_line ADD COLUMN completed_date date;

ALTER TABLE survey_line
ADD COLUMN advance_mode text CONSTRAINT survey_line_advance_mode_ck CHECK (advance_mode IS NULL OR (advance_mode IN ('amend_anniversary'::text, 'keep_dates_add_survey'::text)));

ALTER TABLE survey.survey_line
ADD CONSTRAINT survey_line_range_ck CHECK (window_from IS NULL OR window_to IS NULL OR window_to >= window_from) NOT VALID;

ALTER TABLE survey.survey_line VALIDATE CONSTRAINT survey_line_range_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_next_due_date date, p_range_from_date date, p_range_to_date date, p_postponement_date date, p_schedule_status text) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_survey_audit_create(uuid, date, text, uuid, integer, text, date, date, date, date, text);

DROP FUNCTION IF EXISTS job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, date, date, date, boolean, boolean, date, text);

CREATE OR REPLACE FUNCTION job_report_survey_line_upsert(
    p_job_id uuid,
    p_survey_line_id uuid DEFAULT NULL,
    p_survey_audit_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_execution_status text DEFAULT NULL,
    p_postponement_date date DEFAULT NULL,
    p_credit_periodical boolean DEFAULT true,
    p_is_advance_survey boolean DEFAULT NULL,
    p_amended_anniversary_date date DEFAULT NULL,
    p_advance_reason text DEFAULT NULL,
    p_completed_date date DEFAULT NULL,
    p_advance_mode text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_job survey.job;
  v_sa fleet.survey_audit;
  v_cat core.survey_audit_catalog;
  v_cycle_id uuid;
  v_obligation_kind text;
  v_anniv_idx smallint;
  v_win record;
  v_survey_audit_id uuid := p_survey_audit_id;
  v_catalog_id integer := p_survey_catalog_id;
  v_desc text := nullif(btrim(p_description), '');
  v_due_date date := null;
  v_postponed date := p_postponement_date;
  v_window_from date := null;
  v_window_to date := null;
  v_is_advance boolean := p_is_advance_survey;
  v_adv_reason text := nullif(btrim(p_advance_reason), '');
  v_adv_mode text := nullif(btrim(p_advance_mode), '');
begin
  if private.active_role() = 'int_coordinator' then
    perform private.assert_not_break_glass('survey.job.assign');
    perform private.assert_authority('survey.job.assign');
  else
    perform private.assert_not_break_glass('survey.report.prepare');
    perform private.assert_authority('survey.report.prepare');
  end if;

  if v_adv_mode is not null and v_adv_mode not in ('amend_anniversary', 'keep_dates_add_survey') then
    raise exception 'invalid_advance_mode' using errcode = '22023';
  end if;

  perform private.assert_job_scope_editable(p_job_id);
  select * into v_job from survey.job where id = p_job_id;
  perform private.set_change_context('Update job survey scope line', v_job.org_id);

  -- Auto-link or instantiate fleet.survey_audit when a periodical catalog item is added without survey_audit_id
  if v_survey_audit_id is null and v_catalog_id is not null and v_job.ship_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = v_catalog_id;
    if found and v_cat.is_periodical is true then
      select * into v_sa
        from fleet.survey_audit
       where ship_id = v_job.ship_id
         and survey_catalog_id = v_catalog_id
         and is_active is true
       order by due_date asc nulls last, created_at desc
       limit 1;

      if found then
        v_survey_audit_id := v_sa.id;
      else
        v_obligation_kind := coalesce(
          v_cat.obligation_kind,
          private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
        );
        v_anniv_idx := case
          when v_obligation_kind = 'annual' then 1::smallint
          when v_obligation_kind in ('intermediate', 'periodical', 'audit_intermediate') then 3::smallint
          when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
          else null
        end;
        v_cycle_id := private.ensure_ship_survey_cycle(
          v_job.ship_id, null, v_cat.id, null, current_date
        );
        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obligation_kind, v_anniv_idx, current_date, v_cat.id) w;

        insert into fleet.survey_audit (
          ship_id, org_id, certificate_type_code, survey_catalog_id,
          survey_cycle_id, obligation_kind, cycle_anniversary_index,
          description, last_held_date, place_held,
          due_date, window_from, window_to,
          schedule_status, is_ordered, is_active,
          created_by, updated_by
        ) values (
          v_job.ship_id, v_job.org_id, v_cat.certificate_type_code, v_cat.id,
          v_cycle_id, v_obligation_kind, v_anniv_idx,
          left(coalesce(v_desc, v_cat.name), 120),
          current_date,
          left(coalesce(nullif(btrim(v_job.location), ''), 'TBD'), 50),
          v_win.due_date, v_win.window_from, v_win.window_to,
          'B', true, true,
          private.uid(), private.uid()
        ) returning * into v_sa;
        v_survey_audit_id := v_sa.id;
      end if;
    end if;
  end if;

  if v_survey_audit_id is not null then
    select * into v_sa from fleet.survey_audit where id = v_survey_audit_id;
    if not found then
      raise exception 'survey_audit_not_found' using errcode = 'P0002';
    end if;
    if v_job.ship_id is not null and v_sa.ship_id is not null and v_sa.ship_id <> v_job.ship_id then
      raise exception 'survey_audit_ship_mismatch' using errcode = '22023';
    end if;
    if p_survey_line_id is null and exists (
      select 1 from survey.survey_line
       where job_id = p_job_id
         and survey_audit_id = v_survey_audit_id
    ) then
      raise exception 'duplicate_periodical_survey_line' using errcode = '23505';
    end if;

    v_catalog_id := coalesce(v_catalog_id, v_sa.survey_catalog_id);
    v_desc := coalesce(v_desc, v_sa.description);
    -- Always derive due_date / window_from / window_to from the register schedule (never user-typed)
    v_due_date := v_sa.due_date;
    v_postponed := coalesce(v_postponed, v_sa.extension_until, v_sa.postponement_date);
    v_window_from := v_sa.window_from;
    v_window_to := v_sa.window_to;
  elsif v_catalog_id is not null and v_desc is null then
    select * into v_cat from core.survey_audit_catalog where id = v_catalog_id;
    v_desc := v_cat.name;
  end if;

  -- Auto-flag advance periodical survey when added ahead of window_from (IMO HSSC / SOLAS I/14(h))
  v_is_advance := coalesce(
    v_is_advance,
    (v_survey_audit_id is not null and v_window_from is not null and current_date < v_window_from)
  );

  if p_survey_line_id is null then
    insert into survey.survey_line (
      job_id, survey_audit_id, survey_catalog_id, description, execution_status,
      due_date, postponement_date, window_from, window_to, completed_date, credit_periodical,
      is_advance_survey, advance_mode, amended_anniversary_date, advance_reason,
      created_by, updated_by
    ) values (
      p_job_id, v_survey_audit_id, v_catalog_id, left(v_desc, 120),
      coalesce(p_execution_status, 'scheduled')::core.survey_execution_status_enum,
      v_due_date, v_postponed, v_window_from, v_window_to, p_completed_date,
      coalesce(p_credit_periodical, v_survey_audit_id is not null),
      coalesce(v_is_advance, false),
      v_adv_mode,
      p_amended_anniversary_date,
      left(v_adv_reason, 255),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.survey_line
       set survey_audit_id = coalesce(v_survey_audit_id, survey_audit_id),
           survey_catalog_id = coalesce(v_catalog_id, survey_catalog_id),
           description = coalesce(left(v_desc, 120), description),
           execution_status = coalesce(p_execution_status::core.survey_execution_status_enum, execution_status),
           due_date = coalesce(v_due_date, due_date),
           postponement_date = v_postponed,
           window_from = coalesce(v_window_from, window_from),
           window_to = coalesce(v_window_to, window_to),
           completed_date = coalesce(p_completed_date, completed_date),
           credit_periodical = coalesce(p_credit_periodical, credit_periodical),
           is_advance_survey = coalesce(p_is_advance_survey, is_advance_survey),
           advance_mode = coalesce(v_adv_mode, advance_mode),
           amended_anniversary_date = coalesce(p_amended_anniversary_date, amended_anniversary_date),
           advance_reason = coalesce(left(v_adv_reason, 255), advance_reason),
           updated_by = private.uid()
     where id = p_survey_line_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'survey_line_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_survey_audit_create(
    p_ship_id uuid,
    p_last_held_date date,
    p_place_held text,
    p_certificate_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_postponement_date date DEFAULT NULL,
    p_schedule_status text DEFAULT NULL,
    p_anniversary_index smallint DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_ship fleet.ship;
  v_cert fleet.certificate;
  v_cat core.survey_audit_catalog;
  v_cert_type_code varchar(10);
  v_desc text;
  v_place text := left(nullif(btrim(p_place_held), ''), 50);
  v_status text := nullif(btrim(p_schedule_status), '');
  v_cycle_id uuid;
  v_obligation_kind text;
  v_anniv_idx smallint;
  v_win record;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.survey_audit.create');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_last_held_date is null then
    raise exception 'last_held_date_required' using errcode = '22023';
  end if;
  if v_place is null then
    raise exception 'place_held_required' using errcode = '22023';
  end if;

  if p_certificate_id is not null then
    select * into v_cert
      from fleet.certificate
     where id = p_certificate_id and ship_id = p_ship_id;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    v_cert_type_code := v_cert.cert_code;
  end if;

  if p_survey_catalog_id is not null then
    select * into v_cat
      from core.survey_audit_catalog
     where id = p_survey_catalog_id;
    if not found then
      raise exception 'survey_catalog_not_found' using errcode = 'P0002';
    end if;
    v_cert_type_code := coalesce(v_cert_type_code, v_cat.certificate_type_code);
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cat.name), 120);
  if v_desc is null then
    raise exception 'description_required' using errcode = '22023';
  end if;

  v_obligation_kind := coalesce(
    v_cat.obligation_kind,
    case when v_cat.id is not null then private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind) else 'other' end
  );
  v_anniv_idx := coalesce(
    p_anniversary_index,
    case
      when v_obligation_kind = 'annual' then 1::smallint
      when v_obligation_kind in ('intermediate', 'periodical', 'audit_intermediate') then 3::smallint
      when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
      else null
    end
  );

  -- Always anchor periodical obligations to a survey_cycle and compute windows via private.survey_window(...)
  v_cycle_id := private.ensure_ship_survey_cycle(
    p_ship_id,
    p_certificate_id,
    p_survey_catalog_id,
    v_cert.expiry_date,
    p_last_held_date
  );

  select w.due_date, w.window_from, w.window_to
    into v_win
    from private.survey_window(
      v_cycle_id,
      v_obligation_kind,
      v_anniv_idx,
      p_last_held_date,
      p_survey_catalog_id
    ) w;

  if v_status is null then
    if p_postponement_date is not null and current_date <= p_postponement_date and v_win.due_date is not null and current_date > v_win.due_date then
      v_status := 'PP';
    elsif coalesce(p_postponement_date, v_win.window_to, v_win.due_date) is not null
          and current_date > coalesce(p_postponement_date, v_win.window_to, v_win.due_date) then
      v_status := 'O';
    elsif (v_win.window_from is not null and current_date >= v_win.window_from)
          or (v_win.due_date is not null and current_date >= v_win.due_date) then
      v_status := 'D';
    else
      v_status := 'B';
    end if;
  end if;

  perform private.set_change_context('Recorded vessel survey or audit schedule');

  insert into fleet.survey_audit (
    ship_id,
    certificate_type_code,
    certificate_id,
    survey_catalog_id,
    survey_cycle_id,
    obligation_kind,
    cycle_anniversary_index,
    description,
    last_held_date,
    place_held,
    due_date,
    postponement_date,
    schedule_status,
    window_from,
    window_to,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cert_type_code,
    p_certificate_id,
    p_survey_catalog_id,
    v_cycle_id,
    v_obligation_kind,
    v_anniv_idx,
    v_desc,
    p_last_held_date,
    v_place,
    v_win.due_date,
    p_postponement_date,
    v_status,
    v_win.window_from,
    v_win.window_to,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.survey_audit.created',
    'success',
    'survey_audit',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'certificate_id', p_certificate_id,
      'survey_catalog_id', p_survey_catalog_id,
      'survey_cycle_id', v_cycle_id,
      'schedule_status', v_status,
      'due_date', v_win.due_date,
      'window_from', v_win.window_from,
      'window_to', v_win.window_to
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_cycle_harmonise_apply(
    p_ship_id uuid,
    p_target_expiry_date date,
    p_include_class boolean DEFAULT true,
    p_basis_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag core.flag;
  v_start date;
  v_anniv_m smallint;
  v_anniv_d smallint;
  v_hssc_cycle_id uuid;
  v_class_cycle_id uuid;
  v_recomputed int := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_audit.create');

  if p_target_expiry_date is null then
    raise exception 'target_expiry_date_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, true) is not true then
    raise exception 'flag_not_hssc: flag % has not implemented the HSSC scheme', v_ship.flag_code
      using errcode = '22023';
  end if;

  v_start := (p_target_expiry_date - interval '5 years')::date;
  v_anniv_m := extract(month from p_target_expiry_date)::smallint;
  v_anniv_d := extract(day from p_target_expiry_date)::smallint;

  perform private.set_change_context(coalesce(nullif(btrim(p_basis_note), ''), 'HSSC survey cycle harmonisation'));

  -- Supersede existing active hssc / per-certificate statutory cycles on this vessel
  update fleet.survey_cycle
     set status = 'superseded',
         updated_by = private.uid()
   where ship_id = p_ship_id
     and status = 'active'
     and cycle_kind in ('hssc', 'certificate');

  insert into fleet.survey_cycle (
    ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status, basis_note,
    created_by, updated_by
  ) values (
    p_ship_id, 'hssc', v_anniv_m, v_anniv_d,
    v_start, p_target_expiry_date, 'active',
    coalesce(nullif(btrim(p_basis_note), ''), 'Harmonised under IMO Res. A.1207(34)'),
    private.uid(), private.uid()
  ) returning id into v_hssc_cycle_id;

  -- Re-attach all active non-class / non-audit statutory survey_audit rows to the harmonised HSSC cycle
  update fleet.survey_audit sa
     set survey_cycle_id = v_hssc_cycle_id,
         updated_by = private.uid()
    from core.survey_audit_catalog sac
   where sa.ship_id = p_ship_id
     and sa.is_active is true
     and sa.survey_catalog_id = sac.id
     and sac.is_statutory is true
     and sac.item_kind = 'survey';

  if p_include_class is true then
    select id into v_class_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'class'
       and status = 'active'
     limit 1;

    if v_class_cycle_id is not null then
      update fleet.survey_cycle
         set anniversary_month = v_anniv_m,
             anniversary_day = v_anniv_d,
             cycle_start_date = v_start,
             cycle_expiry_date = p_target_expiry_date,
             harmonised_with_id = v_hssc_cycle_id,
             basis_note = 'Harmonised with HSSC cycle',
             updated_by = private.uid()
       where id = v_class_cycle_id;
    else
      insert into fleet.survey_cycle (
        ship_id, cycle_kind, anniversary_month, anniversary_day,
        cycle_start_date, cycle_expiry_date, harmonised_with_id, status, basis_note,
        created_by, updated_by
      ) values (
        p_ship_id, 'class', v_anniv_m, v_anniv_d,
        v_start, p_target_expiry_date, v_hssc_cycle_id, 'active', 'Harmonised with HSSC cycle',
        private.uid(), private.uid()
      ) returning id into v_class_cycle_id;
    end if;
  end if;

  v_recomputed := private.recompute_cycle_survey_windows(v_hssc_cycle_id, p_include_class);

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_rebased',
    v_hssc_cycle_id,
    null,
    'HSSC Res. A.1207(34) Harmonisation',
    null,
    jsonb_build_object(
      'hssc_cycle_id', v_hssc_cycle_id,
      'class_cycle_id', v_class_cycle_id,
      'target_expiry_date', p_target_expiry_date,
      'recomputed_surveys', v_recomputed
    )
  );

  return jsonb_build_object(
    'shipId', p_ship_id,
    'hsscCycleId', v_hssc_cycle_id,
    'classCycleId', v_class_cycle_id,
    'targetExpiryDate', p_target_expiry_date,
    'recomputedCount', v_recomputed
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_cycle_harmonise_preview(
    p_ship_id uuid,
    p_target_expiry_date date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag core.flag;
  v_target_expiry date;
  v_items jsonb;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, true) is not true then
    return jsonb_build_object(
      'eligible', false,
      'reason', 'flag_not_hssc',
      'shipId', p_ship_id,
      'flagCode', v_ship.flag_code,
      'flagName', v_flag.fullname,
      'items', '[]'::jsonb
    );
  end if;

  -- Default harmonised expiry to the earliest active statutory certificate expiry (no certificate extended >5y)
  select coalesce(
    p_target_expiry_date,
    min(c.expiry_date) filter (where c.is_active is true and c.expiry_date is not null and c.expiry_date >= current_date),
    (current_date + interval '5 years')::date
  )
    into v_target_expiry
    from fleet.certificate c
   where c.ship_id = p_ship_id;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'surveyAuditId', sa.id,
      'description', sa.description,
      'certificateTypeCode', sa.certificate_type_code,
      'obligationKind', sa.obligation_kind,
      'currentDueDate', sa.due_date,
      'currentWindowFrom', sa.window_from,
      'currentWindowTo', sa.window_to,
      'proposedAnniversaryMonth', extract(month from v_target_expiry)::int,
      'proposedAnniversaryDay', extract(day from v_target_expiry)::int,
      'proposedCycleExpiryDate', v_target_expiry
    ) order by sa.due_date nulls last, sa.description
  ), '[]'::jsonb)
    into v_items
    from fleet.survey_audit sa
   where sa.ship_id = p_ship_id
     and sa.is_active is true;

  return jsonb_build_object(
    'eligible', true,
    'shipId', p_ship_id,
    'flagCode', v_ship.flag_code,
    'flagIsHssc', true,
    'targetExpiryDate', v_target_expiry,
    'targetAnniversaryMonth', extract(month from v_target_expiry)::int,
    'targetAnniversaryDay', extract(day from v_target_expiry)::int,
    'items', v_items
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_extension_grant(
    p_survey_audit_id uuid,
    p_extension_until date,
    p_extension_basis text,
    p_authorisation_document_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sa fleet.survey_audit;
  v_ship fleet.ship;
  v_cat core.survey_audit_catalog;
  v_basis text := nullif(btrim(p_extension_basis), '');
  v_base_end date;
  v_max_until date;
  v_legal_label text;
  v_before jsonb;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_audit.create');

  if p_extension_until is null then
    raise exception 'extension_until_required' using errcode = '22023';
  end if;
  if v_basis is null or v_basis not in ('solas_i_14_e', 'solas_i_14_f', 'solas_i_14_g', 'class_postponement', 'other') then
    raise exception 'invalid_extension_basis' using errcode = '22023';
  end if;

  select * into v_sa from fleet.survey_audit where id = p_survey_audit_id for update;
  if not found then
    raise exception 'survey_audit_not_found' using errcode = 'P0002';
  end if;

  if v_sa.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_sa.ship_id;
    if found then
      perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
    end if;
  end if;

  if v_sa.survey_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = v_sa.survey_catalog_id;
  end if;

  v_base_end := coalesce(v_sa.window_to, v_sa.due_date, current_date);
  if p_extension_until <= v_base_end then
    raise exception 'extension_until_must_exceed_window_end' using errcode = '22023';
  end if;

  -- Enforce statutory / class maximum extension caps (W6)
  if v_basis = 'solas_i_14_f' then
    v_max_until := (v_base_end + interval '1 month')::date;
    v_legal_label := 'SOLAS I/14(f)';
  elsif v_basis = 'solas_i_14_e' then
    v_max_until := (v_base_end + interval '3 months')::date;
    v_legal_label := 'SOLAS I/14(e)';
  elsif v_basis = 'solas_i_14_g' then
    v_max_until := (v_base_end + interval '3 months')::date;
    v_legal_label := 'SOLAS I/14(g)';
  elsif v_basis = 'class_postponement' then
    v_max_until := (v_base_end + interval '3 months')::date;
    v_legal_label := 'IACS UR Z7 Class Postponement';
  else
    v_max_until := (v_base_end + interval '3 months')::date;
    v_legal_label := 'Special Extension';
  end if;

  if p_extension_until > v_max_until then
    raise exception 'extension_exceeds_regulatory_cap: max allowed for % is %', v_legal_label, v_max_until
      using errcode = '22023';
  end if;

  -- Statutory extensions require an Administration authorisation document
  if (v_basis in ('solas_i_14_e', 'solas_i_14_f', 'solas_i_14_g') or coalesce(v_cat.is_statutory, false) is true)
     and p_authorisation_document_id is null then
    raise exception 'extension_authorisation_document_required' using errcode = '22023';
  end if;

  if p_authorisation_document_id is not null and not exists (
    select 1 from core.document where id = p_authorisation_document_id
  ) then
    raise exception 'authorisation_document_not_found' using errcode = 'P0002';
  end if;

  v_before := jsonb_build_object(
    'extension_until', v_sa.extension_until,
    'extension_basis', v_sa.extension_basis,
    'extension_document_id', v_sa.extension_document_id,
    'postponement_date', v_sa.postponement_date
  );

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), format('Granted %s extension', v_legal_label)));

  update fleet.survey_audit
     set extension_until = p_extension_until,
         extension_basis = v_basis,
         extension_document_id = p_authorisation_document_id,
         postponement_date = p_extension_until,
         schedule_status = 'PP',
         updated_by = private.uid()
   where id = p_survey_audit_id;

  if v_sa.ship_id is not null then
    perform private.record_survey_schedule_event(
      v_sa.ship_id,
      'extension_granted',
      v_sa.survey_cycle_id,
      v_sa.id,
      v_legal_label,
      v_before,
      jsonb_build_object(
        'extension_until', p_extension_until,
        'extension_basis', v_basis,
        'extension_document_id', p_authorisation_document_id,
        'reason', nullif(btrim(p_reason), '')
      ),
      null,
      null,
      p_authorisation_document_id
    );
  end if;

  perform private.emit_event(
    'fleet.survey_audit.extended',
    'success',
    'survey_audit',
    v_sa.id,
    v_ship.responsible_office_unit_id,
    format('Extended to %s under %s', p_extension_until, v_legal_label),
    jsonb_build_object(
      'extension_until', p_extension_until,
      'extension_basis', v_basis,
      'authorisation_document_id', p_authorisation_document_id
    )
  );

  return jsonb_build_object(
    'surveyAuditId', v_sa.id,
    'extensionUntil', p_extension_until,
    'extensionBasis', v_basis,
    'legalBasis', v_legal_label,
    'maxAllowedUntil', v_max_until
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_window_check(
    p_ship_id uuid,
    p_survey_audit_ids uuid[],
    p_requested_date date DEFAULT CURRENT_DATE
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := true;
  v_flag_amend_expiry boolean := false;
  v_req_date date := coalesce(p_requested_date, current_date);
  v_items jsonb := '[]'::jsonb;
  v_has_advance boolean := false;
  v_has_overdue boolean := false;
  v_rec record;
  v_eff_end date;
  v_classification text;
  v_warning text;
  v_days_early int;
  v_days_overdue int;
begin
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  select coalesce(f.is_hssc, true), coalesce(f.amend_expiry_on_advance, false)
    into v_flag_is_hssc, v_flag_amend_expiry
    from core.flag f
   where f.code = v_ship.flag_code;

  for v_rec in
    select sa.id, sa.description, sa.obligation_kind, sa.due_date, sa.window_from, sa.window_to,
           sa.extension_until, sa.postponement_date
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.id = any(coalesce(p_survey_audit_ids, array[]::uuid[]))
       and sa.is_active is true
     order by sa.due_date nulls last, sa.description
  loop
    v_eff_end := coalesce(v_rec.extension_until, v_rec.postponement_date, v_rec.window_to, v_rec.due_date);
    v_days_early := null;
    v_days_overdue := null;
    v_warning := null;

    if v_eff_end is not null and v_req_date > v_eff_end then
      v_classification := 'overdue_escalation';
      v_days_overdue := (v_req_date - v_eff_end)::integer;
      v_has_overdue := true;
      v_warning := format(
        'Overdue by %s day(s) past window end %s; statutory certificate may cease to be valid under SOLAS I/14(i).',
        v_days_overdue, v_eff_end
      );
    elsif v_rec.window_from is not null and v_req_date < v_rec.window_from then
      v_classification := 'advance_warning';
      v_days_early := (v_rec.window_from - v_req_date)::integer;
      v_has_advance := true;
      if v_rec.obligation_kind in ('renewal', 'audit_renewal') then
        v_warning := format(
          'Requested %s day(s) before renewal window (%s); completing >3 months early resets 5-year expiry to completion date under SOLAS I/14(b)(iii).',
          v_days_early, v_rec.window_from
        );
      else
        v_warning := format(
          'Requested %s day(s) before window (%s); completing in advance requires amending the anniversary date under SOLAS I/14(h)(i)%s or adding subsequent surveys under I/14(h)(ii).',
          v_days_early, v_rec.window_from,
          case when v_flag_amend_expiry then ' (flag also amends expiry)' else '' end
        );
      end if;
    elsif coalesce(v_rec.extension_until, v_rec.postponement_date) is not null
          and v_rec.window_to is not null and v_req_date > v_rec.window_to then
      v_classification := 'extended';
    elsif v_rec.due_date is not null and v_req_date >= v_rec.due_date then
      v_classification := 'due';
    else
      v_classification := 'in_window';
    end if;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'surveyAuditId', v_rec.id,
      'description', v_rec.description,
      'obligationKind', v_rec.obligation_kind,
      'dueDate', v_rec.due_date,
      'windowFrom', v_rec.window_from,
      'windowTo', v_rec.window_to,
      'classification', v_classification,
      'daysEarly', v_days_early,
      'daysOverdue', v_days_overdue,
      'warning', v_warning
    ));
  end loop;

  return jsonb_build_object(
    'shipId', p_ship_id,
    'requestedDate', v_req_date,
    'flagIsHssc', v_flag_is_hssc,
    'flagAmendExpiryOnAdvance', v_flag_amend_expiry,
    'hasAdvanceWarnings', v_has_advance,
    'hasOverdueEscalations', v_has_overdue,
    'items', v_items
  );
end;
$$;

CREATE OR REPLACE VIEW notation_suspension_candidates WITH (security_invoker=true) AS
 SELECT scn.id AS ship_class_notation_id,
    scn.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.responsible_office_unit_id,
    cn.id AS notation_id,
    cn.notation_code,
    cn.notation_name,
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values) AS resolved_notation,
    'overdue_survey'::text AS trigger_kind,
    sa.id AS source_id,
    sa.description::text AS reference_label,
    COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) AS due_date,
    CURRENT_DATE - COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) AS overdue_days
   FROM fleet.ship_class_notation scn
     JOIN fleet.ship s ON s.id = scn.ship_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN fleet.survey_audit sa ON sa.ship_class_notation_id = scn.id AND sa.is_active IS TRUE AND sa.satisfied_by_survey_audit_id IS NULL AND (sa.schedule_status::text = 'O'::text OR COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) < CURRENT_DATE)
  WHERE scn.status = 'active'::text
UNION ALL
 SELECT scn.id AS ship_class_notation_id,
    scn.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.responsible_office_unit_id,
    cn.id AS notation_id,
    cn.notation_code,
    cn.notation_name,
    private.render_notation_token(cn.notation_code::text, cn.notation_symbol::text, cn.is_parameterized, cn.parameter_template::text, scn.parameter_values) AS resolved_notation,
    'overdue_condition_of_class'::text AS trigger_kind,
    fc.id AS source_id,
    fc.subject::text AS reference_label,
    COALESCE(fc.postponed_due_date, fc.due_date) AS due_date,
    CURRENT_DATE - COALESCE(fc.postponed_due_date, fc.due_date) AS overdue_days
   FROM fleet.ship_class_notation scn
     JOIN fleet.ship s ON s.id = scn.ship_id
     JOIN core.class_notation cn ON cn.id = scn.notation_id
     JOIN fleet.finding_comment fc ON fc.ship_id = scn.ship_id AND fc.is_active IS TRUE AND fc.finding_type::text = 'C'::text AND (fc.status::text = 'A'::text OR fc.status::text = 'O'::text) AND COALESCE(fc.postponed_due_date, fc.due_date) < CURRENT_DATE
  WHERE scn.status = 'active'::text;

CREATE OR REPLACE VIEW ship_survey_audits WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    sa.org_id,
    sa.certificate_type_code,
    sa.certificate_id,
    sa.survey_catalog_id,
    sa.ship_class_notation_id,
    sa.survey_cycle_id,
    sa.obligation_kind,
    sa.cycle_anniversary_index,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.item_kind,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.commenced_date,
    sa.commenced_job_id,
    sa.last_completed_job_id,
    sa.due_date,
    sa.postponement_date,
    sa.extension_until,
    sa.extension_basis,
    sa.extension_document_id,
    sa.satisfied_by_survey_audit_id,
    sa.schedule_status,
    sas.name AS schedule_status_name,
    sa.window_from,
    sa.window_to,
    sa.fee,
    sa.is_ordered,
    sa.is_active,
    sa.created_at,
    sa.updated_at,
    sac.is_periodical AS survey_catalog_is_periodical,
        CASE
            WHEN sa.is_active IS NOT TRUE THEN 'inactive'::text
            WHEN sa.satisfied_by_survey_audit_id IS NOT NULL THEN 'waived'::text
            WHEN sa.commenced_date IS NOT NULL AND (sa.last_held_date IS NULL OR sa.commenced_date > sa.last_held_date) THEN 'in_progress'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date) IS NOT NULL AND CURRENT_DATE <= COALESCE(sa.extension_until, sa.postponement_date) AND COALESCE(sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.window_to, sa.due_date) THEN 'extended'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'overdue'::text
            WHEN sa.due_date IS NOT NULL AND CURRENT_DATE >= sa.due_date THEN 'due'::text
            WHEN sa.window_from IS NOT NULL AND CURRENT_DATE >= sa.window_from THEN 'in_window'::text
            ELSE 'not_due'::text
        END AS derived_status
   FROM fleet.survey_audit sa
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id
     LEFT JOIN core.survey_audit_status sas ON sas.code::text = sa.schedule_status::text;

CREATE OR REPLACE VIEW ship_survey_cycles WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    cycle_kind,
    certificate_id,
    anniversary_month,
    anniversary_day,
    cycle_start_date,
    cycle_expiry_date,
    harmonised_with_id,
    status,
    supersedes_id,
    basis_note,
    created_at,
    updated_at
   FROM fleet.survey_cycle sc;

CREATE OR REPLACE VIEW ship_survey_schedule_events WITH (security_invoker=true) AS
 SELECT id,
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
    actor_id,
    occurred_at
   FROM fleet.survey_schedule_event e;

CREATE OR REPLACE VIEW survey_schedule WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.flag_code,
    COALESCE(fl.is_hssc, true) AS flag_is_hssc,
    COALESCE(fl.amend_expiry_on_advance, false) AS flag_amend_expiry_on_advance,
    sa.org_id,
    sa.certificate_id,
    sa.certificate_type_code,
    c.expiry_date AS certificate_expiry_date,
    sa.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.hssc_resolution,
    sa.survey_cycle_id,
    sc.cycle_kind,
    sc.anniversary_month,
    sc.anniversary_day,
    sc.cycle_start_date,
    sc.cycle_expiry_date,
    sc.harmonised_with_id,
    sa.obligation_kind,
    sa.cycle_anniversary_index,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.commenced_date,
    sa.due_date,
    sa.window_from,
    sa.window_to,
    sa.extension_until,
    sa.extension_basis,
    sa.extension_document_id,
    sa.postponement_date,
    sa.satisfied_by_survey_audit_id,
    sa.is_ordered,
    sa.is_active,
        CASE
            WHEN sa.is_active IS NOT TRUE THEN 'inactive'::text
            WHEN sa.satisfied_by_survey_audit_id IS NOT NULL THEN 'waived'::text
            WHEN sa.commenced_date IS NOT NULL AND (sa.last_held_date IS NULL OR sa.commenced_date > sa.last_held_date) THEN 'in_progress'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date) IS NOT NULL AND CURRENT_DATE <= COALESCE(sa.extension_until, sa.postponement_date) AND COALESCE(sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.window_to, sa.due_date) THEN 'extended'::text
            WHEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'overdue'::text
            WHEN sa.due_date IS NOT NULL AND CURRENT_DATE >= sa.due_date THEN 'due'::text
            WHEN sa.window_from IS NOT NULL AND CURRENT_DATE >= sa.window_from THEN 'in_window'::text
            ELSE 'not_due'::text
        END AS derived_status,
        CASE
            WHEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL THEN COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) - CURRENT_DATE
            ELSE NULL::integer
        END AS days_to_window_end,
        CASE
            WHEN c.id IS NULL THEN NULL::text
            WHEN c.expiry_date IS NOT NULL AND CURRENT_DATE > COALESCE(c.extended_date, c.expiry_date) THEN 'expired'::text
            WHEN sa.is_active IS TRUE AND sa.satisfied_by_survey_audit_id IS NULL AND COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'invalid_overdue'::text
            ELSE 'valid'::text
        END AS certificate_validity_status
   FROM fleet.survey_audit sa
     LEFT JOIN fleet.ship s ON s.id = sa.ship_id
     LEFT JOIN core.flag fl ON fl.code::text = s.flag_code::text
     LEFT JOIN fleet.certificate c ON c.id = sa.certificate_id
     LEFT JOIN fleet.survey_cycle sc ON sc.id = sa.survey_cycle_id
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id;

CREATE OR REPLACE VIEW survey_overdue_worklist WITH (security_invoker=true) AS
 SELECT ss.id AS survey_audit_id,
    ss.ship_id,
    ss.ship_name,
    ss.imo_number,
    ss.flag_code,
    ss.flag_is_hssc,
    s.responsible_office_unit_id,
    ss.certificate_id,
    ss.certificate_type_code,
    ss.survey_catalog_id,
    ss.survey_catalog_code,
    ss.survey_catalog_name,
    ss.cycle_kind,
    ss.obligation_kind,
    ss.description,
    ss.due_date,
    ss.window_from,
    ss.window_to,
    ss.extension_until,
    ss.postponement_date,
    ss.derived_status,
    - ss.days_to_window_end AS overdue_days,
    ss.certificate_validity_status,
        CASE
            WHEN ss.cycle_kind = 'class'::text THEN 'class_suspension_review'::text
            WHEN ss.cycle_kind = ANY (ARRAY['ism'::text, 'isps'::text, 'mlc'::text]) THEN 'audit_overdue_review'::text
            ELSE 'flag_notification_invalid_cert'::text
        END AS recommended_action
   FROM survey_schedule ss
     JOIN fleet.ship s ON s.id = ss.ship_id
  WHERE ss.derived_status = 'overdue'::text;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_cycle_harmonise_apply(p_ship_id uuid, p_target_expiry_date date, p_include_class boolean, p_basis_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_cycle_harmonise_preview(p_ship_id uuid, p_target_expiry_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) FROM PUBLIC;

CREATE OR REPLACE FUNCTION ship_detail(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select case
    when exists (select 1 from api.ships s where s.id = p_ship_id) then
      jsonb_build_object(
        'ship', (select to_jsonb(s) from api.ships s where s.id = p_ship_id),
        'parties', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.party_role)
          from api.ship_parties p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'composedClassString', private.compose_ship_class_string(p_ship_id),
        'notationAdvisories', private.ship_notation_advisories(p_ship_id),
        'notations', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.group_display_order, n.display_order, n.notation_code)
          from api.ship_class_notations n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'notationEvents', coalesce((
          select jsonb_agg(to_jsonb(e) order by e.occurred_at desc)
          from api.ship_class_notation_public_events e
          where e.ship_id = p_ship_id
        ), '[]'::jsonb),
        'certificates', coalesce((
          select jsonb_agg(to_jsonb(c) order by c.expiry_date)
          from api.ship_certificates c
          where c.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyAudits', coalesce((
          select jsonb_agg(to_jsonb(a) order by a.due_date)
          from api.ship_survey_audits a
          where a.ship_id = p_ship_id
        ), '[]'::jsonb),
        'findings', coalesce((
          select jsonb_agg(to_jsonb(f) order by f.date_issued desc)
          from api.ship_finding_comments f
          where f.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownSummary', (
          select jsonb_build_object(
            'id', b.id,
            'templateId', b.template_id,
            'templateCode', b.template_code,
            'templateName', b.template_name,
            'templateVersion', b.template_version,
            'instantiatedAt', b.instantiated_at,
            'instantiatedByName', b.instantiated_by_name,
            'rowVersion', b.row_version,
            'activeNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'active'
            ),
            'removedNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'removed'
            ),
            'dueSurveyItemCount', (
              select count(*)::integer
              from fleet.ship_breakdown_survey_item si
              where si.ship_id = b.ship_id
                and si.status = 'active'
                and coalesce(si.postponed_to, si.next_due_date) <= (current_date + interval '180 days')::date
            )
          )
          from api.ship_breakdowns b
          where b.ship_id = p_ship_id
          limit 1
        ),
        'espAdvisories', private.ship_esp_advisories(p_ship_id),
        'surveyRequests', coalesce((
          select jsonb_agg(to_jsonb(r) order by r.created_at desc)
          from api.survey_requests r
          where r.ship_id = p_ship_id
        ), '[]'::jsonb)
      )
    else null
  end;
$$;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_apply(p_ship_id uuid, p_target_expiry_date date, p_include_class boolean, p_basis_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_apply(p_ship_id uuid, p_target_expiry_date date, p_include_class boolean, p_basis_note text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_apply(p_ship_id uuid, p_target_expiry_date date, p_include_class boolean, p_basis_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_preview(p_ship_id uuid, p_target_expiry_date date) TO int_auditor;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_preview(p_ship_id uuid, p_target_expiry_date date) TO int_compliance;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_preview(p_ship_id uuid, p_target_expiry_date date) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_preview(p_ship_id uuid, p_target_expiry_date date) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_cycle_harmonise_preview(p_ship_id uuid, p_target_expiry_date date) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) TO int_auditor;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) TO int_auditor;

GRANT EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) TO int_compliance;

GRANT EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_request_window_check(p_ship_id uuid, p_survey_audit_ids uuid[], p_requested_date date) TO int_sysadmin;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_auditor;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_compliance;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_coordinator;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_finance;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_hr;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_manager;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_surveyor;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_sysadmin;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_training;

GRANT SELECT ON TABLE notation_suspension_candidates TO int_viewer;

GRANT SELECT ON TABLE ship_survey_audits TO ext_user;

GRANT SELECT ON TABLE ship_survey_audits TO int_auditor;

GRANT SELECT ON TABLE ship_survey_audits TO int_compliance;

GRANT SELECT ON TABLE ship_survey_audits TO int_coordinator;

GRANT SELECT ON TABLE ship_survey_audits TO int_finance;

GRANT SELECT ON TABLE ship_survey_audits TO int_hr;

GRANT SELECT ON TABLE ship_survey_audits TO int_manager;

GRANT SELECT ON TABLE ship_survey_audits TO int_surveyor;

GRANT SELECT ON TABLE ship_survey_audits TO int_sysadmin;

GRANT SELECT ON TABLE ship_survey_audits TO int_training;

GRANT SELECT ON TABLE ship_survey_audits TO int_viewer;

GRANT SELECT ON TABLE ship_survey_cycles TO ext_user;

GRANT SELECT ON TABLE ship_survey_cycles TO int_auditor;

GRANT SELECT ON TABLE ship_survey_cycles TO int_compliance;

GRANT SELECT ON TABLE ship_survey_cycles TO int_coordinator;

GRANT SELECT ON TABLE ship_survey_cycles TO int_finance;

GRANT SELECT ON TABLE ship_survey_cycles TO int_hr;

GRANT SELECT ON TABLE ship_survey_cycles TO int_manager;

GRANT SELECT ON TABLE ship_survey_cycles TO int_surveyor;

GRANT SELECT ON TABLE ship_survey_cycles TO int_sysadmin;

GRANT SELECT ON TABLE ship_survey_cycles TO int_training;

GRANT SELECT ON TABLE ship_survey_cycles TO int_viewer;

GRANT SELECT ON TABLE ship_survey_schedule_events TO ext_user;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_auditor;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_compliance;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_coordinator;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_finance;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_hr;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_manager;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_surveyor;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_sysadmin;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_training;

GRANT SELECT ON TABLE ship_survey_schedule_events TO int_viewer;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_auditor;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_compliance;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_coordinator;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_finance;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_hr;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_manager;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_surveyor;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_sysadmin;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_training;

GRANT SELECT ON TABLE survey_overdue_worklist TO int_viewer;

GRANT SELECT ON TABLE survey_schedule TO ext_user;

GRANT SELECT ON TABLE survey_schedule TO int_auditor;

GRANT SELECT ON TABLE survey_schedule TO int_compliance;

GRANT SELECT ON TABLE survey_schedule TO int_coordinator;

GRANT SELECT ON TABLE survey_schedule TO int_finance;

GRANT SELECT ON TABLE survey_schedule TO int_hr;

GRANT SELECT ON TABLE survey_schedule TO int_manager;

GRANT SELECT ON TABLE survey_schedule TO int_surveyor;

GRANT SELECT ON TABLE survey_schedule TO int_sysadmin;

GRANT SELECT ON TABLE survey_schedule TO int_training;

GRANT SELECT ON TABLE survey_schedule TO int_viewer;

-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
    v_flag_is_hssc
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
    when p_item_kind = 'audit' or p_cert_code in ('SMC', 'DOC', 'ISSC', 'MLC')
         or p_catalog_code like 'ISM-%' or p_catalog_code like 'ISPS-%' or p_catalog_code like 'MLC-%' then 'certificate'
    when coalesce(p_flag_is_hssc, false) is true then 'hssc'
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
  v_other_certs_count int;
  v_effective_end date;
  v_overdue_days int;
  v_completed_for_cycle boolean;
  v_hssc_ref text;
  v_window_rule text;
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
    select coalesce(f.is_hssc, false), coalesce(f.amend_expiry_on_advance, false)
      into v_flag_is_hssc, v_flag_amend_expiry
      from fleet.ship s
      left join core.flag f on f.code = s.flag_code
     where s.id = v_job.ship_id;
  end if;

  -- 1. Survey lines -> fleet.survey_audit (HSSC Res. A.1207(34) / SOLAS I/14 / IACS UR Z7)
  -- V13: Deterministic lock ordering (cycles then survey_audit rows by id) to serialize concurrent releases
  for v_sl in
    select sl.*
      from survey.survey_line sl
     where sl.job_id = v_job.id
       and sl.survey_audit_id is not null
     order by sl.survey_audit_id
  loop
    select * into v_sa from fleet.survey_audit where id = v_sl.survey_audit_id for update;
    v_cat := null;
    if coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id) is not null then
      select * into v_cat
        from core.survey_audit_catalog
       where id = coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id);
    end if;

    v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
    v_line_done_date := coalesce(v_sl.completed_date, v_done_date);
    v_obligation_kind := coalesce(
      v_sa.obligation_kind,
      v_cat.obligation_kind,
      case when v_cat.id is not null then private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind) else 'other' end
    );
    v_window_rule := coalesce(v_cat.window_rule, case
      when v_obligation_kind = 'annual' then 'each_anniversary'
      when v_obligation_kind in ('intermediate', 'periodical') then 'second_or_third_anniversary'
      when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_3m'
      when v_obligation_kind = 'bottom' then 'bottom_36m'
      when v_obligation_kind = 'audit_intermediate' then 'audit_2nd_3rd'
      else 'interval_from_last'
    end);
    v_cycle_id := coalesce(
      v_sa.survey_cycle_id,
      private.ensure_ship_survey_cycle(v_job.ship_id, v_sa.certificate_id, v_cat.id, null, v_sa.last_held_date)
    );
    v_cycle := null;
    if v_cycle_id is not null then
      select * into v_cycle from fleet.survey_cycle where id = v_cycle_id for update;
    end if;

    v_before := jsonb_build_object(
      'survey_cycle_id', v_sa.survey_cycle_id,
      'last_held_date', v_sa.last_held_date,
      'commenced_date', v_sa.commenced_date,
      'due_date', v_sa.due_date,
      'window_from', v_sa.window_from,
      'window_to', v_sa.window_to,
      'cycle_anniversary_index', v_sa.cycle_anniversary_index,
      'completed_for_cycle', v_sa.completed_for_cycle
    );

    if v_sl.execution_status = 'completed' and v_sl.credit_periodical is true then
      v_legal_basis := v_hssc_ref;
      v_completed_for_cycle := false;

      -- V12 (Option B): Detect and log late completion past effective window end (SOLAS I/14(i))
      v_effective_end := coalesce(v_sa.extension_until, v_sa.window_to, v_sa.due_date);
      if v_effective_end is not null and v_line_done_date > v_effective_end then
        v_overdue_days := (v_line_done_date - v_effective_end)::integer;
        perform private.record_survey_schedule_event(
          v_job.ship_id, 'completed_overdue', v_cycle_id, v_sl.survey_audit_id,
          case when coalesce(v_cat.is_statutory, false) then 'SOLAS I/14(i)' else 'MMS Rules Pt.1 Ch.3' end,
          v_before,
          jsonb_build_object('completed_date', v_line_done_date, 'effective_window_end', v_effective_end, 'overdue_days', v_overdue_days),
          v_job.id, p_job_report_id, null
        );
      end if;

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
          v_new_expiry := case
            when coalesce(v_sl.dispensation_i_14_g, false) is true then (v_line_done_date + interval '5 years')::date
            else (v_cycle.cycle_expiry_date + interval '5 years')::date
          end;
          v_legal_basis := case
            when coalesce(v_sl.dispensation_i_14_g, false) is true then 'SOLAS I/14(g)'
            else 'SOLAS I/14(b)(ii)'
          end;
        end if;

        -- V2: On a shared HSSC cycle, check if any other certificate on the cycle is NOT renewed in this report
        v_other_certs_count := 0;
        if v_cycle.cycle_kind = 'hssc' and v_sa.certificate_id is not null then
          select count(distinct sa2.certificate_id)::int into v_other_certs_count
            from fleet.survey_audit sa2
           where sa2.survey_cycle_id = v_cycle.id
             and sa2.is_active is true
             and sa2.certificate_id is not null
             and sa2.certificate_id <> v_sa.certificate_id
             and not exists (
               select 1
                 from survey.survey_line sl2
                 join fleet.survey_audit sa3 on sa3.id = sl2.survey_audit_id
                where sl2.job_id = v_job.id
                  and sl2.execution_status = 'completed'
                  and sl2.credit_periodical is true
                  and sa3.certificate_id = sa2.certificate_id
                  and sa3.obligation_kind in ('renewal', 'audit_renewal')
             );
        end if;

        if v_other_certs_count > 0 then
          -- V2: Detach this single renewed certificate into its own per-certificate cycle; leave other certs untouched
          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, 'certificate', v_sa.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            'active', false, v_cycle.id,
            format('Detached from shared HSSC cycle on partial renewal (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
                   when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                   else cycle_anniversary_index
                 end,
                 satisfied_by_survey_audit_id = null,
                 updated_by = private.uid()
           where survey_cycle_id = v_cycle.id
             and certificate_id = v_sa.certificate_id
             and is_active is true;

          update fleet.certificate
             set expiry_date = v_new_expiry,
                 updated_by = private.uid()
           where id = v_sa.certificate_id;

          perform private.record_survey_schedule_event(
            v_job.ship_id, 'harmonisation_broken', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
            v_before,
            jsonb_build_object('detached_certificate_id', v_sa.certificate_id, 'other_certificates_remaining', v_other_certs_count),
            v_job.id, p_job_report_id, null
          );
          v_cycle_id := v_new_cycle_id;
          perform private.recompute_cycle_survey_windows(v_new_cycle_id, false);
        else
          update fleet.survey_cycle
             set status = 'superseded',
                 updated_by = private.uid()
           where id = v_cycle.id;

          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            harmonised_with_id, status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, v_cycle.cycle_kind, v_cycle.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            v_cycle.harmonised_with_id, 'active', false, v_cycle.id,
            format('Re-based by renewal survey (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          -- V3: Repoint any linked dependent cycles (e.g. class) to the new HSSC master cycle
          if v_cycle.cycle_kind = 'hssc' then
            update fleet.survey_cycle
               set harmonised_with_id = v_new_cycle_id,
                   updated_by = private.uid()
             where harmonised_with_id = v_cycle.id
               and status = 'active';
          end if;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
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
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_new_cycle_id, v_obligation_kind, 5::smallint, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_new_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = 5::smallint,
               completed_for_cycle = false,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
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

        -- V11: Mark completed_for_cycle when Annual #4 or 2nd/3rd Intermediate is finished
        if v_window_rule = 'each_anniversary' then
          if coalesce(v_sa.cycle_anniversary_index, 1) >= 4 then
            v_next_anniv_idx := 4::smallint;
            v_completed_for_cycle := true;
          else
            v_next_anniv_idx := (coalesce(v_sa.cycle_anniversary_index, 1) + 1)::smallint;
          end if;
        elsif v_window_rule in ('second_or_third_anniversary', 'audit_2nd_3rd') then
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
          v_completed_for_cycle := true;
        else
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
        end if;

        -- V5 + Decision #1: Both statutory AND class advance surveys ALWAYS amend the anniversary date (SOLAS I/14(h)(i)+(ii))
        if v_completed_advance and v_window_rule in ('each_anniversary', 'second_or_third_anniversary') and v_cycle.id is not null then
          v_advance_mode := coalesce(
            v_sl.advance_mode,
            case when v_flag_amend_expiry is true then 'amend_expiry' else 'keep_expiry_add_surveys' end
          );
          v_new_anniv := coalesce(v_sl.amended_anniversary_date, v_line_done_date);
          v_new_expiry := v_cycle.cycle_expiry_date;

          if v_advance_mode = 'amend_expiry' or v_flag_amend_expiry is true then
            v_legal_basis := 'SOLAS I/14(h)(i)-(ii)';
            v_new_expiry := least(
              v_cycle.cycle_expiry_date,
              private.anniversary_in_year(
                extract(month from v_new_anniv)::smallint,
                extract(day from v_new_anniv)::smallint,
                extract(year from v_cycle.cycle_expiry_date)::integer
              )
            );
          else
            v_legal_basis := 'SOLAS I/14(h)(i)-(iii)';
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
              'advance_mode', v_advance_mode,
              'flag_amend_expiry_on_advance', v_flag_amend_expiry
            ),
            v_job.id, p_job_report_id, null
          );
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obligation_kind, v_next_anniv_idx, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = v_next_anniv_idx,
               completed_for_cycle = v_completed_for_cycle,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        -- V9: Intermediate / 2nd-3rd Periodical waives ONLY the matching certificate's Annual survey (never wildcard on null)
        if v_window_rule = 'second_or_third_anniversary' and v_cycle_id is not null
           and (v_sa.certificate_id is not null or v_sa.certificate_type_code is not null) then
          for v_sibling in
            select id
              from fleet.survey_audit
             where survey_cycle_id = v_cycle_id
               and obligation_kind = 'annual'
               and is_active is true
               and id <> v_sl.survey_audit_id
               and (
                 (v_sa.certificate_id is not null and certificate_id = v_sa.certificate_id)
                 or (v_sa.certificate_id is null and v_sa.certificate_type_code is not null and certificate_type_code = v_sa.certificate_type_code)
               )
             order by id
               for update
          loop
            update fleet.survey_audit
               set satisfied_by_survey_audit_id = v_sl.survey_audit_id,
                   cycle_anniversary_index = least(coalesce(cycle_anniversary_index, 2) + 1, 4)::smallint,
                   updated_by = private.uid()
             where id = v_sibling.id;

            perform private.record_survey_schedule_event(
              v_job.ship_id, 'obligation_waived_by_intermediate', v_cycle_id, v_sibling.id, v_hssc_ref,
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
          'completed_for_cycle', v_completed_for_cycle,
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
    elsif v_sl.execution_status = 'postponed' then
      -- V6: Extension must already be granted via api.survey_extension_grant (enforced by Gate 7g); never write unvalidated dates here.
      if v_sa.extension_until is null or v_sa.extension_basis is null then
        raise exception 'postponement_extension_required: grant extension via api.survey_extension_grant before release'
          using errcode = '22023';
      end if;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.emit_event(
        'fleet.survey_audit.postponed', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Postponed to %s (%s) confirmed by released report rev %s', v_sa.extension_until, v_sa.extension_basis, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'extension_until', v_sa.extension_until, 'extension_basis', v_sa.extension_basis)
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

CREATE OR REPLACE FUNCTION report_completeness_issues(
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
  v_wf core.report_workflow_type;
  v_ship fleet.ship;
  v_issues jsonb := '[]'::jsonb;
  v_cnt integer;
  v_req record;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id;
  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  -- 1. Attendance check
  if v_wf.requires_attendance then
    select count(*)::int into v_cnt
      from survey.attendance_record a
     where a.job_id = v_job.id;
    if v_cnt = 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'attendance_required',
        'message', 'At least one attendance record is required before submission.'
      ));
    end if;
  end if;

  -- 2. Survey line execution status check
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'survey_line_status_missing',
      'count', v_cnt,
      'message', format('%s survey line(s) are missing an execution status.', v_cnt)
    ));
  end if;

  -- 3. Statutory completed survey lines require at least one certificate action
  if v_wf.code = 'statutory' then
    select count(*)::int into v_cnt
      from survey.survey_line sl
      join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
     where sl.job_id = v_job.id
       and sac.is_statutory is true
       and sl.execution_status = 'completed';
    if v_cnt > 0 and not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'statutory_certificate_action_required',
        'message', 'Completed statutory survey lines require at least one certificate action.'
      ));
    end if;
  end if;

  -- 4. Finding lines completeness (type, subject, body, and severity for non-conformities/deficiencies)
  select count(*)::int into v_cnt
    from survey.finding_line fl
   where fl.job_id = v_job.id
     and (
       fl.finding_type is null
       or nullif(btrim(coalesce(fl.subject, '')), '') is null
       or nullif(btrim(coalesce(fl.body, '')), '') is null
       or (fl.finding_type in ('N', 'D') and fl.severity is null)
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'finding_incomplete',
      'count', v_cnt,
      'message', format('%s finding line(s) are missing required type, subject, body, or severity.', v_cnt)
    ));
  end if;

  -- 5. MC testing requires a certificate line
  if v_wf.code = 'mc_testing' then
    if not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'product_certificate_required',
        'message', 'M&C testing reports require at least one product certificate line.'
      ));
    end if;
  end if;

  -- 6. Conditional required clean documents (e.g. ESP thickness measurement report, PAC approval letter)
  for v_req in
    select r.id, r.doc_type, r.description
      from core.report_document_requirement r
     where r.workflow_type_code = v_wf.code
       and r.is_active is true
       and (r.vessel_type_mms is null or r.vessel_type_mms = v_ship.type_mms)
       and (
         r.survey_audit_type_code is null
         or exists (
           select 1
             from survey.survey_line sl
             join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
            where sl.job_id = v_job.id
              and sac.survey_audit_type_code = r.survey_audit_type_code
         )
       )
  loop
    if not exists (
      select 1
        from core.document d
        join core.document_version dv on dv.document_id = d.id
       where d.entity_type in ('survey_job', 'job_report')
         and d.entity_id in (v_job.id, v_report.id)
         and d.doc_type = v_req.doc_type
         and d.status = 'active'
         and dv.scan_status = 'clean'
    ) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'required_document_missing',
        'docType', v_req.doc_type,
        'message', format('Clean required document missing: %s (%s).', v_req.description, v_req.doc_type)
      ));
    end if;
  end loop;

  -- 7. ADR-0040: Checklist completeness gates (data-driven via core.checklist_result)
  -- 7a. Mandatory applicable before_approval entries still unexamined on COMPLETED survey lines (F16: postponed/partial exempt)
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'before_approval'
     and coalesce(sl.execution_status::text, 'completed') = 'completed'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_mandatory_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory applicable checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  -- 7a-partial. Partial (part-held) survey lines with an initialized checklist must examine at least 1 applicable item (F16)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'partial'
     and exists (
       select 1 from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
         join core.checklist_result cr on cr.code = ce.result
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
          and cr.outcome <> 'not_examined'
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_partial_none_examined',
      'count', v_cnt,
      'message', format('%s partial survey line(s) have no examined checklist items.', v_cnt)
    ));
  end if;

  -- 7b. Split remark vs N/A justification gates (F17) on non-postponed lines
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.requires_remark is true
     and cr.outcome = 'not_applicable'
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_na_reason_required',
      'count', v_cnt,
      'message', format('%s not-applicable checklist item(s) require an N/A justification.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.requires_remark is true
     and cr.outcome <> 'not_applicable'
     and nullif(btrim(coalesce(ce.remark, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_remark_required',
      'count', v_cnt,
      'message', format('%s checklist item(s) require a remark.', v_cnt)
    ));
  end if;

  -- 7c. Deficient entries requiring a linked finding/condition
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_finding_required',
      'count', v_cnt,
      'message', format('%s deficient checklist item(s) require a linked finding or condition.', v_cnt)
    ));
  end if;

  -- 7d. Required particulars missing on answered applicable checklist entries
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_required',
      'count', v_cnt,
      'message', format('%s required checklist measurement/particular field(s) are empty.', v_cnt)
    ));
  end if;

  -- 7d-range. Out-of-range numeric particulars require an explanatory remark or linked finding (F18)
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.data_type in ('integer', 'decimal')
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
     and btrim(cep.attr_result) ~ '^-?[0-9]+(\.[0-9]+)?$'
     and (
       (cep.min_value is not null and btrim(cep.attr_result)::numeric < cep.min_value)
       or (cep.max_value is not null and btrim(cep.attr_result)::numeric > cep.max_value)
     )
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_out_of_range_remark_required',
      'count', v_cnt,
      'message', format('%s out-of-range checklist measurement(s) require a remark or linked finding.', v_cnt)
    ));
  end if;

  -- 7e. Completed periodical survey lines that have an active published checklist template but no initialized checklist entries
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sl.survey_catalog_id is not null
     and exists (
       select 1
         from core.report_template rt
         join core.checklist_template_version v
           on v.report_template_code = rt.code
          and v.status = 'published'
          and (v.effective_from is null or v.effective_from <= current_date)
        where rt.survey_catalog_id = sl.survey_catalog_id
          and rt.is_active is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_not_initialized',
      'count', v_cnt,
      'message', format('%s completed periodical survey line(s) have a published checklist template but no initialized checklist.', v_cnt)
    ));
  end if;

  -- 7f. Advance periodical survey amended anniversary date must be within [completed_date, completed_date + 3 months] (SOLAS I/14(h), V21)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sl.amended_anniversary_date is not null
     and (
       sl.amended_anniversary_date < coalesce(sl.completed_date, v_report.last_attendance_date, current_date)
       or sl.amended_anniversary_date > (coalesce(sl.completed_date, v_report.last_attendance_date, current_date) + interval '3 months')::date
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'advance_anniversary_out_of_range',
      'count', v_cnt,
      'message', format('%s advance periodical survey line(s) have an amended anniversary date outside the SOLAS I/14(h) 3-month limit after completion.', v_cnt)
    ));
  end if;

  -- 7g. Postponed survey lines must have an approved extension granted via api.survey_extension_grant (V6)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'postponed'
     and (sa.extension_until is null or sa.extension_basis is null);
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'postponement_extension_required',
      'count', v_cnt,
      'message', format('%s postponed survey line(s) lack an approved extension/postponement record.', v_cnt)
    ));
  end if;

  -- 7h. Overdue statutory completion without extension requires a certificate line on the report (SOLAS I/14(i), Option B, V12)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join core.survey_audit_catalog sac on sac.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sac.is_statutory is true
     and coalesce(sa.extension_until, sa.window_to, sa.due_date) is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > coalesce(sa.extension_until, sa.window_to, sa.due_date)
     and not exists (
       select 1
         from survey.certificate_line cl
        where cl.job_id = v_job.id
          and cl.line_status = 'active'
          and cl.action_code in ('I', 'RI', 'EN')
          and (
            (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
            or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
          )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'overdue_statutory_certificate_action_required',
      'count', v_cnt,
      'message', format('%s overdue statutory survey line(s) require a certificate endorsement or re-issue line on the report (SOLAS I/14(i)).', v_cnt)
    ));
  end if;

  -- 7i. Renewal certificate line expiry must match calculated SOLAS I/14(b) expiry unless I/14(g) dispensation is flagged (V14)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join fleet.survey_cycle sc on sc.id = sa.survey_cycle_id
    join survey.certificate_line cl
      on cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.action_code in ('I', 'RI')
     and (
       (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
       or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
     )
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and coalesce(sl.dispensation_i_14_g, false) is false
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and cl.expiry_date is not null
     and cl.expiry_date <> (
       case
         when coalesce(sl.completed_date, v_report.last_attendance_date, current_date) < (sc.cycle_expiry_date - interval '3 months')::date
           then (coalesce(sl.completed_date, v_report.last_attendance_date, current_date) + interval '5 years')::date
         else (sc.cycle_expiry_date + interval '5 years')::date
       end
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_certificate_expiry_mismatch',
      'count', v_cnt,
      'message', format('%s renewal certificate line(s) have an expiry date that disagrees with the calculated SOLAS I/14(b) expiry.', v_cnt)
    ));
  end if;

  -- 7j. Renewal survey completion must be within 15 months of commencement (IACS UR Z7, V15)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and sa.commenced_date is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > (sa.commenced_date + interval '15 months')::date;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_exceeds_15_month_commencement',
      'count', v_cnt,
      'message', format('%s renewal survey line(s) exceed the 15-month maximum completion period from commencement.', v_cnt)
    ));
  end if;

  return v_issues;
end;
$$;

DROP FUNCTION IF EXISTS survey_window(uuid, text, smallint, date, integer);

CREATE OR REPLACE FUNCTION survey_window(
    p_cycle_id uuid,
    p_obligation_kind text,
    p_anniversary_index smallint DEFAULT NULL,
    p_last_completed_date date DEFAULT NULL,
    p_catalog_id integer DEFAULT NULL
)
RETURNS TABLE(due_date date, window_from date, window_to date, earliest_commencement date)
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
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
      -- SOLAS I/14(b): within 3 months before expiry; early commencement allowed from 4th annual window (IACS UR Z7)
      v_anniv4 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 1);
      v_due := v_cycle.cycle_expiry_date;
      v_from := (v_cycle.cycle_expiry_date - interval '3 months')::date;
      v_to := v_cycle.cycle_expiry_date;
      v_earliest := (v_anniv4 - interval '3 months')::date;
      return query select v_due, v_from, v_to, v_earliest;
      return;

    elsif v_rule = 'bottom_36m' then
      -- SOLAS I/10(a)(v) / IACS UR Z7: 2 in 5 years, max 36 months between inspections
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '36 months')::date
        else v_anniv3
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_from := (v_due - interval '3 months')::date;
      v_to := v_due;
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

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE core.flag ADD CONSTRAINT flag_is_hssc_not_null NOT NULL is_hssc NOT VALID;

ALTER TABLE core.flag VALIDATE CONSTRAINT flag_is_hssc_not_null;

ALTER TABLE flag ALTER COLUMN is_hssc SET DEFAULT false;

ALTER TABLE survey_audit_catalog
ADD COLUMN window_rule text CONSTRAINT survey_audit_catalog_window_rule_check CHECK (window_rule IS NULL OR (window_rule IN ('each_anniversary'::text, 'second_or_third_anniversary'::text, 'renewal_3m'::text, 'bottom_36m'::text, 'audit_2nd_3rd'::text, 'interval_from_last'::text)));

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER TABLE survey_audit ADD COLUMN completed_for_cycle boolean DEFAULT false NOT NULL;

ALTER TABLE survey_audit ALTER COLUMN last_held_date DROP NOT NULL;

ALTER TABLE survey_audit DROP CONSTRAINT survey_audit_extension_basis_ck;

ALTER TABLE fleet.survey_audit
ADD CONSTRAINT survey_audit_extension_basis_ck CHECK (extension_basis IS NULL OR (extension_basis IN ('solas_i_14_e'::text, 'solas_i_14_f'::text, 'class_postponement'::text, 'iacs_ur_z21'::text, 'force_majeure_class'::text))) NOT VALID;

ALTER TABLE fleet.survey_audit VALIDATE CONSTRAINT survey_audit_extension_basis_ck;

ALTER TABLE survey_cycle ADD COLUMN is_provisional boolean DEFAULT false NOT NULL;

ALTER TABLE survey_schedule_event DROP CONSTRAINT survey_schedule_event_type_ck;

ALTER TABLE fleet.survey_schedule_event
ADD CONSTRAINT survey_schedule_event_type_ck CHECK (event_type IN ('credited'::text, 'partial_credited'::text, 'renewal_commenced'::text, 'cycle_created'::text, 'cycle_rebased'::text, 'anniversary_amended'::text, 'extension_granted'::text, 'postponement_granted'::text, 'became_overdue'::text, 'overdue_cleared'::text, 'obligation_waived_by_intermediate'::text, 'manual_correction'::text, 'window_recomputed'::text, 'completed_overdue'::text, 'harmonisation_broken'::text)) NOT VALID;

ALTER TABLE fleet.survey_schedule_event VALIDATE CONSTRAINT survey_schedule_event_type_ck;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE survey_line ADD COLUMN dispensation_i_14_g boolean DEFAULT false NOT NULL;

ALTER TABLE survey_line DROP CONSTRAINT survey_line_advance_mode_ck;

ALTER TABLE survey.survey_line
ADD CONSTRAINT survey_line_advance_mode_ck CHECK (advance_mode IS NULL OR (advance_mode IN ('keep_expiry_add_surveys'::text, 'amend_expiry'::text))) NOT VALID;

ALTER TABLE survey.survey_line VALIDATE CONSTRAINT survey_line_advance_mode_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) TO PUBLIC;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_postponement_date date, p_schedule_status text, p_anniversary_index smallint) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text) FROM int_surveyor;

DROP FUNCTION IF EXISTS survey_extension_grant(uuid, date, text, uuid, text);

DROP FUNCTION IF EXISTS ship_survey_audit_create(uuid, date, text, uuid, integer, text, date, text, smallint);

DROP FUNCTION IF EXISTS job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, boolean, boolean, date, text, date, text);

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
    p_advance_mode text DEFAULT NULL,
    p_dispensation_i_14_g boolean DEFAULT false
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

  if v_adv_mode is not null and v_adv_mode not in ('keep_expiry_add_surveys', 'amend_expiry') then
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
      is_advance_survey, advance_mode, amended_anniversary_date, advance_reason, dispensation_i_14_g,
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
      coalesce(p_dispensation_i_14_g, false),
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
           dispensation_i_14_g = coalesce(p_dispensation_i_14_g, dispensation_i_14_g),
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
    p_last_held_date date DEFAULT NULL,
    p_place_held text DEFAULT 'Newbuilding',
    p_certificate_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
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
  v_place text := left(coalesce(nullif(btrim(p_place_held), ''), 'Newbuilding'), 50);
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

  -- V17: Validate p_anniversary_index range per obligation kind
  if p_anniversary_index is not null then
    if v_obligation_kind = 'annual' and p_anniversary_index not between 1 and 4 then
      raise exception 'invalid_anniversary_index: annual must be between 1 and 4' using errcode = '22023';
    elsif v_obligation_kind in ('intermediate', 'audit_intermediate') and p_anniversary_index not between 2 and 3 then
      raise exception 'invalid_anniversary_index: intermediate must be 2 or 3' using errcode = '22023';
    elsif v_obligation_kind in ('renewal', 'audit_renewal') and p_anniversary_index <> 5 then
      raise exception 'invalid_anniversary_index: renewal must be 5' using errcode = '22023';
    elsif p_anniversary_index not between 1 and 5 then
      raise exception 'invalid_anniversary_index: must be between 1 and 5' using errcode = '22023';
    end if;
  end if;

  v_anniv_idx := coalesce(
    p_anniversary_index,
    case
      when v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then 1::smallint
      when v_obligation_kind in ('intermediate', 'audit_intermediate') or v_cat.window_rule = 'second_or_third_anniversary' then 3::smallint
      when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
      else null
    end
  );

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
    if coalesce(v_win.window_to, v_win.due_date) is not null
       and current_date > coalesce(v_win.window_to, v_win.due_date) then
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

CREATE OR REPLACE FUNCTION survey_extension_grant(
    p_survey_audit_id uuid,
    p_extension_until date,
    p_extension_basis text,
    p_authorisation_document_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL,
    p_force_majeure_override boolean DEFAULT false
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
  v_cycle fleet.survey_cycle;
  v_doc core.document;
  v_latest_scan text;
  v_basis text := nullif(btrim(p_extension_basis), '');
  v_reason text := nullif(btrim(p_reason), '');
  v_base_end date;
  v_max_until date;
  v_legal_label text;
  v_before jsonb;
begin
  -- V8: Dedicated extension authority restricted to HO Manager / Compliance (MTS)
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_extension.grant');

  if p_extension_until is null then
    raise exception 'extension_until_required' using errcode = '22023';
  end if;
  if v_basis is null or v_basis not in ('solas_i_14_e', 'solas_i_14_f', 'class_postponement', 'iacs_ur_z21', 'force_majeure_class') then
    raise exception 'invalid_extension_basis' using errcode = '22023';
  end if;

  select * into v_sa from fleet.survey_audit where id = p_survey_audit_id for update;
  if not found then
    raise exception 'survey_audit_not_found' using errcode = 'P0002';
  end if;
  if v_sa.is_active is not true or v_sa.completed_for_cycle is true then
    raise exception 'survey_obligation_not_open' using errcode = '22023';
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
  if v_sa.survey_cycle_id is not null then
    select * into v_cycle from fleet.survey_cycle where id = v_sa.survey_cycle_id;
  end if;

  -- V7: Map extension bases strictly to SOLAS I/14(e)/(f), IACS UR Z21 (tailshaft), and MMS Rules Pt.1 Ch.3
  if v_basis in ('solas_i_14_e', 'solas_i_14_f') then
    if coalesce(v_sa.obligation_kind, '') not in ('renewal', 'audit_renewal') then
      raise exception 'solas_extension_renewal_only: % applies only to renewal/certificate validity', v_basis
        using errcode = '22023';
    end if;
    v_base_end := coalesce(v_cycle.cycle_expiry_date, v_sa.window_to, v_sa.due_date, current_date);
    if v_basis = 'solas_i_14_f' then
      v_max_until := (v_base_end + interval '1 month')::date;
      v_legal_label := 'SOLAS I/14(f)';
    else
      v_max_until := (v_base_end + interval '3 months')::date;
      v_legal_label := 'SOLAS I/14(e)';
    end if;
  elsif v_basis = 'iacs_ur_z21' then
    if coalesce(v_sa.obligation_kind, '') <> 'tailshaft' then
      raise exception 'iacs_ur_z21_tailshaft_only: IACS UR Z21 applies only to tailshaft/screwshaft surveys'
        using errcode = '22023';
    end if;
    v_base_end := coalesce(v_sa.window_to, v_sa.due_date, current_date);
    -- IACS UR Z21: 3 months standard, up to 12 months with documented oil-lubricated / condition monitoring evidence
    v_max_until := case
      when p_authorisation_document_id is not null then (v_base_end + interval '12 months')::date
      else (v_base_end + interval '3 months')::date
    end;
    v_legal_label := 'IACS UR Z21';
  else
    -- Class postponement (MMS Rules Pt.1 Ch.3): 3-month cap, with HO Compliance / MTS force majeure override
    if coalesce(v_cat.is_statutory, false) is true then
      raise exception 'class_postponement_not_allowed_for_statutory' using errcode = '22023';
    end if;
    v_base_end := coalesce(v_sa.window_to, v_sa.due_date, current_date);
    v_max_until := (v_base_end + interval '3 months')::date;
    if p_force_majeure_override is true or v_basis = 'force_majeure_class' then
      v_basis := 'force_majeure_class';
      if p_authorisation_document_id is null then
        raise exception 'force_majeure_evidence_document_required' using errcode = '22023';
      end if;
      if v_reason is null then
        raise exception 'force_majeure_reason_required' using errcode = '22023';
      end if;
      v_max_until := null; -- Case-by-case HO Compliance / MTS bypass with documented force majeure evidence
      v_legal_label := 'MMS Rules Pt.1 Ch.3 (Force Majeure Bypass)';
    else
      v_legal_label := 'MMS Rules Pt.1 Ch.3';
    end if;
  end if;

  if p_extension_until <= v_base_end then
    raise exception 'extension_until_must_exceed_window_end' using errcode = '22023';
  end if;

  if v_max_until is not null and p_extension_until > v_max_until then
    raise exception 'extension_exceeds_regulatory_cap: max allowed for % is %', v_legal_label, v_max_until
      using errcode = '22023';
  end if;

  -- Statutory extensions require an Administration authorisation document
  if (v_basis in ('solas_i_14_e', 'solas_i_14_f') or coalesce(v_cat.is_statutory, false) is true)
     and p_authorisation_document_id is null then
    raise exception 'extension_authorisation_document_required' using errcode = '22023';
  end if;

  -- V8: Verify authorisation/evidence document is active, linked to this ship or survey_audit, and clean-scanned
  if p_authorisation_document_id is not null then
    select * into v_doc from core.document where id = p_authorisation_document_id;
    if not found then
      raise exception 'authorisation_document_not_found' using errcode = 'P0002';
    end if;
    if v_doc.status <> 'active' then
      raise exception 'authorisation_document_not_active' using errcode = '22023';
    end if;
    if not (
      (v_doc.entity_type = 'ship' and v_doc.entity_id = v_sa.ship_id)
      or (v_doc.entity_type = 'survey_audit' and v_doc.entity_id = v_sa.id)
    ) then
      raise exception 'authorisation_document_entity_mismatch' using errcode = '22023';
    end if;
    select dv.scan_status into v_latest_scan
      from core.document_version dv
     where dv.document_id = v_doc.id
     order by dv.revision_no desc
     limit 1;
    if v_latest_scan is not null and v_latest_scan <> 'clean' then
      raise exception 'authorisation_document_not_clean' using errcode = '22023';
    end if;
  end if;

  v_before := jsonb_build_object(
    'extension_until', v_sa.extension_until,
    'extension_basis', v_sa.extension_basis,
    'extension_document_id', v_sa.extension_document_id,
    'postponement_date', v_sa.postponement_date
  );

  perform private.set_change_context(coalesce(v_reason, format('Granted %s extension', v_legal_label)));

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
        'force_majeure_override', (v_basis = 'force_majeure_class'),
        'reason', v_reason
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
      'authorisation_document_id', p_authorisation_document_id,
      'force_majeure_override', (v_basis = 'force_majeure_class')
    )
  );

  return jsonb_build_object(
    'surveyAuditId', v_sa.id,
    'extensionUntil', p_extension_until,
    'extensionBasis', v_basis,
    'legalBasis', v_legal_label,
    'maxAllowedUntil', v_max_until,
    'forceMajeureOverride', (v_basis = 'force_majeure_class')
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text, p_dispensation_i_14_g boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_schedule_status text, p_anniversary_index smallint) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text, p_force_majeure_override boolean) FROM PUBLIC;

DROP VIEW IF EXISTS ship_survey_audits RESTRICT;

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
    sa.completed_for_cycle,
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
            WHEN sa.completed_for_cycle IS TRUE THEN 'completed'::text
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

DROP VIEW IF EXISTS ship_survey_cycles RESTRICT;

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
    is_provisional,
    supersedes_id,
    basis_note,
    created_at,
    updated_at
   FROM fleet.survey_cycle sc;

DROP VIEW IF EXISTS survey_overdue_worklist RESTRICT;

DROP VIEW IF EXISTS survey_schedule RESTRICT;

CREATE OR REPLACE VIEW survey_schedule WITH (security_invoker=true) AS
 SELECT sa.id,
    sa.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.flag_code,
    COALESCE(fl.is_hssc, false) AS flag_is_hssc,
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
    COALESCE(sc.is_provisional, false) AS cycle_is_provisional,
    sa.obligation_kind,
    sa.cycle_anniversary_index,
    sa.description,
    sa.last_held_date,
    sa.place_held,
    sa.completed_for_cycle,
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
            WHEN sa.completed_for_cycle IS TRUE THEN 'completed'::text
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
            WHEN sa.is_active IS TRUE AND sa.completed_for_cycle IS NOT TRUE AND sa.satisfied_by_survey_audit_id IS NULL AND COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'invalid_overdue'::text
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
  v_unaligned_cnt int := 0;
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
  if coalesce(v_flag.is_hssc, false) is not true then
    raise exception 'flag_not_hssc: flag % has not implemented the HSSC scheme', v_ship.flag_code
      using errcode = '22023';
  end if;

  -- V4: Refuse to silently move windows for certificates whose actual expiry_date is not yet aligned
  select count(distinct c.id)::int into v_unaligned_cnt
    from fleet.certificate c
   where c.ship_id = p_ship_id
     and c.is_active is true
     and c.status = 'V'
     and c.internal_category = 'ST'
     and coalesce(c.cert_code, '') not in ('DOC', 'SMC', 'ISSC', 'MLC', 'ISMC', 'ISPSC', 'MLCC')
     and c.expiry_date is distinct from p_target_expiry_date;

  if v_unaligned_cnt > 0 then
    raise exception 'certificate_not_harmonised: % statutory survey(s) belong to certificates whose expiry_date does not match %; issue/shorten certificates first',
      v_unaligned_cnt, p_target_expiry_date
      using errcode = '22023';
  end if;

  v_start := (p_target_expiry_date - interval '5 years')::date;
  v_anniv_m := extract(month from p_target_expiry_date)::smallint;
  v_anniv_d := extract(day from p_target_expiry_date)::smallint;

  perform private.set_change_context(coalesce(nullif(btrim(p_basis_note), ''), 'HSSC survey cycle harmonisation'));

  update fleet.survey_cycle
     set status = 'superseded',
         updated_by = private.uid()
   where ship_id = p_ship_id
     and status = 'active'
     and cycle_kind in ('hssc', 'certificate')
     and (certificate_id is null or certificate_id in (
       select c.id from fleet.certificate c
        where c.ship_id = p_ship_id and c.is_active is true and c.expiry_date = p_target_expiry_date
     ));

  insert into fleet.survey_cycle (
    ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status, is_provisional, basis_note,
    created_by, updated_by
  ) values (
    p_ship_id, 'hssc', v_anniv_m, v_anniv_d,
    v_start, p_target_expiry_date, 'active', false,
    coalesce(nullif(btrim(p_basis_note), ''), 'Harmonised under IMO Res. A.1207(34)'),
    private.uid(), private.uid()
  ) returning id into v_hssc_cycle_id;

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
             is_provisional = false,
             basis_note = 'Harmonised with HSSC cycle',
             updated_by = private.uid()
       where id = v_class_cycle_id;
    else
      insert into fleet.survey_cycle (
        ship_id, cycle_kind, anniversary_month, anniversary_day,
        cycle_start_date, cycle_expiry_date, harmonised_with_id, status, is_provisional, basis_note,
        created_by, updated_by
      ) values (
        p_ship_id, 'class', v_anniv_m, v_anniv_d,
        v_start, p_target_expiry_date, v_hssc_cycle_id, 'active', false, 'Harmonised with HSSC cycle',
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
  v_target_m smallint;
  v_target_d smallint;
  v_target_y int;
  v_items jsonb;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, false) is not true then
    return jsonb_build_object(
      'eligible', false,
      'reason', 'flag_not_hssc',
      'shipId', p_ship_id,
      'flagCode', v_ship.flag_code,
      'flagName', v_flag.fullname,
      'items', '[]'::jsonb
    );
  end if;

  select coalesce(
    p_target_expiry_date,
    min(c.expiry_date) filter (where c.is_active is true and c.expiry_date is not null and c.expiry_date >= current_date),
    (current_date + interval '5 years')::date
  )
    into v_target_expiry
    from fleet.certificate c
   where c.ship_id = p_ship_id;

  v_target_m := extract(month from v_target_expiry)::smallint;
  v_target_d := extract(day from v_target_expiry)::smallint;
  v_target_y := extract(year from v_target_expiry)::int;

  -- V4: Compute resulting proposed windows and required certificate action per obligation
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'surveyAuditId', sa.id,
      'certificateId', sa.certificate_id,
      'description', sa.description,
      'certificateTypeCode', sa.certificate_type_code,
      'obligationKind', sa.obligation_kind,
      'certificateExpiryDate', c.expiry_date,
      'currentDueDate', sa.due_date,
      'currentWindowFrom', sa.window_from,
      'currentWindowTo', sa.window_to,
      'proposedAnniversaryMonth', v_target_m,
      'proposedAnniversaryDay', v_target_d,
      'proposedCycleExpiryDate', v_target_expiry,
      'proposedDueDate', case
        when sa.obligation_kind in ('renewal', 'audit_renewal') then v_target_expiry
        when sa.obligation_kind in ('intermediate', 'periodical') and coalesce(sac.window_rule, 'second_or_third_anniversary') = 'second_or_third_anniversary'
          then private.anniversary_in_year(v_target_m, v_target_d, v_target_y - 2)
        else private.anniversary_in_year(v_target_m, v_target_d, v_target_y - (5 - least(greatest(coalesce(sa.cycle_anniversary_index, 1), 1), 4)))
      end,
      'requiredCertificateAction', case
        when c.id is null then 'link_certificate'
        when c.expiry_date = v_target_expiry then 'already_aligned'
        when c.expiry_date > v_target_expiry then 'shorten_reissue'
        else 'early_renewal_i_14_b_iii'
      end
    ) order by sa.due_date nulls last, sa.description
  ), '[]'::jsonb)
    into v_items
    from fleet.survey_audit sa
    left join fleet.certificate c on c.id = sa.certificate_id
    left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
   where sa.ship_id = p_ship_id
     and sa.is_active is true;

  return jsonb_build_object(
    'eligible', true,
    'shipId', p_ship_id,
    'flagCode', v_ship.flag_code,
    'flagIsHssc', true,
    'targetExpiryDate', v_target_expiry,
    'targetAnniversaryMonth', v_target_m,
    'targetAnniversaryDay', v_target_d,
    'items', v_items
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

  select coalesce(f.is_hssc, false), coalesce(f.amend_expiry_on_advance, false)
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
          'Requested %s day(s) before window (%s); completing in advance requires amending the anniversary date under SOLAS I/14(h)(i)-(ii)%s (expiry may remain unchanged with additional surveys per I/14(h)(iii)).',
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

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text, p_dispensation_i_14_g boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text, p_dispensation_i_14_g boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text, p_dispensation_i_14_g boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_postponement_date date, p_credit_periodical boolean, p_is_advance_survey boolean, p_amended_anniversary_date date, p_advance_reason text, p_completed_date date, p_advance_mode text, p_dispensation_i_14_g boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_schedule_status text, p_anniversary_index smallint) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_schedule_status text, p_anniversary_index smallint) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_schedule_status text, p_anniversary_index smallint) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_survey_audit_create(p_ship_id uuid, p_last_held_date date, p_place_held text, p_certificate_id uuid, p_survey_catalog_id integer, p_description text, p_schedule_status text, p_anniversary_index smallint) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text, p_force_majeure_override boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION survey_extension_grant(p_survey_audit_id uuid, p_extension_until date, p_extension_basis text, p_authorisation_document_id uuid, p_reason text, p_force_majeure_override boolean) TO int_manager;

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

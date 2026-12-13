-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_checklist_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
  end if;

  if v_report.status <> 'draft' then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not v_is_participant then
    raise exception 'insufficient_privilege: only attending lead or non-monitor participant may record checklist results'
      using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_insert_entry_with_particulars(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_job_checklist_id uuid,
    p_survey_audit_id uuid,
    p_item_id integer,
    p_ship_breakdown_node_id uuid,
    p_sec_code text,
    p_sec_number text,
    p_sec_title text,
    p_item_code text,
    p_item_content text,
    p_reg_reference text,
    p_is_mandatory boolean,
    p_completion_stage text,
    p_sort_order integer,
    p_is_applicable boolean,
    p_applicable_reason text,
    p_last_cycle_close_at timestamptz DEFAULT NULL,
    p_allow_carry_forward boolean DEFAULT false
)
RETURNS TABLE(entry_id bigint, particulars_created integer)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_prior record;
  v_has_prior boolean := false;
  v_entry_id bigint;
  v_part_count integer := 0;
  v_result text;
  v_outcome text;
begin
  if p_allow_carry_forward is true and p_survey_audit_id is not null then
    -- F1 + F25: Carry over ONLY from same-cycle released PARTIAL attendance, matching item_code (or item_id fallback)
    select
      pce.id as prior_entry_id,
      pce.result,
      pcr.outcome as result_outcome,
      pce.remark,
      pce.not_applicable_reason,
      coalesce(pce.completed_by, pce.report_by) as completed_by,
      coalesce(pce.completed_at, pce.report_at) as completed_at,
      coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
    into v_prior
    from survey.checklist_entry pce
    join survey.survey_line psl on psl.id = pce.survey_line_id
    join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
    join core.checklist_result pcr on pcr.code = pce.result
    where psl.survey_audit_id = p_survey_audit_id
      and pce.job_id <> p_job_id
      and psl.execution_status = 'partial'
      and pjr.released_at > coalesce(p_last_cycle_close_at, '-infinity'::timestamptz)
      and (
        (p_item_code is not null and pce.item_code = p_item_code)
        or pce.item_id = p_item_id
      )
      and pce.ship_breakdown_node_id is not distinct from p_ship_breakdown_node_id
      and pcr.outcome in ('satisfactory', 'not_applicable')
    order by pjr.released_at desc nulls last, pce.id desc
    limit 1;
    v_has_prior := found;
  end if;

  if v_has_prior then
    v_result := v_prior.result;
    v_outcome := v_prior.result_outcome;
  elsif coalesce(p_is_applicable, true) then
    v_result := 'N';
    v_outcome := 'not_examined';
  else
    v_result := 'NA';
    v_outcome := 'not_applicable';
  end if;

  insert into survey.checklist_entry (
    job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
    is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
    reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
    result, result_outcome, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
    report_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, p_job_checklist_id, p_survey_audit_id, p_item_id, p_ship_breakdown_node_id,
    false, p_sec_code, p_sec_number, p_sec_title, p_item_code, p_item_content,
    p_reg_reference, p_is_mandatory, coalesce(p_completion_stage, 'before_approval'), p_sort_order,
    coalesce(p_is_applicable, true), p_applicable_reason,
    v_result, v_outcome,
    case when v_has_prior then v_prior.remark else null end,
    case when v_has_prior then v_prior.not_applicable_reason else null end,
    case when v_has_prior then v_prior.completed_by else null end,
    case when v_has_prior then v_prior.completed_at else null end,
    case when v_has_prior then v_prior.carried_from_job_id else null end,
    private.uid(), private.uid()
  )
  on conflict do nothing
  returning id into v_entry_id;

  if v_entry_id is not null then
    insert into survey.checklist_entry_particular (
      checklist_entry_id, source_particular_id, ship_breakdown_node_id,
      attr_key, attr_title, data_type, unit, selection_options,
      min_value, max_value, is_required, sort_order, attr_result, updated_by
    )
    select
      v_entry_id, p.id, p_ship_breakdown_node_id,
      p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
      p.min_value, p.max_value, p.is_required, p.sort_order,
      case
        when v_has_prior then (
          select pp.attr_result from survey.checklist_entry_particular pp
           where pp.checklist_entry_id = v_prior.prior_entry_id
             and pp.attr_key = p.attr_key
           limit 1
        )
        when p.is_required is true then null
        else p.default_value
      end,
      private.uid()
    from core.checklist_item_particular p
    where p.checklist_item_id = p_item_id
    order by p.sort_order, p.id;
    get diagnostics v_part_count = row_count;
  end if;

  return query select v_entry_id, v_part_count;
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_apply_metadata(
    p_user_id uuid,
    p_display_name text DEFAULT NULL,
    p_email text DEFAULT NULL,
    p_entra_manager_oid uuid DEFAULT NULL,
    p_auto_sync_intra_unit_manager boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_manager_id uuid;
  v_profile_updated boolean := false;
  v_manager_updated boolean := false;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := nullif(btrim(coalesce(p_display_name, '')), '');
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select * into v_user
    from iam.app_user
   where id = p_user_id
     and kind = 'internal'
     and status in ('active', 'invited');

  if not found then
    return jsonb_build_object('profile_updated', false, 'manager_updated', false);
  end if;

  if (v_name is not null and v_name is distinct from v_user.display_name)
     or (v_email is not null and v_email is distinct from v_user.email) then
    update iam.app_user
       set display_name = coalesce(v_name, display_name),
           email = coalesce(v_email, email)
     where id = p_user_id;
    v_profile_updated := true;
  end if;

  if coalesce(p_auto_sync_intra_unit_manager, false)
     and p_entra_manager_oid is not null
     and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status in ('active', 'invited')
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> p_user_id
     limit 1;

    if v_manager_id is not null then
      update iam.staff_position
         set line_manager_id = v_manager_id
       where user_id = p_user_id
         and valid @> now()
         and line_manager_id is distinct from v_manager_id;
      if found then
        v_manager_updated := true;
        perform private.audit_event(
          'org.unit.changed', 'success', 'staff_position', p_user_id, null,
          'Entra delta sync: updated intra-unit reporting manager',
          jsonb_build_object('line_manager_id', v_manager_id, 'entra_manager_oid', p_entra_manager_oid)
        );
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'profile_updated', v_profile_updated,
    'manager_updated', v_manager_updated
  );
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_cursor_get(
    p_tenant_id uuid,
    p_sync_kind text DEFAULT 'users_delta'
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_link text;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select delta_link into v_link
    from audit_trail.entra_sync_cursor
   where tenant_id = p_tenant_id
     and sync_kind = coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta');
  return v_link;
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_cursor_set(
    p_tenant_id uuid,
    p_sync_kind text,
    p_delta_link text,
    p_run_id bigint DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.entra_sync_cursor (tenant_id, sync_kind, delta_link, updated_at, last_run_id)
  values (
    p_tenant_id,
    coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta'),
    p_delta_link,
    clock_timestamp(),
    p_run_id
  )
  on conflict (tenant_id, sync_kind)
  do update set delta_link = excluded.delta_link,
                updated_at = excluded.updated_at,
                last_run_id = coalesce(excluded.last_run_id, audit_trail.entra_sync_cursor.last_run_id);
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_seed_staff(
    p_tenant_id uuid,
    p_object_id uuid,
    p_email text,
    p_display_name text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := coalesce(nullif(btrim(coalesce(p_display_name, '')), ''), v_email, p_object_id::text);
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select id into v_user_id
    from iam.app_user
   where kind = 'internal'
     and entra_tenant_id = p_tenant_id
     and entra_object_id = p_object_id
   limit 1;

  if v_user_id is null then
    insert into iam.app_user (
      kind, status, entra_tenant_id, entra_object_id, email, display_name
    )
    values (
      'internal', 'active', p_tenant_id, p_object_id, v_email, v_name
    )
    returning id into v_user_id;
  else
    update iam.app_user
       set display_name = coalesce(nullif(btrim(p_display_name), ''), display_name),
           email = coalesce(v_email, email)
     where id = v_user_id
       and status in ('active', 'invited')
       and (
         display_name is distinct from coalesce(nullif(btrim(p_display_name), ''), display_name)
         or email is distinct from coalesce(v_email, email)
       );
  end if;

  return v_user_id;
end;
$$;

CREATE OR REPLACE FUNCTION validate_condition_definition(
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text
)
RETURNS void
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_type text := btrim(coalesce(p_condition_type, ''));
  v_op text := coalesce(nullif(btrim(p_condition_operator), ''), 'eq');
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_num numeric;
  v_dt date;
begin
  if v_type not in (
    'vessel_type_iacs', 'vessel_type_mms', 'gt_gte', 'gt_lt',
    'length_gte', 'length_lt', 'keel_laid_on_or_after', 'keel_laid_before',
    'flag_code', 'notation_code', 'space_type', 'equipment_type'
  ) then
    raise exception 'invalid_condition_type: %', v_type using errcode = '22023';
  end if;

  if v_op not in ('eq', 'neq', 'in', 'not_in') then
    raise exception 'invalid_condition_operator: %', v_op using errcode = '22023';
  end if;

  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;

  if v_type in ('gt_gte', 'gt_lt', 'length_gte', 'length_lt') then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_condition_numeric_value: % requires a numeric threshold', v_type using errcode = '22023';
    end;
    if v_num < 0 then
      raise exception 'invalid_condition_numeric_value: threshold must be non-negative' using errcode = '22023';
    end if;
  elsif v_type in ('keel_laid_on_or_after', 'keel_laid_before') then
    begin
      v_dt := v_val::date;
    exception when others then
      raise exception 'invalid_condition_date_value: % requires a YYYY-MM-DD date', v_type using errcode = '22023';
    end;
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION assert_checklist_editable(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_insert_entry_with_particulars(p_job_id uuid, p_survey_line_id uuid, p_job_checklist_id uuid, p_survey_audit_id uuid, p_item_id integer, p_ship_breakdown_node_id uuid, p_sec_code text, p_sec_number text, p_sec_title text, p_item_code text, p_item_content text, p_reg_reference text, p_is_mandatory boolean, p_completion_stage text, p_sort_order integer, p_is_applicable boolean, p_applicable_reason text, p_last_cycle_close_at timestamp with time zone, p_allow_carry_forward boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_apply_metadata(p_user_id uuid, p_display_name text, p_email text, p_entra_manager_oid uuid, p_auto_sync_intra_unit_manager boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_cursor_get(p_tenant_id uuid, p_sync_kind text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_cursor_set(p_tenant_id uuid, p_sync_kind text, p_delta_link text, p_run_id bigint) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_seed_staff(p_tenant_id uuid, p_object_id uuid, p_email text, p_display_name text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_condition_definition(p_condition_type text, p_condition_operator text, p_condition_value text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION assert_template_version_draft()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver_ids uuid[] := '{}'::uuid[];
  v_ver_id uuid;
  v_status text;
begin
  if tg_table_name = 'checklist_section' then
    if tg_op in ('INSERT', 'UPDATE') and new.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, new.template_version_id);
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, old.template_version_id);
    end if;
  elsif tg_table_name in ('checklist_item', 'checklist_section_condition') then
    if tg_op in ('INSERT', 'UPDATE') and new.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = new.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = old.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  elsif tg_table_name in ('checklist_item_particular', 'checklist_item_condition') then
    if tg_op in ('INSERT', 'UPDATE') and new.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = new.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = old.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  end if;

  foreach v_ver_id in array v_ver_ids loop
    select status into v_status
      from core.checklist_template_version
     where id = v_ver_id;
    if v_status is not null and v_status <> 'draft' then
      raise exception 'checklist_template_version_immutable: cannot modify % on % version', tg_table_name, v_status
        using errcode = '42501';
    end if;
    if v_status = 'draft' and private.uid() is not null then
      update core.checklist_template_version
         set updated_by = private.uid(),
             updated_at = now()
       where id = v_ver_id;
    end if;
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION credit_ship_breakdown_items_for_job(
    p_job_id uuid
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_credit_date date;
  v_count integer := 0;
  v_rec record;
begin
  -- Prefer latest attendance date on the job, falling back to current_date
  select coalesce(max(a.attended_to)::date, current_date)
    into v_credit_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  -- ADR-0040: Credit active items whose node has a local (non-carried) checklist entry with credits_breakdown_item = true
  for v_rec in
    select
      sbsi.id,
      sbsi.interval_months,
      coalesce(max(ce.completed_at)::date, v_credit_date) as item_credit_date
      from survey.checklist_entry ce
      join core.checklist_result cr
        on cr.code = ce.result
       and cr.credits_breakdown_item is true
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.ship_breakdown_node_id = ce.ship_breakdown_node_id
       and sbsi.status = 'active'
      left join survey.survey_line sl on sl.id = ce.survey_line_id
     where ce.job_id = p_job_id
       and ce.is_applicable is true
       and ce.ship_breakdown_node_id is not null
       and ce.carried_from_job_id is null
       and (sl.survey_catalog_id is null or sl.survey_catalog_id = sbsi.survey_catalog_id)
     group by sbsi.id, sbsi.interval_months
  loop
    update fleet.ship_breakdown_survey_item
       set last_credited_date = v_rec.item_credit_date,
           last_credited_job_id = p_job_id,
           next_due_date = case
             when v_rec.interval_months is not null
               then (v_rec.item_credit_date + make_interval(months => v_rec.interval_months))::date
             else next_due_date
           end,
           postponed_to = null
     where id = v_rec.id;
    v_count := v_count + 1;
  end loop;

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION evaluate_condition_clause(
    p_ship_id uuid,
    p_type_iacs text,
    p_type_mms text,
    p_gross_tonnage numeric,
    p_keel_laid_date date,
    p_eff_flag text,
    p_eff_len numeric,
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_vals text[];
  v_cond_pass boolean := false;
begin
  v_vals := array(select upper(btrim(x)) from unnest(string_to_array(p_condition_value, ',')) as x where btrim(x) <> '');

  case p_condition_type
    when 'vessel_type_iacs' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := upper(coalesce(p_type_iacs, '')) = any (v_vals);
      else
        v_cond_pass := upper(coalesce(p_type_iacs, '')) <> all (v_vals);
      end if;
    when 'vessel_type_mms' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := upper(coalesce(p_type_mms, '')) = any (v_vals);
      else
        v_cond_pass := upper(coalesce(p_type_mms, '')) <> all (v_vals);
      end if;
    when 'flag_code' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := coalesce(p_eff_flag, '') = any (v_vals);
      else
        v_cond_pass := coalesce(p_eff_flag, '') <> all (v_vals);
      end if;
    when 'gt_gte' then
      v_cond_pass := p_gross_tonnage is null or p_gross_tonnage >= p_condition_value::numeric;
    when 'gt_lt' then
      v_cond_pass := p_gross_tonnage is null or p_gross_tonnage < p_condition_value::numeric;
    when 'length_gte' then
      v_cond_pass := p_eff_len is null or p_eff_len >= p_condition_value::numeric;
    when 'length_lt' then
      v_cond_pass := p_eff_len is null or p_eff_len < p_condition_value::numeric;
    when 'keel_laid_on_or_after' then
      v_cond_pass := p_keel_laid_date is null or p_keel_laid_date >= p_condition_value::date;
    when 'keel_laid_before' then
      v_cond_pass := p_keel_laid_date is null or p_keel_laid_date < p_condition_value::date;
    when 'notation_code' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = p_ship_id
             and scn.status = 'active'
             and upper(cn.notation_code) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = p_ship_id
             and scn.status = 'active'
             and upper(cn.notation_code) = any (v_vals)
        );
      end if;
    when 'space_type' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.space_type, '')) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.space_type, '')) = any (v_vals)
        );
      end if;
    when 'equipment_type' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
        );
      end if;
    else
      v_cond_pass := true;
  end case;

  return v_cond_pass;
end;
$$;

CREATE OR REPLACE FUNCTION evaluate_item_applicability(
    p_item_id integer,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL
)
RETURNS TABLE(is_applicable boolean, reason text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_item core.checklist_item;
  v_eff_flag text;
  v_eff_len numeric;
  v_has_sec_conditions boolean := false;
  v_sec_passed boolean := false;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_fail_reasons text[] := array[]::text[];
  v_missing_warnings text[] := array[]::text[];
begin
  select * into v_item from core.checklist_item where id = p_item_id;
  if not found then
    return query select false, 'Checklist item not found';
    return;
  end if;

  if p_ship_id is null then
    return query select true, null::text;
    return;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select true, null::text;
    return;
  end if;

  v_eff_flag := upper(nullif(btrim(coalesce(p_target_flag_code, v_ship.flag_code, '')), ''));
  v_eff_len := coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa);

  -- 1. Evaluate section-level applicability conditions first (OR across groups, AND within group)
  select exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = v_item.section_id
  ) into v_has_sec_conditions;

  if v_has_sec_conditions then
    for v_grp in
      select distinct sc.condition_group
        from core.checklist_section_condition sc
       where sc.section_id = v_item.section_id
       order by sc.condition_group
    loop
      v_group_pass := true;
      for v_cond in
        select *
          from core.checklist_section_condition sc
         where sc.section_id = v_item.section_id
           and sc.condition_group = v_grp
         order by sc.id
      loop
        if v_cond.condition_type in ('gt_gte', 'gt_lt') and v_ship.gross_tonnage is null then
          v_missing_warnings := array_append(v_missing_warnings, 'gross_tonnage');
        elsif v_cond.condition_type in ('length_gte', 'length_lt') and v_eff_len is null then
          v_missing_warnings := array_append(v_missing_warnings, 'length');
        elsif v_cond.condition_type in ('keel_laid_on_or_after', 'keel_laid_before') and v_ship.keel_laid_date is null then
          v_missing_warnings := array_append(v_missing_warnings, 'keel_laid_date');
        end if;
        v_cond_pass := private.evaluate_condition_clause(
          p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
          v_eff_flag, v_eff_len,
          v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value
        );
        if not v_cond_pass then
          v_group_pass := false;
          v_fail_reasons := array_append(
            v_fail_reasons,
            format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
          );
        end if;
      end loop;
      if v_group_pass then
        v_sec_passed := true;
        exit;
      end if;
    end loop;

    if not v_sec_passed then
      return query select false, 'Section not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
      return;
    end if;
  end if;

  -- 2. Legacy required_notation_id gate (if set on item)
  if v_item.required_notation_id is not null then
    if not exists (
      select 1
        from fleet.ship_class_notation scn
       where scn.ship_id = p_ship_id
         and scn.notation_id = v_item.required_notation_id
         and scn.status = 'active'
    ) then
      return query select false, 'Required class notation not active on ship';
      return;
    end if;
  end if;

  -- 3. Evaluate item-level applicability conditions (OR across groups, AND within group)
  select exists (
    select 1 from core.checklist_item_condition c where c.checklist_item_id = p_item_id
  ) into v_has_conditions;

  if not v_has_conditions then
    if array_length(v_missing_warnings, 1) > 0 then
      return query select true, 'Warning: ship particular missing (' ||
        array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
        ') — verify applicability';
    else
      return query select true, null::text;
    end if;
    return;
  end if;

  v_fail_reasons := array[]::text[];
  for v_grp in
    select distinct c.condition_group
      from core.checklist_item_condition c
     where c.checklist_item_id = p_item_id
     order by c.condition_group
  loop
    v_group_pass := true;
    for v_cond in
      select *
        from core.checklist_item_condition c
       where c.checklist_item_id = p_item_id
         and c.condition_group = v_grp
       order by c.id
    loop
      if v_cond.condition_type in ('gt_gte', 'gt_lt') and v_ship.gross_tonnage is null then
        v_missing_warnings := array_append(v_missing_warnings, 'gross_tonnage');
      elsif v_cond.condition_type in ('length_gte', 'length_lt') and v_eff_len is null then
        v_missing_warnings := array_append(v_missing_warnings, 'length');
      elsif v_cond.condition_type in ('keel_laid_on_or_after', 'keel_laid_before') and v_ship.keel_laid_date is null then
        v_missing_warnings := array_append(v_missing_warnings, 'keel_laid_date');
      end if;
      v_cond_pass := private.evaluate_condition_clause(
        p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
        v_eff_flag, v_eff_len,
        v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value
      );
      if not v_cond_pass then
        v_group_pass := false;
        v_fail_reasons := array_append(
          v_fail_reasons,
          format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
        );
      end if;
    end loop;

    if v_group_pass then
      if array_length(v_missing_warnings, 1) > 0 then
        return query select true, 'Warning: ship particular missing (' ||
          array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
          ') — verify applicability';
      else
        return query select true, null::text;
      end if;
      return;
    end if;
  end loop;

  return query select false, 'Not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
end;
$$;

CREATE OR REPLACE FUNCTION position_proposal_record(
    p_user_id uuid,
    p_entra_job_title text,
    p_entra_department text,
    p_entra_office text,
    p_payload jsonb DEFAULT '{}',
    p_proposed_by uuid DEFAULT NULL,
    p_entra_manager_oid uuid DEFAULT NULL,
    p_proposal_kind text DEFAULT 'initial'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_title text;
  v_unit uuid;
  v_manager_id uuid;
  v_id uuid;
  v_proposer uuid;
  v_kind text := coalesce(nullif(btrim(p_proposal_kind), ''), 'initial');
begin
  if not (private.is_worker_or_admin() or private.caller_role() = 'int_hr') then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if v_kind not in ('initial', 'transfer_drift') then
    raise exception 'invalid_proposal_kind' using errcode = '22023';
  end if;

  select * into v_user from iam.app_user
   where id = p_user_id and kind = 'internal' and status = 'active';
  if not found then
    raise exception 'internal_user_not_found';
  end if;

  select t.code into v_title from iam.job_title t
   where t.active and lower(t.code) = lower(btrim(coalesce(p_entra_job_title, '')));
  -- Resolve org unit deterministically: explicit alias mappings first, then exact unit code
  select coalesce(
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_extension'
        and lower(a.external_key) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_office'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_department'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_department, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_department, ''))) limit 1)
  ) into v_unit;

  if p_entra_manager_oid is not null and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status = 'active'
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> v_user.id
     limit 1;
  end if;

  v_proposer := case
    when private.is_worker() then coalesce(p_proposed_by, nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid))
    else nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid)
  end;

  insert into iam.position_proposal (
    user_id, job_title_code, unit_id, line_manager_id,
    entra_job_title, entra_department, entra_office, entra_manager_oid,
    proposal_kind, source, source_payload, proposed_by
  )
  values (
    v_user.id, v_title, v_unit, v_manager_id,
    nullif(btrim(p_entra_job_title), ''),
    nullif(btrim(p_entra_department), ''),
    nullif(btrim(p_entra_office), ''),
    p_entra_manager_oid,
    v_kind,
    case when private.is_worker() then 'entra' else 'hr' end,
    coalesce(p_payload, '{}'::jsonb),
    v_proposer
  )
  on conflict (user_id) where status = 'pending'
  do update set job_title_code = excluded.job_title_code,
                unit_id = excluded.unit_id,
                line_manager_id = excluded.line_manager_id,
                entra_job_title = excluded.entra_job_title,
                entra_department = excluded.entra_department,
                entra_office = excluded.entra_office,
                entra_manager_oid = excluded.entra_manager_oid,
                proposal_kind = excluded.proposal_kind,
                source_payload = excluded.source_payload,
                proposed_by = coalesce(excluded.proposed_by, iam.position_proposal.proposed_by),
                proposed_at = now()
  returning id into v_id;

  perform private.emit_event(
    'iam.position.proposed', 'success', 'staff_user', v_user.id, v_unit,
    case when v_kind = 'transfer_drift' then 'position drift proposed from directory attributes' else 'position proposed from directory attributes' end,
    jsonb_build_object(
      'proposal_id', v_id,
      'proposal_kind', v_kind,
      'job_title_guess', v_title,
      'unit_guess', v_unit,
      'line_manager_guess', v_manager_id
    )
  );
  return v_id;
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

  return v_issues;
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
        'next_due_date', sl.next_due_date,
        'postponement_date', sl.postponement_date,
        'range_from_date', sl.range_from_date,
        'range_to_date', sl.range_to_date,
        'credit_periodical', sl.credit_periodical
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
        'issued_onboard_at', cl.issued_onboard_at
      ) order by cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb)
  );

  return encode(sha256(convert_to(v_canonical::text, 'UTF8')), 'hex');
end;
$$;

CREATE OR REPLACE FUNCTION validate_particular_value(
    p_data_type text,
    p_selection_options jsonb,
    p_value text
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_trimmed text;
  v_num numeric;
  v_dt date;
  v_ts timestamptz;
  v_allowed boolean;
begin
  if p_value is null then
    return null;
  end if;
  v_trimmed := btrim(p_value);
  if v_trimmed = '' then
    return null;
  end if;

  if p_data_type = 'integer' then
    if v_trimmed !~ '^-?[0-9]+$' then
      raise exception 'invalid_particular_integer: expected integer value' using errcode = '22023';
    end if;
  elsif p_data_type = 'decimal' then
    begin
      v_num := v_trimmed::numeric;
    exception when others then
      raise exception 'invalid_particular_decimal: expected numeric value' using errcode = '22023';
    end;
  elsif p_data_type = 'boolean' then
    if lower(v_trimmed) in ('true', 'yes', '1') then
      v_trimmed := 'true';
    elsif lower(v_trimmed) in ('false', 'no', '0') then
      v_trimmed := 'false';
    else
      raise exception 'invalid_particular_boolean: expected true/false' using errcode = '22023';
    end if;
  elsif p_data_type = 'date' then
    begin
      v_dt := v_trimmed::date;
    exception when others then
      raise exception 'invalid_particular_date: expected YYYY-MM-DD' using errcode = '22023';
    end;
  elsif p_data_type = 'datetime' then
    begin
      v_ts := v_trimmed::timestamptz;
    exception when others then
      raise exception 'invalid_particular_datetime: expected ISO timestamp' using errcode = '22023';
    end;
  elsif p_data_type = 'selection' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    select exists (
      select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = v_trimmed
    ) into v_allowed;
    if not v_allowed then
      raise exception 'invalid_particular_option: value not in selection_options' using errcode = '22023';
    end if;
  elsif p_data_type = 'multi_select' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    if exists (
      select 1
        from unnest(string_to_array(v_trimmed, ',')) as tok
       where btrim(tok) <> ''
         and not exists (
           select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = btrim(tok)
         )
    ) then
      raise exception 'invalid_particular_option: one or more values not in selection_options' using errcode = '22023';
    end if;
  end if;

  return v_trimmed;
end;
$$;

GRANT EXECUTE ON FUNCTION entra_sync_apply_metadata(p_user_id uuid, p_display_name text, p_email text, p_entra_manager_oid uuid, p_auto_sync_intra_unit_manager boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_apply_metadata(p_user_id uuid, p_display_name text, p_email text, p_entra_manager_oid uuid, p_auto_sync_intra_unit_manager boolean) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_get(p_tenant_id uuid, p_sync_kind text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_get(p_tenant_id uuid, p_sync_kind text) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_set(p_tenant_id uuid, p_sync_kind text, p_delta_link text, p_run_id bigint) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_set(p_tenant_id uuid, p_sync_kind text, p_delta_link text, p_run_id bigint) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_seed_staff(p_tenant_id uuid, p_object_id uuid, p_email text, p_display_name text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_seed_staff(p_tenant_id uuid, p_object_id uuid, p_email text, p_display_name text) TO worker;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS org_unit_alias (
    id uuid DEFAULT uuidv7(),
    unit_id uuid NOT NULL,
    source text NOT NULL,
    external_key text NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT org_unit_alias_pk PRIMARY KEY (id),
    CONSTRAINT org_unit_alias_unit_fk FOREIGN KEY (unit_id) REFERENCES org_unit (id) ON DELETE CASCADE,
    CONSTRAINT org_unit_alias_key_ck CHECK (btrim(external_key) <> ''::text),
    CONSTRAINT org_unit_alias_source_ck CHECK (source IN ('entra_office'::text, 'entra_department'::text, 'entra_extension'::text, 'hris_code'::text))
);

CREATE UNIQUE INDEX IF NOT EXISTS org_unit_alias_source_key_uk ON org_unit_alias (source, lower(external_key)) WHERE (active);

CREATE INDEX IF NOT EXISTS org_unit_alias_unit_ix ON org_unit_alias (unit_id);

ALTER TABLE org_unit_alias ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_alias_read ON org_unit_alias FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (true);

ALTER TABLE checklist_template_version ADD COLUMN updated_by uuid;

ALTER TABLE checklist_template_version ADD COLUMN updated_at timestamptz DEFAULT now() NOT NULL;

DROP INDEX IF EXISTS checklist_template_version_one_published_uk;







GRANT SELECT ON TABLE org_unit_alias TO int_auditor;

GRANT SELECT ON TABLE org_unit_alias TO int_compliance;

GRANT SELECT ON TABLE org_unit_alias TO int_coordinator;

GRANT SELECT ON TABLE org_unit_alias TO int_finance;

GRANT SELECT ON TABLE org_unit_alias TO int_hr;

GRANT SELECT ON TABLE org_unit_alias TO int_manager;

GRANT SELECT ON TABLE org_unit_alias TO int_surveyor;

GRANT SELECT ON TABLE org_unit_alias TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_alias TO int_training;

GRANT SELECT ON TABLE org_unit_alias TO int_viewer;

GRANT SELECT ON TABLE org_unit_alias TO worker;

-- ===== schema: audit_trail  (pgschema 1.14.1) =====

set local search_path = audit_trail;

CREATE TABLE IF NOT EXISTS entra_sync_cursor (
    tenant_id uuid,
    sync_kind text DEFAULT 'users_delta',
    delta_link text NOT NULL,
    updated_at timestamptz DEFAULT clock_timestamp() NOT NULL,
    last_run_id bigint,
    CONSTRAINT entra_sync_cursor_pk PRIMARY KEY (tenant_id, sync_kind),
    CONSTRAINT entra_sync_cursor_kind_ck CHECK (sync_kind = 'users_delta'::text)
);

ALTER TABLE entra_sync_cursor ENABLE ROW LEVEL SECURITY;

CREATE POLICY entra_sync_cursor_read ON entra_sync_cursor FOR SELECT TO int_compliance, int_sysadmin, worker USING (true);

CREATE POLICY entra_sync_cursor_write ON entra_sync_cursor TO int_sysadmin, worker USING (true) WITH CHECK (true);

GRANT SELECT ON TABLE entra_sync_cursor TO int_compliance;

GRANT INSERT, SELECT, UPDATE ON TABLE entra_sync_cursor TO int_sysadmin;

GRANT INSERT, SELECT, UPDATE ON TABLE entra_sync_cursor TO worker;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE checklist_entry
ADD COLUMN result_outcome varchar(20) CONSTRAINT checklist_entry_result_outcome_ck CHECK (result_outcome IS NULL OR (result_outcome::text IN ('satisfactory'::character varying, 'deficient'::character varying, 'not_applicable'::character varying, 'not_examined'::character varying)));

ALTER TABLE checklist_entry DROP CONSTRAINT checklist_entry_finding_fk;

ALTER TABLE survey.checklist_entry
ADD CONSTRAINT checklist_entry_finding_fk FOREIGN KEY (job_id, finding_line_id) REFERENCES survey.finding_line (job_id, id) ON DELETE SET NULL (finding_line_id) NOT VALID;

ALTER TABLE survey.checklist_entry VALIDATE CONSTRAINT checklist_entry_finding_fk;

ALTER TABLE checklist_entry DROP CONSTRAINT checklist_entry_jc_fk;

ALTER TABLE survey.checklist_entry
ADD CONSTRAINT checklist_entry_jc_fk FOREIGN KEY (job_checklist_id) REFERENCES survey.job_checklist (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.checklist_entry VALIDATE CONSTRAINT checklist_entry_jc_fk;

ALTER TABLE checklist_entry_evidence DROP CONSTRAINT checklist_entry_evidence_entry_fk;

ALTER TABLE survey.checklist_entry_evidence
ADD CONSTRAINT checklist_entry_evidence_entry_fk FOREIGN KEY (checklist_entry_id) REFERENCES survey.checklist_entry (id) ON DELETE RESTRICT NOT VALID;

ALTER TABLE survey.checklist_entry_evidence VALIDATE CONSTRAINT checklist_entry_evidence_entry_fk;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_checklist_post_approval_update(p_entry_id bigint, p_result text, p_remark text, p_not_applicable_reason text, p_expected_row_version integer) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer) FROM int_surveyor;

DROP FUNCTION IF EXISTS job_report_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb, text, text, uuid, integer);

CREATE OR REPLACE FUNCTION checklist_entry_set_applicability(
    p_entry_id bigint,
    p_is_applicable boolean,
    p_reason text,
    p_expected_row_version integer
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cur survey.checklist_entry;
  v_org_id uuid;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  if v_reason is null then
    raise exception 'applicability_override_reason_required' using errcode = '22023';
  end if;

  select * into v_cur from survey.checklist_entry where id = p_entry_id for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_checklist_editable(v_cur.job_id);

  if p_expected_row_version is null or v_cur.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist entry was modified by another user'
      using errcode = '40001';
  end if;

  select org_id into v_org_id from survey.job where id = v_cur.job_id;
  perform private.set_change_context('Override checklist item applicability: ' || v_reason, v_org_id);

  update survey.checklist_entry
     set is_applicable = p_is_applicable,
         applicable_reason = 'Surveyor override: ' || v_reason,
         result = case when p_is_applicable then 'N' else 'NA' end,
         result_outcome = case when p_is_applicable then 'not_examined' else 'not_applicable' end,
         not_applicable_reason = case when p_is_applicable then null else v_reason end,
         completed_by = case when p_is_applicable then null else private.uid() end,
         completed_at = case when p_is_applicable then null else now() end,
         carried_from_job_id = null,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id;

  return p_entry_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_entry_upsert(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_entry_id bigint DEFAULT NULL,
    p_item_id integer DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL,
    p_result text DEFAULT NULL,
    p_metadata jsonb DEFAULT NULL,
    p_remark text DEFAULT NULL,
    p_not_applicable_reason text DEFAULT NULL,
    p_finding_line_id uuid DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_clear_finding boolean DEFAULT false
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id bigint;
  v_org_id uuid;
  v_cur survey.checklist_entry;
  v_res core.checklist_result;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_checklist_editable(p_job_id);

  -- F9: Entry creation must go through initialize / import / ad-hoc RPCs
  if p_entry_id is null then
    raise exception 'checklist_entry_id_required: use job_survey_line_initialize, job_checklist_import_catalog_items, or job_checklist_add_ad_hoc_entry to create entries'
      using errcode = '22023';
  end if;

  if p_result is not null then
    select * into v_res from core.checklist_result where code = p_result;
    if not found then
      raise exception 'invalid_checklist_result' using errcode = '22023';
    end if;
  end if;

  if p_finding_line_id is not null and not exists (
    select 1
      from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.job_id = p_job_id
  ) then
    raise exception 'invalid_finding_line: finding line must belong to the same survey job'
      using errcode = '22023';
  end if;

  select * into v_cur
    from survey.checklist_entry
   where id = p_entry_id
     and job_id = p_job_id
     for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;
  if v_cur.is_applicable is false then
    raise exception 'checklist_entry_not_applicable: override applicability via checklist_entry_set_applicability before recording a result'
      using errcode = '22023';
  end if;
  if p_ship_breakdown_node_id is not null and p_ship_breakdown_node_id is distinct from v_cur.ship_breakdown_node_id then
    raise exception 'checklist_entry_node_immutable: cannot reassign ship_breakdown_node_id on an existing entry'
      using errcode = '22023';
  end if;
  if p_expected_row_version is null then
    raise exception 'expected_row_version_required: checklist entry update requires expected_row_version'
      using errcode = '22023';
  end if;
  if v_cur.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist entry was modified by another user'
      using errcode = '40001';
  end if;

  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report checklist entry', v_org_id);

  update survey.checklist_entry
     set result = coalesce(p_result, result),
         result_outcome = case when p_result is not null then v_res.outcome else result_outcome end,
         metadata = coalesce(p_metadata, metadata),
         remark = case when p_remark is not null then nullif(btrim(p_remark), '') else remark end,
         not_applicable_reason = case when p_not_applicable_reason is not null then nullif(btrim(p_not_applicable_reason), '') else not_applicable_reason end,
         finding_line_id = case
           when coalesce(p_clear_finding, false) then null
           else coalesce(p_finding_line_id, finding_line_id)
         end,
         completed_by = case
           when p_result is null then completed_by
           when v_res.outcome in ('satisfactory', 'not_applicable') then private.uid()
           else null
         end,
         completed_at = case
           when p_result is null then completed_at
           when v_res.outcome in ('satisfactory', 'not_applicable') then now()
           else null
         end,
         carried_from_job_id = case when p_result is not null then null else carried_from_job_id end,
         report_by = private.uid(),
         report_at = now(),
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id
   returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION org_chart_person_focus(
    p_user_id uuid,
    p_reports_page integer DEFAULT 1,
    p_reports_page_size integer DEFAULT 24,
    p_peers_page integer DEFAULT 1,
    p_peers_page_size integer DEFAULT 16
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_reports_page int := greatest(1, coalesce(p_reports_page, 1));
  v_reports_size int := greatest(1, least(coalesce(p_reports_page_size, 24), 100));
  v_reports_offset int := (v_reports_page - 1) * v_reports_size;
  v_peers_page int := greatest(1, coalesce(p_peers_page, 1));
  v_peers_size int := greatest(1, least(coalesce(p_peers_page_size, 16), 100));
  v_peers_offset int := (v_peers_page - 1) * v_peers_size;
  v_manager_id uuid;
  v_person jsonb;
  v_chain jsonb;
  v_reports_total bigint;
  v_reports_rows jsonb;
  v_peers_total bigint;
  v_peers_rows jsonb;
  v_subtree_reports bigint;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select p.line_manager_id into v_manager_id
    from iam.staff_position p
   where p.user_id = p_user_id
     and p.valid @> now()
   limit 1;

  -- Total subtree reports (bounded depth 20)
  with recursive sub as (
    select p.user_id, 1 as depth, array[p_user_id, p.user_id]::uuid[] as visited
      from iam.staff_position p
      join iam.app_user u on u.id = p.user_id
     where p.line_manager_id = p_user_id
       and p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and p.user_id <> p_user_id
    union all
    select p.user_id, s.depth + 1, s.visited || p.user_id
      from iam.staff_position p
      join sub s on p.line_manager_id = s.user_id
      join iam.app_user u on u.id = p.user_id
     where p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and s.depth < 20
       and not (p.user_id = any(s.visited))
  )
  select count(*) into v_subtree_reports from sub;

  -- Focused person
  select jsonb_build_object(
    'user_id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status,
    'job_title_code', p.job_title_code,
    'job_title', jt.label_en,
    'job_title_zh', jt.label_zh,
    'job_family', p.job_family,
    'unit_id', p.unit_id,
    'unit_code', ou.code,
    'unit_name', ou.name,
    'unit_type', ou.unit_type,
    'region_code', ou.region_code,
    'unit_path', ou.path::text,
    'line_manager_id', p.line_manager_id,
    'manager_name', m.display_name,
    'manager_email', m.email,
    'manager_job_title_code', mp.job_title_code,
    'manager_job_title', mjt.label_en,
    'direct_reports_count', private.org_chart_direct_reports_count(u.id),
    'subtree_reports_count', coalesce(v_subtree_reports, 0)
  )
    into v_person
    from iam.app_user u
    left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
    left join iam.job_title jt on jt.code = p.job_title_code
    left join core.org_unit ou on ou.id = p.unit_id
    left join iam.app_user m on m.id = p.line_manager_id and m.kind = 'internal' and m.status in ('active', 'invited')
    left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
    left join iam.job_title mjt on mjt.code = mp.job_title_code
   where u.id = p_user_id
     and u.kind = 'internal'
     and u.status in ('active', 'invited');

  if v_person is null then
    return null;
  end if;

  -- Management chain ordered top-down (root manager -> direct manager)
  select coalesce(jsonb_agg(to_jsonb(mc) order by mc.level desc), '[]'::jsonb)
    into v_chain
    from api.org_chart_management_chain(p_user_id) mc;

  -- Direct reports (paginated, batch report counts only for page)
  with all_reports as (
    select u.id as user_id,
           u.display_name,
           u.email,
           p.job_title_code,
           jt.label_en as job_title,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           p.line_manager_id
      from iam.staff_position p
      join iam.app_user u on u.id = p.user_id
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
     where p.line_manager_id = p_user_id
       and p.valid @> now()
       and u.kind = 'internal'
       and u.status in ('active', 'invited')
       and u.id <> p_user_id
  ),
  paged_reports as (
    select * from all_reports
     order by display_name asc, user_id asc
     limit v_reports_size
     offset v_reports_offset
  ),
  report_child_counts as (
    select sp.line_manager_id as manager_id, count(*)::bigint as cnt
      from iam.staff_position sp
      join iam.app_user ru on ru.id = sp.user_id
     where sp.line_manager_id in (select user_id from paged_reports)
       and sp.valid @> now()
       and ru.kind = 'internal'
       and ru.status in ('active', 'invited')
     group by sp.line_manager_id
  ),
  final_reports as (
    select pr.*, coalesce(rcc.cnt, 0) as direct_reports_count
      from paged_reports pr
      left join report_child_counts rcc on rcc.manager_id = pr.user_id
     order by pr.display_name asc, pr.user_id asc
  )
  select (select count(*) from all_reports),
         coalesce((select jsonb_agg(to_jsonb(final_reports)) from final_reports), '[]'::jsonb)
    into v_reports_total, v_reports_rows;

  -- Peers (paginated)
  if v_manager_id is null then
    v_peers_total := 0;
    v_peers_rows := '[]'::jsonb;
  else
    with all_peers as (
      select u.id as user_id,
             u.display_name,
             u.email,
             p.job_title_code,
             jt.label_en as job_title,
             p.job_family,
             p.unit_id,
             ou.code as unit_code,
             ou.name as unit_name,
             ou.unit_type,
             p.line_manager_id
        from iam.staff_position p
        join iam.app_user u on u.id = p.user_id
        left join iam.job_title jt on jt.code = p.job_title_code
        left join core.org_unit ou on ou.id = p.unit_id
       where p.line_manager_id = v_manager_id
         and p.user_id <> p_user_id
         and p.valid @> now()
         and u.kind = 'internal'
         and u.status in ('active', 'invited')
    ),
    paged_peers as (
      select * from all_peers
       order by display_name asc, user_id asc
       limit v_peers_size
       offset v_peers_offset
    ),
    peer_child_counts as (
      select sp.line_manager_id as manager_id, count(*)::bigint as cnt
        from iam.staff_position sp
        join iam.app_user ru on ru.id = sp.user_id
       where sp.line_manager_id in (select user_id from paged_peers)
         and sp.valid @> now()
         and ru.kind = 'internal'
         and ru.status in ('active', 'invited')
       group by sp.line_manager_id
    ),
    final_peers as (
      select pp.*, coalesce(pcc.cnt, 0) as direct_reports_count
        from paged_peers pp
        left join peer_child_counts pcc on pcc.manager_id = pp.user_id
       order by pp.display_name asc, pp.user_id asc
    )
    select (select count(*) from all_peers),
           coalesce((select jsonb_agg(to_jsonb(final_peers)) from final_peers), '[]'::jsonb)
      into v_peers_total, v_peers_rows;
  end if;

  return jsonb_build_object(
    'person', v_person,
    'management_chain', v_chain,
    'direct_reports', jsonb_build_object(
      'total_count', coalesce(v_reports_total, 0),
      'page', v_reports_page,
      'page_size', v_reports_size,
      'rows', v_reports_rows
    ),
    'peers', jsonb_build_object(
      'total_count', coalesce(v_peers_total, 0),
      'page', v_peers_page,
      'page_size', v_peers_size,
      'rows', v_peers_rows
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION org_chart_search_staff(
    p_unit_id uuid DEFAULT NULL,
    p_include_subtree boolean DEFAULT true,
    p_q text DEFAULT NULL,
    p_job_family text DEFAULT NULL,
    p_region_code text DEFAULT NULL,
    p_page integer DEFAULT 1,
    p_page_size integer DEFAULT 30
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_unit_path extensions.ltree;
  v_q text := nullif(btrim(coalesce(p_q, '')), '');
  v_family text := nullif(btrim(coalesce(p_job_family, '')), '');
  v_region text := nullif(btrim(coalesce(p_region_code, '')), '');
  v_page int := greatest(1, coalesce(p_page, 1));
  v_page_size int := greatest(1, least(coalesce(p_page_size, 30), 100));
  v_offset int := (v_page - 1) * v_page_size;
  v_total bigint;
  v_rows jsonb;
  v_families jsonb;
  v_regions jsonb;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_unit_id is not null then
    select u.path into v_unit_path
      from core.org_unit u
     where u.id = p_unit_id
       and u.active;
  end if;

  with filtered as (
    select u.id as user_id,
           u.display_name,
           u.email,
           u.status,
           p.job_title_code,
           jt.label_en as job_title,
           jt.label_zh as job_title_zh,
           p.job_family,
           p.unit_id,
           ou.code as unit_code,
           ou.name as unit_name,
           ou.unit_type,
           ou.region_code,
           ou.path::text as unit_path,
           p.line_manager_id,
           m.display_name as manager_name,
           m.email as manager_email,
           mp.job_title_code as manager_job_title_code,
           mjt.label_en as manager_job_title
      from iam.app_user u
      left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
      left join iam.job_title jt on jt.code = p.job_title_code
      left join core.org_unit ou on ou.id = p.unit_id
      left join iam.app_user m on m.id = p.line_manager_id and m.kind = 'internal' and m.status in ('active', 'invited')
      left join iam.staff_position mp on mp.user_id = m.id and mp.valid @> now()
      left join iam.job_title mjt on mjt.code = mp.job_title_code
     where u.kind = 'internal'
       and u.status in ('active', 'invited')
       and (
         p_unit_id is null
         or (
           coalesce(p_include_subtree, true)
           and v_unit_path is not null
           and ou.path operator(extensions.<@) v_unit_path
         )
         or (
           not coalesce(p_include_subtree, true)
           and p.unit_id = p_unit_id
         )
       )
       and (v_family is null or p.job_family = v_family)
       and (v_region is null or ou.region_code = v_region)
       and (
         v_q is null
         or u.display_name ilike '%' || v_q || '%'
         or coalesce(u.email, '') ilike '%' || v_q || '%'
         or coalesce(jt.label_en, '') ilike '%' || v_q || '%'
         or coalesce(ou.name, '') ilike '%' || v_q || '%'
         or coalesce(ou.code, '') ilike '%' || v_q || '%'
       )
  ),
  paged as (
    select f.*
      from filtered f
     order by f.display_name asc, f.user_id asc
     limit v_page_size
     offset v_offset
  ),
  report_counts as (
    select sp.line_manager_id as manager_id, count(*)::bigint as cnt
      from iam.staff_position sp
      join iam.app_user ru on ru.id = sp.user_id
     where sp.line_manager_id in (select user_id from paged)
       and sp.valid @> now()
       and ru.kind = 'internal'
       and ru.status in ('active', 'invited')
     group by sp.line_manager_id
  ),
  final_rows as (
    select p.*,
           coalesce(rc.cnt, 0) as direct_reports_count
      from paged p
      left join report_counts rc on rc.manager_id = p.user_id
     order by p.display_name asc, p.user_id asc
  )
  select
    (select count(*) from filtered),
    coalesce((select jsonb_agg(to_jsonb(final_rows)) from final_rows), '[]'::jsonb),
    coalesce((
      select jsonb_agg(distinct f.job_family order by f.job_family)
        from filtered f
       where f.job_family is not null
    ), '[]'::jsonb),
    coalesce((
      select jsonb_agg(distinct f.region_code order by f.region_code)
        from filtered f
       where f.region_code is not null
    ), '[]'::jsonb)
  into v_total, v_rows, v_families, v_regions;

  return jsonb_build_object(
    'total_count', coalesce(v_total, 0),
    'page', v_page,
    'page_size', v_page_size,
    'rows', v_rows,
    'facets', jsonb_build_object(
      'job_families', v_families,
      'regions', v_regions
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION org_chart_unit_branch(
    p_unit_id uuid DEFAULT NULL,
    p_unit_query text DEFAULT NULL,
    p_limit integer DEFAULT 30
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_selected_path extensions.ltree;
  v_query text := nullif(btrim(coalesce(p_unit_query, '')), '');
  v_limit int := greatest(1, least(coalesce(p_limit, 30), 100));
  v_my_unit_id uuid;
  v_total_active_units bigint;
  v_selected jsonb;
  v_ancestors jsonb;
  v_children jsonb;
  v_matches jsonb;
begin
  if not private.is_internal_caller() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select p.unit_id into v_my_unit_id
    from iam.staff_position p
    join core.org_unit u on u.id = p.unit_id and u.active
   where p.user_id = private.uid()
     and p.valid @> now()
   limit 1;

  select count(*) into v_total_active_units
    from core.org_unit
   where active;

  if p_unit_id is not null then
    select u.path into v_selected_path
      from core.org_unit u
     where u.id = p_unit_id
       and u.active;
  end if;

  with active_staff_by_unit as (
    select p.unit_id, count(*)::bigint as direct_cnt
      from iam.staff_position p
      join iam.app_user au on au.id = p.user_id
     where p.valid @> now()
       and au.kind = 'internal'
       and au.status in ('active', 'invited')
     group by p.unit_id
  ),
  child_counts as (
    select parent_id, count(*)::bigint as child_cnt
      from core.org_unit
     where active and parent_id is not null
     group by parent_id
  ),
  selected_row as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce((
             select sum(s2.direct_cnt)
               from core.org_unit du
               join active_staff_by_unit s2 on s2.unit_id = du.id
              where du.active
                and du.path operator(extensions.<@) u.path
           ), 0)::bigint as subtree_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where p_unit_id is not null
       and u.id = p_unit_id
       and u.active
  ),
  ancestor_rows as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where v_selected_path is not null
       and u.active
       and u.path operator(extensions.@>) v_selected_path
     order by u.level asc, u.code asc
  ),
  child_rows as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce((
             select sum(s2.direct_cnt)
               from core.org_unit du
               join active_staff_by_unit s2 on s2.unit_id = du.id
              where du.active
                and du.path operator(extensions.<@) u.path
           ), 0)::bigint as subtree_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where u.active
       and (
         (v_selected_path is null and u.parent_id is null)
         or (v_selected_path is not null and u.parent_id = p_unit_id)
       )
     order by u.unit_type asc, u.name asc, u.code asc
  ),
  match_rows as (
    select u.id, u.code, u.name, u.unit_type, u.parent_id, u.region_code, u.level,
           u.path::text as path,
           coalesce(s.direct_cnt, 0) as direct_staff_count,
           coalesce((
             select sum(s2.direct_cnt)
               from core.org_unit du
               join active_staff_by_unit s2 on s2.unit_id = du.id
              where du.active
                and du.path operator(extensions.<@) u.path
           ), 0)::bigint as subtree_staff_count,
           coalesce(cc.child_cnt, 0) as child_unit_count
      from core.org_unit u
      left join active_staff_by_unit s on s.unit_id = u.id
      left join child_counts cc on cc.parent_id = u.id
     where v_query is not null
       and u.active
       and (
         u.code ilike '%' || v_query || '%'
         or u.name ilike '%' || v_query || '%'
         or coalesce(u.region_code, '') ilike '%' || v_query || '%'
       )
     order by
       case when lower(u.code) = lower(v_query) then 0
            when lower(u.code) like lower(v_query) || '%' then 1
            when lower(u.name) like lower(v_query) || '%' then 2
            else 3 end,
       u.level asc,
       u.name asc
     limit v_limit
  )
  select
    (select to_jsonb(selected_row) from selected_row limit 1),
    coalesce((select jsonb_agg(to_jsonb(ancestor_rows)) from ancestor_rows), '[]'::jsonb),
    coalesce((select jsonb_agg(to_jsonb(child_rows)) from child_rows), '[]'::jsonb),
    coalesce((select jsonb_agg(to_jsonb(match_rows)) from match_rows), '[]'::jsonb)
  into v_selected, v_ancestors, v_children, v_matches;

  return jsonb_build_object(
    'selected_unit', v_selected,
    'ancestors', v_ancestors,
    'children', v_children,
    'matching_units', v_matches,
    'total_active_units', v_total_active_units,
    'my_unit_id', v_my_unit_id
  );
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_alias_delete(
    p_id uuid,
    p_reason text
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_unit_id uuid;
begin
  if private.caller_role() not in ('int_sysadmin', 'int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  update core.org_unit_alias
     set active = false
   where id = p_id
     and active
  returning unit_id into v_unit_id;

  if v_unit_id is null then
    raise exception 'org_unit_alias_not_found' using errcode = 'P0002';
  end if;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit_alias', p_id, v_unit_id, p_reason,
    jsonb_build_object('action', 'alias_removed')
  );
  return true;
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_alias_upsert(
    p_unit_id uuid,
    p_source text,
    p_external_key text,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_key text := btrim(coalesce(p_external_key, ''));
begin
  if private.caller_role() not in ('int_sysadmin', 'int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_key = '' then
    raise exception 'external_key_required' using errcode = '22023';
  end if;
  if p_source not in ('entra_office', 'entra_department', 'entra_extension', 'hris_code') then
    raise exception 'invalid_alias_source' using errcode = '22023';
  end if;
  if not exists (select 1 from core.org_unit where id = p_unit_id and active) then
    raise exception 'org_unit_not_found' using errcode = 'P0002';
  end if;

  update core.org_unit_alias
     set unit_id = p_unit_id
   where source = p_source
     and lower(external_key) = lower(v_key)
     and active
  returning id into v_id;

  if v_id is null then
    insert into core.org_unit_alias (unit_id, source, external_key, active)
    values (p_unit_id, p_source, v_key, true)
    returning id into v_id;
  end if;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit_alias', v_id, p_unit_id, p_reason,
    jsonb_build_object('source', p_source, 'external_key', v_key)
  );
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_bulk_sync(
    p_units jsonb,
    p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_item jsonb;
  v_code text;
  v_name text;
  v_type text;
  v_parent_code text;
  v_parent_id uuid;
  v_region text;
  v_function text;
  v_hris_code text;
  v_unit_id uuid;
  v_created int := 0;
  v_updated int := 0;
begin
  perform private.assert_sysadmin();
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_units is null or jsonb_typeof(p_units) <> 'array' then
    raise exception 'units_array_required' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(p_units)
  loop
    v_code := upper(btrim(coalesce(v_item->>'code', '')));
    v_name := btrim(coalesce(v_item->>'name', ''));
    v_type := btrim(coalesce(v_item->>'unit_type', ''));
    v_parent_code := nullif(upper(btrim(coalesce(v_item->>'parent_code', ''))), '');
    v_region := nullif(upper(btrim(coalesce(v_item->>'region_code', ''))), '');
    v_function := nullif(btrim(coalesce(v_item->>'function_code', '')), '');
    v_hris_code := nullif(btrim(coalesce(v_item->>'hris_code', '')), '');

    if v_code = '' or v_name = '' or v_type = '' then
      raise exception 'org_unit_row_incomplete: code, name, and unit_type are required' using errcode = '22023';
    end if;

    v_parent_id := null;
    if v_parent_code is not null then
      select id into v_parent_id
        from core.org_unit
       where upper(code) = v_parent_code and active
       limit 1;
      if v_parent_id is null then
        raise exception 'parent_org_unit_not_found: %', v_parent_code using errcode = '23503';
      end if;
    end if;

    select id into v_unit_id from core.org_unit where upper(code) = v_code limit 1;
    if v_unit_id is null then
      insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code, active)
      values (v_code, v_name, v_type, v_parent_id, v_region, v_function, true)
      returning id into v_unit_id;
      v_created := v_created + 1;
    else
      update core.org_unit
         set name = v_name,
             parent_id = coalesce(v_parent_id, parent_id),
             region_code = coalesce(v_region, region_code),
             function_code = coalesce(v_function, function_code),
             active = true
       where id = v_unit_id;
      v_updated := v_updated + 1;
    end if;

    if v_hris_code is not null then
      update core.org_unit_alias
         set unit_id = v_unit_id
       where source = 'hris_code'
         and lower(external_key) = lower(v_hris_code)
         and active;
      if not found then
        insert into core.org_unit_alias (unit_id, source, external_key, active)
        values (v_unit_id, 'hris_code', v_hris_code, true);
      end if;
    end if;
  end loop;

  perform private.audit_event(
    'org.unit.changed', 'success', 'org_unit', null, null, p_reason,
    jsonb_build_object('action', 'bulk_sync', 'created', v_created, 'updated', v_updated)
  );

  return jsonb_build_object('created', v_created, 'updated', v_updated);
end;
$$;

CREATE OR REPLACE FUNCTION position_proposal_bulk_confirm(
    p_ids uuid[],
    p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_prop iam.position_proposal;
  v_confirmed int := 0;
  v_skipped jsonb := '[]'::jsonb;
begin
  if private.caller_role() <> 'int_hr' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform private.assert_not_break_glass('hr.position.set');
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_ids is null or array_length(p_ids, 1) is null then
    raise exception 'proposal_ids_required' using errcode = '22023';
  end if;

  foreach v_id in array p_ids
  loop
    select * into v_prop from iam.position_proposal where id = v_id;
    if not found or v_prop.status <> 'pending' then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'not_pending'));
      continue;
    end if;
    if v_prop.job_title_code is null or v_prop.unit_id is null then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'incomplete_mapping'));
      continue;
    end if;
    if (v_prop.proposed_by is not null and v_prop.proposed_by = private.uid())
       or v_prop.user_id = private.uid() then
      v_skipped := v_skipped || jsonb_build_array(jsonb_build_object('id', v_id, 'reason', 'sod_conflict'));
      continue;
    end if;

    perform api.position_proposal_confirm(
      v_prop.id,
      v_prop.job_title_code,
      v_prop.unit_id,
      v_prop.line_manager_id,
      p_reason
    );
    v_confirmed := v_confirmed + 1;
  end loop;

  return jsonb_build_object(
    'confirmed_count', v_confirmed,
    'skipped_count', jsonb_array_length(v_skipped),
    'skipped', v_skipped
  );
end;
$$;

CREATE OR REPLACE VIEW org_unit_aliases WITH (security_invoker=true) AS
 SELECT a.id,
    a.unit_id,
    u.code AS unit_code,
    u.name AS unit_name,
    u.unit_type,
    a.source,
    a.external_key,
    a.active,
    a.created_at
   FROM core.org_unit_alias a
     JOIN core.org_unit u ON u.id = a.unit_id
  WHERE a.active;

REVOKE EXECUTE ON FUNCTION checklist_entry_set_applicability(p_entry_id bigint, p_is_applicable boolean, p_reason text, p_expected_row_version integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_alias_delete(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_alias_upsert(p_unit_id uuid, p_source text, p_external_key text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_bulk_sync(p_units jsonb, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION position_proposal_bulk_confirm(p_ids uuid[], p_reason text) FROM PUBLIC;

CREATE OR REPLACE VIEW report_templates WITH (security_invoker=true) AS
 SELECT rt.code,
    rt.survey_catalog_id,
    sac.code AS survey_catalog_code,
    sac.name AS survey_catalog_name,
    sac.is_periodical AS survey_catalog_is_periodical,
    rt.workflow_type_code,
    rt.name,
    rt.version,
    rt.status,
    rt.file_path_rml,
    rt.file_path_html,
    rt.file_path_pdf,
    rt.description,
    rt.is_active,
    rt.row_version,
    rt.created_at,
    rt.updated_at,
    pub.id AS published_version_id,
    pub.version_number AS published_version_number,
    drf.id AS draft_version_id,
    drf.version_number AS draft_version_number,
    ( SELECT count(*)::integer AS count
           FROM core.checklist_section cs
          WHERE cs.template_version_id = COALESCE(pub.id, drf.id) AND cs.is_active IS TRUE) AS section_count
   FROM core.report_template rt
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = rt.survey_catalog_id
     LEFT JOIN LATERAL ( SELECT v.id,
            v.version_number
           FROM core.checklist_template_version v
          WHERE v.report_template_code::text = rt.code::text AND v.status::text = 'published'::text AND (v.effective_from IS NULL OR v.effective_from <= CURRENT_DATE)
          ORDER BY v.effective_from DESC NULLS LAST, v.version_number DESC
         LIMIT 1) pub ON true
     LEFT JOIN core.checklist_template_version drf ON drf.report_template_code::text = rt.code::text AND drf.status::text = 'draft'::text;

CREATE OR REPLACE FUNCTION checklist_item_condition_upsert(
    p_checklist_item_id integer,
    p_condition_type text,
    p_condition_value text,
    p_condition_operator text DEFAULT 'eq',
    p_condition_group integer DEFAULT 1,
    p_condition_id integer DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.validate_condition_definition(p_condition_type, p_condition_operator, p_condition_value);
  perform private.set_change_context('Upsert checklist item applicability condition', null);

  if p_condition_id is null then
    insert into core.checklist_item_condition (
      checklist_item_id, condition_type, condition_operator, condition_value, condition_group
    ) values (
      p_checklist_item_id, btrim(p_condition_type), coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
      btrim(p_condition_value), coalesce(p_condition_group, 1)
    ) returning id into v_id;
  else
    update core.checklist_item_condition
       set condition_type = btrim(p_condition_type),
           condition_operator = coalesce(nullif(btrim(p_condition_operator), ''), condition_operator),
           condition_value = btrim(p_condition_value),
           condition_group = coalesce(p_condition_group, condition_group)
     where id = p_condition_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_condition_upsert(
    p_section_id integer,
    p_condition_type text,
    p_condition_value text,
    p_condition_operator text DEFAULT 'eq',
    p_condition_group integer DEFAULT 1,
    p_condition_id integer DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.validate_condition_definition(p_condition_type, p_condition_operator, p_condition_value);
  perform private.set_change_context('Upsert checklist section applicability condition', null);

  if p_condition_id is null then
    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    ) values (
      p_section_id, btrim(p_condition_type), coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
      btrim(p_condition_value), coalesce(p_condition_group, 1)
    ) returning id into v_id;
  else
    update core.checklist_section_condition
       set condition_type = btrim(p_condition_type),
           condition_operator = coalesce(nullif(btrim(p_condition_operator), ''), 'eq'),
           condition_value = btrim(p_condition_value),
           condition_group = coalesce(p_condition_group, condition_group)
     where id = p_condition_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_section_upsert(
    p_report_template_code text,
    p_code text,
    p_section_number text,
    p_title text,
    p_description text DEFAULT NULL,
    p_section_id integer DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_sort_order integer DEFAULT 0
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver_id uuid;
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  if p_section_id is null then
    if p_template_version_id is not null then
      v_ver_id := p_template_version_id;
    else
      select id into v_ver_id
        from core.checklist_template_version
       where report_template_code = upper(btrim(p_report_template_code))
         and status = 'draft'
       limit 1;
      if v_ver_id is null
         and not exists (
           select 1 from core.checklist_template_version
            where report_template_code = upper(btrim(p_report_template_code))
         )
         and exists (
           select 1 from core.report_template
            where code = upper(btrim(p_report_template_code))
              and status = 'draft'
         ) then
        insert into core.checklist_template_version (
          report_template_code, version_number, status, change_summary, created_by, updated_by
        ) values (
          upper(btrim(p_report_template_code)), 1, 'draft', 'Initial draft', private.uid(), private.uid()
        ) returning id into v_ver_id;
      end if;
    end if;
    if v_ver_id is null then
      raise exception 'draft_template_version_required: clone published version to draft before editing'
        using errcode = '22023';
    end if;
    perform private.set_change_context('Create checklist section', null);
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, sort_order
    ) values (
      v_ver_id, btrim(p_code), btrim(p_section_number), btrim(p_title), p_description, coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    perform private.set_change_context('Update checklist section', null);
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description,
           sort_order = coalesce(p_sort_order, sort_order)
     where id = p_section_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_version_clone(
    p_source_version_id uuid,
    p_change_summary text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_src core.checklist_template_version;
  v_next_no integer;
  v_new_ver_id uuid;
  v_sec record;
  v_new_sec_id integer;
  v_item record;
  v_new_item_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_src from core.checklist_template_version where id = p_source_version_id;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from core.checklist_template_version
     where report_template_code = v_src.report_template_code
       and status = 'draft'
  ) then
    raise exception 'draft_version_already_exists' using errcode = '23505';
  end if;

  select coalesce(max(version_number), 0) + 1
    into v_next_no
    from core.checklist_template_version
   where report_template_code = v_src.report_template_code;

  perform private.set_change_context('Clone checklist template version ' || v_src.report_template_code || ' v' || v_next_no, null);

  insert into core.checklist_template_version (
    report_template_code, version_number, status, change_summary, created_by, updated_by
  ) values (
    v_src.report_template_code, v_next_no, 'draft',
    coalesce(nullif(btrim(p_change_summary), ''), 'Cloned from v' || v_src.version_number),
    private.uid(), private.uid()
  ) returning id into v_new_ver_id;

  for v_sec in
    select * from core.checklist_section
     where template_version_id = p_source_version_id
     order by sort_order, section_number, id
  loop
    insert into core.checklist_section (
      template_version_id, code, section_number, title, description, sort_order, is_active
    ) values (
      v_new_ver_id, v_sec.code, v_sec.section_number, v_sec.title, v_sec.description, v_sec.sort_order, v_sec.is_active
    ) returning id into v_new_sec_id;

    insert into core.checklist_section_condition (
      section_id, condition_type, condition_operator, condition_value, condition_group
    )
    select
      v_new_sec_id, condition_type, condition_operator, condition_value, condition_group
    from core.checklist_section_condition
    where section_id = v_sec.id
    order by condition_group, id;

    for v_item in
      select * from core.checklist_item
       where section_id = v_sec.id
       order by sort_order, item_number, id
    loop
      insert into core.checklist_item (
        section_id, code, item_number, content, description,
        target_space_type, target_equipment_type, required_notation_id, reg_reference,
        is_mandatory, completion_stage, sort_order, is_active
      ) values (
        v_new_sec_id, v_item.code, v_item.item_number, v_item.content, v_item.description,
        v_item.target_space_type, v_item.target_equipment_type, v_item.required_notation_id, v_item.reg_reference,
        v_item.is_mandatory, v_item.completion_stage, v_item.sort_order, v_item.is_active
      ) returning id into v_new_item_id;

      insert into core.checklist_item_particular (
        checklist_item_id, attr_key, attr_title, data_type, unit,
        default_value, selection_options, min_value, max_value,
        is_required, sort_order, description
      )
      select
        v_new_item_id, attr_key, attr_title, data_type, unit,
        default_value, selection_options, min_value, max_value,
        is_required, sort_order, description
      from core.checklist_item_particular
      where checklist_item_id = v_item.id
      order by sort_order, id;

      insert into core.checklist_item_condition (
        checklist_item_id, condition_type, condition_operator, condition_value, condition_group
      )
      select
        v_new_item_id, condition_type, condition_operator, condition_value, condition_group
      from core.checklist_item_condition
      where checklist_item_id = v_item.id
      order by condition_group, id;
    end loop;
  end loop;

  return v_new_ver_id;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_template_version_publish(
    p_version_id uuid,
    p_effective_from date DEFAULT CURRENT_DATE,
    p_change_summary text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver core.checklist_template_version;
  v_item_count integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'draft' then
    raise exception 'only_draft_version_can_be_published' using errcode = '22023';
  end if;

  -- Four-eyes document control (OD-1): draft author or last editor cannot publish own checklist version
  if private.uid() = v_ver.created_by or private.uid() = v_ver.updated_by then
    raise exception 'four_eyes_violation: draft author or last editor cannot publish own checklist template version'
      using errcode = '42501';
  end if;

  select count(*)::int into v_item_count
    from core.checklist_item ci
    join core.checklist_section cs on cs.id = ci.section_id
   where cs.template_version_id = p_version_id
     and cs.is_active is true
     and ci.is_active is true;
  if v_item_count = 0 then
    raise exception 'template_version_has_no_active_items' using errcode = '22023';
  end if;

  -- F15: Publish-time integrity validation (unique non-null item codes & valid selection_options arrays)
  if exists (
    select 1
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = p_version_id
       and cs.is_active is true
       and ci.is_active is true
       and nullif(btrim(coalesce(ci.code, '')), '') is not null
     group by upper(btrim(ci.code))
    having count(*) > 1
  ) then
    raise exception 'duplicate_checklist_item_code: active items within a template version must have unique codes'
      using errcode = '22023';
  end if;

  if exists (
    select 1
      from core.checklist_item_particular cip
      join core.checklist_item ci on ci.id = cip.checklist_item_id
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = p_version_id
       and cs.is_active is true
       and ci.is_active is true
       and cip.data_type in ('selection', 'multi_select')
       and (
         cip.selection_options is null
         or jsonb_typeof(cip.selection_options) <> 'array'
         or jsonb_array_length(cip.selection_options) = 0
       )
  ) then
    raise exception 'invalid_particular_selection_options: selection/multi_select particulars require non-empty selection_options array'
      using errcode = '22023';
  end if;

  perform private.set_change_context('Publish checklist template version ' || v_ver.report_template_code || ' v' || v_ver.version_number, null);

  -- F13: Only auto-retire currently active published versions when the new version takes effect immediately;
  -- future-dated rule amendments (effective_from > current_date) coexist as staged published versions.
  if coalesce(p_effective_from, current_date) <= current_date then
    update core.checklist_template_version
       set status = 'retired',
           retired_by = private.uid(),
           retired_at = now(),
           row_version = row_version + 1
     where report_template_code = v_ver.report_template_code
       and status = 'published'
       and (effective_from is null or effective_from <= current_date);
  end if;

  update core.checklist_template_version
     set status = 'published',
         effective_from = coalesce(p_effective_from, current_date),
         change_summary = coalesce(nullif(btrim(p_change_summary), ''), change_summary),
         published_by = private.uid(),
         published_at = now(),
         row_version = row_version + 1
   where id = p_version_id;

  update core.report_template
     set status = 'published',
         version = v_ver.version_number::text || '.0',
         is_active = true,
         updated_at = now(),
         row_version = row_version + 1
   where code = v_ver.report_template_code;

  return p_version_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_entry_create_finding(
    p_entry_id bigint,
    p_finding_type text DEFAULT 'C',
    p_subject text DEFAULT NULL,
    p_body text DEFAULT NULL,
    p_due_date date DEFAULT NULL,
    p_severity text DEFAULT NULL,
    p_is_private boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ce survey.checklist_entry;
  v_org_id uuid;
  v_fl_id uuid;
  v_subj text;
  v_txt text;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ce from survey.checklist_entry where id = p_entry_id for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_checklist_editable(v_ce.job_id);
  select org_id into v_org_id from survey.job where id = v_ce.job_id;
  perform private.set_change_context('Create finding from deficient checklist entry', v_org_id);

  v_subj := coalesce(
    nullif(btrim(p_subject), ''),
    left(coalesce(v_ce.item_code || ': ', '') || coalesce(v_ce.item_content, 'Checklist deficiency'), 200)
  );
  v_txt := coalesce(
    nullif(btrim(p_body), ''),
    nullif(btrim(v_ce.remark), ''),
    coalesce(v_ce.item_content, 'Deficiency recorded during checklist inspection.')
  );

  insert into survey.finding_line (
    job_id, finding_type, is_private, due_date, status, severity,
    subject, body, regulatory_reference, ship_breakdown_node_id,
    raised_by, created_by, updated_by
  ) values (
    v_ce.job_id, coalesce(p_finding_type, 'C'), coalesce(p_is_private, false),
    p_due_date, 'A', p_severity, v_subj, v_txt, v_ce.reg_reference, v_ce.ship_breakdown_node_id,
    private.uid(), private.uid(), private.uid()
  ) returning id into v_fl_id;

  update survey.checklist_entry
     set finding_line_id = v_fl_id,
         result = case
           when exists (select 1 from core.checklist_result cr where cr.code = result and cr.outcome = 'deficient') then result
           else 'D'
         end,
         result_outcome = 'deficient',
         remark = coalesce(nullif(btrim(remark), ''), v_txt),
         completed_by = null,
         completed_at = null,
         carried_from_job_id = null,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id;

  return v_fl_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_evidence_attach(
    p_entry_id bigint,
    p_document_id uuid,
    p_caption text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ce survey.checklist_entry;
  v_doc core.document;
  v_org_id uuid;
  v_ev_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ce from survey.checklist_entry where id = p_entry_id;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_checklist_editable(v_ce.job_id);

  select * into v_doc from core.document where id = p_document_id;
  if not found or v_doc.entity_type <> 'survey_job' or v_doc.entity_id <> v_ce.job_id then
    raise exception 'invalid_evidence_document: document must belong to the same survey job'
      using errcode = '22023';
  end if;
  if v_doc.status <> 'active' or not exists (
    select 1
      from core.document_version dv
     where dv.document_id = p_document_id
       and dv.scan_status = 'clean'
  ) then
    raise exception 'evidence_document_not_clean: evidence document must be active and have passed malware scanning'
      using errcode = '22023';
  end if;

  select org_id into v_org_id from survey.job where id = v_ce.job_id;
  perform private.set_change_context('Attach evidence document to checklist entry', v_org_id);

  insert into survey.checklist_entry_evidence (
    job_id, checklist_entry_id, document_id, caption, uploaded_by
  ) values (
    v_ce.job_id, p_entry_id, p_document_id, nullif(btrim(p_caption), ''), private.uid()
  )
  on conflict (checklist_entry_id, document_id) do update
     set caption = coalesce(excluded.caption, survey.checklist_entry_evidence.caption)
  returning id into v_ev_id;

  return v_ev_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_evidence_remove(
    p_evidence_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ev survey.checklist_entry_evidence;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ev from survey.checklist_entry_evidence where id = p_evidence_id;
  if not found then
    raise exception 'checklist_evidence_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_checklist_editable(v_ev.job_id);
  select org_id into v_org_id from survey.job where id = v_ev.job_id;
  perform private.set_change_context('Remove checklist entry evidence', v_org_id);

  delete from survey.checklist_entry_evidence where id = p_evidence_id;
  return p_evidence_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_import_catalog_items(
    p_survey_line_id uuid,
    p_item_ids integer[],
    p_target_flag_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sl survey.survey_line;
  v_job survey.job;
  v_jc_id uuid;
  v_item record;
  v_node record;
  v_app record;
  v_entry_id bigint;
  v_part_count int;
  v_has_nodes boolean;
  v_created int := 0;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;
  perform private.set_change_context('Import published catalogue checklist items', v_job.org_id);

  insert into survey.job_checklist (job_id, survey_line_id, generated_by, updated_by)
  values (v_sl.job_id, v_sl.id, private.uid(), private.uid())
  on conflict (job_id, survey_line_id) do update
     set updated_at = now(), updated_by = private.uid()
  returning id into v_jc_id;

  for v_item in
    select ci.*, cs.code as sec_code, cs.section_number as sec_number, cs.title as sec_title
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
      join core.checklist_template_version v on v.id = cs.template_version_id
     where ci.id = any (p_item_ids)
       and v.status = 'published'
       and ci.is_active is true
     order by cs.section_number, ci.sort_order, ci.id
  loop
    select * into v_app
      from private.evaluate_item_applicability(v_item.id, v_job.ship_id, p_target_flag_code);

    v_has_nodes := false;
    if (
      v_item.target_space_type is not null
      or v_item.target_equipment_type is not null
    ) and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = v_job.ship_id
           and sbn.status = 'active'
           and (v_item.target_space_type is null or sbn.space_type = v_item.target_space_type)
           and (v_item.target_equipment_type is null or sbn.equipment_type = v_item.target_equipment_type)
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        select ins.entry_id, ins.particulars_created
          into v_entry_id, v_part_count
          from private.checklist_insert_entry_with_particulars(
            v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, v_node.id,
            v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
            v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
            coalesce(v_app.is_applicable, true), v_app.reason, null, false
          ) ins;
        if v_entry_id is not null then
          v_created := v_created + 1;
        end if;
      end loop;
    end if;

    if not v_has_nodes then
      select ins.entry_id, ins.particulars_created
        into v_entry_id, v_part_count
        from private.checklist_insert_entry_with_particulars(
          v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, null,
          v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
          v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
          coalesce(v_app.is_applicable, true), v_app.reason, null, false
        ) ins;
      if v_entry_id is not null then
        v_created := v_created + 1;
      end if;
    end if;
  end loop;

  return jsonb_build_object('surveyLineId', p_survey_line_id, 'entriesCreated', v_created);
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_post_approval_update(
    p_entry_id bigint,
    p_result text,
    p_remark text DEFAULT NULL,
    p_not_applicable_reason text DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ce survey.checklist_entry;
  v_job survey.job;
  v_report_status text;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
  v_res core.checklist_result;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_ce from survey.checklist_entry where id = p_entry_id for update;
  if not found then
    raise exception 'checklist_entry_not_found' using errcode = 'P0002';
  end if;

  if v_ce.completion_stage <> 'after_approval' then
    raise exception 'checklist_entry_locked_before_approval: only after_approval items may be updated post-approval'
      using errcode = '42501';
  end if;

  if p_expected_row_version is not null and v_ce.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist entry was modified by another user'
      using errcode = '40001';
  end if;

  select * into v_job from survey.job where id = v_ce.job_id;
  select status into v_report_status
    from survey.job_report
   where job_id = v_ce.job_id
   order by revision_no desc
   limit 1;

  if v_report_status <> 'approved' then
    raise exception 'post_approval_update_requires_approved_report: after-approval items may only be updated while the report is approved and not yet released'
      using errcode = '22023';
  end if;
  select * into v_res from core.checklist_result where code = p_result;
  if not found then
    raise exception 'invalid_checklist_result' using errcode = '22023';
  end if;

  if v_res.requires_remark is true and v_res.outcome = 'not_applicable'
     and nullif(btrim(coalesce(p_not_applicable_reason, v_ce.not_applicable_reason, '')), '') is null then
    raise exception 'checklist_na_reason_required: N/A justification is required for this result'
      using errcode = '22023';
  end if;
  if v_res.requires_remark is true and v_res.outcome <> 'not_applicable'
     and nullif(btrim(coalesce(p_remark, v_ce.remark, '')), '') is null then
    raise exception 'checklist_remark_required: remark is required for this result'
      using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = v_ce.job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  -- F8 + F20: Only attending lead or non-monitor participants may attest post-approval checklist items
  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not v_is_participant then
    raise exception 'insufficient_privilege: only attending lead or non-monitor participant may update after-approval checklist items'
      using errcode = '42501';
  end if;

  perform private.set_change_context('Post-approval checklist item update', v_job.org_id);

  update survey.checklist_entry
     set result = p_result,
         result_outcome = v_res.outcome,
         remark = case when p_remark is not null then nullif(btrim(p_remark), '') else remark end,
         not_applicable_reason = case when p_not_applicable_reason is not null then nullif(btrim(p_not_applicable_reason), '') else not_applicable_reason end,
         completed_by = case when v_res.outcome in ('satisfactory', 'not_applicable') then v_uid else null end,
         completed_at = case when v_res.outcome in ('satisfactory', 'not_applicable') then now() else null end,
         report_by = v_uid,
         report_at = now(),
         updated_at = now(),
         updated_by = v_uid,
         row_version = row_version + 1
   where id = p_entry_id;

  return p_entry_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_checklist_previous_particulars(
    p_job_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship_id uuid;
  v_result jsonb;
begin
  if private.active_role() = 'ext_user' or not private.can_read_job(p_job_id) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select ship_id into v_ship_id from survey.job where id = p_job_id;
  if v_ship_id is null then
    return '[]'::jsonb;
  end if;

  select coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    into v_result
    from (
      select distinct on (coalesce(ce.item_code, ce.item_id::text), ce.ship_breakdown_node_id, cep.attr_key)
        ce.item_id as "itemId",
        ce.item_code as "itemCode",
        ce.ship_breakdown_node_id as "shipBreakdownNodeId",
        cep.attr_key as "attrKey",
        cep.attr_result as "attrResult",
        cep.unit as "unit",
        jr.released_at as "releasedAt",
        coalesce(sr.request_no, left(j.id::text, 8)) as "jobNumber"
      from survey.checklist_entry_particular cep
      join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
      join survey.job j on j.id = ce.job_id
      left join survey.survey_request sr on sr.id = j.survey_request_id
      join survey.job_report jr on jr.job_id = j.id and jr.status = 'released'
     where j.ship_id = v_ship_id
       and j.id <> p_job_id
       and (ce.item_code is not null or ce.item_id is not null)
       and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
     order by coalesce(ce.item_code, ce.item_id::text), ce.ship_breakdown_node_id, cep.attr_key, jr.released_at desc
    ) t;

  return v_result;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_particular_update(
    p_particular_id bigint,
    p_attr_result text,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cur survey.checklist_entry_particular;
  v_job_id uuid;
  v_org_id uuid;
  v_validated text;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select cep.*, ce.job_id
    into v_cur
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
   where cep.id = p_particular_id
     for update of cep;
  if not found then
    raise exception 'checklist_particular_not_found' using errcode = 'P0002';
  end if;

  select ce.job_id into v_job_id
    from survey.checklist_entry ce
   where ce.id = v_cur.checklist_entry_id;

  perform private.assert_checklist_editable(v_job_id);
  if p_expected_row_version is not null and v_cur.row_version <> p_expected_row_version then
    raise exception 'stale_row_version: checklist particular was modified by another user'
      using errcode = '40001';
  end if;

  v_validated := private.validate_particular_value(v_cur.data_type::text, v_cur.selection_options, p_attr_result);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Update checklist particular value', v_org_id);

  update survey.checklist_entry_particular
     set attr_result = v_validated,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_particular_id;

  return p_particular_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_checklist_section_batch_result(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_result text,
    p_section_id integer DEFAULT NULL,
    p_ship_breakdown_node_id uuid DEFAULT NULL,
    p_section_code text DEFAULT NULL,
    p_only_unexamined boolean DEFAULT false,
    p_not_applicable_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_org_id uuid;
  v_count int;
  v_res core.checklist_result;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_checklist_editable(p_job_id);

  select * into v_res
    from core.checklist_result
   where code = p_result;
  if not found then
    raise exception 'invalid_checklist_result' using errcode = '22023';
  end if;
  -- F6: Bulk update allows only satisfactory (without requires_remark) or not_applicable (with mandatory reason)
  if not (
    (v_res.outcome = 'satisfactory' and v_res.requires_remark is false)
    or v_res.outcome = 'not_applicable'
  ) then
    raise exception 'bulk_result_not_allowed: bulk updates allow only satisfactory (no remark required) or not_applicable results'
      using errcode = '22023';
  end if;
  if v_res.outcome = 'not_applicable' and nullif(btrim(coalesce(p_not_applicable_reason, '')), '') is null then
    raise exception 'bulk_na_reason_required: not_applicable_reason is mandatory for bulk N/A updates'
      using errcode = '22023';
  end if;

  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Batch update checklist results', v_org_id);

  update survey.checklist_entry ce
     set result = p_result,
         result_outcome = v_res.outcome,
         not_applicable_reason = coalesce(nullif(btrim(p_not_applicable_reason), ''), ce.not_applicable_reason),
         completed_by = private.uid(),
         completed_at = now(),
         carried_from_job_id = null,
         report_by = private.uid(),
         report_at = now(),
         updated_at = now(),
         updated_by = private.uid(),
         row_version = ce.row_version + 1
   where ce.job_id = p_job_id
     and ce.survey_line_id = p_survey_line_id
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and ce.finding_line_id is null
     and (
       ce.result is null
       or exists (
         select 1
           from core.checklist_result cur_cr
          where cur_cr.code = ce.result
            and cur_cr.outcome = 'not_examined'
       )
     )
     and (p_ship_breakdown_node_id is null or ce.ship_breakdown_node_id = p_ship_breakdown_node_id)
     and (p_section_code is null or ce.section_code = p_section_code)
     and (
       p_section_id is null
       or exists (
         select 1 from core.checklist_item ci
          where ci.id = ce.item_id
            and ci.section_id = p_section_id
       )
     );
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_release(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text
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
  v_wf core.report_workflow_type;
  v_current_hash text;
  v_posting jsonb;
  v_changed int;
  v_after_issues jsonb := '[]'::jsonb;
  v_after_cnt int := 0;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'approved' then
    raise exception 'invalid_state_transition: only approved reports may be released' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;

  perform private.assert_not_break_glass(v_wf.release_action_code);
  perform private.assert_authority(v_wf.release_action_code);

  -- Four-eyes & OD-1: only the designated reviewer may release; preparer may never release
  if private.uid() = v_report.prepared_by then
    raise exception 'preparer_cannot_release_own_report' using errcode = '42501';
  end if;
  if v_job.reviewer_user_id is not null and private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_may_release' using errcode = '42501';
  end if;
  if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
    raise exception 'missing_release_qualification' using errcode = '42501';
  end if;

  v_current_hash := private.report_content_hash(v_job.id);
  if v_report.content_hash is distinct from v_current_hash then
    raise exception 'report_content_hash_mismatch' using errcode = '40001';
  end if;

  -- Verify all after_approval checklist items are completed before releasing & freezing the snapshot
  select count(*)::int into v_after_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'after_approval'
     and coalesce(sl.execution_status::text, 'completed') <> 'partial'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_after_cnt > 0 then
    v_after_issues := v_after_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_unexamined',
      'count', v_after_cnt,
      'message', format('%s mandatory after-approval checklist item(s) are not yet examined.', v_after_cnt)
    ));
  end if;

  select count(*)::int into v_after_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_remark is true
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_after_cnt > 0 then
    v_after_issues := v_after_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_remark_required',
      'count', v_after_cnt,
      'message', format('%s after-approval checklist item(s) require a remark or N/A justification.', v_after_cnt)
    ));
  end if;

  select count(*)::int into v_after_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_after_cnt > 0 then
    v_after_issues := v_after_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_finding_required',
      'count', v_after_cnt,
      'message', format('%s deficient after-approval checklist item(s) require a linked finding.', v_after_cnt)
    ));
  end if;

  select count(*)::int into v_after_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_after_cnt > 0 then
    v_after_issues := v_after_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_particular_required',
      'count', v_after_cnt,
      'message', format('%s required after-approval checklist measurement/particular field(s) are empty.', v_after_cnt)
    ));
  end if;

  if jsonb_array_length(v_after_issues) > 0 then
    raise exception 'after_approval_checklist_incomplete'
      using errcode = '22023',
            detail = v_after_issues::text;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Atomic posting transaction (survey_audit, finding_comment, certificate, breakdown credits, supersede, snapshot)
  v_posting := private.post_released_report(p_job_report_id);

  update survey.job_report
     set status = 'released',
         released_by = private.uid(),
         released_at = now(),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version + 1; -- incremented once by post_released_report snapshot write
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_job.job_status <> 'completed' then
    update survey.job
       set job_status = 'completed',
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, actor_id
  ) values (
    p_job_report_id, 'released', 'approved', 'released', p_reason, private.uid()
  );

  perform private.emit_event(
    'survey.report.released', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'content_hash', v_report.content_hash,
      'posting', v_posting
    )
  );

  return jsonb_build_object(
    'jobReportId', p_job_report_id,
    'revisionNo', v_report.revision_no,
    'status', 'released',
    'posting', v_posting
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_report_survey_line_remove(
    p_survey_line_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job_id uuid;
  v_job survey.job;
begin
  if private.active_role() = 'int_coordinator' then
    perform private.assert_not_break_glass('survey.job.assign');
    perform private.assert_authority('survey.job.assign');
  else
    perform private.assert_not_break_glass('survey.report.prepare');
    perform private.assert_authority('survey.report.prepare');
  end if;

  select job_id into v_job_id from survey.survey_line where id = p_survey_line_id;
  if v_job_id is null then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_job_scope_editable(v_job_id);

  -- ADR-0040 + F28: Allow removing a draft survey_line if its local checklist entries are untouched
  -- (ignoring unmodified carried-forward entries), but block once local results/remarks/particulars/findings/evidence exist.
  if exists (
    select 1
      from survey.checklist_entry ce
     where ce.survey_line_id = p_survey_line_id
       and ce.carried_from_job_id is null
       and (
         (ce.is_applicable is true and ce.result is distinct from 'N')
         or nullif(btrim(coalesce(ce.remark, '')), '') is not null
         or nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is not null
         or ce.finding_line_id is not null
         or ce.is_ad_hoc is true
         or exists (
           select 1 from survey.checklist_entry_particular cep
            where cep.checklist_entry_id = ce.id
              and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
         )
         or exists (
           select 1 from survey.checklist_entry_evidence ev
            where ev.checklist_entry_id = ce.id
         )
       )
  ) then
    raise exception 'survey_line_has_recorded_checklist_data: cannot remove survey line with recorded checklist results or evidence'
      using errcode = '23503';
  end if;

  select * into v_job from survey.job where id = v_job_id;
  perform private.set_change_context('Remove job survey scope line', v_job.org_id);
  -- F29: Explicit guarded cleanup before deleting survey_line (supports ON DELETE RESTRICT FKs)
  delete from survey.checklist_entry_evidence ev
   using survey.checklist_entry ce
   where ev.checklist_entry_id = ce.id
     and ce.survey_line_id = p_survey_line_id;
  delete from survey.checklist_entry where survey_line_id = p_survey_line_id;
  delete from survey.job_checklist where survey_line_id = p_survey_line_id;
  delete from survey.survey_line where id = p_survey_line_id;
  return p_survey_line_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_survey_line_initialize(
    p_survey_line_id uuid,
    p_report_template_code text DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_target_flag_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sl survey.survey_line;
  v_job survey.job;
  v_ship fleet.ship;
  v_ver core.checklist_template_version;
  v_jc_id uuid;
  v_app_snap jsonb := '{}'::jsonb;
  v_item record;
  v_node record;
  v_app record;
  v_entry_id bigint;
  v_entries_created int := 0;
  v_particulars_created int := 0;
  v_part_count int;
  v_has_nodes boolean;
  v_norm_flag text;
  v_prior record;
  v_has_prior boolean;
  v_last_cycle_close_at timestamptz;
  v_existing_jc_id uuid;
  v_existing_ver_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;
  v_norm_flag := upper(nullif(btrim(coalesce(p_target_flag_code, '')), ''));

  -- Determine boundary of the most recent completed/credited cycle on this survey_audit_id
  -- so split-attendance pinning and carry-over only apply within the same open cycle.
  if v_sl.survey_audit_id is not null then
    select max(cjr.released_at)
      into v_last_cycle_close_at
      from survey.survey_line csl
      join survey.job_report cjr
        on cjr.job_id = csl.job_id
       and cjr.status = 'released'
     where csl.survey_audit_id = v_sl.survey_audit_id
       and csl.job_id <> v_sl.job_id
       and csl.execution_status = 'completed'
       and csl.credit_periodical is true;
  end if;

  -- Resolve published checklist_template_version
  if p_template_version_id is not null then
    select * into v_ver
      from core.checklist_template_version
     where id = p_template_version_id
       and status = 'published';
    if not found then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif p_report_template_code is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.report_template rt on rt.code = v.report_template_code
     where rt.code = p_report_template_code
       and rt.is_active is true
       and v.status = 'published'
       and (v.effective_from is null or v.effective_from <= current_date)
     limit 1;
    if not found then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif v_sl.survey_audit_id is not null then
    -- ADR-0040 Phase 5: Pin to template_version_id ONLY from a prior released PARTIAL attendance in the same open cycle
    select v.* into v_ver
      from survey.job_checklist prev_jc
      join survey.survey_line prev_sl on prev_sl.id = prev_jc.survey_line_id
      join survey.job_report prev_jr on prev_jr.job_id = prev_jc.job_id and prev_jr.status = 'released'
      join core.checklist_template_version v on v.id = prev_jc.template_version_id
     where prev_sl.survey_audit_id = v_sl.survey_audit_id
       and prev_jc.job_id <> v_sl.job_id
       and prev_sl.execution_status = 'partial'
       and prev_jr.released_at > coalesce(v_last_cycle_close_at, '-infinity'::timestamptz)
     order by prev_jr.released_at desc nulls last
     limit 1;
    if v_ver.id is null and v_sl.survey_catalog_id is not null then
      select v.* into v_ver
        from core.checklist_template_version v
        join core.report_template rt on rt.code = v.report_template_code
       where rt.survey_catalog_id = v_sl.survey_catalog_id
         and rt.is_active is true
         and v.status = 'published'
         and (v.effective_from is null or v.effective_from <= current_date)
       order by v.effective_from desc nulls last, v.published_at desc nulls last, rt.code
       limit 1;
    end if;
  elsif v_sl.survey_catalog_id is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.report_template rt on rt.code = v.report_template_code
     where rt.survey_catalog_id = v_sl.survey_catalog_id
       and rt.is_active is true
       and v.status = 'published'
       and (v.effective_from is null or v.effective_from <= current_date)
     order by v.effective_from desc nulls last, v.published_at desc nulls last, rt.code
     limit 1;
  end if;

  if v_ver.id is null then
    return jsonb_build_object(
      'surveyLineId', p_survey_line_id,
      'alreadyInitialized', v_sl.initialized,
      'templateCode', null,
      'templateVersionNumber', null,
      'entriesCreated', 0,
      'particularsCreated', 0
    );
  end if;

  if v_job.ship_id is not null then
    v_app_snap := jsonb_build_object(
      'shipId', v_ship.id,
      'flagCode', coalesce(v_norm_flag, v_ship.flag_code),
      'shipFlagCode', v_ship.flag_code,
      'typeIacs', v_ship.type_iacs,
      'typeMms', v_ship.type_mms,
      'grossTonnage', v_ship.gross_tonnage,
      'length', coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa),
      'keelLaidDate', v_ship.keel_laid_date,
      'activeNotations', coalesce((
        select jsonb_agg(cn.notation_code order by cn.notation_code)
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = v_job.ship_id
           and scn.status = 'active'
      ), '[]'::jsonb)
    );
  end if;

  perform private.set_change_context('Initialize survey checklist from template ' || v_ver.report_template_code, v_job.org_id);

  select id, template_version_id
    into v_existing_jc_id, v_existing_ver_id
    from survey.job_checklist
   where job_id = v_sl.job_id
     and survey_line_id = v_sl.id
     for update;

  if v_existing_jc_id is not null and v_existing_ver_id is distinct from v_ver.id then
    if exists (
      select 1
        from survey.checklist_entry ce
       where ce.survey_line_id = v_sl.id
         and (
           (ce.is_applicable is true and ce.result is not null and ce.result <> 'N')
           or nullif(btrim(coalesce(ce.remark, '')), '') is not null
           or nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is not null
           or ce.finding_line_id is not null
           or ce.is_ad_hoc is true
           or exists (
             select 1 from survey.checklist_entry_evidence ev
              where ev.checklist_entry_id = ce.id
           )
           or exists (
             select 1 from survey.checklist_entry_particular cep
              where cep.checklist_entry_id = ce.id
                and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
           )
         )
    ) then
      raise exception 'checklist_version_change_blocked: cannot switch checklist template version after results, remarks, measurements, or evidence have been recorded'
        using errcode = '22023';
    end if;

    delete from survey.checklist_entry_evidence ev
     using survey.checklist_entry ce
     where ev.checklist_entry_id = ce.id
       and ce.survey_line_id = v_sl.id
       and ce.is_ad_hoc is false;

    delete from survey.checklist_entry
     where survey_line_id = v_sl.id
       and is_ad_hoc is false;
  end if;

  insert into survey.job_checklist (
    job_id, survey_line_id, template_version_id, template_code, template_version_number,
    target_flag_code, applicability_snapshot, generated_by, generated_at, updated_at, updated_by
  ) values (
    v_sl.job_id, v_sl.id, v_ver.id, v_ver.report_template_code, v_ver.version_number,
    v_norm_flag, v_app_snap, private.uid(), now(), now(), private.uid()
  )
  on conflict (job_id, survey_line_id) do update
     set template_version_id = excluded.template_version_id,
         template_code = excluded.template_code,
         template_version_number = excluded.template_version_number,
         target_flag_code = excluded.target_flag_code,
         applicability_snapshot = excluded.applicability_snapshot,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = survey.job_checklist.row_version + 1
  returning id into v_jc_id;

  for v_item in
    select
      ci.*,
      cs.code as sec_code,
      cs.section_number as sec_number,
      cs.title as sec_title,
      cs.sort_order as sec_sort
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.template_version_id = v_ver.id
       and cs.is_active is true
       and ci.is_active is true
     order by cs.sort_order, cs.section_number, ci.sort_order, ci.item_number, ci.id
  loop
    select * into v_app
      from private.evaluate_item_applicability(v_item.id, v_job.ship_id, v_norm_flag);

    v_has_nodes := false;

    if (
      v_item.target_space_type is not null
      or v_item.target_equipment_type is not null
    ) and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = v_job.ship_id
           and sbn.status = 'active'
           and (v_item.target_space_type is null or sbn.space_type = v_item.target_space_type)
           and (v_item.target_equipment_type is null or sbn.equipment_type = v_item.target_equipment_type)
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        select ins.entry_id, ins.particulars_created
          into v_entry_id, v_part_count
          from private.checklist_insert_entry_with_particulars(
            v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, v_node.id,
            v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
            v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
            coalesce(v_app.is_applicable, true), v_app.reason, v_last_cycle_close_at, true
          ) ins;
        if v_entry_id is not null then
          v_entries_created := v_entries_created + 1;
          v_particulars_created := v_particulars_created + coalesce(v_part_count, 0);
        end if;
      end loop;
    end if;

    if not v_has_nodes then
      select ins.entry_id, ins.particulars_created
        into v_entry_id, v_part_count
        from private.checklist_insert_entry_with_particulars(
          v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.id, null,
          v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.code, v_item.content,
          v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.sort_order,
          coalesce(v_app.is_applicable, true), v_app.reason, v_last_cycle_close_at, true
        ) ins;
      if v_entry_id is not null then
        v_entries_created := v_entries_created + 1;
        v_particulars_created := v_particulars_created + coalesce(v_part_count, 0);
      end if;
    end if;
  end loop;

  update survey.survey_line
     set initialized = true,
         updated_at = now(),
         updated_by = private.uid()
   where id = p_survey_line_id;

  return jsonb_build_object(
    'surveyLineId', p_survey_line_id,
    'jobChecklistId', v_jc_id,
    'templateCode', v_ver.report_template_code,
    'templateVersionNumber', v_ver.version_number,
    'alreadyInitialized', v_sl.initialized,
    'entriesCreated', v_entries_created,
    'particularsCreated', v_particulars_created
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_template_detail(
    p_code text,
    p_version_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl core.report_template;
  v_versions jsonb;
  v_active_ver core.checklist_template_version;
  v_sections jsonb := '[]'::jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_tpl from core.report_template where code = upper(btrim(p_code));
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', v.id,
    'versionNumber', v.version_number,
    'status', v.status,
    'effectiveFrom', v.effective_from,
    'changeSummary', v.change_summary,
    'createdBy', v.created_by,
    'createdAt', v.created_at,
    'updatedBy', v.updated_by,
    'updatedAt', v.updated_at,
    'publishedBy', v.published_by,
    'publishedAt', v.published_at,
    'retiredAt', v.retired_at
  ) order by v.version_number desc), '[]'::jsonb)
    into v_versions
    from core.checklist_template_version v
   where v.report_template_code = v_tpl.code;

  if p_version_id is not null then
    select * into v_active_ver
      from core.checklist_template_version
     where id = p_version_id
       and report_template_code = v_tpl.code;
  else
    select * into v_active_ver
      from core.checklist_template_version
     where report_template_code = v_tpl.code
     order by
       case status when 'draft' then 1 when 'published' then 2 else 3 end,
       version_number desc
     limit 1;
  end if;

  if v_active_ver.id is not null then
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', cs.id,
      'templateVersionId', cs.template_version_id,
      'code', cs.code,
      'sectionNumber', cs.section_number,
      'title', cs.title,
      'description', cs.description,
      'sortOrder', cs.sort_order,
      'isActive', cs.is_active,
      'conditions', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', csc.id,
          'conditionType', csc.condition_type,
          'conditionOperator', csc.condition_operator,
          'conditionValue', csc.condition_value,
          'conditionGroup', csc.condition_group
        ) order by csc.condition_group, csc.id)
        from core.checklist_section_condition csc
        where csc.section_id = cs.id
      ), '[]'::jsonb),
      'items', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', ci.id,
          'code', ci.code,
          'itemNumber', ci.item_number,
          'content', ci.content,
          'description', ci.description,
          'targetSpaceType', ci.target_space_type,
          'targetEquipmentType', ci.target_equipment_type,
          'requiredNotationId', ci.required_notation_id,
          'regReference', ci.reg_reference,
          'isMandatory', ci.is_mandatory,
          'completionStage', ci.completion_stage,
          'sortOrder', ci.sort_order,
          'isActive', ci.is_active,
          'particulars', coalesce((
            select jsonb_agg(jsonb_build_object(
              'id', cip.id,
              'attrKey', cip.attr_key,
              'attrTitle', cip.attr_title,
              'dataType', cip.data_type,
              'unit', cip.unit,
              'defaultValue', cip.default_value,
              'selectionOptions', cip.selection_options,
              'minValue', cip.min_value,
              'maxValue', cip.max_value,
              'isRequired', cip.is_required,
              'sortOrder', cip.sort_order
            ) order by cip.sort_order, cip.id)
            from core.checklist_item_particular cip
            where cip.checklist_item_id = ci.id
          ), '[]'::jsonb),
          'conditions', coalesce((
            select jsonb_agg(jsonb_build_object(
              'id', cic.id,
              'conditionType', cic.condition_type,
              'conditionOperator', cic.condition_operator,
              'conditionValue', cic.condition_value,
              'conditionGroup', cic.condition_group
            ) order by cic.condition_group, cic.id)
            from core.checklist_item_condition cic
            where cic.checklist_item_id = ci.id
          ), '[]'::jsonb)
        ) order by ci.sort_order, ci.item_number, ci.id)
        from core.checklist_item ci
        where ci.section_id = cs.id
      ), '[]'::jsonb)
    ) order by cs.sort_order, cs.section_number, cs.id), '[]'::jsonb)
      into v_sections
      from core.checklist_section cs
     where cs.template_version_id = v_active_ver.id;
  end if;

  return jsonb_build_object(
    'template', to_jsonb(v_tpl),
    'versions', v_versions,
    'activeVersion', case when v_active_ver.id is not null then to_jsonb(v_active_ver) else null end,
    'sections', v_sections
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_template_set_status(
    p_code text,
    p_status text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_status not in ('draft', 'published', 'retired') then
    raise exception 'invalid_template_status' using errcode = '22023';
  end if;
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  if p_status = 'published' and not exists (
    select 1 from core.checklist_template_version
     where report_template_code = p_code
       and status = 'published'
  ) then
    raise exception 'published_template_version_required: publish a checklist template version instead of setting template status directly'
      using errcode = '22023';
  end if;
  perform private.set_change_context('Set report template status ' || p_code || ' -> ' || p_status, null);

  update core.report_template
     set status = p_status,
         is_active = (p_status <> 'retired'),
         updated_at = now(),
         row_version = row_version + 1
   where code = p_code;
  if not found then
    raise exception 'report_template_not_found' using errcode = 'P0002';
  end if;
  return p_code;
end;
$$;

CREATE OR REPLACE FUNCTION report_template_upsert(
    p_code text,
    p_survey_catalog_id integer,
    p_name text,
    p_version text DEFAULT '1.0',
    p_workflow_type_code text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_file_path_html text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(p_code));
  v_existing core.report_template;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_existing from core.report_template where code = v_code;
  if found and v_existing.survey_catalog_id is distinct from p_survey_catalog_id and exists (
    select 1 from core.checklist_template_version
     where report_template_code = v_code
       and status = 'published'
  ) then
    raise exception 'template_catalog_locked: cannot change survey_catalog_id while published versions exist'
      using errcode = '22023';
  end if;

  perform private.set_change_context('Upsert report template ' || v_code, null);

  insert into core.report_template (
    code, survey_catalog_id, workflow_type_code, name, version, status, file_path_html, description
  ) values (
    v_code, p_survey_catalog_id, p_workflow_type_code, btrim(p_name), btrim(p_version), 'draft', p_file_path_html, p_description
  )
  on conflict (code) do update
     set survey_catalog_id = excluded.survey_catalog_id,
         workflow_type_code = excluded.workflow_type_code,
         name = excluded.name,
         version = excluded.version,
         file_path_html = excluded.file_path_html,
         description = excluded.description,
         updated_at = now(),
         row_version = core.report_template.row_version + 1;

  -- Ensure at least one version exists for newly created templates
  if not exists (select 1 from core.checklist_template_version where report_template_code = v_code) then
    insert into core.checklist_template_version (
      report_template_code, version_number, status, change_summary, created_by, updated_by
    ) values (
      v_code, 1, 'draft', 'Initial draft', private.uid(), private.uid()
    );
  end if;

  return v_code;
end;
$$;

GRANT EXECUTE ON FUNCTION checklist_entry_set_applicability(p_entry_id bigint, p_is_applicable boolean, p_reason text, p_expected_row_version integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION checklist_entry_set_applicability(p_entry_id bigint, p_is_applicable boolean, p_reason text, p_expected_row_version integer) TO int_manager;

GRANT EXECUTE ON FUNCTION checklist_entry_set_applicability(p_entry_id bigint, p_is_applicable boolean, p_reason text, p_expected_row_version integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_checklist_entry_upsert(p_job_id uuid, p_survey_line_id uuid, p_entry_id bigint, p_item_id integer, p_ship_breakdown_node_id uuid, p_result text, p_metadata jsonb, p_remark text, p_not_applicable_reason text, p_finding_line_id uuid, p_expected_row_version integer, p_clear_finding boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_person_focus(p_user_id uuid, p_reports_page integer, p_reports_page_size integer, p_peers_page integer, p_peers_page_size integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_search_staff(p_unit_id uuid, p_include_subtree boolean, p_q text, p_job_family text, p_region_code text, p_page integer, p_page_size integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_unit_branch(p_unit_id uuid, p_unit_query text, p_limit integer) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_unit_alias_delete(p_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_alias_delete(p_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_alias_delete(p_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_alias_upsert(p_unit_id uuid, p_source text, p_external_key text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_alias_upsert(p_unit_id uuid, p_source text, p_external_key text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_alias_upsert(p_unit_id uuid, p_source text, p_external_key text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_bulk_sync(p_units jsonb, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION position_proposal_bulk_confirm(p_ids uuid[], p_reason text) TO int_hr;

GRANT SELECT ON TABLE org_unit_aliases TO int_auditor;

GRANT SELECT ON TABLE org_unit_aliases TO int_compliance;

GRANT SELECT ON TABLE org_unit_aliases TO int_coordinator;

GRANT SELECT ON TABLE org_unit_aliases TO int_finance;

GRANT SELECT ON TABLE org_unit_aliases TO int_hr;

GRANT SELECT ON TABLE org_unit_aliases TO int_manager;

GRANT SELECT ON TABLE org_unit_aliases TO int_surveyor;

GRANT SELECT ON TABLE org_unit_aliases TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_aliases TO int_training;

GRANT SELECT ON TABLE org_unit_aliases TO int_viewer;

-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION checklist_insert_entry_with_particulars(p_job_id uuid, p_survey_line_id uuid, p_job_checklist_id uuid, p_survey_audit_id uuid, p_item_id integer, p_ship_breakdown_node_id uuid, p_sec_code text, p_sec_number text, p_sec_title text, p_item_code text, p_item_content text, p_reg_reference text, p_is_mandatory boolean, p_completion_stage text, p_sort_order integer, p_is_applicable boolean, p_applicable_reason text, p_last_cycle_close_at timestamp with time zone, p_allow_carry_forward boolean) TO PUBLIC;

GRANT EXECUTE ON FUNCTION evaluate_item_applicability(p_item_id integer, p_ship_id uuid, p_target_flag_code text) TO PUBLIC;

DROP FUNCTION IF EXISTS evaluate_item_applicability(integer, uuid, text);

DROP FUNCTION IF EXISTS checklist_insert_entry_with_particulars(uuid, uuid, uuid, uuid, integer, uuid, text, text, text, text, text, text, boolean, text, integer, boolean, text, timestamptz, boolean);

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
    p_allow_carry_forward boolean DEFAULT false,
    p_source_template_code text DEFAULT NULL,
    p_scope_origin text DEFAULT 'primary'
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
  v_prior_entry_id bigint;
  v_prior_remark text;
  v_prior_na_reason text;
  v_prior_completed_by uuid;
  v_prior_completed_at timestamptz;
  v_prior_carried_from_job_id uuid;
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
      coalesce(pce.completed_by, pce.recorded_by) as completed_by,
      coalesce(pce.completed_at, pce.recorded_at) as completed_at,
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
    v_prior_entry_id := v_prior.prior_entry_id;
    v_prior_remark := v_prior.remark;
    v_prior_na_reason := v_prior.not_applicable_reason;
    v_prior_completed_by := v_prior.completed_by;
    v_prior_completed_at := v_prior.completed_at;
    v_prior_carried_from_job_id := v_prior.carried_from_job_id;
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
    source_template_code, scope_origin,
    recorded_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, p_job_checklist_id, p_survey_audit_id, p_item_id, p_ship_breakdown_node_id,
    false, p_sec_code, p_sec_number, p_sec_title, p_item_code, p_item_content,
    p_reg_reference, p_is_mandatory, coalesce(p_completion_stage, 'before_approval'), p_sort_order,
    coalesce(p_is_applicable, true), p_applicable_reason,
    v_result, v_outcome,
    v_prior_remark,
    v_prior_na_reason,
    v_prior_completed_by,
    v_prior_completed_at,
    v_prior_carried_from_job_id,
    p_source_template_code, coalesce(nullif(btrim(p_scope_origin), ''), 'primary'),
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
        when v_prior_entry_id is not null then (
          select pp.attr_result from survey.checklist_entry_particular pp
           where pp.checklist_entry_id = v_prior_entry_id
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

CREATE OR REPLACE FUNCTION evaluate_item_applicability(
    p_item_id integer,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL,
    p_host_section_id integer DEFAULT NULL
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
  v_eval_section_id integer;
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

  -- 1. Evaluate section-level applicability conditions first (OR across groups, AND within group).
  -- For composed/inherited items, if the host section defines its own conditions, those govern applicability.
  if p_host_section_id is not null and exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = p_host_section_id
  ) then
    v_eval_section_id := p_host_section_id;
  else
    v_eval_section_id := v_item.section_id;
  end if;

  select exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = v_eval_section_id
  ) into v_has_sec_conditions;

  if v_has_sec_conditions then
    for v_grp in
      select distinct sc.condition_group
        from core.checklist_section_condition sc
       where sc.section_id = v_eval_section_id
       order by sc.condition_group
    loop
      v_group_pass := true;
      for v_cond in
        select *
          from core.checklist_section_condition sc
         where sc.section_id = v_eval_section_id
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

CREATE OR REPLACE FUNCTION resolve_checklist_version_items(
    p_template_version_id uuid
)
RETURNS TABLE(item_id integer, host_section_id integer, sec_code varchar, sec_number varchar, sec_title text, sec_sort integer, item_code varchar, item_number integer, item_content varchar, reg_reference text, target_space_type varchar, target_equipment_type varchar, is_mandatory boolean, completion_stage varchar, item_sort integer, source_template_code varchar, source_version_number integer, scope_origin varchar, effective_sort_order integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive expanded_sections as (
    select
      cs.id as root_sec_id,
      cs.code as root_sec_code,
      cs.section_number as root_sec_number,
      cs.title as root_sec_title,
      cs.sort_order as root_sec_sort,
      cs.id as cur_sec_id,
      tv.checklist_template_code as cur_tpl_code,
      tv.version_number as cur_ver_no,
      0 as depth,
      array[tv.checklist_template_code::text || ':' || cs.code::text] as visited_keys,
      '{}'::text[] as excluded_codes,
      array[cs.sort_order, 1000000] as sort_path
    from core.checklist_section cs
    join core.checklist_template_version tv on tv.id = cs.template_version_id
    where cs.template_version_id = p_template_version_id
      and cs.is_active is true

    union all

    select
      es.root_sec_id,
      es.root_sec_code,
      es.root_sec_number,
      es.root_sec_title,
      es.root_sec_sort,
      cs2.id as cur_sec_id,
      tv2.checklist_template_code as cur_tpl_code,
      tv2.version_number as cur_ver_no,
      es.depth + 1 as depth,
      es.visited_keys || (tv2.checklist_template_code::text || ':' || cs2.code::text) as visited_keys,
      es.excluded_codes || coalesce(csi.exclude_item_codes, '{}'::text[]) as excluded_codes,
      -- Place included items at csi.sort_order within the host section (before higher-sort_order delta items)
      case
        when es.depth = 0 then array[es.root_sec_sort, csi.sort_order, cs2.sort_order]
        else es.sort_path || array[csi.sort_order, cs2.sort_order]
      end as sort_path
    from expanded_sections es
    join core.checklist_section_include csi
      on csi.section_id = es.cur_sec_id
     and csi.is_active is true
    join lateral (
      select tv_cand.id, tv_cand.checklist_template_code, tv_cand.version_number
      from core.checklist_template_version tv_cand
      where tv_cand.checklist_template_code = csi.include_template_code
        and (
          (tv_cand.status = 'published' and (tv_cand.effective_from is null or tv_cand.effective_from <= current_date))
          or tv_cand.status = 'draft'
        )
      order by
        case when tv_cand.status = 'published' then 0 else 1 end,
        tv_cand.effective_from desc nulls last,
        tv_cand.version_number desc
      limit 1
    ) tv2 on true
    join core.checklist_section cs2
      on cs2.template_version_id = tv2.id
     and cs2.code = csi.include_section_code
     and cs2.is_active is true
    where es.depth < 5
      and not ((tv2.checklist_template_code::text || ':' || cs2.code::text) = any(es.visited_keys))
  ),
  raw_items as (
    select
      ci.id as item_id,
      es.root_sec_id as host_section_id,
      es.root_sec_code as sec_code,
      es.root_sec_number as sec_number,
      es.root_sec_title as sec_title,
      es.root_sec_sort as sec_sort,
      ci.code as item_code,
      ci.item_number,
      ci.content as item_content,
      ci.reg_reference,
      ci.target_space_type,
      ci.target_equipment_type,
      ci.is_mandatory,
      ci.completion_stage,
      ci.sort_order as item_sort,
      es.cur_tpl_code as source_template_code,
      es.cur_ver_no as source_version_number,
      case when es.depth = 0 then 'primary'::varchar(20) else 'inherited'::varchar(20) end as scope_origin,
      es.depth,
      case
        when es.depth = 0 then array[es.root_sec_sort, ci.sort_order, ci.item_number, ci.id]
        else es.sort_path || array[ci.sort_order, ci.item_number, ci.id]
      end as full_sort_path
    from expanded_sections es
    join core.checklist_item ci
      on ci.section_id = es.cur_sec_id
     and ci.is_active is true
    where ci.code is null
       or not (ci.code = any(es.excluded_codes))
  ),
  deduped as (
    select distinct on (ri.host_section_id, coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text))
      ri.*
    from raw_items ri
    order by
      ri.host_section_id,
      coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text),
      ri.depth asc,
      ri.full_sort_path asc
  )
  select
    d.item_id,
    d.host_section_id,
    d.sec_code,
    d.sec_number,
    d.sec_title,
    d.sec_sort,
    d.item_code,
    d.item_number,
    d.item_content,
    d.reg_reference,
    d.target_space_type,
    d.target_equipment_type,
    d.is_mandatory,
    d.completion_stage,
    d.item_sort,
    d.source_template_code,
    d.source_version_number,
    d.scope_origin,
    (row_number() over (order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id))::integer * 10 as effective_sort_order
  from deduped d
  order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id;
$$;

REVOKE EXECUTE ON FUNCTION checklist_insert_entry_with_particulars(p_job_id uuid, p_survey_line_id uuid, p_job_checklist_id uuid, p_survey_audit_id uuid, p_item_id integer, p_ship_breakdown_node_id uuid, p_sec_code text, p_sec_number text, p_sec_title text, p_item_code text, p_item_content text, p_reg_reference text, p_is_mandatory boolean, p_completion_stage text, p_sort_order integer, p_is_applicable boolean, p_applicable_reason text, p_last_cycle_close_at timestamp with time zone, p_allow_carry_forward boolean, p_source_template_code text, p_scope_origin text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION evaluate_item_applicability(p_item_id integer, p_ship_id uuid, p_target_flag_code text, p_host_section_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_checklist_version_items(p_template_version_id uuid) FROM PUBLIC;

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
  elsif tg_table_name in ('checklist_item', 'checklist_section_condition', 'checklist_section_include') then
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
        'dispensationI14g', sl.dispensation_i_14_g,
        'initialized', sl.initialized,
        'postedReportId', sl.posted_report_id,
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
        'sourceTemplateCode', ce.source_template_code,
        'scopeOrigin', ce.scope_origin,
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
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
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
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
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
        'internalCategory', cl.internal_category,
        'description', cl.description,
        'expiryDate', cl.expiry_date,
        'extendedDate', cl.extended_date,
        'endorsementKind', cl.endorsement_kind,
        'anniversaryIndex', cl.anniversary_index,
        'surveyAuditId', cl.survey_audit_id,
        'issuedOnboardAt', cl.issued_onboard_at,
        'onboardLockedAt', cl.onboard_locked_at,
        'postedReportId', cl.posted_report_id,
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

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS checklist_section_include (
    id integer GENERATED ALWAYS AS IDENTITY,
    section_id integer NOT NULL,
    include_template_code varchar(10) NOT NULL,
    include_section_code varchar(50) NOT NULL,
    exclude_item_codes text[] DEFAULT '{}' NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_section_include_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_section_include_uk UNIQUE (section_id, include_template_code, include_section_code)
);

CREATE INDEX IF NOT EXISTS checklist_section_include_sec_ix ON checklist_section_include (section_id);

CREATE INDEX IF NOT EXISTS checklist_section_include_tpl_ix ON checklist_section_include (include_template_code);

ALTER TABLE checklist_section_include ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_section_include_read ON checklist_section_include FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE checklist_section_include
ADD CONSTRAINT checklist_section_include_include_template_code_fkey FOREIGN KEY (include_template_code) REFERENCES checklist_template (code) ON DELETE RESTRICT;

ALTER TABLE checklist_section_include
ADD CONSTRAINT checklist_section_include_section_id_fkey FOREIGN KEY (section_id) REFERENCES checklist_section (id) ON DELETE CASCADE;

CREATE OR REPLACE TRIGGER checklist_section_include_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_section_include
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_section_include_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_section_include
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

GRANT SELECT ON TABLE checklist_section_include TO ext_user;

GRANT SELECT ON TABLE checklist_section_include TO int_auditor;

GRANT SELECT ON TABLE checklist_section_include TO int_compliance;

GRANT SELECT ON TABLE checklist_section_include TO int_coordinator;

GRANT SELECT ON TABLE checklist_section_include TO int_finance;

GRANT SELECT ON TABLE checklist_section_include TO int_hr;

GRANT SELECT ON TABLE checklist_section_include TO int_manager;

GRANT SELECT ON TABLE checklist_section_include TO int_surveyor;

GRANT SELECT ON TABLE checklist_section_include TO int_sysadmin;

GRANT SELECT ON TABLE checklist_section_include TO int_training;

GRANT SELECT ON TABLE checklist_section_include TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE checklist_entry ADD COLUMN source_template_code varchar(10);

ALTER TABLE checklist_entry
ADD COLUMN scope_origin varchar(20) DEFAULT 'primary' NOT NULL CONSTRAINT checklist_entry_scope_origin_ck CHECK (scope_origin::text IN ('primary'::character varying, 'inherited'::character varying));

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_src from core.checklist_template_version where id = p_source_version_id;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;

  if exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = v_src.checklist_template_code
       and status = 'draft'
  ) then
    raise exception 'draft_version_already_exists' using errcode = '23505';
  end if;

  select coalesce(max(version_number), 0) + 1
    into v_next_no
    from core.checklist_template_version
   where checklist_template_code = v_src.checklist_template_code;

  perform private.set_change_context('Clone checklist template version ' || v_src.checklist_template_code || ' v' || v_next_no, null);

  insert into core.checklist_template_version (
    checklist_template_code, version_number, status, change_summary, created_by, updated_by
  ) values (
    v_src.checklist_template_code, v_next_no, 'draft',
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

    insert into core.checklist_section_include (
      section_id, include_template_code, include_section_code, exclude_item_codes, sort_order, is_active
    )
    select
      v_new_sec_id, include_template_code, include_section_code, exclude_item_codes, sort_order, is_active
    from core.checklist_section_include
    where section_id = v_sec.id
    order by sort_order, id;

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
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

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

  -- ADR-0041: Reject circular or overly deep (> 5 hops) section include graphs before publishing.
  if exists (
    with recursive graph as (
      select
        v_ver.checklist_template_code::text as cur_tpl,
        cs.code::text as cur_sec,
        csi.include_template_code::text as next_tpl,
        csi.include_section_code::text as next_sec,
        1 as depth,
        array[v_ver.checklist_template_code::text || ':' || cs.code::text] as path,
        (csi.include_template_code::text || ':' || csi.include_section_code::text)
          = (v_ver.checklist_template_code::text || ':' || cs.code::text) as is_cycle
      from core.checklist_section cs
      join core.checklist_section_include csi on csi.section_id = cs.id and csi.is_active is true
      where cs.template_version_id = p_version_id
        and cs.is_active is true

      union all

      select
        g.next_tpl as cur_tpl,
        g.next_sec as cur_sec,
        csi2.include_template_code::text as next_tpl,
        csi2.include_section_code::text as next_sec,
        g.depth + 1 as depth,
        g.path || (g.next_tpl || ':' || g.next_sec) as path,
        (csi2.include_template_code::text || ':' || csi2.include_section_code::text) = any(
          g.path || (g.next_tpl || ':' || g.next_sec)
        ) as is_cycle
      from graph g
      join lateral (
        select tv2.id
        from core.checklist_template_version tv2
        where tv2.checklist_template_code = g.next_tpl
          and (
            tv2.id = p_version_id
            or (tv2.status = 'published' and (tv2.effective_from is null or tv2.effective_from <= current_date))
            or tv2.status = 'draft'
          )
        order by
          case when tv2.id = p_version_id then 0 when tv2.status = 'published' then 1 else 2 end,
          tv2.effective_from desc nulls last,
          tv2.version_number desc
        limit 1
      ) tv_next on true
      join core.checklist_section cs2
        on cs2.template_version_id = tv_next.id
       and cs2.code = g.next_sec
       and cs2.is_active is true
      join core.checklist_section_include csi2
        on csi2.section_id = cs2.id
       and csi2.is_active is true
      where not g.is_cycle
        and g.depth < 6
    )
    select 1 from graph where is_cycle or depth > 5
  ) then
    raise exception 'checklist_include_cycle_detected: circular or overly deep section include graph detected in %', v_ver.checklist_template_code
      using errcode = '22023';
  end if;

  select count(*)::int into v_item_count
    from private.resolve_checklist_version_items(p_version_id);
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

  perform private.set_change_context('Publish checklist template version ' || v_ver.checklist_template_code || ' v' || v_ver.version_number, null);

  -- F13: Only auto-retire currently active published versions when the new version takes effect immediately;
  -- future-dated rule amendments (effective_from > current_date) coexist as staged published versions.
  if coalesce(p_effective_from, current_date) <= current_date then
    update core.checklist_template_version
       set status = 'retired',
           retired_by = private.uid(),
           retired_at = now(),
           row_version = row_version + 1
     where checklist_template_code = v_ver.checklist_template_code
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

  update core.checklist_template
     set status = 'published',
         version = v_ver.version_number::text || '.0',
         is_active = true,
         updated_at = now(),
         row_version = row_version + 1
   where code = v_ver.checklist_template_code;

  return p_version_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_survey_line_initialize(
    p_survey_line_id uuid,
    p_checklist_template_code text DEFAULT NULL,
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
      raise exception 'checklist_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif p_checklist_template_code is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.checklist_template rt on rt.code = v.checklist_template_code
     where rt.code = p_checklist_template_code
       and rt.is_active is true
       and v.status = 'published'
       and (v.effective_from is null or v.effective_from <= current_date)
     limit 1;
    if not found then
      raise exception 'checklist_template_not_found_or_not_published' using errcode = 'P0002';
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
        join core.checklist_template rt on rt.code = v.checklist_template_code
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
      join core.checklist_template rt on rt.code = v.checklist_template_code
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

  perform private.set_change_context('Initialize survey checklist from template ' || v_ver.checklist_template_code, v_job.org_id);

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

  v_app_snap := coalesce(v_app_snap, '{}'::jsonb) || jsonb_build_object(
    'resolvedTemplates', coalesce((
      select jsonb_agg(t order by t->>'scopeOrigin' desc, t->>'templateCode')
      from (
        select distinct jsonb_build_object(
          'templateCode', r.source_template_code,
          'versionNumber', r.source_version_number,
          'scopeOrigin', r.scope_origin
        ) as t
        from private.resolve_checklist_version_items(v_ver.id) r
      ) sub
    ), '[]'::jsonb)
  );

  insert into survey.job_checklist (
    job_id, survey_line_id, template_version_id, template_code, template_version_number,
    target_flag_code, applicability_snapshot, generated_by, generated_at, updated_at, updated_by
  ) values (
    v_sl.job_id, v_sl.id, v_ver.id, v_ver.checklist_template_code, v_ver.version_number,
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
    with resolved as (
      select
        r.*,
        app.is_applicable as eval_applicable,
        app.reason as eval_reason
      from private.resolve_checklist_version_items(v_ver.id) r
      cross join lateral private.evaluate_item_applicability(r.item_id, v_job.ship_id, v_norm_flag, r.host_section_id) app
    ),
    best_per_item as (
      select distinct on (resolved.item_id)
        resolved.*
      from resolved
      order by
        resolved.item_id,
        coalesce(resolved.eval_applicable, true) desc,
        case when resolved.scope_origin = 'primary' then 0 else 1 end,
        resolved.effective_sort_order asc
    )
    select *
      from best_per_item
     order by effective_sort_order asc
  loop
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
            v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.item_id, v_node.id,
            v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.item_code, v_item.item_content,
            v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.effective_sort_order,
            coalesce(v_item.eval_applicable, true), v_item.eval_reason, v_last_cycle_close_at, true,
            v_item.source_template_code, v_item.scope_origin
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
          v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.item_id, null,
          v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.item_code, v_item.item_content,
          v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.effective_sort_order,
          coalesce(v_item.eval_applicable, true), v_item.eval_reason, v_last_cycle_close_at, true,
          v_item.source_template_code, v_item.scope_origin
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
    'templateCode', v_ver.checklist_template_code,
    'templateVersionNumber', v_ver.version_number,
    'alreadyInitialized', v_sl.initialized,
    'entriesCreated', v_entries_created,
    'particularsCreated', v_particulars_created
  );
end;
$$;

-- =============================================================================
-- 3. Smart Breakdown-Linked Checklist Initialization & Draft-Locked Content RPCs
-- =============================================================================

create function api.job_survey_line_initialize(
  p_survey_line_id uuid,
  p_checklist_template_code text default null,
  p_template_version_id uuid default null,
  p_target_flag_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.job_report_survey_line_upsert(
  p_job_id uuid,
  p_survey_line_id uuid default null,
  p_survey_audit_id uuid default null,
  p_survey_catalog_id integer default null,
  p_description text default null,
  p_execution_status text default null,
  p_postponement_date date default null,
  p_credit_periodical boolean default true,
  p_is_advance_survey boolean default null,
  p_amended_anniversary_date date default null,
  p_advance_reason text default null,
  p_completed_date date default null,
  p_advance_mode text default null,
  p_dispensation_i_14_g boolean default false,
  p_expected_row_version integer default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  v_clear_advance_mode boolean := false;
  v_exec_status text := p_execution_status;
  v_credit_periodical boolean := p_credit_periodical;
  v_existing_row_version integer;
begin
  if private.active_role() = 'int_coordinator' then
    perform private.assert_not_break_glass('survey.job.assign');
    perform private.assert_authority('survey.job.assign');
  else
    perform private.assert_not_break_glass('survey.report.prepare');
    perform private.assert_authority('survey.report.prepare');
  end if;

  -- C-4: Resolve advance-survey / schedule-intent mode inside the DB so all clients follow the same HSSC / UR Z7 rule.
  if v_adv_mode is not null and v_adv_mode not in ('credit', 'report_only', 'partial', 'advance_complete', 'keep_expiry_add_surveys', 'amend_expiry') then
    raise exception 'invalid_advance_mode' using errcode = '22023';
  end if;
  if v_adv_mode = 'report_only' then
    v_exec_status := case when coalesce(v_exec_status, 'scheduled') = 'partial' then 'scheduled' else coalesce(v_exec_status, 'scheduled') end;
    v_credit_periodical := false;
    v_is_advance := false;
    v_adv_mode := null;
    v_clear_advance_mode := true;
  elsif v_adv_mode = 'credit' then
    v_exec_status := case when coalesce(v_exec_status, 'scheduled') = 'partial' then 'scheduled' else coalesce(v_exec_status, 'scheduled') end;
    v_credit_periodical := true;
    v_is_advance := null;
    v_adv_mode := null;
    v_clear_advance_mode := true;
  elsif v_adv_mode = 'partial' then
    v_exec_status := 'partial';
    v_credit_periodical := false;
    v_is_advance := coalesce(v_is_advance, true);
    v_adv_mode := null;
    v_clear_advance_mode := true;
  elsif v_adv_mode = 'advance_complete' then
    v_exec_status := coalesce(v_exec_status, 'scheduled');
    v_credit_periodical := true;
    v_is_advance := true;
    v_adv_mode := 'keep_expiry_add_surveys';
  elsif v_adv_mode in ('keep_expiry_add_surveys', 'amend_expiry') then
    v_is_advance := true;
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
      elsif coalesce(v_credit_periodical, true) is true or coalesce(v_exec_status, 'scheduled') = 'partial' then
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

  -- Auto-flag advance periodical survey when credited or commenced ahead of window_from (IMO HSSC / SOLAS I/14(h)).
  -- Report-only lines (credit_periodical = false and not partial) do not amend or advance the vessel schedule.
  if coalesce(v_credit_periodical, false) is false and coalesce(v_exec_status, 'scheduled') <> 'partial' then
    v_is_advance := false;
    v_adv_mode := null;
    v_clear_advance_mode := true;
  else
    v_is_advance := coalesce(
      v_is_advance,
      (v_survey_audit_id is not null and v_window_from is not null and current_date < v_window_from)
    );
    if v_is_advance is true and coalesce(v_credit_periodical, false) is true and v_adv_mode is null then
      v_adv_mode := 'keep_expiry_add_surveys';
    end if;
  end if;

  if p_survey_line_id is null then
    insert into survey.survey_line (
      job_id, survey_audit_id, survey_catalog_id, description, execution_status,
      due_date, postponement_date, window_from, window_to, completed_date, credit_periodical,
      is_advance_survey, advance_mode, amended_anniversary_date, advance_reason, dispensation_i_14_g,
      created_by, updated_by
    ) values (
      p_job_id, v_survey_audit_id, v_catalog_id, left(v_desc, 120),
      coalesce(v_exec_status, 'scheduled')::core.survey_execution_status_enum,
      v_due_date, v_postponed, v_window_from, v_window_to, p_completed_date,
      coalesce(v_credit_periodical, v_survey_audit_id is not null),
      coalesce(v_is_advance, false),
      v_adv_mode,
      p_amended_anniversary_date,
      left(v_adv_reason, 255),
      coalesce(p_dispensation_i_14_g, false),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    if exists (
      select 1 from survey.survey_line sl
       where sl.id = p_survey_line_id
         and sl.job_id = p_job_id
         and sl.posted_report_id is not null
    ) then
      raise exception 'survey_line_already_posted: released survey lines are immutable'
        using errcode = '22023';
    end if;
    select sl.row_version into v_existing_row_version
      from survey.survey_line sl
     where sl.id = p_survey_line_id
       and sl.job_id = p_job_id
       for update;
    if not found then
      raise exception 'survey_line_not_found' using errcode = 'P0002';
    end if;
    if p_expected_row_version is null then
      raise exception 'expected_row_version_required: survey line update requires expected_row_version'
        using errcode = '22023';
    end if;
    if v_existing_row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update survey.survey_line
       set survey_audit_id = coalesce(v_survey_audit_id, survey_audit_id),
           survey_catalog_id = coalesce(v_catalog_id, survey_catalog_id),
           description = coalesce(left(v_desc, 120), description),
           execution_status = coalesce(v_exec_status::core.survey_execution_status_enum, execution_status),
           due_date = coalesce(v_due_date, due_date),
           postponement_date = v_postponed,
           window_from = coalesce(v_window_from, window_from),
           window_to = coalesce(v_window_to, window_to),
           completed_date = coalesce(p_completed_date, completed_date),
           credit_periodical = coalesce(v_credit_periodical, credit_periodical),
           is_advance_survey = coalesce(v_is_advance, is_advance_survey),
           advance_mode = case when v_clear_advance_mode then v_adv_mode else coalesce(v_adv_mode, advance_mode) end,
           amended_anniversary_date = coalesce(p_amended_anniversary_date, amended_anniversary_date),
           advance_reason = coalesce(left(v_adv_reason, 255), advance_reason),
           dispensation_i_14_g = coalesce(p_dispensation_i_14_g, dispensation_i_14_g),
           updated_by = private.uid(),
           row_version = row_version + 1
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

-- F-16: Atomic survey extension grant + optional report survey-line postponement.
-- Runs both mutations in a single database transaction so a stale/missing
-- survey-line row_version (or locked/posted report) rolls back the extension
-- grant instead of leaving the survey schedule and job report out of sync.
create function api.job_report_survey_extension_grant(
  p_survey_audit_id uuid,
  p_extension_until date,
  p_extension_basis text,
  p_authorisation_document_id uuid default null,
  p_reason text default null,
  p_force_majeure_override boolean default false,
  p_expected_survey_audit_row_version integer default null,
  p_mark_postponed boolean default true,
  p_job_id uuid default null,
  p_survey_line_id uuid default null,
  p_expected_survey_line_row_version integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ext jsonb;
  v_sl survey.survey_line;
  v_job_id uuid := p_job_id;
  v_updated_line_id uuid := null;
  v_updated_line_version integer := null;
begin
  -- Delegate all extension role/authority/regulatory/scope/document checks
  -- to api.survey_extension_grant within the same transaction.
  v_ext := api.survey_extension_grant(
    p_survey_audit_id => p_survey_audit_id,
    p_extension_until => p_extension_until,
    p_extension_basis => p_extension_basis,
    p_authorisation_document_id => p_authorisation_document_id,
    p_reason => p_reason,
    p_force_majeure_override => p_force_majeure_override,
    p_expected_row_version => p_expected_survey_audit_row_version
  );

  if coalesce(p_mark_postponed, false) is true and p_survey_line_id is not null then
    if v_job_id is null then
      select sl.job_id into v_job_id
        from survey.survey_line sl
       where sl.id = p_survey_line_id;
      if not found then
        raise exception 'survey_line_not_found' using errcode = 'P0002';
      end if;
    end if;

    perform private.assert_job_scope_editable(v_job_id);

    select * into v_sl
      from survey.survey_line sl
     where sl.id = p_survey_line_id
       and sl.job_id = v_job_id
       for update;
    if not found then
      raise exception 'survey_line_not_found' using errcode = 'P0002';
    end if;
    if v_sl.posted_report_id is not null then
      raise exception 'survey_line_already_posted: released survey lines are immutable'
        using errcode = '22023';
    end if;
    if v_sl.onboard_locked_at is not null then
      raise exception 'survey_line_onboard_locked: onboard-approved survey lines cannot be updated'
        using errcode = '22023';
    end if;
    if p_expected_survey_line_row_version is null then
      raise exception 'expected_row_version_required: survey line update requires expected_row_version'
        using errcode = '22023';
    end if;
    if v_sl.row_version <> p_expected_survey_line_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;

    update survey.survey_line
       set survey_audit_id = coalesce(p_survey_audit_id, survey_audit_id),
           execution_status = 'postponed'::core.survey_execution_status_enum,
           postponement_date = p_extension_until,
           credit_periodical = false,
           updated_by = private.uid(),
           row_version = row_version + 1
     where id = p_survey_line_id
       and job_id = v_job_id
     returning id, row_version into v_updated_line_id, v_updated_line_version;
  end if;

  return v_ext || jsonb_build_object(
    'surveyLineId', v_updated_line_id,
    'surveyLineRowVersion', v_updated_line_version
  );
end;
$$;

create function api.job_report_survey_line_reset(p_survey_line_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sl survey.survey_line;
  v_org_id uuid;
begin
  if private.active_role() = 'int_coordinator' then
    perform private.assert_not_break_glass('survey.job.assign');
    perform private.assert_authority('survey.job.assign');
  else
    perform private.assert_not_break_glass('survey.report.prepare');
    perform private.assert_authority('survey.report.prepare');
  end if;

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;
  if v_sl.posted_report_id is not null then
    raise exception 'survey_line_already_posted: released survey lines are immutable'
      using errcode = '22023';
  end if;
  if v_sl.onboard_locked_at is not null then
    raise exception 'survey_line_onboard_locked: onboard-approved survey lines cannot be reset'
      using errcode = '22023';
  end if;

  v_org_id := private.assert_job_scope_editable(v_sl.job_id);
  perform private.set_change_context('Reset staged survey execution operation', v_org_id);

  update survey.survey_line
     set execution_status = 'scheduled',
         completed_date = null,
         postponement_date = null,
         advance_mode = null,
         amended_anniversary_date = null,
         advance_reason = null,
         dispensation_i_14_g = false,
         updated_by = private.uid()
   where id = p_survey_line_id;

  return p_survey_line_id;
end;
$$;

create function api.job_report_survey_line_remove(p_survey_line_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  if exists (
    select 1 from survey.survey_line sl
     where sl.id = p_survey_line_id
       and sl.posted_report_id is not null
  ) then
    raise exception 'survey_line_already_posted: released survey lines cannot be removed'
      using errcode = '22023';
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

create function api.job_checklist_entry_upsert(
  p_job_id uuid,
  p_survey_line_id uuid,
  p_entry_id bigint default null,
  p_item_id integer default null,
  p_ship_breakdown_node_id uuid default null,
  p_result text default null,
  p_metadata jsonb default null,
  p_remark text default null,
  p_not_applicable_reason text default null,
  p_finding_line_id uuid default null,
  p_expected_row_version integer default null,
  p_clear_finding boolean default false
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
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
         recorded_by = private.uid(),
         recorded_at = now(),
         updated_at = now(),
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_entry_id
   returning id into v_id;

  return v_id;
end;
$$;

-- F21: Explicit surveyor override of engine applicability with mandatory justification
create function api.checklist_entry_set_applicability(
  p_entry_id bigint,
  p_is_applicable boolean,
  p_reason text,
  p_expected_row_version integer
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.job_checklist_section_batch_result(
  p_job_id uuid,
  p_survey_line_id uuid,
  p_result text,
  p_section_id integer default null,
  p_ship_breakdown_node_id uuid default null,
  p_section_code text default null,
  p_only_unexamined boolean default false,
  p_not_applicable_reason text default null,
  p_expected_row_version integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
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

  if p_expected_row_version is not null then
    if exists (
      select 1 from survey.job_report jr
       where jr.job_id = p_job_id
         and jr.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
  end if;

  update survey.checklist_entry ce
     set result = p_result,
         result_outcome = v_res.outcome,
         not_applicable_reason = coalesce(nullif(btrim(p_not_applicable_reason), ''), ce.not_applicable_reason),
         completed_by = private.uid(),
         completed_at = now(),
         carried_from_job_id = null,
         recorded_by = private.uid(),
         recorded_at = now(),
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

create function api.job_checklist_particular_update(
  p_particular_id bigint,
  p_attr_result text,
  p_expected_row_version integer default null
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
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

-- ADR-0040 Tier 3: Add optional ad-hoc checklist entry on a survey line
create function api.job_checklist_add_ad_hoc_entry(
  p_job_id uuid,
  p_survey_line_id uuid,
  p_item_content text,
  p_reg_reference text default null,
  p_ship_breakdown_node_id uuid default null,
  p_is_mandatory boolean default true,
  p_section_title text default 'Additional / Ad-Hoc Items'
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_id uuid;
  v_jc_id uuid;
  v_id bigint;
  v_content text := nullif(btrim(coalesce(p_item_content, '')), '');
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);

  if v_content is null then
    raise exception 'ad_hoc_item_content_required' using errcode = '22023';
  end if;

  select org_id into v_org_id from survey.job where id = p_job_id;
  if p_ship_breakdown_node_id is not null and not exists (
    select 1
      from fleet.ship_breakdown_node n
      join survey.job j on j.id = p_job_id
     where n.id = p_ship_breakdown_node_id
       and (j.ship_id is null or n.ship_id = j.ship_id)
  ) then
    raise exception 'breakdown_node_ship_mismatch: breakdown node must belong to the job ship'
      using errcode = '22023';
  end if;
  perform private.set_change_context('Add ad-hoc checklist entry', v_org_id);

  insert into survey.job_checklist (job_id, survey_line_id, generated_by, updated_by)
  values (p_job_id, p_survey_line_id, private.uid(), private.uid())
  on conflict (job_id, survey_line_id) do update
     set updated_at = now(), updated_by = private.uid()
  returning id into v_jc_id;

  insert into survey.checklist_entry (
    job_id, survey_line_id, job_checklist_id, item_id, ship_breakdown_node_id,
    is_ad_hoc, section_code, section_number, section_title,
    item_code, item_content, reg_reference, is_mandatory, sort_order,
    is_applicable, result, recorded_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, v_jc_id, null, p_ship_breakdown_node_id,
    true, 'ADHOC', '99', coalesce(nullif(btrim(p_section_title), ''), 'Additional / Ad-Hoc Items'),
    null, left(v_content, 1000), nullif(btrim(p_reg_reference), ''), coalesce(p_is_mandatory, true), 999,
    true, 'N', private.uid(), private.uid()
  ) returning id into v_id;

  return v_id;
end;
$$;

-- ADR-0040 Tier 2: Import specific published catalogue items onto an occasional/hybrid survey line
create function api.job_checklist_import_catalog_items(
  p_survey_line_id uuid,
  p_item_ids integer[],
  p_target_flag_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

-- ADR-0040: Atomically create a finding_line from a deficient checklist entry and link it back
create function api.job_checklist_entry_create_finding(
  p_entry_id bigint,
  p_finding_type text default 'C',
  p_subject text default null,
  p_body text default null,
  p_due_date date default null,
  p_severity text default null,
  p_is_private boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

-- ADR-0040: Previous released survey measurement readings for side-by-side trend comparison
create function api.job_checklist_previous_particulars(p_job_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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

-- ADR-0040 Phase 3: Attach/remove clean survey_job documents as checklist entry evidence
create function api.job_checklist_evidence_attach(
  p_entry_id bigint,
  p_document_id uuid,
  p_caption text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
  if v_doc.status <> 'active' or not private.document_latest_version_clean(p_document_id) then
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

create function api.job_checklist_evidence_remove(p_evidence_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

-- ADR-0040 Phase 5: Complete or update 'after_approval' checklist items on an approved/released job
create function api.job_checklist_post_approval_update(
  p_entry_id bigint,
  p_result text,
  p_remark text default null,
  p_not_applicable_reason text default null,
  p_expected_row_version integer default null
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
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

  if v_report_status not in ('onboard_approved', 'approved') then
    raise exception 'post_approval_update_requires_approved_report: after-approval items may only be updated while the report is onboard-approved or approved and not yet released'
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

  -- F8 + F20 + R-06: Only attending lead or non-monitor participants in scope may attest post-approval checklist items
  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(v_ce.job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_uid is distinct from v_job.lead_user_id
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
         recorded_by = v_uid,
         recorded_at = now(),
         updated_at = now(),
         updated_by = v_uid,
         row_version = row_version + 1
   where id = p_entry_id;

  return p_entry_id;
end;
$$;


create function api.job_report_finding_line_upsert(
  p_job_id uuid,
  p_finding_line_id uuid default null,
  p_finding_comment_id uuid default null,
  p_finding_type text default 'C',
  p_is_private boolean default false,
  p_due_date date default null,
  p_status text default 'A',
  p_postponed_due_date date default null,
  p_subject text default null,
  p_body text default null,
  p_regulatory_reference text default null,
  p_severity text default null,
  p_ship_breakdown_node_id uuid default null,
  p_issued_onboard_at timestamptz default null,
  p_flag_concurrence_doc_id uuid default null,
  p_risk_mitigation text default null,
  p_expected_row_version integer default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_job survey.job;
  v_fc fleet.finding_comment;
  v_effective_fc_id uuid;
  v_effective_due date;
  v_max_due date;
  v_is_statutory boolean;
  v_existing_row_version integer;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  if p_finding_line_id is null then
    if coalesce(p_is_private, false) is true then
      perform private.assert_report_reporting_editable(p_job_id);
    else
      perform private.assert_report_editable(p_job_id);
    end if;
  else
    if exists (
      select 1 from survey.finding_line fl
       where fl.id = p_finding_line_id
         and fl.job_id = p_job_id
         and (fl.onboard_locked_at is not null or fl.is_private is false)
    ) then
      if exists (
        select 1 from survey.finding_line fl
         where fl.id = p_finding_line_id
           and fl.job_id = p_job_id
           and fl.onboard_locked_at is not null
      ) then
        raise exception 'finding_locked_after_onboard_approval: onboard-approved public findings cannot be modified'
          using errcode = '22023';
      end if;
      perform private.assert_report_editable(p_job_id);
    else
      perform private.assert_report_reporting_editable(p_job_id);
    end if;
  end if;
  if p_finding_line_id is not null and exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.job_id = p_job_id
       and fl.posted_report_id is not null
  ) then
    raise exception 'finding_line_already_posted: released finding lines are immutable'
      using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if p_finding_line_id is not null and p_finding_comment_id is null then
    select fl.finding_comment_id into v_effective_fc_id
      from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.job_id = p_job_id;
  else
    v_effective_fc_id := p_finding_comment_id;
  end if;

  if v_effective_fc_id is not null then
    select * into v_fc
      from fleet.finding_comment fc
     where fc.id = v_effective_fc_id;
    if not found or (v_job.ship_id is not null and v_fc.ship_id is distinct from v_job.ship_id) then
      raise exception 'finding_comment_ship_mismatch: finding comment must belong to the job ship'
        using errcode = '22023';
    end if;
    if p_finding_line_id is null and exists (
      select 1 from survey.finding_line fl
       where fl.job_id = p_job_id
         and fl.finding_comment_id = v_effective_fc_id
         and fl.posted_report_id is null
    ) then
      raise exception 'finding_comment_already_staged: an open report action is already staged for this vessel finding'
        using errcode = '22023';
    end if;
  end if;

  if p_ship_breakdown_node_id is not null and not exists (
    select 1
      from fleet.ship_breakdown_node n
     where n.id = p_ship_breakdown_node_id
       and (v_job.ship_id is null or n.ship_id = v_job.ship_id)
  ) then
    raise exception 'breakdown_node_ship_mismatch: breakdown node must belong to the job ship'
      using errcode = '22023';
  end if;

  if p_flag_concurrence_doc_id is not null then
    perform private.assert_valid_ship_document(p_flag_concurrence_doc_id, v_job.ship_id, v_job.org_id, p_job_id);
  end if;

  -- ADR-0029 / IACS PR 17: Postponement validation when staging status = 'P' on an existing vessel finding.
  if coalesce(p_status, 'A') = 'P' and v_effective_fc_id is not null then
    if v_fc.status in ('C', 'X') then
      raise exception 'invalid_state_transition: cannot postpone closed or voided finding'
        using errcode = '22023';
    end if;
    if p_postponed_due_date is null then
      raise exception 'new_due_date_required: postponed due date is required when staging a postponement'
        using errcode = '22023';
    end if;
    if p_postponed_due_date <= current_date then
      raise exception 'new_due_date_must_be_future: postponed due date must be in the future'
        using errcode = '22023';
    end if;
    v_effective_due := coalesce(v_fc.postponed_due_date, v_fc.due_date);
    if v_effective_due is not null and p_postponed_due_date <= v_effective_due then
      raise exception 'new_due_date_must_exceed_current_due_date: postponed due date must exceed current due date'
        using errcode = '22023';
    end if;
    v_is_statutory := (
      coalesce(p_finding_type, v_fc.finding_type) in ('S', 'SD', 'ST', 'MN')
      or coalesce(p_severity, v_fc.severity) in ('detainable', 'major_non_conformity')
    );
    if v_is_statutory then
      if coalesce(p_flag_concurrence_doc_id, v_fc.flag_concurrence_doc_id) is null then
        raise exception 'flag_concurrence_document_required: statutory, detainable, or major NC postponement requires a clean Flag Concurrence document'
          using errcode = '22023';
      end if;
      v_max_due := (current_date + interval '5 years')::date;
    else
      v_max_due := (coalesce(v_effective_due, current_date) + interval '6 months')::date;
    end if;
    if p_postponed_due_date > v_max_due then
      raise exception 'postponement_exceeds_maximum_window: postponement exceeds the maximum permitted window'
        using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context('Update report finding line', v_job.org_id);

  if p_finding_line_id is null then
    insert into survey.finding_line (
      job_id, finding_comment_id, finding_type, is_private, due_date, status,
      postponed_due_date, subject, body, risk_mitigation, regulatory_reference, severity,
      raised_by, ship_breakdown_node_id, flag_concurrence_doc_id, issued_onboard_at,
      created_by, updated_by
    ) values (
      p_job_id, p_finding_comment_id, coalesce(p_finding_type, 'C'), coalesce(p_is_private, false),
      p_due_date, coalesce(p_status, 'A'), p_postponed_due_date,
      left(p_subject, 500), p_body, nullif(btrim(p_risk_mitigation), ''), p_regulatory_reference, p_severity,
      private.uid(), p_ship_breakdown_node_id, p_flag_concurrence_doc_id, p_issued_onboard_at,
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    select fl.row_version into v_existing_row_version
      from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.job_id = p_job_id
       for update;
    if not found then
      raise exception 'finding_line_not_found' using errcode = 'P0002';
    end if;
    if p_expected_row_version is null then
      raise exception 'expected_row_version_required: finding line update requires expected_row_version'
        using errcode = '22023';
    end if;
    if v_existing_row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update survey.finding_line
       set finding_comment_id = coalesce(p_finding_comment_id, finding_comment_id),
           finding_type = coalesce(p_finding_type, finding_type),
           is_private = coalesce(p_is_private, is_private),
           due_date = p_due_date,
           status = coalesce(p_status, status),
           postponed_due_date = p_postponed_due_date,
           subject = coalesce(left(p_subject, 500), subject),
           body = coalesce(p_body, body),
           risk_mitigation = nullif(btrim(p_risk_mitigation), ''),
           regulatory_reference = p_regulatory_reference,
           severity = p_severity,
           ship_breakdown_node_id = p_ship_breakdown_node_id,
           flag_concurrence_doc_id = p_flag_concurrence_doc_id,
           issued_onboard_at = p_issued_onboard_at,
           updated_by = private.uid(),
           row_version = row_version + 1
     where id = p_finding_line_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'finding_line_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

create function api.job_report_finding_line_remove(p_finding_line_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  select job_id into v_job_id from survey.finding_line where id = p_finding_line_id;
  if v_job_id is null then
    raise exception 'finding_line_not_found' using errcode = 'P0002';
  end if;
  if exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.posted_report_id is not null
  ) then
    raise exception 'finding_line_already_posted: released finding lines cannot be removed'
      using errcode = '22023';
  end if;
  if exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.onboard_locked_at is not null
  ) then
    raise exception 'finding_locked_after_onboard_approval: onboard-approved findings cannot be deleted'
      using errcode = '22023';
  end if;
  if exists (
    select 1 from survey.finding_line fl
     where fl.id = p_finding_line_id
       and fl.is_private is true
  ) then
    perform private.assert_report_reporting_editable(v_job_id);
  else
    perform private.assert_report_editable(v_job_id);
  end if;
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Remove draft report finding line', v_org_id);
  delete from survey.finding_line where id = p_finding_line_id;
  return p_finding_line_id;
end;
$$;

create function api.job_report_certificate_line_upsert(
  p_job_id uuid,
  p_certificate_line_id uuid default null,
  p_ref_certificate_id uuid default null,
  p_action_code text default 'I',
  p_cert_code text default null,
  p_validity_type text default 'F',
  p_category text default null,
  p_internal_category text default null,
  p_description text default null,
  p_expiry_date date default null,
  p_extended_date date default null,
  p_issued_onboard_at timestamptz default null,
  p_endorsement_kind text default null,
  p_anniversary_index smallint default null,
  p_survey_audit_id uuid default null,
  p_expected_row_version integer default null,
  p_certificate_template_code text default null,
  p_form_data jsonb default null,
  p_place_of_issue text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_org_id uuid;
  v_ship_id uuid;
  v_action text := coalesce(p_action_code, 'I');
  v_endorsement_kind text := nullif(lower(btrim(p_endorsement_kind)), '');
  v_anniv_idx smallint := p_anniversary_index;
  v_slot_err text;
  v_ref_cert fleet.certificate;
  v_existing survey.certificate_line;
  v_eff_cert_code text;
  v_eff_validity text;
  v_ct_convention_code text;
  v_ct_flag_code text;
  v_doc_outcome text;
  v_category text;
  v_internal_category text;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  if p_certificate_line_id is null then
    -- Allow drafting new post-onboard certificates (e.g., Full-Term replacement) during onboard_approved
    perform private.assert_report_reporting_editable(p_job_id);
  else
    if exists (
      select 1 from survey.certificate_line cl
       where cl.id = p_certificate_line_id
         and cl.job_id = p_job_id
         and cl.onboard_locked_at is not null
    ) then
      raise exception 'certificate_locked_after_onboard_approval: onboard-approved certificates cannot be altered; use controlled withdraw and replace'
        using errcode = '22023';
    end if;
    perform private.assert_report_reporting_editable(p_job_id);
  end if;
  if p_certificate_line_id is not null and exists (
    select 1 from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.job_id = p_job_id
       and cl.posted_report_id is not null
  ) then
    raise exception 'certificate_line_already_posted: released certificate lines are immutable'
      using errcode = '22023';
  end if;
  if p_ref_certificate_id is not null and not exists (
    select 1
      from fleet.certificate c
      join survey.job j on j.id = p_job_id
     where c.id = p_ref_certificate_id
       and (j.ship_id is null or c.ship_id = j.ship_id)
  ) then
    raise exception 'certificate_ship_mismatch: referenced certificate must belong to the job ship'
      using errcode = '22023';
  end if;
  if v_action in ('W', 'EX', 'EN', 'S') and p_ref_certificate_id is null and p_certificate_line_id is null then
    raise exception 'ref_certificate_id_required: action % requires ref_certificate_id', p_action_code
      using errcode = '22023';
  end if;

  if v_endorsement_kind is not null and v_endorsement_kind not in ('annual', 'intermediate', 'periodical', 'bottom', 'extension', 'statement') then
    raise exception 'invalid_endorsement_kind' using errcode = '22023';
  end if;
  if v_anniv_idx is not null and v_anniv_idx not between 1 and 4 then
    raise exception 'invalid_anniversary_index' using errcode = '22023';
  end if;

  if v_action = 'EX' and v_endorsement_kind is null then
    v_endorsement_kind := 'extension';
    v_anniv_idx := null;
  elsif v_action = 'S' and v_endorsement_kind is null then
    v_endorsement_kind := 'statement';
  end if;

  if p_ref_certificate_id is not null then
    select * into v_ref_cert from fleet.certificate where id = p_ref_certificate_id;
    if v_action = 'EN' and v_endorsement_kind is not null then
      v_slot_err := private.certificate_endorsement_slot_error(
        p_job_id, p_certificate_line_id, p_ref_certificate_id, v_action, v_endorsement_kind, v_anniv_idx
      );
      if v_slot_err is not null then
        raise exception '%', v_slot_err using errcode = '22023';
      end if;
    elsif v_action = 'EX' and p_extended_date is not null
          and v_ref_cert.validity_type = 'F'
          and (v_ref_cert.cert_code = 'CL' or v_ref_cert.internal_category = 'CL')
          and v_ref_cert.expiry_date is not null
          and p_extended_date > (v_ref_cert.expiry_date + interval '3 months')::date then
      raise exception 'extension_exceeds_3_months_pr1c: Class renewal extension cannot exceed 3 months beyond expiry under IACS PR1C'
        using errcode = '22023';
    end if;
  end if;

  select org_id, ship_id into v_org_id, v_ship_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report certificate line', v_org_id);

  if p_certificate_line_id is not null then
    select cl.* into v_existing
      from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.job_id = p_job_id
       for update;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    if p_expected_row_version is null then
      raise exception 'expected_row_version_required: certificate line update requires expected_row_version'
        using errcode = '22023';
    end if;
    if v_existing.row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
  elsif p_cert_code is null then
    raise exception 'cert_code_required' using errcode = '22023';
  end if;

  v_eff_cert_code := coalesce(nullif(btrim(p_cert_code), ''), v_existing.cert_code);
  v_eff_validity := coalesce(nullif(btrim(p_validity_type), ''), v_existing.validity_type, 'F');

  select ct.convention_code, ct.flag_code
    into v_ct_convention_code, v_ct_flag_code
    from core.certificate_type ct
   where ct.code = v_eff_cert_code;

  if v_ship_id is not null and v_eff_cert_code is not null and v_eff_cert_code <> 'CL' then
    select m.document_outcome_code into v_doc_outcome
      from fleet.ship s
      join core.ro_delegation_instrument i
        on i.flag_code = s.flag_code
       and i.status = 'active'
      join core.flag_cert_matrix m
        on m.instrument_id = i.id
       and m.cert_code = v_eff_cert_code
     where s.id = v_ship_id
     limit 1;
  end if;

  v_category := coalesce(
    nullif(btrim(p_category), ''),
    case
      when p_certificate_line_id is not null and v_existing.ref_certificate_id is not null then v_existing.category
      when v_eff_validity = 'C' then 'C'
      when v_doc_outcome = 'SOC' then 'SoC'
      else 'IC'
    end
  );

  v_internal_category := coalesce(
    nullif(btrim(p_internal_category), ''),
    case
      when p_certificate_line_id is not null and v_existing.ref_certificate_id is not null then v_existing.internal_category
      when v_eff_cert_code = 'CL' then 'CL'
      when v_eff_cert_code = 'DOC' then 'DoC'
      when v_category = 'SoC' or v_doc_outcome = 'SOC' then 'SoC'
      when v_ct_convention_code is not null or v_ct_flag_code is not null or v_doc_outcome is not null then 'ST'
      else 'OT'
    end
  );

  if p_certificate_line_id is null then
    insert into survey.certificate_line (
      job_id, ref_certificate_id, action_code, certificate_template_code, cert_code, validity_type,
      category, internal_category, issued_by_user_id, issued_onboard_at,
      description, expiry_date, extended_date,
      endorsement_kind, anniversary_index, survey_audit_id,
      form_data, place_of_issue,
      created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, v_action, nullif(btrim(p_certificate_template_code), ''), v_eff_cert_code,
      v_eff_validity, v_category, v_internal_category,
      private.uid(), p_issued_onboard_at, left(p_description, 120),
      p_expiry_date, p_extended_date,
      v_endorsement_kind, v_anniv_idx, p_survey_audit_id,
      coalesce(p_form_data, '{}'::jsonb), left(nullif(btrim(p_place_of_issue), ''), 100),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.certificate_line
       set ref_certificate_id = coalesce(p_ref_certificate_id, ref_certificate_id),
           action_code = coalesce(p_action_code, action_code),
           cert_code = coalesce(p_cert_code, cert_code),
           validity_type = coalesce(p_validity_type, validity_type),
           category = v_category,
           internal_category = v_internal_category,
           issued_onboard_at = p_issued_onboard_at,
           description = left(p_description, 120),
           expiry_date = p_expiry_date,
           extended_date = p_extended_date,
           endorsement_kind = coalesce(v_endorsement_kind, endorsement_kind),
           anniversary_index = case when v_endorsement_kind is not null then v_anniv_idx else anniversary_index end,
           survey_audit_id = coalesce(p_survey_audit_id, survey_audit_id),
           certificate_template_code = case
             when p_certificate_template_code is not null then nullif(btrim(p_certificate_template_code), '')
             else certificate_template_code
           end,
           form_data = coalesce(p_form_data, form_data),
           place_of_issue = case
             when p_place_of_issue is not null then left(nullif(btrim(p_place_of_issue), ''), 100)
             else place_of_issue
           end,
           updated_by = private.uid(),
           row_version = row_version + 1
     where id = p_certificate_line_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

create function api.job_report_certificate_line_remove(p_certificate_line_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  select job_id into v_job_id from survey.certificate_line where id = p_certificate_line_id;
  if v_job_id is null then
    raise exception 'certificate_line_not_found' using errcode = 'P0002';
  end if;
  if exists (
    select 1 from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.posted_report_id is not null
  ) then
    raise exception 'certificate_line_already_posted: released certificate lines cannot be removed'
      using errcode = '22023';
  end if;
  if exists (
    select 1 from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.onboard_locked_at is not null
  ) then
    raise exception 'certificate_locked_after_onboard_approval: onboard-approved certificates cannot be deleted'
      using errcode = '22023';
  end if;
  perform private.assert_report_reporting_editable(v_job_id);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Remove draft report certificate line', v_org_id);
  delete from survey.certificate_line where id = p_certificate_line_id;
  return p_certificate_line_id;
end;
$$;

-- Form G / Form L prior survey dates captured by surveyor on TOCA / COF job reports
create function api.job_report_prior_survey_upsert(
  p_report_id uuid,
  p_survey_catalog_id integer,
  p_last_held_date date,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_id uuid;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);
  if p_last_held_date is null then
    raise exception 'last_held_date_required' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.status not in ('draft', 'returned') then
    raise exception 'report_not_editable' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id;
  if private.active_role() <> 'int_compliance' then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
  end if;

  perform private.set_change_context('Recorded prior survey date on TOCA/COF job report', v_job.org_id);

  insert into survey.job_report_prior_survey (
    report_id, survey_catalog_id, last_held_date, notes, created_by
  ) values (
    p_report_id, p_survey_catalog_id, p_last_held_date, nullif(btrim(coalesce(p_notes, '')), ''), private.uid()
  )
  on conflict (report_id, survey_catalog_id) do update
    set last_held_date = excluded.last_held_date,
        notes = excluded.notes,
        updated_by = private.uid()
  returning id into v_id;

  return v_id;
end;
$$;
revoke all on function api.job_report_prior_survey_upsert(uuid, integer, date, text) from public;
grant execute on function api.job_report_prior_survey_upsert(uuid, integer, date, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

create function api.job_report_prior_survey_delete(
  p_prior_survey_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ps survey.job_report_prior_survey;
  v_report survey.job_report;
  v_job survey.job;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_ps from survey.job_report_prior_survey where id = p_prior_survey_id for update;
  if not found then
    raise exception 'prior_survey_not_found' using errcode = 'P0002';
  end if;

  select * into v_report from survey.job_report where id = v_ps.report_id for update;
  if v_report.status not in ('draft', 'returned') then
    raise exception 'report_not_editable' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id;
  if private.active_role() <> 'int_compliance' then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
  end if;

  perform private.set_change_context('Removed prior survey date from TOCA/COF job report', v_job.org_id);
  delete from survey.job_report_prior_survey where id = p_prior_survey_id;
end;
$$;
revoke all on function api.job_report_prior_survey_delete(uuid) from public;
grant execute on function api.job_report_prior_survey_delete(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

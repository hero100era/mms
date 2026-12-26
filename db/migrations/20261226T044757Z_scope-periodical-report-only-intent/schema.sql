-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
    p_dispensation_i_14_g boolean DEFAULT false,
    p_expected_row_version integer DEFAULT NULL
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

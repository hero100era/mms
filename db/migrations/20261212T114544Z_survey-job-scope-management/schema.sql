-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_job_scope_editable(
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
  v_has_any_report boolean := false;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  if v_job.job_status in ('approved', 'completed', 'cancelled') then
    raise exception 'job_scope_locked: job is in % status', v_job.job_status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_report where job_id = p_job_id
  ) into v_has_any_report;

  if v_has_any_report then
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
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
  ) into v_is_participant;

  if v_uid <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not v_is_participant
     and v_role not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege: only lead, participant, coordinator, or manager may edit job survey scope' using errcode = '42501';
  end if;

  return v_job.org_id;
end;
$$;

REVOKE EXECUTE ON FUNCTION assert_job_scope_editable(p_job_id uuid) FROM PUBLIC;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
  select * into v_job from survey.job where id = v_job_id;
  perform private.set_change_context('Remove job survey scope line', v_job.org_id);
  delete from survey.survey_line where id = p_survey_line_id;
  return p_survey_line_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_survey_line_upsert(
    p_job_id uuid,
    p_survey_line_id uuid DEFAULT NULL,
    p_survey_audit_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_execution_status text DEFAULT NULL,
    p_next_due_date date DEFAULT NULL,
    p_postponement_date date DEFAULT NULL,
    p_range_from_date date DEFAULT NULL,
    p_range_to_date date DEFAULT NULL,
    p_credit_periodical boolean DEFAULT true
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
  v_cat_name text;
  v_catalog_id integer := p_survey_catalog_id;
  v_desc text := nullif(btrim(p_description), '');
  v_next_due date := p_next_due_date;
  v_postponed date := p_postponement_date;
  v_range_from date := p_range_from_date;
  v_range_to date := p_range_to_date;
begin
  if private.active_role() = 'int_coordinator' then
    perform private.assert_not_break_glass('survey.job.assign');
    perform private.assert_authority('survey.job.assign');
  else
    perform private.assert_not_break_glass('survey.report.prepare');
    perform private.assert_authority('survey.report.prepare');
  end if;

  perform private.assert_job_scope_editable(p_job_id);
  select * into v_job from survey.job where id = p_job_id;
  perform private.set_change_context('Update job survey scope line', v_job.org_id);

  if p_survey_audit_id is not null then
    select * into v_sa from fleet.survey_audit where id = p_survey_audit_id;
    if not found then
      raise exception 'survey_audit_not_found' using errcode = 'P0002';
    end if;
    if v_job.ship_id is not null and v_sa.ship_id is not null and v_sa.ship_id <> v_job.ship_id then
      raise exception 'survey_audit_ship_mismatch' using errcode = '22023';
    end if;
    if p_survey_line_id is null and exists (
      select 1 from survey.survey_line
       where job_id = p_job_id
         and survey_audit_id = p_survey_audit_id
    ) then
      raise exception 'duplicate_periodical_survey_line' using errcode = '23505';
    end if;

    v_catalog_id := coalesce(v_catalog_id, v_sa.survey_catalog_id);
    v_desc := coalesce(v_desc, v_sa.description);
    v_next_due := coalesce(v_next_due, v_sa.next_due_date);
    v_postponed := coalesce(v_postponed, v_sa.postponement_date);
    v_range_from := coalesce(v_range_from, v_sa.range_from_date);
    v_range_to := coalesce(v_range_to, v_sa.range_to_date);
  elsif v_catalog_id is not null and v_desc is null then
    select name into v_cat_name from core.survey_audit_catalog where id = v_catalog_id;
    v_desc := v_cat_name;
  end if;

  if p_survey_line_id is null then
    insert into survey.survey_line (
      job_id, survey_audit_id, survey_catalog_id, description, execution_status,
      next_due_date, postponement_date, range_from_date, range_to_date, credit_periodical,
      created_by, updated_by
    ) values (
      p_job_id, p_survey_audit_id, v_catalog_id, left(v_desc, 120),
      coalesce(p_execution_status, 'scheduled')::core.survey_execution_status_enum,
      v_next_due, v_postponed, v_range_from, v_range_to,
      coalesce(p_credit_periodical, p_survey_audit_id is not null),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.survey_line
       set survey_audit_id = coalesce(p_survey_audit_id, survey_audit_id),
           survey_catalog_id = coalesce(v_catalog_id, survey_catalog_id),
           description = coalesce(left(v_desc, 120), description),
           execution_status = coalesce(p_execution_status::core.survey_execution_status_enum, execution_status),
           next_due_date = v_next_due,
           postponement_date = v_postponed,
           range_from_date = v_range_from,
           range_to_date = v_range_to,
           credit_periodical = coalesce(p_credit_periodical, credit_periodical),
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

GRANT EXECUTE ON FUNCTION job_report_survey_line_remove(p_survey_line_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_survey_line_upsert(p_job_id uuid, p_survey_line_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_description text, p_execution_status text, p_next_due_date date, p_postponement_date date, p_range_from_date date, p_range_to_date date, p_credit_periodical boolean) TO int_coordinator;

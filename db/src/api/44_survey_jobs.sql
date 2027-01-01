-- ADR-0029 Phases 2–5: Multi-stream survey.job, dual assignment, technical review,
-- manual_support staged mutations, attendance, billing milestones, and deficiency lifecycle.

create view api.jobs
with (security_invoker = true)
as
select
  j.id,
  j.job_type,
  j.report_workflow_type_code,
  (select jr.id from survey.job_report jr where jr.job_id = j.id order by jr.revision_no desc limit 1) as current_report_id,
  (select jr.revision_no from survey.job_report jr where jr.job_id = j.id order by jr.revision_no desc limit 1) as current_report_revision,
  (select jr.status from survey.job_report jr where jr.job_id = j.id order by jr.revision_no desc limit 1) as current_report_status,
  j.parent_job_id,
  j.survey_request_id,
  sr.request_no as survey_request_no,
  j.ship_id,
  s.name as ship_name,
  s.imo_number as ship_imo_number,
  j.org_id,
  o.name as org_name,
  j.office_unit_id,
  private.org_unit_name(j.office_unit_id) as office_unit_name,
  j.handling_unit_id,
  case when j.handling_unit_id is not null then private.org_unit_name(j.handling_unit_id) else null end as handling_unit_name,
  j.lead_user_id,
  lu.display_name as lead_user_name,
  j.reviewer_user_id,
  ru.display_name as reviewer_user_name,
  j.job_status,
  j.review_status,
  j.reviewed_by,
  j.reviewed_at,
  j.review_notes,
  j.staged_payload,
  j.description,
  j.location,
  j.fee,
  j.comments,
  j.additional,
  j.is_active,
  j.created_at,
  j.created_by,
  j.updated_at,
  j.updated_by,
  j.row_version,
  j.commenced_date,
  j.completed_date
from survey.job j
left join survey.survey_request sr on sr.id = j.survey_request_id
left join fleet.ship s on s.id = j.ship_id
left join party.organization o on o.id = j.org_id
left join iam.app_user lu on lu.id = j.lead_user_id
left join iam.app_user ru on ru.id = j.reviewer_user_id;

grant select on api.jobs to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.job_detail(p_job_id uuid)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_job jsonb;
  v_participants jsonb;
  v_survey_lines jsonb;
  v_finding_lines jsonb;
  v_reviews jsonb;
  v_attendance jsonb;
  v_billing jsonb;
  v_children jsonb;
  v_docs jsonb;
  v_versions jsonb;
  v_audit jsonb;
  v_reports jsonb;
begin
  if private.active_role() = 'ext_user' then
    return null;
  end if;
  select to_jsonb(j) into v_job
    from api.jobs j
   where j.id = p_job_id;

  if v_job is null then
    return null;
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', jp.id,
        'user_id', jp.user_id,
        'display_name', u.display_name,
        'is_monitor', jp.is_monitor,
        'is_trainee', jp.is_trainee
      )
      order by jp.created_at asc
    ),
    '[]'::jsonb
  ) into v_participants
    from survey.job_participant jp
    left join iam.app_user u on u.id = jp.user_id
   where jp.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(sl) order by sl.created_at asc), '[]'::jsonb) into v_survey_lines
    from survey.survey_line sl
   where sl.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(fl) order by fl.created_at asc), '[]'::jsonb) into v_finding_lines
    from survey.finding_line fl
   where fl.job_id = p_job_id;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', jr.id,
        'round_no', jr.round_no,
        'reviewer_user_id', jr.reviewer_user_id,
        'reviewer_name', u.display_name,
        'decision', jr.decision,
        'reason', jr.reason,
        'notes', jr.notes,
        'reviewed_at', jr.reviewed_at
      )
      order by jr.round_no desc
    ),
    '[]'::jsonb
  ) into v_reviews
    from survey.job_review jr
    left join iam.app_user u on u.id = jr.reviewer_user_id
   where jr.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(ar) order by ar.attended_from desc), '[]'::jsonb) into v_attendance
    from survey.attendance_record ar
   where ar.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(bm) order by bm.created_at asc), '[]'::jsonb) into v_billing
    from survey.billing_milestone bm
   where bm.job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(cj) order by cj.created_at asc), '[]'::jsonb) into v_children
    from api.jobs cj
   where cj.parent_job_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) into v_docs
    from api.documents d
   where d.entity_type = 'survey_job'
     and d.entity_id = p_job_id;

  select coalesce(jsonb_agg(to_jsonb(v) order by v.revision_no desc), '[]'::jsonb) into v_versions
    from api.document_versions v
   where v.document_id in (
     select d.id
       from api.documents d
      where d.entity_type = 'survey_job'
        and d.entity_id = p_job_id
   );

  select coalesce(jsonb_agg(to_jsonb(e) order by e.occurred_at desc), '[]'::jsonb) into v_audit
    from api.audit_events e
   where e.subject_id = p_job_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', jr.id,
    'revisionNo', jr.revision_no,
    'workflowTypeCode', jr.workflow_type_code,
    'status', jr.status,
    'submittedAt', jr.submitted_at,
    'releasedAt', jr.released_at,
    'amendmentReasonCode', jr.amendment_reason_code,
    'rowVersion', jr.row_version
  ) order by jr.revision_no desc), '[]'::jsonb) into v_reports
    from survey.job_report jr
   where jr.job_id = p_job_id;

  return jsonb_build_object(
    'job', v_job,
    'participants', v_participants,
    'surveyLines', v_survey_lines,
    'findingLines', v_finding_lines,
    'reviews', v_reviews,
    'attendanceRecords', v_attendance,
    'billingMilestones', v_billing,
    'childJobs', v_children,
    'documents', v_docs,
    'versions', v_versions,
    'auditEvents', v_audit,
    'reports', v_reports
  );
end;
$$;

-- ADR-0029 §§2, 3, 5: Direct internal job creation across all 6 streams.
create function api.job_create(
  p_job_type text,
  p_office_unit_id uuid,
  p_ship_id uuid default null,
  p_org_id uuid default null,
  p_parent_job_id uuid default null,
  p_handling_unit_id uuid default null,
  p_description text default null,
  p_location text default null,
  p_staged_payload jsonb default null,
  p_reason text default 'Job created'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_job_id uuid;
  v_handling_unit_id uuid := p_handling_unit_id;
  v_parent survey.job;
  v_action_kind text;
  v_ship_id uuid := p_ship_id;
  v_org_id uuid := p_org_id;
begin
  if p_job_type = 'pac' then
    raise exception 'pac_job_requires_project' using errcode = '22023';
  end if;
  if p_job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding', 'manual_support') then
    raise exception 'invalid_job_type' using errcode = '22023';
  end if;

  if v_role in ('ext_user', 'int_viewer', 'int_compliance', 'int_hr', 'int_finance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.execute');
    if v_role = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot execute manual_support mutations' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.execute');
    if p_staged_payload is not null then
      v_action_kind := p_staged_payload ->> 'action_kind';
      if v_action_kind is null or v_action_kind not in (
        'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete', 'class_admission_final_entry'
      ) then
        raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
      end if;
    end if;
  end if;

  if p_parent_job_id is not null then
    select * into v_parent from survey.job where id = p_parent_job_id;
    if not found then
      raise exception 'parent_job_not_found' using errcode = 'P0002';
    end if;
    v_ship_id := coalesce(v_ship_id, v_parent.ship_id);
    v_org_id := coalesce(v_org_id, v_parent.org_id);
  end if;

  if v_ship_id is null and v_org_id is null then
    raise exception 'job_target_required: ship_id or org_id must be provided' using errcode = '22023';
  end if;

  if p_job_type = 'mc_testing' and v_org_id is null then
    raise exception 'mc_testing_requires_org_id' using errcode = '22023';
  end if;

  if v_handling_unit_id is null then
    v_handling_unit_id := private.resolve_job_handling_unit(p_job_type, p_office_unit_id);
  end if;

  if v_role <> 'int_sysadmin' then
    if not (
      p_office_unit_id = any (private.my_handling_offices())
      or (v_handling_unit_id is not null and v_handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(p_office_unit_id);
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Job created'), v_org_id);

  insert into survey.job (
    job_type, parent_job_id, ship_id, org_id, office_unit_id, handling_unit_id,
    job_status, description, location, staged_payload, created_by
  ) values (
    p_job_type, p_parent_job_id, v_ship_id, v_org_id, p_office_unit_id, v_handling_unit_id,
    'draft', left(p_description, 200), left(p_location, 100), p_staged_payload, private.uid()
  ) returning id into v_job_id;

  perform private.emit_event(
    'survey.job.created', 'success', 'survey_job', v_job_id, coalesce(v_handling_unit_id, p_office_unit_id),
    coalesce(nullif(btrim(p_reason), ''), 'Job created'),
    jsonb_build_object(
      'job_type', p_job_type,
      'parent_job_id', p_parent_job_id,
      'ship_id', v_ship_id,
      'org_id', v_org_id,
      'office_unit_id', p_office_unit_id,
      'handling_unit_id', v_handling_unit_id
    )
  );

  return v_job_id;
end;
$$;

-- ADR-0029 §3.4 & ADR-0030: Qualification- and scope-filtered candidate picker for job dispatch.
create function api.job_assignable_staff(p_job_id uuid)
returns table (
  id uuid,
  display_name text,
  unit_id uuid,
  unit_code text,
  unit_name text,
  job_title_code text,
  job_title_label text,
  job_family text,
  grade integer,
  scope_tier text,
  can_lead boolean,
  can_review boolean,
  has_countersign_qual boolean,
  has_release_qual boolean,
  qualifications text[],
  monitoring_status text,
  next_monitoring_due date,
  flag_codes text[],
  matrix_match_status text,
  matrix_matched_cells text[],
  matrix_missing_cells text[],
  has_suspended_matrix boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_target_unit uuid;
  v_parent_unit uuid;
  v_req_created_by uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_job from survey.job j where j.id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  v_target_unit := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  if v_role <> 'int_sysadmin' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(v_target_unit);
    end if;
  end if;

  select u.parent_id into v_parent_unit from core.org_unit u where u.id = v_target_unit;

  if v_job.survey_request_id is not null then
    select sr.created_by into v_req_created_by
      from survey.survey_request sr
      join iam.app_user u on u.id = sr.created_by and u.kind = 'internal'
     where sr.id = v_job.survey_request_id;
  elsif v_job.job_type = 'manual_support' then
    v_req_created_by := v_job.created_by;
  end if;

  return query
  with active_pos as (
    select distinct on (sp.user_id)
      sp.user_id,
      sp.unit_id,
      ou.code as unit_code,
      ou.name as unit_name,
      ou.parent_id as unit_parent_id,
      sp.job_title_code,
      jt.label_en as job_title_label,
      sp.job_family,
      jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
    join core.org_unit ou on ou.id = sp.unit_id
    where sp.valid @> now()
    order by sp.user_id, jt.grade desc, sp.unit_id
  ),
  active_roles as (
    select
      ra.user_id,
      coalesce(bool_or(ra.db_role = 'int_surveyor'), false) as has_surveyor_role,
      coalesce(bool_or(ra.db_role = 'int_auditor'), false) as has_auditor_role,
      coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false) as has_ops_role
    from iam.role_assignment ra
    where ra.valid @> now()
      and ra.revoked_at is null
    group by ra.user_id
  ),
  active_quals as (
    select
      sme.user_id,
      array_agg(distinct sme.row_code || ':' || sme.col_code || ':' || sme.level order by sme.row_code || ':' || sme.col_code || ':' || sme.level) as qual_codes,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level in ('Q', 'L')), false) as has_survey_release,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level = 'L'), false) as has_survey_countersign,
      coalesce(bool_or(r.code in ('ISM', 'ISPS', 'MLC') and sme.level in ('Q', 'L')), false) as has_audit_release,
      coalesce(bool_or(r.section = 'plan_approval' and sme.level in ('Q', 'L')), false) as has_any_pa_qual
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    where sme.revoked_at is null
      and sme.status = 'active'
      and sme.valid @> now()
    group by sme.user_id
  ),
  active_flags as (
    select
      fa.user_id,
      array_agg(distinct fa.flag_code order by fa.flag_code) as flag_codes
    from qual.flag_authorization fa
    where fa.authority_kind = 'flag_state'
      and fa.status = 'active'
      and fa.revoked_at is null
      and fa.valid @> now()
    group by fa.user_id
  ),
  latest_monitoring as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id as user_id,
      mr.outcome,
      mr.next_monitoring_due,
      case
        when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
        when mr.next_monitoring_due < current_date then 'overdue'
        when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
        else 'current'
      end as monitoring_status
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  ),
  job_catalog_items as (
    select distinct
      cat.code as catalog_code,
      cat.certificate_type_code,
      cat.survey_audit_type_code,
      cat.is_statutory
    from (
      select sl.survey_catalog_id
        from survey.survey_line sl
       where sl.job_id = v_job.id and sl.survey_catalog_id is not null
      union
      select sri.survey_catalog_id
        from survey.survey_request_item sri
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sri.survey_catalog_id is not null
      union
      select sa.survey_catalog_id
        from survey.survey_request_item sri
        join fleet.survey_audit sa on sa.id = sri.survey_audit_id
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sa.survey_catalog_id is not null
    ) ids
    join core.survey_audit_catalog cat on cat.id = ids.survey_catalog_id
  ),
  job_ship as (
    select s.type_iacs, s.type_mms
      from fleet.ship s
     where s.id = v_job.ship_id
  ),
  job_required_cells as (
    -- Statutory cells from job survey lines / request items
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'statutory'
     and r.active
     and r.certificate_type_code = jci.certificate_type_code
    join qual.matrix_column c
      on c.section = 'statutory'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    join qual.matrix_cell_rule cr
      on cr.row_code = r.code and cr.col_code = c.code and cr.is_applicable
    union
    -- Class Specific Modules from job survey lines / request items
    select distinct
      r.code as row_code,
      'MODULE'::text as col_code,
      (r.code || ':MODULE') as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'class_module'
     and r.active
     and (
       jci.catalog_code = any (r.survey_catalog_codes)
       or (r.certificate_type_code is not null and r.certificate_type_code = jci.certificate_type_code)
     )
    union
    -- Class Fleet In Service cells from ship type + CL survey lines
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL'
     and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    -- Newbuilding jobs require New Building Hull/Machinery for the ship's vessel group
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding'
     and r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join qual.matrix_column c
      on c.section = 'class'
     and c.code in ('NB_HULL', 'NB_MACHINERY')
  ),
  req_summary as (
    select
      count(*)::int as req_count,
      coalesce(array_agg(distinct cell_key order by cell_key), '{}'::text[]) as req_cells
    from job_required_cells
  ),
  staff_matrix_eval as (
    select
      e.user_id,
      coalesce(array_agg(distinct jrc.cell_key order by jrc.cell_key), '{}'::text[]) as matched_cells
    from job_required_cells jrc
    join qual.staff_matrix_entry e
      on e.row_code = jrc.row_code
     and e.col_code = jrc.col_code
     and e.status = 'active'
     and e.revoked_at is null
     and e.valid @> now()
     and e.level in ('Q', 'L')
    group by e.user_id
  ),
  evaluated as (
    select
      u.id,
      u.display_name,
      ap.unit_id,
      ap.unit_code,
      ap.unit_name,
      ap.job_title_code,
      ap.job_title_label,
      ap.job_family,
      ap.grade,
      case
        when ap.unit_id = v_target_unit then 'station'
        when v_parent_unit is not null and (ap.unit_parent_id = v_parent_unit or ap.unit_id = v_parent_unit) then 'region'
        else 'other'
      end as scope_tier,
      case
        when v_job.job_type in ('survey', 'newbuilding', 'audit', 'pac')
             and coalesce(lm.monitoring_status, 'none') in ('overdue', 'unsatisfactory') then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (
            coalesce(ap.grade, 2) <= 1
            or coalesce(aq.has_survey_release, false)
            or coalesce(aq.has_survey_countersign, false)
          )
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and coalesce((
            select private.pa_user_qualified_for_project_discipline(u.id, pj.project_id, pj.discipline_row_code)
              from pa.project_job pj where pj.job_id = p_job_id
          ), coalesce(aq.has_any_pa_qual, false))
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_lead,
      case
        when v_req_created_by is not null and u.id = v_req_created_by then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (coalesce(aq.has_survey_countersign, false) or coalesce(aq.has_survey_release, false))
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and coalesce((
            select private.pa_user_qualified_for_project_discipline(u.id, pj.project_id, pj.discipline_row_code)
              from pa.project_job pj where pj.job_id = p_job_id
          ), coalesce(aq.has_any_pa_qual, false))
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then coalesce((
            select private.pa_user_qualified_for_project_discipline(u.id, pj.project_id, pj.discipline_row_code)
              from pa.project_job pj where pj.job_id = p_job_id
          ), coalesce(aq.has_any_pa_qual, false))
        else coalesce(aq.has_survey_release, false)
      end as has_release_qual,
      coalesce(aq.qual_codes, '{}'::text[]) as qualifications,
      coalesce(lm.monitoring_status, 'none') as monitoring_status,
      lm.next_monitoring_due,
      coalesce(af.flag_codes, '{}'::text[]) as flag_codes,
      case
        when rs.req_count = 0 then 'not_applicable'
        when coalesce(cardinality(sme.matched_cells), 0) = rs.req_count then 'matched'
        when coalesce(cardinality(sme.matched_cells), 0) > 0 then 'partial'
        else 'missing'
      end as matrix_match_status,
      coalesce(sme.matched_cells, '{}'::text[]) as matrix_matched_cells,
      coalesce((
        select array_agg(rc order by rc)
          from unnest(rs.req_cells) as rc
         where not (rc = any (coalesce(sme.matched_cells, '{}'::text[])))
      ), '{}'::text[]) as matrix_missing_cells,
      exists (
        select 1
          from qual.staff_matrix_entry smes
         where smes.user_id = u.id
           and smes.status = 'suspended'
           and smes.revoked_at is null
      ) as has_suspended_matrix
    from iam.app_user u
    cross join req_summary rs
    left join active_pos ap on ap.user_id = u.id
    left join active_roles ar on ar.user_id = u.id
    left join active_quals aq on aq.user_id = u.id
    left join active_flags af on af.user_id = u.id
    left join latest_monitoring lm on lm.user_id = u.id
    left join staff_matrix_eval sme on sme.user_id = u.id
    where u.kind = 'internal'
      and u.status = 'active'
  )
  select
    e.id,
    e.display_name,
    e.unit_id,
    e.unit_code,
    e.unit_name,
    e.job_title_code,
    e.job_title_label,
    e.job_family,
    e.grade,
    e.scope_tier,
    e.can_lead,
    e.can_review,
    e.has_countersign_qual,
    e.has_release_qual,
    e.qualifications,
    e.monitoring_status,
    e.next_monitoring_due,
    e.flag_codes,
    e.matrix_match_status,
    e.matrix_matched_cells,
    e.matrix_missing_cells,
    e.has_suspended_matrix
  from evaluated e
  where e.can_lead or e.can_review
  order by
    case e.scope_tier when 'station' then 1 when 'region' then 2 else 3 end asc,
    coalesce(e.grade, -1) desc,
    e.display_name asc;
end;
$$;

-- ADR-0029 §3.2: Triage-time dual assignment binding BOTH lead_user_id and reviewer_user_id.
create function api.job_assign(
  p_job_id uuid,
  p_expected_row_version int,
  p_lead_user_id uuid,
  p_reviewer_user_id uuid,
  p_participant_ids uuid[] default '{}'::uuid[],
  p_reason text default 'Assigned lead and reviewer'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_req_created_by uuid;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
  v_pid uuid;
begin
  if p_lead_user_id is null or p_reviewer_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if p_lead_user_id = p_reviewer_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_job.job_status not in ('draft', 'assigned') then
    raise exception 'invalid_state_transition: cannot assign job in % status', v_job.job_status using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  if not (
    v_job.office_unit_id = any (private.my_handling_offices())
    or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
  ) then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
  end if;

  if v_job.job_type = 'pac' then
    perform private.assert_authority('pac.job.assign');
  else
    perform private.assert_authority('survey.job.assign');
  end if;

  -- Verify lead and reviewer are active internal users
  if not exists (select 1 from iam.app_user where id = p_lead_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_lead_user' using errcode = '22023';
  end if;
  if not exists (select 1 from iam.app_user where id = p_reviewer_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_reviewer_user' using errcode = '22023';
  end if;

  -- Check participant list does not overlap lead or reviewer
  if p_participant_ids is not null then
    if p_reviewer_user_id = any (p_participant_ids) then
      raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
    end if;
    if p_lead_user_id = any (p_participant_ids) then
      raise exception 'lead_cannot_be_participant' using errcode = '22023';
    end if;
  end if;

  -- Internally initiated request/job: creator cannot be designated reviewer
  if v_job.survey_request_id is not null then
    select sr.created_by into v_req_created_by
      from survey.survey_request sr
      join iam.app_user u on u.id = sr.created_by and u.kind = 'internal'
     where sr.id = v_job.survey_request_id;
    if v_req_created_by is not null and v_req_created_by = p_reviewer_user_id then
      raise exception 'creator_cannot_review' using errcode = '42501';
    end if;
  elsif v_job.created_by is not null and v_job.created_by = p_reviewer_user_id and v_job.job_type = 'manual_support' then
    raise exception 'creator_cannot_review' using errcode = '42501';
  end if;

  -- ADR-0029 §3.4 & ADR-0030: Enforce job-family, qualification, and senior-reviewer grade rules
  v_lead_grade := private.user_active_grade(p_lead_user_id);
  v_reviewer_grade := private.user_active_grade(p_reviewer_user_id);
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_lead_user_id, 'lead', v_lead_grade, p_job_id);
  perform private.assert_job_assignee_eligible(v_job.job_type, p_reviewer_user_id, 'reviewer', v_lead_grade, p_job_id);
  perform private.assert_job_competence(p_job_id, p_lead_user_id, 'lead');
  perform private.assert_job_competence(p_job_id, p_reviewer_user_id, 'reviewer');

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Clear participants first so reviewer trigger never collides with stale participants
  delete from survey.job_participant where job_id = p_job_id;

  update survey.job
     set lead_user_id = p_lead_user_id,
         reviewer_user_id = p_reviewer_user_id,
         job_status = 'assigned',
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if p_participant_ids is not null then
    foreach v_pid in array p_participant_ids loop
      if v_pid is not null then
        insert into survey.job_participant (job_id, user_id, created_by)
        values (p_job_id, v_pid, private.uid())
        on conflict (job_id, user_id) do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'survey.job.assigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_type', v_job.job_type,
      'lead_user_id', p_lead_user_id,
      'reviewer_user_id', p_reviewer_user_id,
      'participant_ids', to_jsonb(coalesce(p_participant_ids, '{}'::uuid[]))
    )
  );

  return p_job_id;
end;
$$;

create function api.job_reassign_lead(
  p_job_id uuid,
  p_expected_row_version int,
  p_new_lead_user_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  perform private.assert_authority('survey.job.assign');
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.reviewer_user_id is not null and p_new_lead_user_id = v_job.reviewer_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := private.user_active_grade(p_new_lead_user_id);
  v_reviewer_grade := case when v_job.reviewer_user_id is not null then private.user_active_grade(v_job.reviewer_user_id) else null end;
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_lead_user_id, 'lead', v_lead_grade, p_job_id);
  perform private.assert_job_competence(p_job_id, p_new_lead_user_id, 'lead');
  if v_job.reviewer_user_id is not null then
    perform private.assert_job_assignee_eligible(v_job.job_type, v_job.reviewer_user_id, 'reviewer', v_lead_grade, p_job_id);
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);
  delete from survey.job_participant where job_id = p_job_id and user_id = p_new_lead_user_id;

  update survey.job
     set lead_user_id = p_new_lead_user_id,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.lead_reassigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('previous_lead_user_id', v_job.lead_user_id, 'new_lead_user_id', p_new_lead_user_id)
  );
  return p_job_id;
end;
$$;

create function api.job_reassign_reviewer(
  p_job_id uuid,
  p_expected_row_version int,
  p_new_reviewer_user_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  perform private.assert_authority('survey.job.assign');
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.lead_user_id is not null and p_new_reviewer_user_id = v_job.lead_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := case when v_job.lead_user_id is not null then private.user_active_grade(v_job.lead_user_id) else null end;
  v_reviewer_grade := private.user_active_grade(p_new_reviewer_user_id);
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_reviewer_user_id, 'reviewer', v_lead_grade, p_job_id);
  perform private.assert_job_competence(p_job_id, p_new_reviewer_user_id, 'reviewer');

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job
     set reviewer_user_id = p_new_reviewer_user_id,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.reviewer_reassigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('previous_reviewer_user_id', v_job.reviewer_user_id, 'new_reviewer_user_id', p_new_reviewer_user_id)
  );
  return p_job_id;
end;
$$;

create function api.job_start(
  p_job_id uuid,
  p_expected_row_version int,
  p_reason text default 'Job execution started'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_changed int;
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'assigned' then
    raise exception 'invalid_state_transition: job must be assigned to start' using errcode = '22023';
  end if;
  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if private.uid() <> v_job.lead_user_id and private.active_role() not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Job execution started'), v_job.org_id);
  update survey.job
     set job_status = 'executing',
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_job.job_type not in ('manual_support', 'pac')
     and not exists (select 1 from survey.job_report where job_id = p_job_id) then
    perform api.job_report_open(p_job_id, v_job.report_workflow_type_code, 'Report revision 1 opened on job start');
  end if;

  return p_job_id;
end;
$$;

-- ADR-0029 §2 & §3: Submit job to pending_review (enforces clean supporting doc for manual_support).
create function api.job_submit_for_review(
  p_job_id uuid,
  p_expected_row_version int,
  p_reason text,
  p_staged_payload jsonb default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_payload jsonb;
  v_action_kind text;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status not in ('assigned', 'executing') then
    raise exception 'invalid_state_transition: job must be assigned or executing' using errcode = '22023';
  end if;
  if v_job.reviewer_user_id is null or v_job.lead_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if private.uid() <> v_job.lead_user_id and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only lead or manager can submit for review' using errcode = '42501';
  end if;

  v_payload := coalesce(p_staged_payload, v_job.staged_payload);

  if v_job.job_type = 'pac' then
    if exists (
      select 1
        from pa.document d
        join pa.document_revision r on r.document_id = d.id
       where d.primary_job_id = p_job_id
         and d.status = 'active'
         and r.status in ('submitted', 'under_review')
    ) then
      raise exception 'pac_job_incomplete' using errcode = '40001';
    end if;
  end if;

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.execute');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot execute manual_support' using errcode = '42501';
    end if;
    if v_payload is null then
      raise exception 'staged_payload_required' using errcode = '22023';
    end if;
    v_action_kind := v_payload ->> 'action_kind';
    if v_action_kind is null or v_action_kind not in (
      'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete', 'class_admission_final_entry'
    ) then
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;
    -- Clean supporting document gate (ADR-0029 §2 / R-07: latest revision must be clean)
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job
     set job_status = 'pending_review',
         review_status = 'pending',
         staged_payload = v_payload,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.submitted_for_review', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_type', v_job.job_type, 'reviewer_user_id', v_job.reviewer_user_id)
  );
  return p_job_id;
end;
$$;

-- ADR-0029 §§2, 3.5: Structured technical review ('approve' | 'request_revision') + atomic manual_support commit.
create function api.job_review_submit(
  p_job_id uuid,
  p_expected_row_version int,
  p_decision text,
  p_reason text,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_round_no int;
  v_changed int;
  v_lead_grade int;
  v_reviewer_grade int;
  v_action_kind text;
  v_target_id uuid;
  v_new_status text;
  v_old_ship_status text;
  v_created_finding_id uuid;
begin
  if p_decision not in ('approve', 'request_revision') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_decision = 'request_revision' and (p_notes is null or btrim(p_notes) = '') then
    raise exception 'review_notes_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'pending_review' then
    raise exception 'invalid_state_transition: job must be in pending_review' using errcode = '22023';
  end if;

  -- Four-eyes & co-participant SoD checks
  if v_job.reviewer_user_id is null or private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_can_review' using errcode = '42501';
  end if;
  if v_job.lead_user_id = private.uid() then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = private.uid()
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.approve');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot approve manual_support' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.approve');
  elsif v_job.job_type = 'pac' then
    perform private.assert_not_break_glass('pac.job.review');
    perform private.assert_authority('pac.job.review');
  else
    perform private.assert_not_break_glass('survey.job.review');
    perform private.assert_authority('survey.job.review');
  end if;

  -- Re-verify reviewer grade and active qualification at sign-off (ADR-0029 §3.4)
  v_lead_grade := private.user_active_grade(v_job.lead_user_id);
  v_reviewer_grade := private.user_active_grade(private.uid());
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, private.uid(), 'reviewer', v_lead_grade, p_job_id);

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = p_job_id;

  insert into survey.job_review (
    job_id, round_no, reviewer_user_id, decision, reason, notes, created_by
  ) values (
    p_job_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid()
  );

  if p_decision = 'request_revision' then
    update survey.job
       set job_status = 'executing',
           review_status = 'revision_requested',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.revision_requested', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
    return p_job_id;
  end if;

  -- Decision = 'approve'
  if v_job.job_type = 'manual_support' then
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;

    v_action_kind := coalesce(v_job.staged_payload ->> 'action_kind', '');
    if v_action_kind = 'ship_status_change' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      v_new_status := v_job.staged_payload ->> 'new_status';
      if v_target_id is null or v_new_status is null then
        raise exception 'invalid_staged_payload: ship_id and new_status required' using errcode = '22023';
      end if;
      if v_job.ship_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      select status into v_old_ship_status from fleet.ship where id = v_target_id for update;
      if not found then
        raise exception 'ship_not_found' using errcode = 'P0002';
      end if;
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      update fleet.ship
         set status = v_new_status,
             updated_by = private.uid()
       where id = v_target_id;
      perform private.emit_event(
        'fleet.ship.status_changed', 'success', 'ship', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('previous_status', v_old_ship_status, 'new_status', v_new_status, 'manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_issue' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      if v_job.ship_id is not null and v_target_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      if v_target_id is not null then
        perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      end if;
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, subject, body, regulatory_reference, severity,
        raised_by, created_by
      ) values (
        coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id),
        coalesce((v_job.staged_payload ->> 'org_id')::uuid, v_job.org_id),
        coalesce(v_job.staged_payload ->> 'finding_type', 'CO'),
        coalesce((v_job.staged_payload ->> 'is_private')::boolean, false),
        coalesce((v_job.staged_payload ->> 'date_issued')::date, current_date),
        v_job.staged_payload ->> 'place_issued',
        (v_job.staged_payload ->> 'due_date')::date,
        coalesce(v_job.staged_payload ->> 'status', 'A'),
        coalesce(v_job.staged_payload ->> 'subject', 'Manual-support finding'),
        coalesce(v_job.staged_payload ->> 'body', p_reason),
        v_job.staged_payload ->> 'regulatory_reference',
        v_job.staged_payload ->> 'severity',
        v_job.lead_user_id,
        private.uid()
      ) returning id into v_created_finding_id;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_created_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_update' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set subject = coalesce(v_job.staged_payload ->> 'subject', subject),
             body = coalesce(v_job.staged_payload ->> 'body', body),
             due_date = coalesce((v_job.staged_payload ->> 'due_date')::date, due_date),
             postponed_due_date = coalesce((v_job.staged_payload ->> 'postponed_due_date')::date, postponed_due_date),
             status = coalesce(v_job.staged_payload ->> 'status', status),
             regulatory_reference = coalesce(v_job.staged_payload ->> 'regulatory_reference', regulatory_reference),
             severity = coalesce(v_job.staged_payload ->> 'severity', severity),
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_close' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set status = 'C',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.closed', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_delete' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      update fleet.finding_comment
         set status = 'X',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.deleted', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'class_admission_final_entry' then
      declare
        v_adm_id uuid := (v_job.staged_payload ->> 'assessment_id')::uuid;
        v_adm survey.class_admission_assessment;
        v_ft_exp date := nullif(btrim(coalesce(v_job.staged_payload ->> 'full_term_expiry_date', '')), '')::date;
        v_upgrade_stat boolean := coalesce((v_job.staged_payload ->> 'upgrade_interim_statutory')::boolean, true);
        v_dec_basis text := coalesce(nullif(btrim(v_job.staged_payload ->> 'decision_basis'), ''), p_reason);
      begin
        if v_adm_id is null then
          raise exception 'invalid_staged_payload: assessment_id required' using errcode = '22023';
        end if;
        select * into v_adm from survey.class_admission_assessment where id = v_adm_id;
        if not found then
          raise exception 'class_admission_not_found' using errcode = 'P0002';
        end if;
        if v_job.ship_id is not null and v_adm.ship_id <> v_job.ship_id then
          raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
        end if;

        perform set_config('mms.internal_ms_job_final_entry', '1', true);
        perform api.class_admission_decide(
          p_assessment_id => v_adm.id,
          p_decision => 'final_entry',
          p_effective_date => current_date,
          p_decision_basis => v_dec_basis,
          p_expected_version => v_adm.row_version,
          p_decision_document_id => null,
          p_full_term_expiry_date => v_ft_exp,
          p_upgrade_interim_statutory => v_upgrade_stat
        );
      end;
    else
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;

    update survey.job
       set job_status = 'completed',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'action_kind', v_action_kind, 'notes', p_notes)
    );
    perform private.emit_event(
      'survey.job.completed', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('job_type', 'manual_support', 'action_kind', v_action_kind)
    );
  else
    update survey.job
       set job_status = 'approved',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    -- ADR-0039 (R3): breakdown crediting now executes atomically in private.post_released_report at release.

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
  end if;

  return p_job_id;
end;
$$;

-- ADR-0029 §4.1: Field attendance record logging.
create function api.job_attendance_add(
  p_job_id uuid,
  p_attended_from timestamptz,
  p_attended_to timestamptz,
  p_attendance_mode text,
  p_port_code text default null,
  p_location_detail text default null,
  p_boarding_evidence_doc_id uuid default null,
  p_notes text default null,
  p_attended_local_date date default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_id uuid;
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding') then
    raise exception 'attendance_not_applicable_for_job_type' using errcode = '22023';
  end if;
  if v_job.job_status not in ('assigned', 'executing')
     and not exists (select 1 from survey.job_report jr where jr.job_id = p_job_id and jr.status = 'draft') then
    raise exception 'invalid_state_transition: attendance may only be added while assigned, executing, or in open draft report' using errcode = '22023';
  end if;
  if p_attended_to < p_attended_from then
    raise exception 'invalid_dates: attended_to must be >= attended_from' using errcode = '22023';
  end if;
  if private.active_role() in ('ext_user', 'int_viewer', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.active_role() not in ('int_manager', 'int_coordinator')
     and private.uid() <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = private.uid()) then
    raise exception 'insufficient_privilege: only lead, participant, coordinator, or manager may log attendance' using errcode = '42501';
  end if;

  insert into survey.attendance_record (
    job_id, user_id, attended_from, attended_to, attended_local_date, attendance_mode,
    port_code, location_detail, boarding_evidence_doc_id, notes, created_by
  ) values (
    p_job_id, private.uid(), p_attended_from, p_attended_to,
    coalesce(p_attended_local_date, (p_attended_to at time zone 'UTC')::date),
    p_attendance_mode,
    p_port_code, p_location_detail, p_boarding_evidence_doc_id, p_notes, private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'survey.attendance.recorded', 'success', 'survey_job', p_job_id, v_job.office_unit_id, p_notes,
    jsonb_build_object('attendance_id', v_id, 'attendance_mode', p_attendance_mode, 'port_code', p_port_code)
  );
  return v_id;
end;
$$;

-- ADR-0029 §4.3: Billing milestone tracking reconciled with survey.job.fee.
create function api.job_billing_milestone_add(
  p_job_id uuid,
  p_fee_type text,
  p_amount numeric,
  p_currency char(3) default 'USD',
  p_description text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_id uuid;
  v_total numeric(12, 2);
begin
  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if private.active_role() not in ('int_coordinator', 'int_manager', 'int_finance', 'int_surveyor', 'int_auditor') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if private.active_role() <> 'int_finance' then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
    if exists (select 1 from survey.job_report jr where jr.job_id = p_job_id and jr.status = 'released')
       and not exists (select 1 from survey.job_report jr where jr.job_id = p_job_id and jr.status = 'draft') then
      raise exception 'billing_locked_after_report_release' using errcode = '22023';
    end if;
  end if;

  insert into survey.billing_milestone (
    job_id, fee_type, description, amount, currency, billed_status, created_by
  ) values (
    p_job_id, p_fee_type, p_description, p_amount, upper(p_currency), 'unbilled', private.uid()
  ) returning id into v_id;

  select coalesce(sum(amount), 0) into v_total
    from survey.billing_milestone
   where job_id = p_job_id
     and billed_status <> 'waived';

  update survey.job
     set fee = least(v_total, 9999999.99),
         updated_by = private.uid()
   where id = p_job_id;

  perform private.emit_event(
    'survey.billing_milestone.created', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_description,
    jsonb_build_object('milestone_id', v_id, 'fee_type', p_fee_type, 'amount', p_amount, 'currency', upper(p_currency))
  );
  return v_id;
end;
$$;

-- ADR-0029 §4.2: Deficiency / Condition of Class postponement with Flag concurrence gate.
create function api.finding_comment_postpone(
  p_finding_id uuid,
  p_new_due_date date,
  p_reason text,
  p_risk_mitigation text,
  p_flag_concurrence_doc_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fc fleet.finding_comment;
  v_is_statutory boolean;
  v_effective_due date;
  v_max_due date;
begin
  if p_new_due_date is null then
    raise exception 'new_due_date_required' using errcode = '22023';
  end if;
  if p_new_due_date <= current_date then
    raise exception 'new_due_date_must_be_future' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_risk_mitigation is null or btrim(p_risk_mitigation) = '' then
    raise exception 'risk_mitigation_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.deficiency.postpone');
  perform private.assert_authority('survey.deficiency.postpone');

  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.ship_id is not null then
    perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_fc.ship_id));
  end if;
  if v_fc.status in ('C', 'X') then
    raise exception 'invalid_state_transition: cannot postpone closed or voided finding' using errcode = '22023';
  end if;

  v_effective_due := coalesce(v_fc.postponed_due_date, v_fc.due_date);
  if v_effective_due is not null and p_new_due_date <= v_effective_due then
    raise exception 'new_due_date_must_exceed_current_due_date' using errcode = '22023';
  end if;

  v_is_statutory := (
    v_fc.finding_type in ('S', 'SD', 'ST', 'MN')
    or v_fc.severity in ('detainable', 'major_non_conformity')
  );
  if v_is_statutory then
    if p_flag_concurrence_doc_id is null then
      raise exception 'flag_concurrence_document_required' using errcode = '22023';
    end if;
    v_max_due := (current_date + interval '5 years')::date;
  else
    v_max_due := (coalesce(v_effective_due, current_date) + interval '6 months')::date;
  end if;

  if p_new_due_date > v_max_due then
    raise exception 'postponement_exceeds_maximum_window' using errcode = '22023';
  end if;

  if p_flag_concurrence_doc_id is not null then
    perform private.assert_valid_ship_document(p_flag_concurrence_doc_id, v_fc.ship_id, v_fc.org_id, null);
  end if;

  perform private.set_change_context(p_reason, v_fc.org_id);

  update fleet.finding_comment
     set status = 'P',
         postponed_due_date = p_new_due_date,
         risk_mitigation = coalesce(nullif(btrim(p_risk_mitigation), ''), risk_mitigation),
         flag_concurrence_doc_id = coalesce(p_flag_concurrence_doc_id, flag_concurrence_doc_id),
         updated_by = private.uid()
   where id = p_finding_id;

  perform private.emit_event(
    'fleet.finding.postponed', 'success', 'finding_comment', p_finding_id, null, p_reason,
    jsonb_build_object(
      'previous_due_date', v_fc.due_date,
      'postponed_due_date', p_new_due_date,
      'risk_mitigation', p_risk_mitigation,
      'flag_concurrence_doc_id', p_flag_concurrence_doc_id
    )
  );
  return p_finding_id;
end;
$$;

-- ADR-0029 §4.2: Deficiency / Condition of Class closure via field job or approved manual_support job.
create function api.finding_comment_close(
  p_finding_id uuid,
  p_closing_job_id uuid,
  p_reason text,
  p_evidence_doc_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fc fleet.finding_comment;
  v_job survey.job;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_closing_job_id is null then
    raise exception 'closing_job_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.deficiency.close');
  perform private.assert_authority('survey.deficiency.close');

  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.ship_id is not null then
    perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_fc.ship_id));
  end if;
  if v_fc.status in ('C', 'X') then
    raise exception 'invalid_state_transition: finding already closed or voided' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_closing_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(p_closing_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_fc.ship_id is not null and v_job.ship_id is distinct from v_fc.ship_id then
    raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
  end if;

  if v_job.job_type = 'manual_support' then
    if v_job.job_status not in ('approved', 'completed')
       or v_job.reviewer_user_id is null
       or v_job.reviewer_user_id = v_job.lead_user_id then
      raise exception 'approved_manual_support_job_required' using errcode = '42501';
    end if;
    if p_evidence_doc_id is not null then
      perform private.assert_valid_ship_document(p_evidence_doc_id, v_fc.ship_id, v_fc.org_id, p_closing_job_id);
    elsif not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_closing_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;
  elsif v_job.job_type in ('survey', 'audit', 'mc_testing', 'newbuilding') then
    if v_job.job_status not in ('executing', 'pending_review', 'approved', 'completed') then
      raise exception 'closing_job_not_eligible' using errcode = '22023';
    end if;
    if v_job.job_status not in ('approved', 'completed')
       and not exists (select 1 from survey.attendance_record a where a.job_id = p_closing_job_id)
       and not exists (select 1 from survey.job_report jr where jr.job_id = p_closing_job_id and jr.status in ('approved', 'released')) then
      raise exception 'closing_job_attendance_or_approval_required' using errcode = '22023';
    end if;
    if p_evidence_doc_id is null then
      raise exception 'evidence_document_required' using errcode = '22023';
    end if;
    perform private.assert_valid_ship_document(p_evidence_doc_id, v_fc.ship_id, v_fc.org_id, p_closing_job_id);
  else
    raise exception 'invalid_closing_job_type' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_fc.org_id);

  update fleet.finding_comment
     set status = 'C',
         closed_by = private.uid(),
         closed_at = now(),
         closing_job_id = p_closing_job_id,
         is_active = false,
         updated_by = private.uid()
   where id = p_finding_id;

  perform private.emit_event(
    'fleet.finding.closed', 'success', 'finding_comment', p_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('closing_job_id', p_closing_job_id, 'evidence_doc_id', p_evidence_doc_id)
  );
  return p_finding_id;
end;
$$;

revoke all on function api.job_detail(uuid) from public;
grant execute on function api.job_detail(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke all on function api.job_create(text, uuid, uuid, uuid, uuid, uuid, text, text, jsonb, text) from public;
grant execute on function api.job_create(text, uuid, uuid, uuid, uuid, uuid, text, text, jsonb, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;

revoke all on function api.job_assignable_staff(uuid) from public;
grant execute on function api.job_assignable_staff(uuid) to
  int_coordinator, int_manager, int_surveyor, int_auditor, int_sysadmin;

-- Phase 3: Add or update Trainee / Field Monitor participant on a job.
create function api.job_participant_set(
  p_job_id uuid,
  p_user_id uuid,
  p_is_trainee boolean default false,
  p_is_monitor boolean default false,
  p_reason text default 'Participant updated'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_id uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_compliance', 'int_surveyor', 'int_auditor') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  if v_role in ('int_surveyor', 'int_auditor') then
    if v_job.lead_user_id is null or v_job.lead_user_id <> private.uid() then
      raise exception 'insufficient_authority' using errcode = '42501';
    end if;
  elsif v_role <> 'int_compliance' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
    end if;
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status = 'active') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  if p_user_id = v_job.reviewer_user_id then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if coalesce(p_is_monitor, false) and p_user_id = v_job.lead_user_id then
    raise exception 'lead_cannot_monitor_self' using errcode = '42501';
  end if;

  perform private.set_change_context(trim(p_reason), v_job.org_id);

  insert into survey.job_participant (job_id, user_id, is_trainee, is_monitor)
  values (p_job_id, p_user_id, coalesce(p_is_trainee, false), coalesce(p_is_monitor, false))
  on conflict (job_id, user_id) do update
    set is_trainee = excluded.is_trainee,
        is_monitor = excluded.is_monitor
  returning id into v_id;

  perform private.emit_event(
    'survey.job.participant_set', 'success', 'survey_job', p_job_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    trim(p_reason),
    jsonb_build_object(
      'participant_id', v_id,
      'user_id', p_user_id,
      'is_trainee', coalesce(p_is_trainee, false),
      'is_monitor', coalesce(p_is_monitor, false)
    )
  );

  return v_id;
end;
$$;

revoke all on function api.job_participant_set(uuid, uuid, boolean, boolean, text) from public;
grant execute on function api.job_participant_set(uuid, uuid, boolean, boolean, text) to
  int_coordinator, int_manager, int_compliance, int_surveyor, int_auditor;

revoke all on function api.job_assign(uuid, int, uuid, uuid, uuid[], text) from public;
grant execute on function api.job_assign(uuid, int, uuid, uuid, uuid[], text) to
  int_coordinator, int_manager;

revoke all on function api.job_reassign_lead(uuid, int, uuid, text) from public;
grant execute on function api.job_reassign_lead(uuid, int, uuid, text) to
  int_coordinator, int_manager;

revoke all on function api.job_reassign_reviewer(uuid, int, uuid, text) from public;
grant execute on function api.job_reassign_reviewer(uuid, int, uuid, text) to
  int_coordinator, int_manager;

revoke all on function api.job_start(uuid, int, text) from public;
grant execute on function api.job_start(uuid, int, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_submit_for_review(uuid, int, text, jsonb) from public;
grant execute on function api.job_submit_for_review(uuid, int, text, jsonb) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_review_submit(uuid, int, text, text, text) from public;
grant execute on function api.job_review_submit(uuid, int, text, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_attendance_add(uuid, timestamptz, timestamptz, text, text, text, uuid, text, date) from public;
grant execute on function api.job_attendance_add(uuid, timestamptz, timestamptz, text, text, text, uuid, text, date) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_billing_milestone_add(uuid, text, numeric, char, text) from public;
grant execute on function api.job_billing_milestone_add(uuid, text, numeric, char, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_finance;

revoke all on function api.finding_comment_postpone(uuid, date, text, text, uuid) from public;
grant execute on function api.finding_comment_postpone(uuid, date, text, text, uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.finding_comment_close(uuid, uuid, text, uuid) from public;
grant execute on function api.finding_comment_close(uuid, uuid, text, uuid) to
  int_surveyor, int_auditor, int_manager;

create view api.job_competence_bypasses
with (security_invoker = true)
as
select
  b.id,
  b.job_id,
  b.user_id,
  u.display_name as user_name,
  b.assignment_role,
  b.missing_cells,
  b.reason,
  b.requested_by,
  req.display_name as requested_by_name,
  b.approved_by,
  app.display_name as approved_by_name,
  b.valid_until,
  b.privileged_change_id,
  b.revoked_at,
  b.revoked_by,
  b.revoke_reason,
  b.created_at
from survey.job_competence_bypass b
join iam.app_user u on u.id = b.user_id
join iam.app_user req on req.id = b.requested_by
join iam.app_user app on app.id = b.approved_by;

grant select on api.job_competence_bypasses to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function api.job_competence_bypass_revoke(
  p_bypass_id uuid,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_b survey.job_competence_bypass;
begin
  if private.uid() is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if private.active_role() not in ('int_manager', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_b from survey.job_competence_bypass where id = p_bypass_id for update;
  if not found then
    raise exception 'competence_bypass_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(v_b.job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_b.revoked_at is not null then
    raise exception 'competence_bypass_already_revoked' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason), null);

  update survey.job_competence_bypass
     set revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = btrim(p_reason),
         updated_by = private.uid()
   where id = p_bypass_id;

  perform private.emit_event(
    'survey.job.competence_bypass_revoked', 'success', 'job_competence_bypass', p_bypass_id,
    null, btrim(p_reason),
    jsonb_build_object('job_id', v_b.job_id, 'user_id', v_b.user_id, 'assignment_role', v_b.assignment_role)
  );

  return p_bypass_id;
end;
$$;

revoke all on function api.job_competence_bypass_revoke(uuid, text) from public;
grant execute on function api.job_competence_bypass_revoke(uuid, text) to
  int_manager, int_compliance;

create function api.job_update_description(
  p_job_id uuid,
  p_expected_row_version int,
  p_description text,
  p_reason text default 'Updated job description'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_role text;
  v_desc text := nullif(btrim(p_description), '');
  v_changed int;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);

  if v_desc is not null and char_length(v_desc) > 200 then
    raise exception 'description_too_long' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('cancelled', 'rejected') then
    raise exception 'invalid_state_transition: cannot edit cancelled or rejected job' using errcode = '22023';
  end if;

  if v_role not in ('int_manager', 'int_coordinator')
     and private.uid() <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and private.uid() <> coalesce(v_job.reviewer_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and v_job.lead_user_id is not null
     and not exists (
       select 1 from survey.job_participant jp
       where jp.job_id = p_job_id and jp.user_id = private.uid()
     ) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Updated job description'), v_job.org_id);
  update survey.job
     set description = v_desc,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  return p_job_id;
end;
$$;

revoke all on function api.job_update_description(uuid, int, text, text) from public;
grant execute on function api.job_update_description(uuid, int, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

create function api.job_update_dates(
  p_job_id uuid,
  p_expected_row_version int,
  p_commenced_date date default null,
  p_completed_date date default null,
  p_location text default null,
  p_reason text default 'Updated job dates'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_role text;
  v_loc text := nullif(btrim(p_location), '');
  v_changed int;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);

  if p_commenced_date is not null and p_completed_date is not null and p_completed_date < p_commenced_date then
    raise exception 'completed_date_before_commenced_date: completion date cannot precede start date' using errcode = '22023';
  end if;
  if v_loc is not null and char_length(v_loc) > 100 then
    raise exception 'location_too_long' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('cancelled', 'rejected') then
    raise exception 'invalid_state_transition: cannot edit cancelled or rejected job' using errcode = '22023';
  end if;

  if v_role not in ('int_manager', 'int_coordinator')
     and private.uid() <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and private.uid() <> coalesce(v_job.reviewer_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and v_job.lead_user_id is not null
     and not exists (
       select 1 from survey.job_participant jp
       where jp.job_id = p_job_id and jp.user_id = private.uid()
     ) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Updated job dates'), v_job.org_id);
  update survey.job
     set commenced_date = p_commenced_date,
         completed_date = p_completed_date,
         location = v_loc,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  return p_job_id;
end;
$$;

revoke all on function api.job_update_dates(uuid, int, date, date, text, text) from public;
grant execute on function api.job_update_dates(uuid, int, date, date, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

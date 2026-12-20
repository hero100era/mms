-- ADR-0039: Survey Job Reporting Workflow, Draft-Locked Content APIs,
-- Smart Breakdown-Linked Checklist Initialization, Atomic Release Posting,
-- Client Portal Views, Management Worklist, and Admin Template/Catalog APIs.

-- =============================================================================
-- 1. Client-Safe Views (R7, R8) & Staff Catalog Views
-- =============================================================================

create view api.client_jobs
with (security_invoker = true)
as
select
  j.id,
  j.job_type,
  j.survey_request_id,
  sr.request_no as survey_request_no,
  j.ship_id,
  s.name as ship_name,
  s.imo_number as ship_imo_number,
  j.org_id,
  o.name as org_name,
  j.job_status,
  j.description,
  j.location,
  j.created_at,
  j.updated_at
from survey.job j
left join survey.survey_request sr on sr.id = j.survey_request_id
left join fleet.ship s on s.id = j.ship_id
left join party.organization o on o.id = j.org_id;

grant select on api.client_jobs to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- Released reports visible to ext_user via security-definer helper returning only
-- non-private released snapshot fields for jobs the caller can see via job_ext_read.
create function api.client_job_reports(p_ship_id uuid default null)
returns table (
  report_id uuid,
  job_id uuid,
  job_type text,
  ship_id uuid,
  ship_name text,
  ship_imo_number text,
  revision_no integer,
  workflow_type_code varchar,
  released_at timestamptz,
  report_document_id uuid,
  public_findings jsonb,
  certificate_lines jsonb,
  survey_lines jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := private.active_role();
  v_org_ids uuid[];
begin
  if v_role = 'ext_user' then
    v_org_ids := private.my_org_ids();
    return query
    select
      jr.id,
      j.id,
      j.job_type,
      j.ship_id,
      s.name::text,
      s.imo_number::text,
      jr.revision_no,
      jr.workflow_type_code,
      jr.released_at,
      jr.report_document_id,
      coalesce(jr.content_snapshot->'publicFindings', '[]'::jsonb),
      coalesce(jr.content_snapshot->'certificateLines', '[]'::jsonb),
      coalesce(jr.content_snapshot->'surveyLines', '[]'::jsonb)
    from survey.job_report jr
    join survey.job j on j.id = jr.job_id
    left join fleet.ship s on s.id = j.ship_id
    where jr.status = 'released'
      and (p_ship_id is null or j.ship_id = p_ship_id)
      and (
        (j.ship_id is not null and private.ext_can_read_ship(j.ship_id))
        or (j.ship_id is null and j.org_id = any (v_org_ids))
      )
    order by jr.released_at desc;
  else
    return query
    select
      jr.id,
      j.id,
      j.job_type,
      j.ship_id,
      s.name::text,
      s.imo_number::text,
      jr.revision_no,
      jr.workflow_type_code,
      jr.released_at,
      jr.report_document_id,
      coalesce(jr.content_snapshot->'publicFindings', '[]'::jsonb),
      coalesce(jr.content_snapshot->'certificateLines', '[]'::jsonb),
      coalesce(jr.content_snapshot->'surveyLines', '[]'::jsonb)
    from survey.job_report jr
    join survey.job j on j.id = jr.job_id
    left join fleet.ship s on s.id = j.ship_id
    where jr.status = 'released'
      and private.can_read_job(j.id)
      and (p_ship_id is null or j.ship_id = p_ship_id)
    order by jr.released_at desc;
  end if;
end;
$$;

create view api.report_workflow_types
with (security_invoker = true)
as
select
  w.code,
  w.name,
  w.job_type,
  w.countersign_policy,
  w.review_policy,
  w.release_action_code,
  w.countersign_action_code,
  w.submit_deadline_days,
  w.requires_attendance,
  w.requires_onboard_approval,
  w.is_active,
  coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', r.id,
      'docType', r.doc_type,
      'vesselTypeMms', r.vessel_type_mms,
      'surveyAuditTypeCode', r.survey_audit_type_code,
      'description', r.description,
      'isActive', r.is_active
    ) order by r.id)
    from core.report_document_requirement r
    where r.workflow_type_code = w.code
  ), '[]'::jsonb) as document_requirements
from core.report_workflow_type w;

create view api.report_amendment_reasons
with (security_invoker = true)
as
select code, name, is_active
from core.report_amendment_reason;

create view api.checklist_templates
with (security_invoker = true)
as
select
  rt.code,
  rt.survey_catalog_id,
  sac.code as survey_catalog_code,
  sac.name as survey_catalog_name,
  sac.is_periodical as survey_catalog_is_periodical,
  rt.workflow_type_code,
  rt.name,
  rt.version,
  rt.status,
  rt.description,
  rt.is_active,
  rt.row_version,
  rt.created_at,
  rt.updated_at,
  pub.id as published_version_id,
  pub.version_number as published_version_number,
  drf.id as draft_version_id,
  drf.version_number as draft_version_number,
  (
    select count(*)::int
      from core.checklist_section cs
     where cs.template_version_id = coalesce(pub.id, drf.id)
       and cs.is_active is true
  ) as section_count
from core.checklist_template rt
left join core.survey_audit_catalog sac on sac.id = rt.survey_catalog_id
left join lateral (
  select v.id, v.version_number
    from core.checklist_template_version v
   where v.checklist_template_code = rt.code
     and v.status = 'published'
     and (v.effective_from is null or v.effective_from <= current_date)
   order by v.effective_from desc nulls last, v.version_number desc
   limit 1
) pub on true
left join core.checklist_template_version drf
  on drf.checklist_template_code = rt.code and drf.status = 'draft';

create view api.checklist_results
with (security_invoker = true)
as
select
  cr.code,
  cr.description,
  cr.outcome,
  cr.requires_remark,
  cr.requires_finding,
  cr.credits_breakdown_item,
  cr.sort_order
from core.checklist_result cr
order by cr.sort_order, cr.code;

grant select on
  api.report_workflow_types,
  api.report_amendment_reasons,
  api.checklist_templates,
  api.checklist_results
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- 2. Report Open, Detail, Completeness Check & Worklist
-- =============================================================================

create function api.job_report_open(
  p_job_id uuid,
  p_workflow_type_code text default null,
  p_reason text default 'Survey report revision 1 opened'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_existing_id uuid;
  v_wf_code varchar(30);
  v_report_id uuid;
  v_prepared_by uuid;
begin
  if private.active_role() not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'dual_assignment_required' using errcode = '22023';
  end if;

  select id into v_existing_id
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;
  if v_existing_id is not null then
    return v_existing_id;
  end if;

  if exists (select 1 from survey.job_report where job_id = p_job_id) then
    raise exception 'use_open_amendment_for_subsequent_revision' using errcode = '22023';
  end if;

  v_wf_code := coalesce(nullif(btrim(p_workflow_type_code), ''), private.resolve_report_workflow_type(p_job_id));
  if v_wf_code is null or not exists (select 1 from core.report_workflow_type where code = v_wf_code and is_active is true) then
    raise exception 'invalid_workflow_type' using errcode = '22023';
  end if;

  v_prepared_by := coalesce(v_job.lead_user_id, private.uid());

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Survey report revision 1 opened'), v_job.org_id);

  if v_job.report_workflow_type_code is null or v_job.report_workflow_type_code <> v_wf_code then
    update survey.job
       set report_workflow_type_code = v_wf_code,
           updated_by = private.uid()
     where id = p_job_id;
  end if;

  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status, prepared_by, created_by, updated_by
  ) values (
    p_job_id, 1, v_wf_code, 'draft', v_prepared_by, private.uid(), private.uid()
  ) returning id into v_report_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, actor_id
  ) values (
    v_report_id, 'created', null, 'draft', coalesce(nullif(btrim(p_reason), ''), 'Report revision 1 opened'), private.uid()
  );

  return v_report_id;
end;
$$;

create function api.job_report_check(p_job_report_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_issues jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(v_report.job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  v_issues := private.report_completeness_issues(p_job_report_id);
  return jsonb_build_object(
    'jobReportId', p_job_report_id,
    'isComplete', jsonb_array_length(v_issues) = 0,
    'countersignRequired', private.report_requires_countersign(p_job_report_id),
    'issues', v_issues
  );
end;
$$;

create function api.job_report_detail(p_job_report_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_ship fleet.ship;
  v_revisions jsonb;
  v_events jsonb;
  v_reviews jsonb;
  v_live_content jsonb;
  v_check jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    return null;
  end if;
  if not private.can_read_job(v_report.job_id) then
    return null;
  end if;

  select * into v_job from survey.job where id = v_report.job_id;
  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', r.id,
    'revisionNo', r.revision_no,
    'status', r.status,
    'amendmentReasonCode', r.amendment_reason_code,
    'amendmentReasonText', r.amendment_reason_text,
    'submittedAt', r.submitted_at,
    'releasedAt', r.released_at,
    'contentSnapshot', r.content_snapshot
  ) order by r.revision_no desc), '[]'::jsonb)
    into v_revisions
    from survey.job_report r
   where r.job_id = v_report.job_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
    'eventType', e.event_type,
    'fromStatus', e.from_status,
    'toStatus', e.to_status,
    'reason', e.reason,
    'notes', e.notes,
    'actorId', e.actor_id,
    'actorName', u.display_name,
    'occurredAt', e.occurred_at
  ) order by e.occurred_at desc), '[]'::jsonb)
    into v_events
    from survey.job_report_event e
    left join iam.app_user u on u.id = e.actor_id
   where e.job_report_id = p_job_report_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', rv.id,
    'roundNo', rv.round_no,
    'decision', rv.decision,
    'reason', rv.reason,
    'notes', rv.notes,
    'reviewerUserId', rv.reviewer_user_id,
    'reviewerName', u.display_name,
    'reviewedAt', rv.reviewed_at
  ) order by rv.round_no desc), '[]'::jsonb)
    into v_reviews
    from survey.job_review rv
    left join iam.app_user u on u.id = rv.reviewer_user_id
   where rv.job_report_id = p_job_report_id or (rv.job_report_id is null and rv.job_id = v_report.job_id);

  if v_report.status in ('released', 'superseded') and v_report.content_snapshot is not null then
    v_live_content := v_report.content_snapshot;
  else
    v_live_content := private.report_build_snapshot(v_report.job_id, p_job_report_id);
  end if;

  if v_report.status in ('draft', 'onboard_approved') then
    v_check := jsonb_build_object(
      'isComplete', jsonb_array_length(private.report_completeness_issues(p_job_report_id)) = 0,
      'countersignRequired', private.report_requires_countersign(p_job_report_id),
      'issues', private.report_completeness_issues(p_job_report_id)
    );
  else
    v_check := jsonb_build_object(
      'isComplete', true,
      'countersignRequired', v_report.countersign_required,
      'issues', '[]'::jsonb
    );
  end if;

  return jsonb_build_object(
    'report', jsonb_build_object(
      'id', v_report.id,
      'jobId', v_report.job_id,
      'revisionNo', v_report.revision_no,
      'workflowTypeCode', v_report.workflow_type_code,
      'workflowTypeName', v_wf.name,
      'countersignPolicy', v_wf.countersign_policy,
      'reviewPolicy', v_wf.review_policy,
      'releaseActionCode', v_wf.release_action_code,
      'submitDeadlineDays', v_wf.submit_deadline_days,
      'requiresOnboardApproval', v_wf.requires_onboard_approval,
      'status', v_report.status,
      'supersedesReportId', v_report.supersedes_report_id,
      'amendmentReasonCode', v_report.amendment_reason_code,
      'amendmentReasonText', v_report.amendment_reason_text,
      'preparedBy', v_report.prepared_by,
      'preparedByName', (select display_name from iam.app_user where id = v_report.prepared_by),
      'onboardApprovedBy', v_report.onboard_approved_by,
      'onboardApprovedByName', (select display_name from iam.app_user where id = v_report.onboard_approved_by),
      'onboardApprovedAt', v_report.onboard_approved_at,
      'onboardContentHash', v_report.onboard_content_hash,
      'hasOnboardSnapshot', (v_report.onboard_snapshot is not null),
      'submittedAt', v_report.submitted_at,
      'countersignRequired', v_report.countersign_required,
      'countersignedBy', v_report.countersigned_by,
      'countersignedByName', (select display_name from iam.app_user where id = v_report.countersigned_by),
      'countersignedAt', v_report.countersigned_at,
      'reviewedBy', v_report.reviewed_by,
      'reviewedByName', (select display_name from iam.app_user where id = v_report.reviewed_by),
      'reviewedAt', v_report.reviewed_at,
      'releasedBy', v_report.released_by,
      'releasedByName', (select display_name from iam.app_user where id = v_report.released_by),
      'releasedAt', v_report.released_at,
      'contentHash', v_report.content_hash,
      'reportDocumentId', v_report.report_document_id,
      'draftDocumentId', v_report.draft_document_id,
      'lastAttendanceDate', v_report.last_attendance_date,
      'rowVersion', v_report.row_version,
      'createdAt', v_report.created_at,
      'updatedAt', v_report.updated_at
    ),
    'job', jsonb_build_object(
      'id', v_job.id,
      'jobType', v_job.job_type,
      'jobStatus', v_job.job_status,
      'shipId', v_job.ship_id,
      'shipName', v_ship.name,
      'shipImoNumber', v_ship.imo_number,
      'shipHasEspNotation', (
        v_job.ship_id is not null and exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = v_job.ship_id
             and scn.is_current is true
             and scn.status = 'active'
             and upper(cn.notation_code) = 'ESP'
        )
      ),
      'shipHasPmsNotation', (
        v_job.ship_id is not null and exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = v_job.ship_id
             and scn.is_current is true
             and scn.status = 'active'
             and upper(cn.notation_code) = 'PMS'
        )
      ),
      'leadUserId', v_job.lead_user_id,
      'leadUserName', (select display_name from iam.app_user where id = v_job.lead_user_id),
      'reviewerUserId', v_job.reviewer_user_id,
      'reviewerUserName', (select display_name from iam.app_user where id = v_job.reviewer_user_id),
      'location', v_job.location,
      'description', v_job.description,
      'rowVersion', v_job.row_version
    ),
    'content', v_live_content,
    'completeness', v_check,
    'revisions', v_revisions,
    'events', v_events,
    'reviews', v_reviews,
    'statements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ss.id,
        'jobId', ss.job_id,
        'jobReportId', ss.job_report_id,
        'statementNo', ss.statement_no,
        'sequenceNo', ss.sequence_no,
        'statementKind', ss.statement_kind,
        'status', ss.status,
        'classStatus', ss.class_status,
        'issuedPlace', ss.issued_place,
        'issuedAt', ss.issued_at,
        'issuedBy', ss.issued_by,
        'issuedByName', iu.display_name,
        'reason', ss.reason,
        'remarks', ss.remarks,
        'masterName', ss.master_name,
        'masterRank', ss.master_rank,
        'masterAcknowledgedAt', ss.master_acknowledged_at,
        'masterAcknowledgedBy', ss.master_acknowledged_by,
        'masterAcknowledgedByName', au.display_name,
        'signedDocumentId', ss.signed_document_id,
        'signedDocumentTitle', sd.title,
        'supersedesStatementId', ss.supersedes_statement_id,
        'supersedesStatementNo', prev.statement_no,
        'supersededAt', ss.superseded_at,
        'supersededReason', ss.superseded_reason,
        'contentHash', ss.content_hash,
        'contentSnapshot', ss.content_snapshot,
        'rowVersion', ss.row_version
      ) order by ss.sequence_no desc)
      from survey.survey_statement ss
      left join iam.app_user iu on iu.id = ss.issued_by
      left join iam.app_user au on au.id = ss.master_acknowledged_by
      left join core.document sd on sd.id = ss.signed_document_id
      left join survey.survey_statement prev on prev.id = ss.supersedes_statement_id
      where ss.job_report_id = v_report.id
    ), '[]'::jsonb)
  );
end;
$$;

create function api.job_report_worklist(p_scope text default 'all')
returns table (
  job_report_id uuid,
  job_id uuid,
  revision_no integer,
  workflow_type_code varchar,
  workflow_type_name varchar,
  status text,
  job_type text,
  ship_id uuid,
  ship_name text,
  ship_imo_number text,
  prepared_by uuid,
  prepared_by_name text,
  reviewer_user_id uuid,
  reviewer_user_name text,
  last_attendance_date date,
  submit_deadline_days integer,
  days_since_attendance integer,
  is_overdue boolean,
  updated_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.uid();
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  return query
  with base as (
    select
      jr.id as job_report_id,
      jr.job_id,
      jr.revision_no,
      jr.workflow_type_code,
      wf.name as workflow_type_name,
      jr.status,
      j.job_type,
      j.ship_id,
      s.name::text as ship_name,
      s.imo_number::text as ship_imo_number,
      jr.prepared_by,
      pu.display_name::text as prepared_by_name,
      j.reviewer_user_id,
      ru.display_name::text as reviewer_user_name,
      coalesce(jr.last_attendance_date, (select max(a.attended_to)::date from survey.attendance_record a where a.job_id = j.id)) as eff_att_date,
      wf.submit_deadline_days,
      wf.countersign_action_code,
      wf.release_action_code,
      jr.updated_at
    from survey.job_report jr
    join survey.job j on j.id = jr.job_id
    join core.report_workflow_type wf on wf.code = jr.workflow_type_code
    left join fleet.ship s on s.id = j.ship_id
    left join iam.app_user pu on pu.id = jr.prepared_by
    left join iam.app_user ru on ru.id = j.reviewer_user_id
    where jr.status in ('draft', 'countersign_pending', 'under_review', 'approved')
      and private.can_read_job(j.id)
  )
  select
    b.job_report_id,
    b.job_id,
    b.revision_no,
    b.workflow_type_code,
    b.workflow_type_name,
    b.status,
    b.job_type,
    b.ship_id,
    b.ship_name,
    b.ship_imo_number,
    b.prepared_by,
    b.prepared_by_name,
    b.reviewer_user_id,
    b.reviewer_user_name,
    b.eff_att_date,
    b.submit_deadline_days,
    case when b.eff_att_date is not null then (current_date - b.eff_att_date)::int else null end as days_since_attendance,
    case
      when b.status = 'draft' and b.eff_att_date is not null and b.submit_deadline_days is not null
        then (current_date - b.eff_att_date) > b.submit_deadline_days
      else false
    end as is_overdue,
    b.updated_at
  from base b
  where
    case coalesce(p_scope, 'all')
      when 'my_drafts' then b.status = 'draft' and b.prepared_by = v_uid
      when 'awaiting_countersign' then b.status = 'countersign_pending' and b.prepared_by <> v_uid
      when 'awaiting_review' then b.status = 'under_review' and b.reviewer_user_id = v_uid
      when 'awaiting_release' then b.status = 'approved' and b.reviewer_user_id = v_uid
      when 'overdue' then b.status = 'draft' and b.eff_att_date is not null and b.submit_deadline_days is not null and (current_date - b.eff_att_date) > b.submit_deadline_days
      else true
    end
  order by b.updated_at desc;
end;
$$;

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

  -- C-4: Resolve advance-survey mode inside the DB so all clients follow the same HSSC / UR Z7 rule.
  if v_adv_mode is not null and v_adv_mode not in ('partial', 'advance_complete', 'keep_expiry_add_surveys', 'amend_expiry') then
    raise exception 'invalid_advance_mode' using errcode = '22023';
  end if;
  if v_adv_mode = 'partial' then
    v_exec_status := 'partial';
    v_credit_periodical := false;
    v_is_advance := true;
    v_adv_mode := null;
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
    if p_expected_row_version is not null and v_existing_row_version <> p_expected_row_version then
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
           advance_mode = coalesce(v_adv_mode, advance_mode),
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
    if p_expected_row_version is not null and exists (
      select 1 from survey.finding_line fl
       where fl.id = p_finding_line_id
         and fl.job_id = p_job_id
         and fl.row_version <> p_expected_row_version
    ) then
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
  p_category text default 'IC',
  p_internal_category text default 'CL',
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
  v_action text := coalesce(p_action_code, 'I');
  v_endorsement_kind text := nullif(lower(btrim(p_endorsement_kind)), '');
  v_anniv_idx smallint := p_anniversary_index;
  v_slot_err text;
  v_ref_cert fleet.certificate;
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

  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report certificate line', v_org_id);

  if p_certificate_line_id is null then
    if p_cert_code is null then
      raise exception 'cert_code_required' using errcode = '22023';
    end if;
    insert into survey.certificate_line (
      job_id, ref_certificate_id, action_code, certificate_template_code, cert_code, validity_type,
      category, internal_category, issued_by_user_id, issued_onboard_at,
      description, expiry_date, extended_date,
      endorsement_kind, anniversary_index, survey_audit_id,
      form_data, place_of_issue,
      created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, v_action, nullif(btrim(p_certificate_template_code), ''), p_cert_code,
      coalesce(p_validity_type, 'F'), coalesce(p_category, 'IC'), coalesce(p_internal_category, 'CL'),
      private.uid(), p_issued_onboard_at, left(p_description, 120),
      p_expiry_date, p_extended_date,
      v_endorsement_kind, v_anniv_idx, p_survey_audit_id,
      coalesce(p_form_data, '{}'::jsonb), left(nullif(btrim(p_place_of_issue), ''), 100),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    if p_expected_row_version is not null and exists (
      select 1 from survey.certificate_line cl
       where cl.id = p_certificate_line_id
         and cl.job_id = p_job_id
         and cl.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update survey.certificate_line
       set ref_certificate_id = coalesce(p_ref_certificate_id, ref_certificate_id),
           action_code = coalesce(p_action_code, action_code),
           cert_code = coalesce(p_cert_code, cert_code),
           validity_type = coalesce(p_validity_type, validity_type),
           category = coalesce(p_category, category),
           internal_category = coalesce(p_internal_category, internal_category),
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

-- =============================================================================
-- 4. State Machine Transitions: Submit, Countersign, Review, Release, Amend, Void
-- =============================================================================

-- Stage 1 Onboard Approval: locks survey actions, onboard certificates, public findings,
-- and before_approval checklists, seals onboard_content_hash + onboard_snapshot, and keeps
-- post-attendance reporting (after_approval checklists, private notes, docs) open until Stage 2.
create function api.job_report_onboard_approve(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text,
  p_issued_place text default null,
  p_class_status text default null,
  p_master_name text default null,
  p_master_rank text default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_onboard_hash text;
  v_onboard_snap jsonb;
  v_last_att date;
  v_default_place text;
  v_class_status text;
  v_has_open_coc boolean;
  v_seq integer;
  v_statement_no text;
  v_statement_id uuid;
  v_now timestamptz := now();
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'draft' then
    raise exception 'invalid_state_transition: only draft reports may receive Stage 1 onboard approval' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'dual_assignment_required' using errcode = '22023';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may grant onboard approval' using errcode = '42501';
  end if;

  -- Verify Stage 1 readiness (attendance, survey lines, mandatory before_approval checklists)
  perform private.assert_report_complete(p_job_report_id);

  -- Resolve & validate class_status (auto-derive when omitted)
  select exists (
    select 1 from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.is_private is false
       and fl.finding_type = 'C'
       and coalesce(fl.status, 'A') <> 'C'
  ) into v_has_open_coc;

  v_class_status := coalesce(
    nullif(btrim(p_class_status), ''),
    case when v_has_open_coc then 'maintained_with_conditions' else 'maintained' end
  );
  if v_class_status not in ('maintained', 'maintained_with_conditions', 'suspended', 'withdrawn', 'not_applicable') then
    raise exception 'invalid_class_status: %', v_class_status using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Lock onboard-committed survey actions, active certificates, and public findings
  update survey.survey_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id;

  update survey.certificate_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and line_status = 'active';

  update survey.finding_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and is_private is false;

  select max(coalesce(a.attended_local_date, (a.attended_to at time zone 'UTC')::date)) into v_last_att
    from survey.attendance_record a
   where a.job_id = v_job.id;

  select coalesce(
    nullif(btrim(p_issued_place), ''),
    (
      select nullif(btrim(concat_ws(' — ', nullif(a.port_code, ''), nullif(a.location_detail, ''))), '')
        from survey.attendance_record a
       where a.job_id = v_job.id
       order by a.attended_to desc nulls last, a.created_at desc
       limit 1
    ),
    nullif(btrim(v_job.location), '')
  ) into v_default_place;

  v_onboard_hash := private.report_content_hash(v_job.id);
  v_onboard_snap := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set status = 'onboard_approved',
         onboard_approved_by = private.uid(),
         onboard_approved_at = v_now,
         onboard_content_hash = v_onboard_hash,
         onboard_snapshot = v_onboard_snap,
         last_attendance_date = coalesce(v_last_att, last_attendance_date),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- ADR-0044: Atomically issue the immutable Onboard Survey Statement record
  select coalesce(max(sequence_no), 0) + 1 into v_seq
    from survey.survey_statement
   where job_id = v_job.id;

  v_statement_no := 'STMT-' || upper(left(replace(v_job.id::text, '-', ''), 8)) || '-' || lpad(v_seq::text, 2, '0');

  -- Supersede any prior active statement on this report (defensive)
  update survey.survey_statement
     set status = 'superseded',
         superseded_at = v_now,
         superseded_reason = 'Superseded by new Stage 1 onboard approval',
         updated_by = private.uid()
   where job_report_id = p_job_report_id
     and status in ('issued', 'acknowledged');

  insert into survey.survey_statement (
    job_id, job_report_id, statement_no, sequence_no, statement_kind, status,
    class_status, issued_place, issued_at, issued_by, reason, remarks,
    master_name, master_rank, content_hash, content_snapshot, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_statement_no, v_seq, 'final_onboard', 'issued',
    v_class_status, v_default_place, v_now, private.uid(), btrim(p_reason), nullif(btrim(p_remarks), ''),
    nullif(btrim(p_master_name), ''), nullif(btrim(p_master_rank), ''),
    v_onboard_hash, v_onboard_snap, private.uid(), private.uid()
  )
  returning id into v_statement_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'onboard_approved', 'draft', 'onboard_approved', btrim(p_reason),
    'Issued ' || v_statement_no || ' (' || v_class_status || ')', private.uid()
  );

  perform private.emit_event(
    'survey.report.onboard_approved', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'statement_id', v_statement_id,
      'statement_no', v_statement_no,
      'class_status', v_class_status,
      'onboard_content_hash', v_onboard_hash
    )
  );

  return p_job_report_id;
end;
$$;

-- ADR-0044: Record Master / Owner's Representative acknowledgment and optional signed PDF for an issued statement.
create function api.job_survey_statement_acknowledge(
  p_statement_id uuid,
  p_master_name text,
  p_master_rank text default 'Master',
  p_signed_document_id uuid default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stmt survey.survey_statement;
  v_report survey.job_report;
  v_job survey.job;
  v_now timestamptz := now();
begin
  if p_master_name is null or btrim(p_master_name) = '' then
    raise exception 'master_name_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_stmt from survey.survey_statement where id = p_statement_id for update;
  if not found then
    raise exception 'survey_statement_not_found' using errcode = 'P0002';
  end if;
  if v_stmt.status = 'superseded' then
    raise exception 'invalid_state_transition: superseded survey statement cannot be acknowledged' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = v_stmt.job_report_id;
  select * into v_job from survey.job where id = v_stmt.job_id;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_signed_document_id is not null then
    if not exists (select 1 from core.document where id = p_signed_document_id) then
      raise exception 'signed_document_not_found' using errcode = 'P0002';
    end if;
  end if;

  perform private.set_change_context(
    coalesce(nullif(btrim(p_notes), ''), 'Master acknowledgment recorded for ' || v_stmt.statement_no),
    v_job.org_id
  );

  update survey.survey_statement
     set status = 'acknowledged',
         master_name = btrim(p_master_name),
         master_rank = coalesce(nullif(btrim(p_master_rank), ''), 'Master'),
         master_acknowledged_at = coalesce(master_acknowledged_at, v_now),
         master_acknowledged_by = private.uid(),
         signed_document_id = coalesce(p_signed_document_id, signed_document_id),
         updated_by = private.uid()
   where id = p_statement_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    v_report.id, 'statement_acknowledged', v_report.status, v_report.status,
    v_stmt.statement_no || ' acknowledged by ' || btrim(p_master_name) || ' (' || coalesce(nullif(btrim(p_master_rank), ''), 'Master') || ')',
    nullif(btrim(p_notes), ''),
    private.uid()
  );

  perform private.emit_event(
    'survey.statement.acknowledged', 'success', 'survey_statement', p_statement_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    'Master acknowledgment recorded for ' || v_stmt.statement_no,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', v_report.id,
      'statement_no', v_stmt.statement_no,
      'master_name', btrim(p_master_name),
      'signed_document_id', p_signed_document_id
    )
  );

  return p_statement_id;
end;
$$;

-- ADR-0044: Issue a Revised Onboard Survey Statement while the report is in onboard_approved status
-- (e.g. after withdrawing and replacing an onboard-locked certificate before Head Office release).
create function api.job_survey_statement_reissue(
  p_job_report_id uuid,
  p_reason text,
  p_issued_place text default null,
  p_class_status text default null,
  p_master_name text default null,
  p_master_rank text default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_prev survey.survey_statement;
  v_onboard_hash text;
  v_onboard_snap jsonb;
  v_class_status text;
  v_seq integer;
  v_statement_no text;
  v_new_id uuid;
  v_now timestamptz := now();
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.status <> 'onboard_approved' then
    raise exception 'invalid_state_transition: revised statements may only be issued while report is onboard_approved' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may reissue an onboard statement' using errcode = '42501';
  end if;

  select * into v_prev
    from survey.survey_statement
   where job_report_id = p_job_report_id
     and status in ('issued', 'acknowledged')
   for update;

  v_class_status := coalesce(
    nullif(btrim(p_class_status), ''),
    v_prev.class_status,
    'maintained'
  );
  if v_class_status not in ('maintained', 'maintained_with_conditions', 'suspended', 'withdrawn', 'not_applicable') then
    raise exception 'invalid_class_status: %', v_class_status using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Ensure any newly drafted active certificates or public findings are stamped & locked
  update survey.certificate_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and line_status = 'active';

  update survey.finding_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and is_private is false;

  if v_prev.id is not null then
    update survey.survey_statement
       set status = 'superseded',
           superseded_at = v_now,
           superseded_reason = btrim(p_reason),
           updated_by = private.uid()
     where id = v_prev.id;
  end if;

  v_onboard_hash := private.report_content_hash(v_job.id);
  v_onboard_snap := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set onboard_content_hash = v_onboard_hash,
         onboard_snapshot = v_onboard_snap,
         updated_by = private.uid()
   where id = p_job_report_id;

  select coalesce(max(sequence_no), 0) + 1 into v_seq
    from survey.survey_statement
   where job_id = v_job.id;

  v_statement_no := 'STMT-' || upper(left(replace(v_job.id::text, '-', ''), 8)) || '-' || lpad(v_seq::text, 2, '0');

  insert into survey.survey_statement (
    job_id, job_report_id, statement_no, sequence_no, statement_kind, status,
    class_status, issued_place, issued_at, issued_by, reason, remarks,
    master_name, master_rank, supersedes_statement_id,
    content_hash, content_snapshot, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_statement_no, v_seq, 'revised', 'issued',
    v_class_status, coalesce(nullif(btrim(p_issued_place), ''), v_prev.issued_place, nullif(btrim(v_job.location), '')),
    v_now, private.uid(), btrim(p_reason), coalesce(nullif(btrim(p_remarks), ''), v_prev.remarks),
    coalesce(nullif(btrim(p_master_name), ''), v_prev.master_name),
    coalesce(nullif(btrim(p_master_rank), ''), v_prev.master_rank),
    v_prev.id,
    v_onboard_hash, v_onboard_snap, private.uid(), private.uid()
  )
  returning id into v_new_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'statement_revised', 'onboard_approved', 'onboard_approved', btrim(p_reason),
    'Issued revised statement ' || v_statement_no || coalesce(' superseding ' || v_prev.statement_no, ''),
    private.uid()
  );

  perform private.emit_event(
    'survey.statement.revised', 'success', 'survey_statement', v_new_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', p_job_report_id,
      'statement_no', v_statement_no,
      'supersedes_statement_id', v_prev.id,
      'supersedes_statement_no', v_prev.statement_no,
      'onboard_content_hash', v_onboard_hash
    )
  );

  return v_new_id;
end;
$$;

-- Controlled RO Code replacement for an onboard-locked certificate line when an error is caught
-- before final release. Never deletes the original record; marks it 'superseded' and inserts a linked replacement.
create function api.job_certificate_line_withdraw_and_replace(
  p_certificate_line_id uuid,
  p_reason text,
  p_action_code text default null,
  p_cert_code text default null,
  p_validity_type text default null,
  p_category text default null,
  p_internal_category text default null,
  p_description text default null,
  p_expiry_date date default null,
  p_extended_date date default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old survey.certificate_line;
  v_job survey.job;
  v_report survey.job_report;
  v_auth_code text;
  v_new_id uuid;
  v_new_hash text;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_old from survey.certificate_line where id = p_certificate_line_id for update;
  if not found then
    raise exception 'certificate_line_not_found' using errcode = 'P0002';
  end if;
  if v_old.line_status <> 'active' then
    raise exception 'certificate_line_not_active: certificate line is already %', v_old.line_status using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_old.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = v_job.id
     and status = 'onboard_approved'
   limit 1
   for update;
  if not found then
    raise exception 'invalid_state_transition: controlled certificate replacement requires the report to be in onboard_approved status; reviewers must return the report with comments first'
      using errcode = '22023';
  end if;

  if v_job.reviewer_user_id is not null and private.uid() = v_job.reviewer_user_id then
    raise exception 'reviewer_cannot_modify_report_content' using errcode = '42501';
  end if;

  v_auth_code := 'survey.report.prepare';
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);

  if not (
    private.uid() is not distinct from v_job.lead_user_id
    or private.uid() is not distinct from v_report.prepared_by
    or private.active_role() = 'int_manager'
    or exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid())
  ) then
    raise exception 'not_authorized_to_edit_report' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.certificate_line
     set line_status = 'superseded',
         superseded_reason = p_reason,
         updated_by = private.uid()
   where id = v_old.id;

  insert into survey.certificate_line (
    job_id, ref_certificate_id, action_code, cert_code, validity_type,
    category, internal_category, issued_by_user_id, description,
    expiry_date, extended_date, line_status, supersedes_line_id, created_by, updated_by
  ) values (
    v_old.job_id,
    v_old.ref_certificate_id,
    coalesce(nullif(btrim(p_action_code), ''), v_old.action_code),
    coalesce(nullif(btrim(p_cert_code), ''), v_old.cert_code),
    coalesce(nullif(btrim(p_validity_type), ''), v_old.validity_type),
    coalesce(nullif(btrim(p_category), ''), v_old.category),
    coalesce(nullif(btrim(p_internal_category), ''), v_old.internal_category),
    private.uid(),
    coalesce(left(p_description, 120), v_old.description),
    coalesce(p_expiry_date, v_old.expiry_date),
    coalesce(p_extended_date, v_old.extended_date),
    'active',
    v_old.id,
    private.uid(),
    private.uid()
  ) returning id into v_new_id;

  -- Report is in onboard_approved; surveyor must re-submit for four-eyes review (ADR-0039 R-19).

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    v_report.id, 'certificate_superseded', v_report.status, v_report.status, p_reason,
    format('Superseded certificate #%s (%s) with replacement line %s', v_old.certificate_no, v_old.cert_code, v_new_id),
    private.uid()
  );

  perform private.emit_event(
    'survey.certificate.superseded', 'success', 'certificate_line', v_old.id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', v_report.id,
      'old_certificate_line_id', v_old.id,
      'new_certificate_line_id', v_new_id
    )
  );

  return v_new_id;
end;
$$;

create function api.job_report_submit(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_needs_countersign boolean;
  v_next_status text;
  v_hash text;
  v_last_att date;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status not in ('draft', 'onboard_approved') then
    raise exception 'invalid_state_transition: only draft or onboard-approved reports may be submitted' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may submit report' using errcode = '42501';
  end if;

  perform private.assert_report_complete(p_job_report_id);

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_report.status = 'draft' and v_wf.requires_onboard_approval is true then
    raise exception 'onboard_approval_required: complete Stage 1 onboard approval before submitting for technical review'
      using errcode = '22023';
  end if;
  v_needs_countersign := private.report_requires_countersign(p_job_report_id);
  v_hash := private.report_content_hash(v_job.id);

  select max(coalesce(a.attended_local_date, (a.attended_to at time zone 'UTC')::date)) into v_last_att
    from survey.attendance_record a
   where a.job_id = v_job.id;

  if v_needs_countersign then
    v_next_status := 'countersign_pending';
  elsif v_wf.review_policy = 'optional' then
    v_next_status := 'approved';
  else
    v_next_status := 'under_review';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job_report
     set status = v_next_status,
         submitted_at = now(),
         countersign_required = v_needs_countersign,
         content_hash = v_hash,
         last_attendance_date = v_last_att,
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Keep revision-1 job operational status in sync
  if v_report.revision_no = 1 then
    update survey.job
       set job_status = case when v_next_status = 'approved' then 'approved'::core.task_status_enum else 'pending_review'::core.task_status_enum end,
           review_status = case when v_next_status = 'approved' then 'approved' else 'pending' end,
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, actor_id
  ) values (
    p_job_report_id, 'submitted', v_report.status, v_next_status, p_reason, private.uid()
  );

  perform private.emit_event(
    'survey.report.submitted', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'to_status', v_next_status, 'content_hash', v_hash)
  );

  return p_job_report_id;
end;
$$;

create function api.job_report_countersign(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_decision text,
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
  v_wf core.report_workflow_type;
  v_next_status text;
  v_event_type text;
  v_changed int;
begin
  if p_decision not in ('countersign', 'return') then
    raise exception 'invalid_countersign_decision' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.countersign');
  perform private.assert_authority('survey.report.countersign');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'countersign_pending' then
    raise exception 'invalid_state_transition: report is not awaiting countersign' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if private.uid() = v_report.prepared_by then
    raise exception 'preparer_cannot_countersign_own_report' using errcode = '42501';
  end if;
  if exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid()) then
    raise exception 'participant_cannot_countersign_report' using errcode = '42501';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_wf.countersign_action_code is null then
    raise exception 'countersign_not_configured' using errcode = '42501';
  end if;
  if not private.user_has_active_qualification(private.uid(), v_wf.countersign_action_code) then
    raise exception 'missing_countersign_qualification' using errcode = '42501';
  end if;

  if p_decision = 'countersign' then
    v_next_status := case when v_wf.review_policy = 'optional' then 'approved' else 'under_review' end;
    v_event_type := 'countersigned';
  else
    v_next_status := 'draft';
    v_event_type := 'countersign_returned';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_notes), ''), 'Report countersign ' || p_decision), v_job.org_id);

  update survey.job_report
     set status = v_next_status,
         countersigned_by = case when p_decision = 'countersign' then private.uid() else null end,
         countersigned_at = case when p_decision = 'countersign' then now() else null end,
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_report.revision_no = 1 and p_decision = 'return' then
    update survey.job
       set job_status = 'executing',
           review_status = 'revision_requested',
           updated_by = private.uid()
     where id = v_job.id;
  elsif v_report.revision_no = 1 and v_next_status = 'approved' then
    update survey.job
       set job_status = 'approved',
           review_status = 'approved',
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, v_event_type, 'countersign_pending', v_next_status,
    coalesce(nullif(btrim(p_notes), ''), v_event_type), p_notes, private.uid()
  );

  perform private.emit_event(
    'survey.report.' || v_event_type, 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(btrim(p_notes), ''), v_event_type),
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'decision', p_decision)
  );

  return p_job_report_id;
end;
$$;

create function api.job_report_review(
  p_job_report_id uuid,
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
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_auth_code text;
  v_current_hash text;
  v_round_no int;
  v_next_status text;
  v_event_type text;
  v_changed int;
begin
  if p_decision not in ('approve', 'request_revision', 'reject') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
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

  -- Allow release authority to return an approved report via request_revision or reject
  if v_report.status = 'approved' and p_decision in ('request_revision', 'reject') then
    null;
  elsif v_report.status <> 'under_review' then
    raise exception 'invalid_state_transition: report is not under review' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'dual_assignment_required' using errcode = '22023';
  end if;

  if v_report.status = 'approved' then
    select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
    perform private.assert_not_break_glass(v_wf.release_action_code);
    perform private.assert_authority(v_wf.release_action_code);
    if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
      raise exception 'release_qualification_required' using errcode = '42501';
    end if;
  else
    v_auth_code := case when v_job.job_type = 'pac' then 'pac.job.review' else 'survey.job.review' end;
    perform private.assert_not_break_glass(v_auth_code);
    perform private.assert_authority(v_auth_code);
  end if;

  if private.uid() = v_report.prepared_by or private.uid() = v_job.lead_user_id then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid()) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_may_review' using errcode = '42501';
  end if;

  -- Verify frozen content hash matches on approval
  if p_decision = 'approve' then
    v_current_hash := private.report_content_hash(v_job.id);
    if v_report.content_hash is distinct from v_current_hash then
      raise exception 'report_content_hash_mismatch' using errcode = '40001';
    end if;
    v_next_status := 'approved';
    v_event_type := 'review_approved';
  elsif p_decision = 'request_revision' then
    v_next_status := case when v_report.onboard_approved_at is not null then 'onboard_approved' else 'draft' end;
    v_event_type := 'revision_requested';
  else
    -- OD-3: reject returns report to onboard_approved (if Stage 1 locked) or draft without cancelling the job
    v_next_status := case when v_report.onboard_approved_at is not null then 'onboard_approved' else 'draft' end;
    v_event_type := 'rejected';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = v_job.id;

  insert into survey.job_review (
    job_id, job_report_id, round_no, reviewer_user_id, decision, reason, notes, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid(), private.uid()
  );

  update survey.job_report
     set status = v_next_status,
         reviewed_by = private.uid(),
         reviewed_at = now(),
         last_review_decision = p_decision,
         last_review_comments = coalesce(nullif(btrim(p_notes), ''), p_reason),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_report.revision_no = 1 then
    update survey.job
       set job_status = case when p_decision = 'approve' then 'approved'::core.task_status_enum else 'executing'::core.task_status_enum end,
           review_status = case when p_decision = 'approve' then 'approved' else 'revision_requested' end,
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, v_event_type, v_report.status, v_next_status, p_reason, p_notes, private.uid()
  );

  perform private.emit_event(
    'survey.report.' || v_event_type, 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'decision', p_decision, 'round_no', v_round_no)
  );

  return p_job_report_id;
end;
$$;

create function api.job_report_release(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

  -- Four-eyes & OD-1 (R-16): centralized SoD check across all release paths
  perform private.assert_release_sod(v_job.id, v_job.lead_user_id, v_job.reviewer_user_id, v_report.prepared_by, v_report.countersigned_by);
  if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
    raise exception 'missing_release_qualification' using errcode = '42501';
  end if;

  v_current_hash := private.report_content_hash(v_job.id);
  if v_report.content_hash is distinct from v_current_hash then
    raise exception 'report_content_hash_mismatch' using errcode = '40001';
  end if;

  -- R-17: Verify all after_approval checklist items are completed before releasing & freezing the snapshot
  v_after_issues := private.after_approval_checklist_issues(v_job.id);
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

-- Flexible Stage 2 option: atomic Final Approval & Release in one step from under_review
-- (in addition to separate api.job_report_review('approve') -> api.job_report_release).
create function api.job_report_approve_and_release(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason text,
  p_notes text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_auth_code text;
  v_current_hash text;
  v_round_no int;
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
  if v_report.status <> 'under_review' then
    raise exception 'invalid_state_transition: only under_review reports may be approved and released together' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;

  v_auth_code := case when v_job.job_type = 'pac' then 'pac.job.review' else 'survey.job.review' end;
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);
  perform private.assert_not_break_glass(v_wf.release_action_code);
  perform private.assert_authority(v_wf.release_action_code);

  perform private.assert_release_sod(v_job.id, v_job.lead_user_id, v_job.reviewer_user_id, v_report.prepared_by, v_report.countersigned_by);
  if not private.user_has_active_qualification(private.uid(), v_wf.release_action_code) then
    raise exception 'missing_release_qualification' using errcode = '42501';
  end if;

  v_current_hash := private.report_content_hash(v_job.id);
  if v_report.content_hash is distinct from v_current_hash then
    raise exception 'report_content_hash_mismatch' using errcode = '40001';
  end if;

  v_after_issues := private.after_approval_checklist_issues(v_job.id);
  if jsonb_array_length(v_after_issues) > 0 then
    raise exception 'after_approval_checklist_incomplete'
      using errcode = '22023', detail = v_after_issues::text;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = v_job.id;

  insert into survey.job_review (
    job_id, job_report_id, round_no, reviewer_user_id, decision, reason, notes, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_round_no, private.uid(), 'approve', p_reason, p_notes, private.uid(), private.uid()
  );

  update survey.job_report
     set status = 'released',
         reviewed_by = private.uid(),
         reviewed_at = now(),
         released_by = private.uid(),
         released_at = now(),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  v_posting := private.post_released_report(p_job_report_id);

  if v_report.revision_no = 1 then
    update survey.job
       set job_status = 'completed'::core.task_status_enum,
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values
    (p_job_report_id, 'review_approved', 'under_review', 'approved', p_reason, p_notes, private.uid()),
    (p_job_report_id, 'released', 'approved', 'released', p_reason, p_notes, private.uid());

  perform private.emit_event(
    'survey.report.released', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'round_no', v_round_no,
      'combined_approve_release', true,
      'posting', v_posting
    )
  );

  return jsonb_build_object(
    'jobReportId', p_job_report_id,
    'status', 'released',
    'posting', v_posting
  );
end;
$$;

create function api.job_report_open_amendment(
  p_job_id uuid,
  p_reason_code text,
  p_reason_text text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_released survey.job_report;
  v_new_id uuid;
  v_next_rev int;
begin
  perform private.assert_not_break_glass('survey.report.amend');
  perform private.assert_authority('survey.report.amend');

  if not exists (select 1 from core.report_amendment_reason where code = p_reason_code and is_active is true) then
    raise exception 'invalid_amendment_reason' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if exists (
    select 1 from survey.job_report
     where job_id = p_job_id
       and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
  ) then
    raise exception 'open_report_revision_already_exists' using errcode = '22023';
  end if;

  select * into v_released
    from survey.job_report
   where job_id = p_job_id
     and status = 'released'
   limit 1;
  if not found then
    raise exception 'no_released_report_to_amend' using errcode = '22023';
  end if;

  select coalesce(max(revision_no), 0) + 1 into v_next_rev
    from survey.job_report
   where job_id = p_job_id;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason_text), ''), 'Amendment opened: ' || p_reason_code), v_job.org_id);

  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status,
    supersedes_report_id, amendment_reason_code, amendment_reason_text,
    prepared_by, created_by, updated_by
  ) values (
    p_job_id, v_next_rev, v_released.workflow_type_code, 'draft',
    v_released.id, p_reason_code, p_reason_text,
    coalesce(v_job.lead_user_id, private.uid()), private.uid(), private.uid()
  ) returning id into v_new_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    v_new_id, 'amendment_opened', null, 'draft', p_reason_code, p_reason_text, private.uid()
  );

  perform private.emit_event(
    'survey.report.amendment_opened', 'success', 'job_report', v_new_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(btrim(p_reason_text), ''), p_reason_code),
    jsonb_build_object('job_id', p_job_id, 'revision_no', v_next_rev, 'supersedes_report_id', v_released.id)
  );

  return v_new_id;
end;
$$;

-- =============================================================================
-- 5. Phase 4: Admin Checklist Template & Workflow Catalog RPCs (Safe Delete)
-- =============================================================================

create function api.checklist_template_detail(
  p_code text,
  p_version_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tpl core.checklist_template;
  v_versions jsonb;
  v_active_ver core.checklist_template_version;
  v_sections jsonb := '[]'::jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_tpl from core.checklist_template where code = upper(btrim(p_code));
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
   where v.checklist_template_code = v_tpl.code;

  if p_version_id is not null then
    select * into v_active_ver
      from core.checklist_template_version
     where id = p_version_id
       and checklist_template_code = v_tpl.code;
  else
    select * into v_active_ver
      from core.checklist_template_version
     where checklist_template_code = v_tpl.code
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

create function api.checklist_template_upsert(
  p_code text,
  p_survey_catalog_id integer,
  p_name text,
  p_version text default '1.0',
  p_workflow_type_code text default null,
  p_description text default null,
  p_expected_row_version integer default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(p_code));
  v_existing core.checklist_template;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_existing from core.checklist_template where code = v_code;
  if found and v_existing.survey_catalog_id is distinct from p_survey_catalog_id and exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = v_code
       and status = 'published'
  ) then
    raise exception 'template_catalog_locked: cannot change survey_catalog_id while published versions exist'
      using errcode = '22023';
  end if;

  perform private.set_change_context('Upsert checklist template ' || v_code, null);

  if p_expected_row_version is not null and exists (
    select 1 from core.checklist_template ct
     where ct.code = v_code
       and ct.row_version <> p_expected_row_version
  ) then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  insert into core.checklist_template (
    code, survey_catalog_id, workflow_type_code, name, version, status, description
  ) values (
    v_code, p_survey_catalog_id, p_workflow_type_code, btrim(p_name), btrim(p_version), 'draft', p_description
  )
  on conflict (code) do update
     set survey_catalog_id = excluded.survey_catalog_id,
         workflow_type_code = excluded.workflow_type_code,
         name = excluded.name,
         version = excluded.version,
         description = excluded.description,
         updated_at = now(),
         row_version = core.checklist_template.row_version + 1;

  -- Ensure at least one version exists for newly created templates
  if not exists (select 1 from core.checklist_template_version where checklist_template_code = v_code) then
    insert into core.checklist_template_version (
      checklist_template_code, version_number, status, change_summary, created_by, updated_by
    ) values (
      v_code, 1, 'draft', 'Initial draft', private.uid(), private.uid()
    );
  end if;

  return v_code;
end;
$$;

create function api.checklist_template_set_status(
  p_code text,
  p_status text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_status not in ('draft', 'published', 'retired') then
    raise exception 'invalid_template_status' using errcode = '22023';
  end if;
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if p_status = 'published' and not exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = p_code
       and status = 'published'
  ) then
    raise exception 'published_template_version_required: publish a checklist template version instead of setting template status directly'
      using errcode = '22023';
  end if;
  perform private.set_change_context('Set checklist template status ' || p_code || ' -> ' || p_status, null);

  update core.checklist_template
     set status = p_status,
         is_active = (p_status <> 'retired'),
         updated_at = now(),
         row_version = row_version + 1
   where code = p_code;
  if not found then
    raise exception 'checklist_template_not_found' using errcode = 'P0002';
  end if;
  return p_code;
end;
$$;

create function api.checklist_template_delete(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tpl core.checklist_template;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_tpl from core.checklist_template where code = p_code for update;
  if not found then
    raise exception 'checklist_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status = 'published' or exists (
    select 1 from core.checklist_template_version
     where checklist_template_code = p_code and status = 'published'
  ) then
    raise exception 'cannot_delete_published_template' using errcode = '22023';
  end if;
  if exists (
    select 1
      from survey.job_checklist jc
      join core.checklist_template_version v on v.id = jc.template_version_id
     where v.checklist_template_code = p_code
  ) or exists (
    select 1
      from survey.checklist_entry ce
      join core.checklist_item ci on ci.id = ce.item_id
      join core.checklist_section cs on cs.id = ci.section_id
      join core.checklist_template_version v on v.id = cs.template_version_id
     where v.checklist_template_code = p_code
  ) then
    raise exception 'checklist_template_in_use' using errcode = '23503';
  end if;

  perform private.set_change_context('Delete unreferenced checklist template ' || p_code, null);
  delete from core.checklist_template where code = p_code;
  return p_code;
end;
$$;

-- ADR-0040: Immutable template version lifecycle RPCs (self-publish permitted per OD-1)
create function api.checklist_template_version_clone(
  p_source_version_id uuid,
  p_change_summary text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.checklist_template_version_publish(
  p_version_id uuid,
  p_effective_from date default current_date,
  p_change_summary text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

create function api.checklist_template_version_retire(p_version_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ver core.checklist_template_version;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  select * into v_ver from core.checklist_template_version where id = p_version_id for update;
  if not found then
    raise exception 'template_version_not_found' using errcode = 'P0002';
  end if;
  if v_ver.status <> 'published' then
    raise exception 'only_published_version_can_be_retired' using errcode = '22023';
  end if;

  perform private.set_change_context('Retire checklist template version ' || v_ver.checklist_template_code || ' v' || v_ver.version_number, null);

  update core.checklist_template_version
     set status = 'retired',
         retired_by = private.uid(),
         retired_at = now(),
         row_version = row_version + 1
   where id = p_version_id;

  return p_version_id;
end;
$$;

create function api.checklist_template_version_preview_ship(
  p_version_id uuid,
  p_ship_id uuid,
  p_target_flag_code text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'itemId', ci.id,
    'sectionCode', cs.code,
    'sectionTitle', cs.title,
    'itemCode', ci.code,
    'itemContent', ci.content,
    'isApplicable', app.is_applicable,
    'reason', app.reason
  ) order by cs.sort_order, cs.section_number, ci.sort_order, ci.item_number, ci.id), '[]'::jsonb)
    into v_items
    from core.checklist_item ci
    join core.checklist_section cs on cs.id = ci.section_id
    cross join lateral private.evaluate_item_applicability(ci.id, p_ship_id, p_target_flag_code) app
   where cs.template_version_id = p_version_id
     and cs.is_active is true
     and ci.is_active is true;

  return v_items;
end;
$$;

create function api.checklist_section_upsert(
  p_checklist_template_code text,
  p_code text,
  p_section_number text,
  p_title text,
  p_description text default null,
  p_section_id integer default null,
  p_template_version_id uuid default null,
  p_sort_order integer default 0,
  p_expected_row_version integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ver_id uuid;
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');

  if p_section_id is null then
    if p_template_version_id is not null then
      v_ver_id := p_template_version_id;
    else
      select id into v_ver_id
        from core.checklist_template_version
       where checklist_template_code = upper(btrim(p_checklist_template_code))
         and status = 'draft'
       limit 1;
      if v_ver_id is null
         and not exists (
           select 1 from core.checklist_template_version
            where checklist_template_code = upper(btrim(p_checklist_template_code))
         )
         and exists (
           select 1 from core.checklist_template
            where code = upper(btrim(p_checklist_template_code))
              and status = 'draft'
         ) then
        insert into core.checklist_template_version (
          checklist_template_code, version_number, status, change_summary, created_by, updated_by
        ) values (
          upper(btrim(p_checklist_template_code)), 1, 'draft', 'Initial draft', private.uid(), private.uid()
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
    if p_expected_row_version is not null and exists (
      select 1 from core.checklist_section cs
       where cs.id = p_section_id
         and cs.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description,
           sort_order = coalesce(p_sort_order, sort_order),
           row_version = row_version + 1
     where id = p_section_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

create function api.checklist_section_delete(p_section_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (
    select 1 from survey.checklist_entry ce
    join core.checklist_item ci on ci.id = ce.item_id
    where ci.section_id = p_section_id
  ) then
    raise exception 'checklist_section_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist section', null);
  delete from core.checklist_section where id = p_section_id;
  return p_section_id;
end;
$$;

create function api.checklist_item_upsert(
  p_section_id integer,
  p_item_number integer,
  p_content text,
  p_code text default null,
  p_description text default null,
  p_required_notation_id integer default null,
  p_reg_reference text default null,
  p_is_mandatory boolean default true,
  p_sort_order integer default 0,
  p_item_id integer default null,
  p_completion_stage text default 'before_approval',
  p_target_space_type text default null,
  p_target_equipment_type text default null,
  p_expected_row_version integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert checklist item', null);

  if p_item_id is null then
    insert into core.checklist_item (
      section_id, code, item_number, content, description,
      target_space_type, target_equipment_type,
      required_notation_id, reg_reference, is_mandatory, completion_stage, sort_order
    ) values (
      p_section_id, nullif(btrim(p_code), ''), p_item_number, left(p_content, 1000), p_description,
      nullif(btrim(p_target_space_type), ''), nullif(btrim(p_target_equipment_type), ''),
      p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true), coalesce(nullif(btrim(p_completion_stage), ''), 'before_approval'), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    if p_expected_row_version is not null and exists (
      select 1 from core.checklist_item ci
       where ci.id = p_item_id
         and ci.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update core.checklist_item
       set code = nullif(btrim(p_code), ''),
           item_number = p_item_number,
           content = left(p_content, 1000),
           description = p_description,
           target_space_type = nullif(btrim(p_target_space_type), ''),
           target_equipment_type = nullif(btrim(p_target_equipment_type), ''),
           required_notation_id = p_required_notation_id,
           reg_reference = p_reg_reference,
           is_mandatory = coalesce(p_is_mandatory, true),
           completion_stage = coalesce(nullif(btrim(p_completion_stage), ''), completion_stage),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_item_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

create function api.checklist_item_delete(p_item_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (select 1 from survey.checklist_entry where item_id = p_item_id) then
    raise exception 'checklist_item_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist item', null);
  delete from core.checklist_item where id = p_item_id;
  return p_item_id;
end;
$$;

create function api.checklist_item_particular_upsert(
  p_checklist_item_id integer,
  p_attr_key text,
  p_attr_title text,
  p_data_type core.data_type_enum default 'text',
  p_unit text default null,
  p_default_value text default null,
  p_selection_options jsonb default null,
  p_min_value numeric default null,
  p_max_value numeric default null,
  p_is_required boolean default true,
  p_sort_order integer default 0,
  p_particular_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert checklist item particular', null);

  if p_particular_id is null then
    insert into core.checklist_item_particular (
      checklist_item_id, attr_key, attr_title, data_type, unit,
      default_value, selection_options, min_value, max_value, is_required, sort_order
    ) values (
      p_checklist_item_id, btrim(p_attr_key), btrim(p_attr_title), coalesce(p_data_type, 'text'),
      nullif(btrim(p_unit), ''), nullif(btrim(p_default_value), ''), p_selection_options,
      p_min_value, p_max_value, coalesce(p_is_required, true), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    update core.checklist_item_particular
       set attr_key = btrim(p_attr_key),
           attr_title = btrim(p_attr_title),
           data_type = coalesce(p_data_type, data_type),
           unit = nullif(btrim(p_unit), ''),
           default_value = nullif(btrim(p_default_value), ''),
           selection_options = p_selection_options,
           min_value = p_min_value,
           max_value = p_max_value,
           is_required = coalesce(p_is_required, is_required),
           sort_order = coalesce(p_sort_order, sort_order),
           updated_at = now()
     where id = p_particular_id
     returning id into v_id;
  end if;
  return v_id;
end;
$$;

create function api.checklist_item_particular_delete(p_particular_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Delete checklist item particular', null);
  delete from core.checklist_item_particular where id = p_particular_id;
  return p_particular_id;
end;
$$;

create function api.checklist_item_condition_upsert(
  p_checklist_item_id integer,
  p_condition_type text,
  p_condition_value text,
  p_condition_operator text default 'eq',
  p_condition_group integer default 1,
  p_condition_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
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

create function api.checklist_item_condition_delete(p_condition_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Delete checklist item applicability condition', null);
  delete from core.checklist_item_condition where id = p_condition_id;
  return p_condition_id;
end;
$$;

create function api.checklist_section_condition_upsert(
  p_section_id integer,
  p_condition_type text,
  p_condition_value text,
  p_condition_operator text default 'eq',
  p_condition_group integer default 1,
  p_condition_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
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

create function api.checklist_section_condition_delete(p_condition_id integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Delete checklist section applicability condition', null);
  delete from core.checklist_section_condition where id = p_condition_id;
  return p_condition_id;
end;
$$;

create function api.report_workflow_type_upsert(
  p_code text,
  p_name text,
  p_job_type text,
  p_countersign_policy text,
  p_review_policy text,
  p_release_action_code text,
  p_countersign_action_code text default null,
  p_submit_deadline_days integer default null,
  p_requires_attendance boolean default true,
  p_is_active boolean default true
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  perform private.set_change_context('Upsert report workflow type ' || p_code, null);

  insert into core.report_workflow_type (
    code, name, job_type, countersign_policy, review_policy,
    release_action_code, countersign_action_code, submit_deadline_days,
    requires_attendance, is_active
  ) values (
    lower(btrim(p_code)), btrim(p_name), p_job_type, p_countersign_policy, p_review_policy,
    p_release_action_code, p_countersign_action_code, p_submit_deadline_days,
    coalesce(p_requires_attendance, true), coalesce(p_is_active, true)
  )
  on conflict (code) do update
     set name = excluded.name,
         job_type = excluded.job_type,
         countersign_policy = excluded.countersign_policy,
         review_policy = excluded.review_policy,
         release_action_code = excluded.release_action_code,
         countersign_action_code = excluded.countersign_action_code,
         submit_deadline_days = excluded.submit_deadline_days,
         requires_attendance = excluded.requires_attendance,
         is_active = excluded.is_active,
         updated_at = now();

  return lower(btrim(p_code));
end;
$$;

create function api.report_workflow_type_delete(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.checklist_template.manage');
  perform private.assert_authority('core.checklist_template.manage');
  if exists (select 1 from survey.job where report_workflow_type_code = p_code)
     or exists (select 1 from survey.job_report where workflow_type_code = p_code)
     or exists (select 1 from core.checklist_template where workflow_type_code = p_code) then
    raise exception 'report_workflow_type_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced report workflow type ' || p_code, null);
  delete from core.report_workflow_type where code = p_code;
  return p_code;
end;
$$;

-- =============================================================================
-- 6. Grants
-- =============================================================================

revoke all on function api.client_job_reports(uuid) from public;
grant execute on function api.client_job_reports(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke all on function api.job_report_open(uuid, text, text) from public;
grant execute on function api.job_report_open(uuid, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;

revoke all on function api.job_report_check(uuid) from public;
grant execute on function api.job_report_check(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_report_detail(uuid) from public;
grant execute on function api.job_report_detail(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_report_worklist(text) from public;
grant execute on function api.job_report_worklist(text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_survey_line_initialize(uuid, text, uuid, text) from public;
grant execute on function api.job_survey_line_initialize(uuid, text, uuid, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, boolean, boolean, date, text, date, text, boolean, integer) from public;
grant execute on function api.job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, boolean, boolean, date, text, date, text, boolean, integer) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_survey_line_reset(uuid) from public;
grant execute on function api.job_report_survey_line_reset(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_survey_line_remove(uuid) from public;
grant execute on function api.job_report_survey_line_remove(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb, text, text, uuid, integer, boolean) from public;
grant execute on function api.job_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb, text, text, uuid, integer, boolean) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.checklist_entry_set_applicability(bigint, boolean, text, integer) from public;
grant execute on function api.checklist_entry_set_applicability(bigint, boolean, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_section_batch_result(uuid, uuid, text, integer, uuid, text, boolean, text, integer) from public;
grant execute on function api.job_checklist_section_batch_result(uuid, uuid, text, integer, uuid, text, boolean, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_particular_update(bigint, text, integer) from public;
grant execute on function api.job_checklist_particular_update(bigint, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz, uuid, text, integer) from public;
grant execute on function api.job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz, uuid, text, integer) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_finding_line_remove(uuid) from public;
grant execute on function api.job_report_finding_line_remove(uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz, text, smallint, uuid, integer, text, jsonb, text) from public;
grant execute on function api.job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz, text, smallint, uuid, integer, text, jsonb, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_certificate_line_remove(uuid) from public;
grant execute on function api.job_report_certificate_line_remove(uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_onboard_approve(uuid, int, text, text, text, text, text, text) from public;
grant execute on function api.job_report_onboard_approve(uuid, int, text, text, text, text, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_survey_statement_acknowledge(uuid, text, text, uuid, text) from public;
grant execute on function api.job_survey_statement_acknowledge(uuid, text, text, uuid, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_survey_statement_reissue(uuid, text, text, text, text, text, text) from public;
grant execute on function api.job_survey_statement_reissue(uuid, text, text, text, text, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_certificate_line_withdraw_and_replace(uuid, text, text, text, text, text, text, text, date, date) from public;
grant execute on function api.job_certificate_line_withdraw_and_replace(uuid, text, text, text, text, text, text, text, date, date) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_approve_and_release(uuid, int, text, text) from public;
grant execute on function api.job_report_approve_and_release(uuid, int, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_submit(uuid, int, text) from public;
grant execute on function api.job_report_submit(uuid, int, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_countersign(uuid, int, text, text) from public;
grant execute on function api.job_report_countersign(uuid, int, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_review(uuid, int, text, text, text) from public;
grant execute on function api.job_report_review(uuid, int, text, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_release(uuid, int, text) from public;
grant execute on function api.job_report_release(uuid, int, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_open_amendment(uuid, text, text) from public;
grant execute on function api.job_report_open_amendment(uuid, text, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.checklist_template_detail(text, uuid) from public;
grant execute on function api.checklist_template_detail(text, uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_upsert(text, integer, text, text, text, text, integer) from public;
grant execute on function api.checklist_template_upsert(text, integer, text, text, text, text, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_set_status(text, text) from public;
grant execute on function api.checklist_template_set_status(text, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_delete(text) from public;
grant execute on function api.checklist_template_delete(text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_upsert(text, text, text, text, text, integer, uuid, integer, integer) from public;
grant execute on function api.checklist_section_upsert(text, text, text, text, text, integer, uuid, integer, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_delete(integer) from public;
grant execute on function api.checklist_section_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_upsert(integer, integer, text, text, text, integer, text, boolean, integer, integer, text, text, text, integer) from public;
grant execute on function api.checklist_item_upsert(integer, integer, text, text, text, integer, text, boolean, integer, integer, text, text, text, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_delete(integer) from public;
grant execute on function api.checklist_item_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.report_workflow_type_upsert(text, text, text, text, text, text, text, integer, boolean, boolean) from public;
grant execute on function api.report_workflow_type_upsert(text, text, text, text, text, text, text, integer, boolean, boolean) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.report_workflow_type_delete(text) from public;
grant execute on function api.report_workflow_type_delete(text) to
  int_manager, int_compliance, int_sysadmin;

-- ADR-0040: Grants for new checklist execution, evidence, and versioned template RPCs
revoke all on function api.job_checklist_add_ad_hoc_entry(uuid, uuid, text, text, uuid, boolean, text) from public;
grant execute on function api.job_checklist_add_ad_hoc_entry(uuid, uuid, text, text, uuid, boolean, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_import_catalog_items(uuid, integer[], text) from public;
grant execute on function api.job_checklist_import_catalog_items(uuid, integer[], text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_entry_create_finding(bigint, text, text, text, date, text, boolean) from public;
grant execute on function api.job_checklist_entry_create_finding(bigint, text, text, text, date, text, boolean) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_previous_particulars(uuid) from public;
grant execute on function api.job_checklist_previous_particulars(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_checklist_evidence_attach(bigint, uuid, text) from public;
grant execute on function api.job_checklist_evidence_attach(bigint, uuid, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_checklist_evidence_remove(uuid) from public;
grant execute on function api.job_checklist_evidence_remove(uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.checklist_template_version_clone(uuid, text) from public;
grant execute on function api.checklist_template_version_clone(uuid, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_version_publish(uuid, date, text) from public;
grant execute on function api.checklist_template_version_publish(uuid, date, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_version_retire(uuid) from public;
grant execute on function api.checklist_template_version_retire(uuid) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_template_version_preview_ship(uuid, uuid, text) from public;
grant execute on function api.checklist_template_version_preview_ship(uuid, uuid, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_particular_upsert(integer, text, text, core.data_type_enum, text, text, jsonb, numeric, numeric, boolean, integer, integer) from public;
grant execute on function api.checklist_item_particular_upsert(integer, text, text, core.data_type_enum, text, text, jsonb, numeric, numeric, boolean, integer, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_particular_delete(integer) from public;
grant execute on function api.checklist_item_particular_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_condition_upsert(integer, text, text, text, integer, integer) from public;
grant execute on function api.checklist_item_condition_upsert(integer, text, text, text, integer, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_condition_delete(integer) from public;
grant execute on function api.checklist_item_condition_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_condition_upsert(integer, text, text, text, integer, integer) from public;
grant execute on function api.checklist_section_condition_upsert(integer, text, text, text, integer, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_condition_delete(integer) from public;
grant execute on function api.checklist_section_condition_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.job_checklist_post_approval_update(bigint, text, text, text, integer) from public;
grant execute on function api.job_checklist_post_approval_update(bigint, text, text, text, integer) to
  int_surveyor, int_auditor, int_manager;
-- =============================================================================
-- ADR-0042: Continuous Survey Items (CSM / CSH / Periodic) Staging RPCs
-- =============================================================================

create function api.job_report_continuous_survey_upsert(
  p_job_id uuid,
  p_ship_breakdown_survey_item_id uuid,
  p_action text default 'credit',
  p_credit_method text default 'surveyor_open_up',
  p_examination_date date default null,
  p_ce_overhaul_date date default null,
  p_postpone_to date default null,
  p_postponement_reason text default null,
  p_linked_finding_line_id uuid default null,
  p_evidence_document_id uuid default null,
  p_remarks text default null,
  p_expected_row_version integer default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_sbsi fleet.ship_breakdown_survey_item;
  v_eq_cms_eligible boolean := false;
  v_has_esp boolean := false;
  v_has_pms boolean := false;
  v_existing survey.job_continuous_survey_item;
  v_id uuid;
  v_action text := lower(btrim(coalesce(p_action, 'credit')));
  v_method text := nullif(lower(btrim(coalesce(p_credit_method, ''))), '');
  v_exam_date date;
  v_base_due date;
  v_max_postpone date;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.ship_id is null then
    raise exception 'continuous_survey_requires_ship: job has no associated vessel' using errcode = '22023';
  end if;

  select sbsi.*
    into v_sbsi
    from fleet.ship_breakdown_survey_item sbsi
   where sbsi.id = p_ship_breakdown_survey_item_id
     and sbsi.ship_id = v_job.ship_id
     and sbsi.status = 'active';
  if not found then
    raise exception 'continuous_survey_item_not_found: active survey item does not belong to this vessel'
      using errcode = 'P0002';
  end if;

  select coalesce(et.cms_eligible, false)
    into v_eq_cms_eligible
    from fleet.ship_breakdown_node sbn
    left join core.equipment_type et on et.code = sbn.equipment_type
   where sbn.id = v_sbsi.ship_breakdown_node_id;

  if v_action not in ('credit', 'postpone', 'defer_with_coc', 'not_examined') then
    raise exception 'invalid_continuous_survey_action: %', v_action using errcode = '22023';
  end if;

  -- IACS UR Z7 / Z10: Continuous Hull Survey (CHS) is not permitted for ESP vessels
  select exists (
    select 1
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = v_job.ship_id
       and scn.is_current is true
       and scn.status = 'active'
       and upper(cn.notation_code) = 'ESP'
  ) into v_has_esp;

  if v_sbsi.scheme = 'CHS' and v_has_esp and v_action in ('credit', 'postpone') then
    raise exception 'chs_not_permitted_for_esp: Continuous Hull Survey (CHS) is not permitted on ESP vessels under IACS UR Z7 / Z10'
      using errcode = '22023';
  end if;

  -- Default examination date from latest attendance or current_date
  if p_examination_date is not null then
    v_exam_date := p_examination_date;
  else
    select coalesce(max(a.attended_to)::date, current_date)
      into v_exam_date
      from survey.attendance_record a
     where a.job_id = p_job_id;
  end if;

  if v_action = 'credit' then
    if v_method is null then
      v_method := 'surveyor_open_up';
    end if;
    if v_method not in ('surveyor_open_up', 'surveyor_external_running', 'ce_confirmatory', 'pms_audit') then
      raise exception 'invalid_credit_method: %', v_method using errcode = '22023';
    end if;

    if v_method = 'ce_confirmatory' then
      if not (v_sbsi.ce_eligible or (v_sbsi.scheme = 'CMS' and v_eq_cms_eligible)) then
        raise exception 'ce_confirmatory_not_eligible: this item is not eligible for Chief Engineer confirmatory survey'
          using errcode = '22023';
      end if;
      if p_ce_overhaul_date is null then
        raise exception 'ce_overhaul_date_required: Chief Engineer overhaul date is required for confirmatory survey'
          using errcode = '22023';
      end if;
      if p_ce_overhaul_date > v_exam_date then
        raise exception 'ce_overhaul_date_after_examination: Chief Engineer overhaul date cannot be after the confirmatory examination date'
          using errcode = '22023';
      end if;
      if (v_exam_date - p_ce_overhaul_date) > 90 then
        raise exception 'ce_confirmatory_window_exceeded: confirmatory survey must occur within 90 days of the Chief Engineer overhaul'
          using errcode = '22023';
      end if;
    end if;

    if v_method = 'pms_audit' then
      select exists (
        select 1
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = v_job.ship_id
           and scn.is_current is true
           and scn.status = 'active'
           and upper(cn.notation_code) = 'PMS'
      ) into v_has_pms;
      if not v_has_pms then
        raise exception 'pms_notation_required: PMS audit credit requires an active PMS class notation (IACS UR Z20)'
          using errcode = '22023';
      end if;
    end if;
  else
    v_method := null;
  end if;

  if v_action = 'postpone' then
    if p_postpone_to is null then
      raise exception 'postpone_to_required: postponement target date is required' using errcode = '22023';
    end if;
    if nullif(btrim(coalesce(p_postponement_reason, '')), '') is null then
      raise exception 'postponement_reason_required: a justification is required to postpone a continuous survey item'
        using errcode = '22023';
    end if;
    if v_sbsi.postponement_count >= 1 then
      raise exception 'postponement_limit_exceeded: this item has already been postponed once since its last credit; examine or defer with a Condition of Class'
        using errcode = '22023';
    end if;
    v_base_due := coalesce(v_sbsi.next_due_date, v_exam_date);
    v_max_postpone := (v_base_due + interval '3 months')::date;
    if p_postpone_to <= coalesce(v_sbsi.postponed_to, v_base_due) then
      raise exception 'postpone_to_must_extend_due: postponement date must be later than the current due date'
        using errcode = '22023';
    end if;
    if p_postpone_to > v_max_postpone then
      raise exception 'postponement_exceeds_3_months: continuous survey items may be postponed by at most 3 months (max %)', v_max_postpone
        using errcode = '22023';
    end if;
  end if;

  if p_linked_finding_line_id is not null and not exists (
    select 1 from survey.finding_line fl
     where fl.id = p_linked_finding_line_id
       and fl.job_id = p_job_id
  ) then
    raise exception 'finding_line_not_in_job: linked finding does not belong to this job' using errcode = '22023';
  end if;

  select * into v_existing
    from survey.job_continuous_survey_item
   where job_id = p_job_id
     and ship_breakdown_survey_item_id = p_ship_breakdown_survey_item_id;

  if found then
    if v_existing.posted_report_id is not null then
      raise exception 'continuous_survey_item_already_posted: posted item cannot be modified'
        using errcode = '22023';
    end if;
    if p_expected_row_version is not null and v_existing.row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;

    update survey.job_continuous_survey_item
       set action = v_action,
           credit_method = v_method,
           examination_date = case when v_action = 'credit' then v_exam_date else null end,
           ce_overhaul_date = case when v_action = 'credit' and v_method = 'ce_confirmatory' then p_ce_overhaul_date else null end,
           postpone_to = case when v_action = 'postpone' then p_postpone_to else null end,
           postponement_reason = case when v_action = 'postpone' then nullif(btrim(p_postponement_reason), '') else null end,
           linked_finding_line_id = p_linked_finding_line_id,
           evidence_document_id = p_evidence_document_id,
           remarks = nullif(btrim(coalesce(p_remarks, '')), ''),
           updated_by = private.uid()
     where id = v_existing.id
    returning id into v_id;
  else
    insert into survey.job_continuous_survey_item (
      job_id,
      ship_breakdown_survey_item_id,
      action,
      credit_method,
      examination_date,
      ce_overhaul_date,
      postpone_to,
      postponement_reason,
      linked_finding_line_id,
      evidence_document_id,
      remarks,
      created_by,
      updated_by
    ) values (
      p_job_id,
      p_ship_breakdown_survey_item_id,
      v_action,
      v_method,
      case when v_action = 'credit' then v_exam_date else null end,
      case when v_action = 'credit' and v_method = 'ce_confirmatory' then p_ce_overhaul_date else null end,
      case when v_action = 'postpone' then p_postpone_to else null end,
      case when v_action = 'postpone' then nullif(btrim(p_postponement_reason), '') else null end,
      p_linked_finding_line_id,
      p_evidence_document_id,
      nullif(btrim(coalesce(p_remarks, '')), ''),
      private.uid(),
      private.uid()
    ) returning id into v_id;
  end if;

  return v_id;
end;
$$;

create function api.job_report_continuous_survey_bulk_stage(
  p_job_id uuid,
  p_horizon_days integer default 90
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job survey.job;
  v_exam_date date;
  v_has_esp boolean := false;
  v_horizon integer := greatest(0, least(coalesce(p_horizon_days, 90), 365));
  v_inserted integer := 0;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);

  select * into v_job from survey.job where id = p_job_id;
  if not found or v_job.ship_id is null then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  select coalesce(max(a.attended_to)::date, current_date)
    into v_exam_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  select exists (
    select 1
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = v_job.ship_id
       and scn.is_current is true
       and scn.status = 'active'
       and upper(cn.notation_code) = 'ESP'
  ) into v_has_esp;

  insert into survey.job_continuous_survey_item (
    job_id,
    ship_breakdown_survey_item_id,
    action,
    credit_method,
    examination_date,
    created_by,
    updated_by
  )
  select
    p_job_id,
    sbsi.id,
    'credit',
    'surveyor_open_up',
    v_exam_date,
    private.uid(),
    private.uid()
    from fleet.ship_breakdown_survey_item sbsi
   where sbsi.ship_id = v_job.ship_id
     and sbsi.status = 'active'
     and not (v_has_esp and sbsi.scheme = 'CHS')
     and coalesce(sbsi.postponed_to, sbsi.next_due_date) is not null
     and coalesce(sbsi.postponed_to, sbsi.next_due_date) <= (v_exam_date + v_horizon)
     and not exists (
       select 1 from survey.job_continuous_survey_item jcsi
        where jcsi.job_id = p_job_id
          and jcsi.ship_breakdown_survey_item_id = sbsi.id
     );

  get diagnostics v_inserted = row_count;
  return v_inserted;
end;
$$;

create function api.job_report_continuous_survey_remove(p_line_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row survey.job_continuous_survey_item;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_row from survey.job_continuous_survey_item where id = p_line_id;
  if not found then
    raise exception 'continuous_survey_line_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_report_editable(v_row.job_id);
  if v_row.posted_report_id is not null then
    raise exception 'continuous_survey_item_already_posted: posted item cannot be removed'
      using errcode = '22023';
  end if;

  delete from survey.job_continuous_survey_item where id = p_line_id;
end;
$$;

revoke all on function api.job_report_continuous_survey_upsert(uuid, uuid, text, text, date, date, date, text, uuid, uuid, text, integer) from public;
grant execute on function api.job_report_continuous_survey_upsert(uuid, uuid, text, text, date, date, date, text, uuid, uuid, text, integer) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_continuous_survey_bulk_stage(uuid, integer) from public;
grant execute on function api.job_report_continuous_survey_bulk_stage(uuid, integer) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_continuous_survey_remove(uuid) from public;
grant execute on function api.job_report_continuous_survey_remove(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

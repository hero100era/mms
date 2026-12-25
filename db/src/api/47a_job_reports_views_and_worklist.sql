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

create view api.job_report_prior_surveys
with (security_invoker = true)
as
select
  ps.id,
  ps.report_id,
  ps.survey_catalog_id,
  sac.code as survey_code,
  sac.name as survey_name,
  sac.certificate_type_code as cert_code,
  ps.last_held_date,
  ps.notes,
  ps.created_at,
  ps.updated_at,
  ps.row_version
from survey.job_report_prior_survey ps
join core.survey_audit_catalog sac on sac.id = ps.survey_catalog_id;

grant select on api.job_report_prior_surveys to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

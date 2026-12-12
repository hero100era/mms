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
        j.org_id = any (v_org_ids)
        or exists (
          select 1 from fleet.ship_party sp
           where sp.ship_id = j.ship_id
             and sp.org_id = any (v_org_ids)
             and sp.valid @> now()
        )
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
select code, name, allows_void, is_active
from core.report_amendment_reason;

create view api.report_templates
with (security_invoker = true)
as
select
  rt.code,
  rt.survey_catalog_id,
  sac.name as survey_catalog_name,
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
  (select count(*)::int from core.checklist_section cs where cs.report_template_code = rt.code or (cs.report_template_code is null and cs.survey_catalog_id = rt.survey_catalog_id)) as section_count
from core.report_template rt
left join core.survey_audit_catalog sac on sac.id = rt.survey_catalog_id;

grant select on
  api.report_workflow_types,
  api.report_amendment_reasons,
  api.report_templates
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

  select id into v_existing_id
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'countersign_pending', 'under_review', 'approved')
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

  if v_report.status in ('released', 'superseded', 'voided') and v_report.content_snapshot is not null then
    v_live_content := v_report.content_snapshot;
  else
    v_live_content := private.report_build_snapshot(v_report.job_id, p_job_report_id);
  end if;

  if v_report.status = 'draft' then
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
      'status', v_report.status,
      'supersedesReportId', v_report.supersedes_report_id,
      'amendmentReasonCode', v_report.amendment_reason_code,
      'amendmentReasonText', v_report.amendment_reason_text,
      'preparedBy', v_report.prepared_by,
      'preparedByName', (select display_name from iam.app_user where id = v_report.prepared_by),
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
    'reviews', v_reviews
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
  p_report_template_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sl survey.survey_line;
  v_job survey.job;
  v_tpl_code varchar(10);
  v_item record;
  v_node record;
  v_entry_id bigint;
  v_entries_created int := 0;
  v_particulars_created int := 0;
  v_part_count int;
  v_has_nodes boolean;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;

  if v_sl.initialized is true then
    return jsonb_build_object(
      'surveyLineId', p_survey_line_id,
      'alreadyInitialized', true,
      'entriesCreated', 0,
      'particularsCreated', 0
    );
  end if;

  -- Pick explicit template or latest published template matching survey_catalog_id
  if p_report_template_code is not null then
    select code into v_tpl_code
      from core.report_template
     where code = p_report_template_code
       and status = 'published'
       and is_active is true;
    if v_tpl_code is null then
      raise exception 'report_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif v_sl.survey_catalog_id is not null then
    select code into v_tpl_code
      from core.report_template
     where survey_catalog_id = v_sl.survey_catalog_id
       and status = 'published'
       and is_active is true
     order by updated_at desc, code
     limit 1;
  end if;

  perform private.set_change_context('Initialize survey checklist from template', v_job.org_id);

  for v_item in
    select ci.*
      from core.checklist_item ci
      join core.checklist_section cs on cs.id = ci.section_id
     where ci.is_active is true
       and cs.is_active is true
       and (
         (v_tpl_code is not null and cs.report_template_code = v_tpl_code)
         or (cs.report_template_code is null and v_sl.survey_catalog_id is not null and cs.survey_catalog_id = v_sl.survey_catalog_id)
       )
       and (
         ci.required_notation_id is null
         or (
           v_job.ship_id is not null and exists (
             select 1
               from fleet.ship_class_notation scn
              where scn.ship_id = v_job.ship_id
                and scn.notation_id = ci.required_notation_id
                and scn.status = 'active'
           )
         )
       )
     order by cs.section_number, ci.sort_order, ci.item_number
  loop
    v_has_nodes := false;
    if v_item.breakdown_template_node_id is not null and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
          join fleet.ship_breakdown sb on sb.id = sbn.ship_breakdown_id
         where sb.ship_id = v_job.ship_id
           and sbn.template_node_id = v_item.breakdown_template_node_id
           and sbn.status = 'active'
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        insert into survey.checklist_entry (
          job_id, survey_line_id, survey_audit_id, item_id, ship_breakdown_node_id, result, report_by
        ) values (
          v_sl.job_id, v_sl.id, v_sl.survey_audit_id, v_item.id, v_node.id, 'N', private.uid()
        ) returning id into v_entry_id;
        v_entries_created := v_entries_created + 1;

        insert into survey.checklist_entry_particular (
          checklist_entry_id, source_particular_id, ship_breakdown_node_id,
          attr_key, attr_title, data_type, unit, selection_options, is_required, sort_order, attr_result
        )
        select
          v_entry_id, p.id, v_node.id,
          p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options, p.is_required, p.sort_order, p.default_value
        from core.checklist_item_particular p
        where p.checklist_item_id = v_item.id
        order by p.sort_order, p.id;
        get diagnostics v_part_count = row_count;
        v_particulars_created := v_particulars_created + v_part_count;
      end loop;
    end if;

    if not v_has_nodes then
      insert into survey.checklist_entry (
        job_id, survey_line_id, survey_audit_id, item_id, ship_breakdown_node_id, result, report_by
      ) values (
        v_sl.job_id, v_sl.id, v_sl.survey_audit_id, v_item.id, null, 'N', private.uid()
      ) returning id into v_entry_id;
      v_entries_created := v_entries_created + 1;

      insert into survey.checklist_entry_particular (
        checklist_entry_id, source_particular_id, ship_breakdown_node_id,
        attr_key, attr_title, data_type, unit, selection_options, is_required, sort_order, attr_result
      )
      select
        v_entry_id, p.id, null,
        p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options, p.is_required, p.sort_order, p.default_value
      from core.checklist_item_particular p
      where p.checklist_item_id = v_item.id
      order by p.sort_order, p.id;
      get diagnostics v_part_count = row_count;
      v_particulars_created := v_particulars_created + v_part_count;
    end if;
  end loop;

  update survey.survey_line
     set initialized = true,
         updated_by = private.uid()
   where id = p_survey_line_id;

  return jsonb_build_object(
    'surveyLineId', p_survey_line_id,
    'templateCode', v_tpl_code,
    'alreadyInitialized', false,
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
  p_next_due_date date default null,
  p_postponement_date date default null,
  p_range_from_date date default null,
  p_range_to_date date default null,
  p_credit_periodical boolean default true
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
  perform private.assert_job_scope_editable(v_job_id);
  select * into v_job from survey.job where id = v_job_id;
  perform private.set_change_context('Remove job survey scope line', v_job.org_id);
  delete from survey.survey_line where id = p_survey_line_id;
  return p_survey_line_id;
end;
$$;

create function api.job_report_checklist_entry_upsert(
  p_job_id uuid,
  p_survey_line_id uuid,
  p_entry_id bigint default null,
  p_item_id integer default null,
  p_ship_breakdown_node_id uuid default null,
  p_result text default null,
  p_metadata jsonb default null
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id bigint;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report checklist entry', v_org_id);

  if p_entry_id is null then
    insert into survey.checklist_entry (
      job_id, survey_line_id, item_id, ship_breakdown_node_id, result, metadata, report_by, report_at
    ) values (
      p_job_id, p_survey_line_id, p_item_id, p_ship_breakdown_node_id,
      coalesce(p_result, 'N'), coalesce(p_metadata, '{}'::jsonb), private.uid(), now()
    ) returning id into v_id;
  else
    update survey.checklist_entry
       set result = coalesce(p_result, result),
           metadata = coalesce(p_metadata, metadata),
           ship_breakdown_node_id = coalesce(p_ship_breakdown_node_id, ship_breakdown_node_id),
           report_by = private.uid(),
           report_at = now()
     where id = p_entry_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'checklist_entry_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

create function api.job_report_checklist_section_batch_result(
  p_job_id uuid,
  p_survey_line_id uuid,
  p_result text,
  p_section_id integer default null,
  p_ship_breakdown_node_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_id uuid;
  v_count int;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Batch update checklist results', v_org_id);

  update survey.checklist_entry ce
     set result = p_result,
         report_by = private.uid(),
         report_at = now()
   where ce.job_id = p_job_id
     and ce.survey_line_id = p_survey_line_id
     and (p_ship_breakdown_node_id is null or ce.ship_breakdown_node_id = p_ship_breakdown_node_id)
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

create function api.job_report_checklist_particular_update(
  p_particular_id bigint,
  p_attr_result text
)
returns bigint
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

  select ce.job_id into v_job_id
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
   where cep.id = p_particular_id;
  if v_job_id is null then
    raise exception 'checklist_particular_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_job_id);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Update checklist particular value', v_org_id);

  update survey.checklist_entry_particular
     set attr_result = p_attr_result,
         updated_at = now()
   where id = p_particular_id;

  return p_particular_id;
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
  p_issued_onboard_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report finding line', v_org_id);

  if p_finding_line_id is null then
    insert into survey.finding_line (
      job_id, finding_comment_id, finding_type, is_private, due_date, status,
      postponed_due_date, subject, body, regulatory_reference, severity,
      raised_by, ship_breakdown_node_id, issued_onboard_at, created_by, updated_by
    ) values (
      p_job_id, p_finding_comment_id, coalesce(p_finding_type, 'C'), coalesce(p_is_private, false),
      p_due_date, coalesce(p_status, 'A'), p_postponed_due_date,
      left(p_subject, 500), p_body, p_regulatory_reference, p_severity,
      private.uid(), p_ship_breakdown_node_id, p_issued_onboard_at, private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.finding_line
       set finding_comment_id = coalesce(p_finding_comment_id, finding_comment_id),
           finding_type = coalesce(p_finding_type, finding_type),
           is_private = coalesce(p_is_private, is_private),
           due_date = p_due_date,
           status = coalesce(p_status, status),
           postponed_due_date = p_postponed_due_date,
           subject = coalesce(left(p_subject, 500), subject),
           body = coalesce(p_body, body),
           regulatory_reference = p_regulatory_reference,
           severity = p_severity,
           ship_breakdown_node_id = p_ship_breakdown_node_id,
           issued_onboard_at = p_issued_onboard_at,
           updated_by = private.uid()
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
  perform private.assert_report_editable(v_job_id);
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
  p_issued_onboard_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_org_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  perform private.assert_report_editable(p_job_id);
  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report certificate line', v_org_id);

  if p_certificate_line_id is null then
    if p_cert_code is null then
      raise exception 'cert_code_required' using errcode = '22023';
    end if;
    insert into survey.certificate_line (
      job_id, ref_certificate_id, action_code, cert_code, validity_type,
      category, internal_category, issued_by_user_id, issued_onboard_at,
      description, expiry_date, extended_date, created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, coalesce(p_action_code, 'I'), p_cert_code,
      coalesce(p_validity_type, 'F'), coalesce(p_category, 'IC'), coalesce(p_internal_category, 'CL'),
      private.uid(), p_issued_onboard_at, left(p_description, 120),
      p_expiry_date, p_extended_date, private.uid(), private.uid()
    ) returning id into v_id;
  else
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
           updated_by = private.uid()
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
  perform private.assert_report_editable(v_job_id);
  select org_id into v_org_id from survey.job where id = v_job_id;
  perform private.set_change_context('Remove draft report certificate line', v_org_id);
  delete from survey.certificate_line where id = p_certificate_line_id;
  return p_certificate_line_id;
end;
$$;

-- =============================================================================
-- 4. State Machine Transitions: Submit, Countersign, Review, Release, Amend, Void
-- =============================================================================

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
  if v_report.status <> 'draft' then
    raise exception 'invalid_state_transition: only draft reports may be submitted' using errcode = '22023';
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
  v_needs_countersign := private.report_requires_countersign(p_job_report_id);
  v_hash := private.report_content_hash(v_job.id);

  select max(a.attended_to)::date into v_last_att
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
    p_job_report_id, 'submitted', 'draft', v_next_status, p_reason, private.uid()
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
  if v_wf.countersign_action_code is not null
     and not private.user_has_active_qualification(private.uid(), v_wf.countersign_action_code) then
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

  -- Allow release authority to return an approved report to draft via request_revision
  if v_report.status = 'approved' and p_decision = 'request_revision' then
    null;
  elsif v_report.status <> 'under_review' then
    raise exception 'invalid_state_transition: report is not under review' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  v_auth_code := case when v_job.job_type = 'pac' then 'pac.job.review' else 'survey.job.review' end;
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);

  if private.uid() = v_report.prepared_by or private.uid() = v_job.lead_user_id then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid()) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if v_report.status = 'under_review'
     and v_job.reviewer_user_id is not null
     and private.uid() <> v_job.reviewer_user_id
     and private.active_role() <> 'int_manager' then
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
    v_next_status := 'draft';
    v_event_type := 'revision_requested';
  else
    -- OD-3: reject returns report to draft with mandatory notes without cancelling the job
    v_next_status := 'draft';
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
       and status in ('draft', 'countersign_pending', 'under_review', 'approved')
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

create function api.job_report_void(
  p_job_report_id uuid,
  p_expected_row_version int,
  p_reason_code text,
  p_reason_text text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_reason core.report_amendment_reason;
  v_changed int;
begin
  perform private.assert_not_break_glass('survey.report.void');
  perform private.assert_authority('survey.report.void');

  select * into v_reason from core.report_amendment_reason where code = p_reason_code and is_active is true;
  if not found or not v_reason.allows_void then
    raise exception 'invalid_void_reason' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'released' then
    raise exception 'invalid_state_transition: only released reports may be voided' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason_text), ''), 'Report voided: ' || p_reason_code), v_job.org_id);

  update survey.job_report
     set status = 'voided',
         amendment_reason_code = p_reason_code,
         amendment_reason_text = p_reason_text,
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'voided', 'released', 'voided', p_reason_code, p_reason_text, private.uid()
  );

  -- OD-4: Void reverses nothing silently; emits reconciliation event for compliance
  perform private.emit_event(
    'survey.report.voided', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(btrim(p_reason_text), ''), 'Report voided: ' || p_reason_code),
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'reconciliation_required', true)
  );

  return p_job_report_id;
end;
$$;

-- =============================================================================
-- 5. Phase 4: Admin Report Template & Workflow Catalog RPCs (Safe Delete)
-- =============================================================================

create function api.report_template_detail(p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tpl core.report_template;
  v_sections jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  select * into v_tpl from core.report_template where code = p_code;
  if not found then
    return null;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', cs.id,
    'code', cs.code,
    'sectionNumber', cs.section_number,
    'title', cs.title,
    'description', cs.description,
    'isActive', cs.is_active,
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ci.id,
        'code', ci.code,
        'itemNumber', ci.item_number,
        'content', ci.content,
        'description', ci.description,
        'breakdownTemplateNodeId', ci.breakdown_template_node_id,
        'requiredNotationId', ci.required_notation_id,
        'regReference', ci.reg_reference,
        'isMandatory', ci.is_mandatory,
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
            'isRequired', cip.is_required,
            'sortOrder', cip.sort_order
          ) order by cip.sort_order, cip.id)
          from core.checklist_item_particular cip
          where cip.checklist_item_id = ci.id
        ), '[]'::jsonb)
      ) order by ci.sort_order, ci.item_number, ci.id)
      from core.checklist_item ci
      where ci.section_id = cs.id
    ), '[]'::jsonb)
  ) order by cs.section_number, cs.id), '[]'::jsonb)
    into v_sections
    from core.checklist_section cs
   where cs.report_template_code = v_tpl.code
      or (cs.report_template_code is null and cs.survey_catalog_id = v_tpl.survey_catalog_id);

  return jsonb_build_object(
    'template', to_jsonb(v_tpl),
    'sections', v_sections
  );
end;
$$;

create function api.report_template_upsert(
  p_code text,
  p_survey_catalog_id integer,
  p_name text,
  p_version text default '1.0',
  p_workflow_type_code text default null,
  p_description text default null,
  p_file_path_html text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert report template ' || p_code, null);

  insert into core.report_template (
    code, survey_catalog_id, workflow_type_code, name, version, status, file_path_html, description
  ) values (
    upper(btrim(p_code)), p_survey_catalog_id, p_workflow_type_code, btrim(p_name), btrim(p_version), 'draft', p_file_path_html, p_description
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

  return upper(btrim(p_code));
end;
$$;

create function api.report_template_set_status(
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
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

create function api.report_template_delete(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tpl core.report_template;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');

  select * into v_tpl from core.report_template where code = p_code for update;
  if not found then
    raise exception 'report_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status = 'published' then
    raise exception 'cannot_delete_published_template' using errcode = '22023';
  end if;
  if exists (
    select 1
      from survey.checklist_entry ce
      join core.checklist_item ci on ci.id = ce.item_id
      join core.checklist_section cs on cs.id = ci.section_id
     where cs.report_template_code = p_code
  ) then
    raise exception 'report_template_in_use' using errcode = '23503';
  end if;

  perform private.set_change_context('Delete unreferenced report template ' || p_code, null);
  delete from core.report_template where code = p_code;
  return p_code;
end;
$$;

create function api.checklist_section_upsert(
  p_report_template_code text,
  p_code text,
  p_section_number text,
  p_title text,
  p_description text default null,
  p_section_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cat_id integer;
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  select survey_catalog_id into v_cat_id from core.report_template where code = p_report_template_code;
  if v_cat_id is null then
    raise exception 'report_template_not_found' using errcode = 'P0002';
  end if;
  perform private.set_change_context('Upsert checklist section', null);

  if p_section_id is null then
    insert into core.checklist_section (
      survey_catalog_id, report_template_code, code, section_number, title, description
    ) values (
      v_cat_id, p_report_template_code, btrim(p_code), btrim(p_section_number), btrim(p_title), p_description
    ) returning id into v_id;
  else
    update core.checklist_section
       set code = btrim(p_code),
           section_number = btrim(p_section_number),
           title = btrim(p_title),
           description = p_description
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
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
  p_breakdown_template_node_id integer default null,
  p_required_notation_id integer default null,
  p_reg_reference text default null,
  p_is_mandatory boolean default true,
  p_sort_order integer default 0,
  p_item_id integer default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id integer;
begin
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  perform private.set_change_context('Upsert checklist item', null);

  if p_item_id is null then
    insert into core.checklist_item (
      section_id, code, item_number, content, description,
      breakdown_template_node_id, required_notation_id, reg_reference, is_mandatory, sort_order
    ) values (
      p_section_id, p_code, p_item_number, left(p_content, 1000), p_description,
      p_breakdown_template_node_id, p_required_notation_id, p_reg_reference, coalesce(p_is_mandatory, true), coalesce(p_sort_order, 0)
    ) returning id into v_id;
  else
    update core.checklist_item
       set code = p_code,
           item_number = p_item_number,
           content = left(p_content, 1000),
           description = p_description,
           breakdown_template_node_id = p_breakdown_template_node_id,
           required_notation_id = p_required_notation_id,
           reg_reference = p_reg_reference,
           is_mandatory = coalesce(p_is_mandatory, true),
           sort_order = coalesce(p_sort_order, 0),
           updated_at = now()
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  if exists (select 1 from survey.checklist_entry where item_id = p_item_id) then
    raise exception 'checklist_item_in_use' using errcode = '23503';
  end if;
  perform private.set_change_context('Delete unreferenced checklist item', null);
  delete from core.checklist_item where id = p_item_id;
  return p_item_id;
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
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
  perform private.assert_not_break_glass('core.report_template.manage');
  perform private.assert_authority('core.report_template.manage');
  if exists (select 1 from survey.job where report_workflow_type_code = p_code)
     or exists (select 1 from survey.job_report where workflow_type_code = p_code)
     or exists (select 1 from core.report_template where workflow_type_code = p_code) then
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

revoke all on function api.job_survey_line_initialize(uuid, text) from public;
grant execute on function api.job_survey_line_initialize(uuid, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, date, date, date, boolean) from public;
grant execute on function api.job_report_survey_line_upsert(uuid, uuid, uuid, integer, text, text, date, date, date, date, boolean) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_survey_line_remove(uuid) from public;
grant execute on function api.job_report_survey_line_remove(uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

revoke all on function api.job_report_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb) from public;
grant execute on function api.job_report_checklist_entry_upsert(uuid, uuid, bigint, integer, uuid, text, jsonb) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_checklist_section_batch_result(uuid, uuid, text, integer, uuid) from public;
grant execute on function api.job_report_checklist_section_batch_result(uuid, uuid, text, integer, uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_checklist_particular_update(bigint, text) from public;
grant execute on function api.job_report_checklist_particular_update(bigint, text) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz) from public;
grant execute on function api.job_report_finding_line_upsert(uuid, uuid, uuid, text, boolean, date, text, date, text, text, text, text, uuid, timestamptz) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_finding_line_remove(uuid) from public;
grant execute on function api.job_report_finding_line_remove(uuid) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz) from public;
grant execute on function api.job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz) to
  int_surveyor, int_auditor, int_manager;

revoke all on function api.job_report_certificate_line_remove(uuid) from public;
grant execute on function api.job_report_certificate_line_remove(uuid) to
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

revoke all on function api.job_report_void(uuid, int, text, text) from public;
grant execute on function api.job_report_void(uuid, int, text, text) to
  int_manager, int_compliance;

revoke all on function api.report_template_detail(text) from public;
grant execute on function api.report_template_detail(text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

revoke all on function api.report_template_upsert(text, integer, text, text, text, text, text) from public;
grant execute on function api.report_template_upsert(text, integer, text, text, text, text, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.report_template_set_status(text, text) from public;
grant execute on function api.report_template_set_status(text, text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.report_template_delete(text) from public;
grant execute on function api.report_template_delete(text) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_upsert(text, text, text, text, text, integer) from public;
grant execute on function api.checklist_section_upsert(text, text, text, text, text, integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_section_delete(integer) from public;
grant execute on function api.checklist_section_delete(integer) to
  int_manager, int_compliance, int_sysadmin;

revoke all on function api.checklist_item_upsert(integer, integer, text, text, text, integer, integer, text, boolean, integer, integer) from public;
grant execute on function api.checklist_item_upsert(integer, integer, text, text, text, integer, integer, text, boolean, integer, integer) to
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

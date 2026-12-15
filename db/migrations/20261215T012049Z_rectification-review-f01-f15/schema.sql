-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_valid_ship_document(
    p_document_id uuid,
    p_ship_id uuid,
    p_org_id uuid DEFAULT NULL,
    p_job_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc core.document;
  v_job survey.job;
  v_req survey.survey_request;
begin
  if p_document_id is null then
    raise exception 'document_required' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = p_document_id;
  if not found then
    raise exception 'document_not_found' using errcode = 'P0002';
  end if;
  if v_doc.status <> 'active' then
    raise exception 'document_not_active' using errcode = '22023';
  end if;
  if not private.document_latest_version_clean(v_doc.id) then
    raise exception 'document_scan_not_clean' using errcode = '22023';
  end if;

  if p_job_id is not null then
    if v_doc.entity_type <> 'survey_job' or v_doc.entity_id <> p_job_id then
      raise exception 'document_job_mismatch' using errcode = '22023';
    end if;
    return;
  end if;

  if v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    if not found then
      raise exception 'document_entity_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is not null and v_job.ship_id is distinct from p_ship_id then
      raise exception 'document_ship_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is null and p_org_id is not null and v_job.org_id is distinct from p_org_id then
      raise exception 'document_org_mismatch' using errcode = '22023';
    end if;
  elsif v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'document_entity_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is not null and v_req.ship_id is distinct from p_ship_id then
      raise exception 'document_ship_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is null and p_org_id is not null and v_req.org_id is distinct from p_org_id then
      raise exception 'document_org_mismatch' using errcode = '22023';
    end if;
  else
    raise exception 'document_entity_mismatch' using errcode = '22023';
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION assert_valid_ship_document(p_document_id uuid, p_ship_id uuid, p_org_id uuid, p_job_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION assert_release_sod(
    p_job_id uuid,
    p_lead_user_id uuid,
    p_reviewer_user_id uuid,
    p_prepared_by uuid,
    p_countersigned_by uuid
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
begin
  if v_uid is null then
    raise exception 'unauthenticated_caller' using errcode = '42501';
  end if;
  if v_uid = p_lead_user_id or v_uid = p_prepared_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if p_countersigned_by is not null and v_uid = p_countersigned_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id and jp.user_id = v_uid
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if p_reviewer_user_id is null or v_uid <> p_reviewer_user_id then
    raise exception 'only_designated_reviewer_may_release' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION can_read_document(
    p_document_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
    from core.document d
    where d.id = p_document_id
      and (
        case
          when d.entity_type = 'survey_request' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.org_id = any (private.my_org_ids())
                )
              else
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.office_unit_id = any (private.my_handling_offices())
                )
            end
          when d.entity_type = 'survey_job' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      (j.ship_id is not null and private.ext_can_read_ship(j.ship_id))
                      or (j.ship_id is null and j.org_id = any (private.my_org_ids()))
                    )
                )
              else
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      j.office_unit_id = any (private.my_handling_offices())
                      or (j.handling_unit_id is not null and j.handling_unit_id = any (private.my_handling_offices()))
                    )
                )
            end
          else false
        end
      )
  );
$$;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER POLICY ship_breakdown_condition_ext_read ON ship_breakdown_condition USING (private.ext_can_read_ship(ship_id));

ALTER POLICY ship_breakdown_event_ext_read ON ship_breakdown_event USING (private.ext_can_read_ship(ship_id));

ALTER POLICY ship_breakdown_node_ext_read ON ship_breakdown_node USING (EXISTS ( SELECT 1 FROM ship_breakdown sb WHERE ((sb.id = ship_breakdown_node.ship_breakdown_id) AND private.ext_can_read_ship(sb.ship_id))));

ALTER POLICY ship_breakdown_node_particular_ext_read ON ship_breakdown_node_particular USING ((is_internal IS FALSE) AND (EXISTS ( SELECT 1 FROM (ship_breakdown_node sbn JOIN ship_breakdown sb ON ((sb.id = sbn.ship_breakdown_id))) WHERE ((sbn.id = ship_breakdown_node_particular.ship_breakdown_node_id) AND private.ext_can_read_ship(sb.ship_id)))));

ALTER POLICY ship_breakdown_survey_item_ext_read ON ship_breakdown_survey_item USING (private.ext_can_read_ship(ship_id));

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER POLICY job_ext_read ON job USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (private.my_org_ids()))));

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
  WHERE ss.derived_status = 'overdue'::text AND ss.cycle_is_provisional IS FALSE;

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
            WHEN COALESCE(sc.is_provisional, false) IS TRUE THEN 'provisional'::text
            WHEN sa.is_active IS TRUE AND sa.completed_for_cycle IS NOT TRUE AND sa.satisfied_by_survey_audit_id IS NULL AND COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) IS NOT NULL AND CURRENT_DATE > COALESCE(sa.extension_until, sa.postponement_date, sa.window_to, sa.due_date) THEN 'invalid_overdue'::text
            ELSE 'valid'::text
        END AS certificate_validity_status
   FROM fleet.survey_audit sa
     LEFT JOIN fleet.ship s ON s.id = sa.ship_id
     LEFT JOIN core.flag fl ON fl.code::text = s.flag_code::text
     LEFT JOIN fleet.certificate c ON c.id = sa.certificate_id
     LEFT JOIN fleet.survey_cycle sc ON sc.id = sa.survey_cycle_id
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id;

CREATE OR REPLACE FUNCTION client_job_reports(
    p_ship_id uuid DEFAULT NULL
)
RETURNS TABLE(report_id uuid, job_id uuid, job_type text, ship_id uuid, ship_name text, ship_imo_number text, revision_no integer, workflow_type_code varchar, released_at timestamptz, report_document_id uuid, public_findings jsonb, certificate_lines jsonb, survey_lines jsonb)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION finding_comment_close(
    p_finding_id uuid,
    p_closing_job_id uuid,
    p_reason text,
    p_evidence_doc_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION finding_comment_postpone(
    p_finding_id uuid,
    p_new_due_date date,
    p_reason text,
    p_risk_mitigation text,
    p_flag_concurrence_doc_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_report_onboard_approve(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_onboard_hash text;
  v_onboard_snap jsonb;
  v_last_att date;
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

  select max(a.attended_to)::date into v_last_att
    from survey.attendance_record a
   where a.job_id = v_job.id;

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

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, actor_id
  ) values (
    p_job_report_id, 'onboard_approved', 'draft', 'onboard_approved', p_reason, private.uid()
  );

  perform private.emit_event(
    'survey.report.onboard_approved', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'onboard_content_hash', v_onboard_hash
    )
  );

  return p_job_report_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_open(
    p_job_id uuid,
    p_workflow_type_code text DEFAULT NULL,
    p_reason text DEFAULT 'Survey report revision 1 opened'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_report_review(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_decision text,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION ship_certificate_create(
    p_ship_id uuid,
    p_cert_code text,
    p_issue_date date,
    p_issuing_society_code text DEFAULT 'CCS',
    p_status text DEFAULT 'V',
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT 'IC',
    p_internal_category text DEFAULT 'ST',
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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
  v_cert_desc text;
  v_desc text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('certificate.issue');

  -- F-07: Direct registration is for external-society or manager-authorized historical backfill only.
  -- New MMS statutory/class certificates must be issued through ADR-0039 four-eyes report release.
  if upper(coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS')) = 'MMS'
     and v_role not in ('int_manager', 'int_sysadmin') then
    raise exception 'mms_certificate_requires_released_report' using errcode = '42501';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;

  if p_issue_date is null then
    raise exception 'issue_date_required' using errcode = '22023';
  end if;
  if p_expiry_date is not null and p_expiry_date < p_issue_date then
    raise exception 'invalid_dates: expiry_date must be >= issue_date' using errcode = '22023';
  end if;
  if p_extended_date is not null and p_expiry_date is not null and p_extended_date < p_expiry_date then
    raise exception 'invalid_dates: extended_date must be >= expiry_date' using errcode = '22023';
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cert_desc), 120);

  perform private.set_change_context('Recorded vessel certificate');

  insert into fleet.certificate (
    ship_id,
    status,
    remarks,
    issuing_society_code,
    cert_code,
    validity_type,
    category,
    internal_category,
    description,
    issue_date,
    expiry_date,
    extended_date,
    class_notation_text,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    coalesce(nullif(btrim(p_status), ''), 'V'),
    nullif(btrim(p_remarks), ''),
    coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS'),
    p_cert_code,
    coalesce(nullif(btrim(p_validity_type), ''), 'F'),
    coalesce(nullif(btrim(p_category), ''), 'IC'),
    coalesce(nullif(btrim(p_internal_category), ''), 'ST'),
    v_desc,
    p_issue_date,
    p_expiry_date,
    p_extended_date,
    case when p_cert_code = 'CL' then private.compose_ship_class_string(p_ship_id) else null end,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.certificate.created',
    'success',
    'certificate',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'issue_date', p_issue_date,
      'expiry_date', p_expiry_date
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_preview_string(
    p_ship_id uuid,
    p_add_notation_id integer DEFAULT NULL,
    p_add_parameter_values jsonb DEFAULT NULL,
    p_remove_ship_notation_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_current text;
  v_preview text := '';
  v_first boolean := true;
  v_grp record;
  v_chunk text;
begin
  if not exists (select 1 from fleet.ship s where s.id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if private.active_role() = 'ext_user' then
    if not private.ext_can_read_ship(p_ship_id) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  end if;

  v_current := private.compose_ship_class_string(p_ship_id);

  for v_grp in
    with combined as (
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        scn.parameter_values,
        scn.display_order as scn_order,
        cn.display_order as cn_order
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
      where scn.ship_id = p_ship_id
        and scn.status = 'active'
        and (p_remove_ship_notation_id is null or scn.id <> p_remove_ship_notation_id)
      union all
      select
        cn.id as notation_id,
        cn.group_id,
        cn.notation_code,
        cn.notation_symbol,
        cn.is_parameterized,
        cn.parameter_template,
        p_add_parameter_values as parameter_values,
        0 as scn_order,
        cn.display_order as cn_order
      from core.class_notation cn
      where p_add_notation_id is not null
        and cn.id = p_add_notation_id
    )
    select
      ng.id as group_id,
      coalesce(ngr.display_order, ng.display_order) as grp_order,
      coalesce(ngr.separator_before, ng.separator_before, ' ') as sep_before,
      coalesce(ngr.separator_within, ng.separator_within, ', ') as sep_within,
      coalesce(ngr.prefix, '') as grp_prefix,
      coalesce(ngr.suffix, '') as grp_suffix,
      string_agg(
        private.render_notation_token(
          c.notation_code,
          c.notation_symbol,
          c.is_parameterized,
          c.parameter_template,
          c.parameter_values
        ),
        coalesce(ngr.separator_within, ng.separator_within, ', ')
        order by c.scn_order, c.cn_order, c.notation_code
      ) as tokens
    from combined c
    join core.notation_group ng on ng.id = c.group_id
    left join core.notation_group_rendering ngr
      on ngr.group_id = ng.id
     and ngr.is_active is true
    group by
      ng.id,
      ng.display_order,
      ng.separator_before,
      ng.separator_within,
      ngr.display_order,
      ngr.separator_before,
      ngr.separator_within,
      ngr.prefix,
      ngr.suffix
    order by coalesce(ngr.display_order, ng.display_order), ng.id
  loop
    v_chunk := v_grp.grp_prefix || v_grp.tokens || v_grp.grp_suffix;
    if v_first then
      v_preview := v_chunk;
      v_first := false;
    else
      v_preview := v_preview || v_grp.sep_before || v_chunk;
    end if;
  end loop;

  return jsonb_build_object(
    'currentString', v_current,
    'previewString', nullif(btrim(v_preview), ''),
    'advisories', private.ship_notation_advisories(p_ship_id)
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_cancel(
    p_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_req.status in ('rejected', 'cancelled') then
    raise exception 'invalid_state_transition: request is already %', v_req.status using errcode = '22023';
  end if;

  if v_req.status = 'accepted' then
    if exists (
      select 1 from survey.job j
       where j.survey_request_id = p_id
         and j.job_status not in ('draft', 'cancelled')
    ) then
      raise exception 'invalid_state_transition: cannot cancel accepted request with active jobs' using errcode = '22023';
    end if;
    if v_role = 'ext_user' then
      raise exception 'insufficient_privilege: accepted requests cannot be cancelled by external users' using errcode = '42501';
    end if;
    perform private.assert_in_scope(v_req.office_unit_id);
    perform private.assert_authority('survey.request.triage');
  else
    if v_role = 'ext_user' then
      if not (v_req.org_id = any (private.my_writable_org_ids())) then
        raise exception 'unauthorized_org' using errcode = '42501';
      end if;
      if v_req.request_kind = 'ship' and not exists (
        select 1 from fleet.ship_party sp
        join party.organization o on o.id = sp.org_id
         where sp.ship_id = v_req.ship_id
           and sp.org_id = v_req.org_id
           and sp.valid @> now()
           and sp.party_role = any (o.portal_visible_party_roles)
      ) then
        raise exception 'unauthorized_ship_party' using errcode = '42501';
      end if;
    elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
      if v_role <> 'int_sysadmin' then
        perform private.assert_in_scope(v_req.office_unit_id);
      end if;
    else
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = 'cancelled',
         updated_by = private.uid()
   where id = p_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Cancel any still-draft linked jobs cleanly when pre-dispatch cancellation succeeds
  update survey.job
     set job_status = 'cancelled',
         updated_by = private.uid()
   where survey_request_id = p_id
     and job_status = 'draft';

  perform private.emit_event(
    'survey.request.cancelled', 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'from_status', v_req.status, 'status', 'cancelled')
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_create(
    p_ship_id uuid,
    p_org_id uuid,
    p_office_unit_id uuid,
    p_port_name text DEFAULT NULL,
    p_port_country text DEFAULT 'CN',
    p_port_code text DEFAULT NULL,
    p_estimated_arrival timestamptz DEFAULT (now() + '7 days'::interval),
    p_estimated_departure timestamptz DEFAULT (now() + '10 days'::interval),
    p_survey_types text[] DEFAULT '{}',
    p_scope_description text DEFAULT NULL,
    p_agent_contact jsonb DEFAULT '{}',
    p_request_kind text DEFAULT NULL,
    p_additional_emails text[] DEFAULT '{}'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_request_no text;
  v_role text := private.active_role();
  v_request_kind text := coalesce(
    nullif(lower(btrim(p_request_kind)), ''),
    case when p_ship_id is null then 'doc' else 'ship' end
  );
  v_port_name text := nullif(btrim(p_port_name), '');
  v_office_unit_id uuid;
  v_additional_emails text[] := '{}'::text[];
begin
  if v_request_kind not in ('ship', 'doc') then
    raise exception 'invalid_request_kind' using errcode = '22023';
  end if;
  if v_request_kind = 'ship' and p_ship_id is null then
    raise exception 'ship_id_required' using errcode = '22023';
  end if;
  if v_request_kind = 'doc' and p_ship_id is not null then
    raise exception 'doc_request_cannot_target_ship' using errcode = '22023';
  end if;

  if v_port_name is null then
    if v_request_kind = 'doc' then
      v_port_name := 'Company Office (DOC)';
    else
      raise exception 'port_name_required' using errcode = '22023';
    end if;
  end if;

  v_office_unit_id := private.resolve_survey_request_office(
    v_request_kind, p_ship_id, p_org_id, p_office_unit_id, p_port_code, v_port_name, v_role
  );

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
       where sp.ship_id = p_ship_id
         and sp.org_id = p_org_id
         and sp.valid @> now()
         and sp.party_role = any (o.portal_visible_party_roles)
    ) then
      raise exception 'unauthorized_ship_party' using errcode = '42501';
    end if;
    if v_request_kind = 'doc' and not exists (
      select 1 from party.organization where id = p_org_id and status = 'active'
    ) then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if not exists (select 1 from party.organization where id = p_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    if v_request_kind = 'ship' and not exists (select 1 from fleet.ship where id = p_ship_id) then
      raise exception 'ship_not_found' using errcode = 'P0002';
    end if;
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_estimated_departure < p_estimated_arrival then
    raise exception 'invalid_dates: departure must be >= arrival' using errcode = '22023';
  end if;

  v_additional_emails := private.normalize_additional_emails(p_additional_emails);

  v_request_no := 'SR-' || to_char(clock_timestamp(), 'YYYYMM') || '-' || lpad((nextval('survey.request_no_seq'))::text, 5, '0');

  insert into survey.survey_request (
    request_no, request_kind, ship_id, org_id, office_unit_id, status,
    survey_types, port_name, port_country, port_code,
    estimated_arrival, estimated_departure, agent_contact, additional_emails, scope_description,
    created_by
  ) values (
    v_request_no, v_request_kind, p_ship_id, p_org_id, v_office_unit_id, 'draft',
    p_survey_types, v_port_name, p_port_country, p_port_code,
    p_estimated_arrival, p_estimated_departure, p_agent_contact, v_additional_emails, p_scope_description,
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'survey.request.created', 'success', 'survey_request', v_id, v_office_unit_id, null,
    jsonb_build_object(
      'request_no', v_request_no,
      'request_kind', v_request_kind,
      'ship_id', p_ship_id,
      'org_id', p_org_id,
      'office_unit_id', v_office_unit_id
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_recall(
    p_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_req.status <> 'submitted' then
    raise exception 'invalid_state_transition: only submitted requests can be recalled' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_req.request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
       where sp.ship_id = v_req.ship_id
         and sp.org_id = v_req.org_id
         and sp.valid @> now()
         and sp.party_role = any (o.portal_visible_party_roles)
    ) then
      raise exception 'unauthorized_ship_party' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = 'draft',
         updated_by = private.uid()
   where id = p_id
     and status = 'submitted'
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.recalled', 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'from_status', 'submitted', 'status', 'draft')
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_update(
    p_id uuid,
    p_expected_row_version integer,
    p_port_name text DEFAULT NULL,
    p_port_country text DEFAULT NULL,
    p_port_code text DEFAULT NULL,
    p_estimated_arrival timestamptz DEFAULT NULL,
    p_estimated_departure timestamptz DEFAULT NULL,
    p_survey_types text[] DEFAULT NULL,
    p_scope_description text DEFAULT NULL,
    p_agent_contact jsonb DEFAULT NULL,
    p_additional_emails text[] DEFAULT NULL,
    p_office_unit_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_port_name text;
  v_port_country text;
  v_port_code text;
  v_estimated_arrival timestamptz;
  v_estimated_departure timestamptz;
  v_survey_types text[];
  v_scope_description text;
  v_agent_contact jsonb;
  v_additional_emails text[];
  v_office_unit_id uuid;
  v_changed_fields text[] := '{}'::text[];
  v_changed int;
  v_ship_name text;
  v_ship_imo text;
  v_org_name text;
  v_station_name text;
begin
  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_req.status not in ('draft', 'clarification_requested', 'submitted') then
    raise exception 'invalid_state_transition: cannot update request in % status', v_req.status using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_req.request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
       where sp.ship_id = v_req.ship_id
         and sp.org_id = v_req.org_id
         and sp.valid @> now()
         and sp.party_role = any (o.portal_visible_party_roles)
    ) then
      raise exception 'unauthorized_ship_party' using errcode = '42501';
    end if;
    if p_office_unit_id is not null and p_office_unit_id <> v_req.office_unit_id then
      raise exception 'insufficient_privilege: external users cannot override office_unit_id' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if v_req.status = 'submitted' then
      raise exception 'invalid_state_transition: staff must use clarify or transfer on submitted requests' using errcode = '22023';
    end if;
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_req.status in ('clarification_requested', 'submitted') and (p_reason is null or btrim(p_reason) = '') then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  v_port_name := coalesce(nullif(btrim(p_port_name), ''), v_req.port_name);
  v_port_country := coalesce(nullif(btrim(p_port_country), ''), v_req.port_country);
  v_port_code := case when p_port_code is not null then nullif(btrim(p_port_code), '') else v_req.port_code end;
  v_estimated_arrival := coalesce(p_estimated_arrival, v_req.estimated_arrival);
  v_estimated_departure := coalesce(p_estimated_departure, v_req.estimated_departure);
  v_survey_types := coalesce(p_survey_types, v_req.survey_types);
  v_scope_description := case when p_scope_description is not null then p_scope_description else v_req.scope_description end;
  v_agent_contact := coalesce(p_agent_contact, v_req.agent_contact);
  v_additional_emails := case
    when p_additional_emails is not null then private.normalize_additional_emails(p_additional_emails)
    else v_req.additional_emails
  end;

  if v_req.status = 'submitted' then
    if v_port_name is distinct from v_req.port_name
       or v_port_country is distinct from v_req.port_country
       or v_port_code is distinct from v_req.port_code
       or v_survey_types is distinct from v_req.survey_types
       or v_scope_description is distinct from v_req.scope_description
       or (p_office_unit_id is not null and p_office_unit_id is distinct from v_req.office_unit_id) then
      raise exception 'material_edit_requires_recall' using errcode = '22023';
    end if;
    v_office_unit_id := v_req.office_unit_id;
  else
    if p_office_unit_id is not null then
      v_office_unit_id := private.resolve_survey_request_office(
        v_req.request_kind, v_req.ship_id, v_req.org_id, p_office_unit_id, v_port_code, v_port_name, v_role
      );
    elsif v_port_name is distinct from v_req.port_name or v_port_code is distinct from v_req.port_code then
      v_office_unit_id := private.resolve_survey_request_office(
        v_req.request_kind, v_req.ship_id, v_req.org_id, null, v_port_code, v_port_name, v_role
      );
    else
      v_office_unit_id := v_req.office_unit_id;
    end if;
    if v_role in ('int_coordinator', 'int_manager') then
      perform private.assert_in_scope(v_office_unit_id);
    end if;
  end if;

  if v_estimated_departure < v_estimated_arrival then
    raise exception 'invalid_dates: departure must be >= arrival' using errcode = '22023';
  end if;

  if v_port_name is distinct from v_req.port_name then v_changed_fields := array_append(v_changed_fields, 'port_name'); end if;
  if v_port_country is distinct from v_req.port_country then v_changed_fields := array_append(v_changed_fields, 'port_country'); end if;
  if v_port_code is distinct from v_req.port_code then v_changed_fields := array_append(v_changed_fields, 'port_code'); end if;
  if v_estimated_arrival is distinct from v_req.estimated_arrival then v_changed_fields := array_append(v_changed_fields, 'estimated_arrival'); end if;
  if v_estimated_departure is distinct from v_req.estimated_departure then v_changed_fields := array_append(v_changed_fields, 'estimated_departure'); end if;
  if v_survey_types is distinct from v_req.survey_types then v_changed_fields := array_append(v_changed_fields, 'survey_types'); end if;
  if v_scope_description is distinct from v_req.scope_description then v_changed_fields := array_append(v_changed_fields, 'scope_description'); end if;
  if v_agent_contact is distinct from v_req.agent_contact then v_changed_fields := array_append(v_changed_fields, 'agent_contact'); end if;
  if v_additional_emails is distinct from v_req.additional_emails then v_changed_fields := array_append(v_changed_fields, 'additional_emails'); end if;
  if v_office_unit_id is distinct from v_req.office_unit_id then v_changed_fields := array_append(v_changed_fields, 'office_unit_id'); end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Survey request updated'), v_req.org_id);

  update survey.survey_request
     set port_name = v_port_name,
         port_country = v_port_country,
         port_code = v_port_code,
         estimated_arrival = v_estimated_arrival,
         estimated_departure = v_estimated_departure,
         survey_types = v_survey_types,
         scope_description = v_scope_description,
         agent_contact = v_agent_contact,
         additional_emails = v_additional_emails,
         office_unit_id = v_office_unit_id,
         updated_by = private.uid()
   where id = p_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.updated', 'success', 'survey_request', p_id, v_office_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'Survey request updated'),
    jsonb_build_object(
      'request_no', v_req.request_no,
      'status', v_req.status,
      'changed_fields', to_jsonb(v_changed_fields),
      'previous_office_unit_id', case when v_office_unit_id is distinct from v_req.office_unit_id then v_req.office_unit_id else null end,
      'new_office_unit_id', case when v_office_unit_id is distinct from v_req.office_unit_id then v_office_unit_id else null end
    )
  );

  if v_req.status = 'submitted' and coalesce(cardinality(v_additional_emails), 0) > 0 then
    if v_req.ship_id is not null then
      select s.name, s.imo_number into v_ship_name, v_ship_imo from fleet.ship s where s.id = v_req.ship_id;
    end if;
    select o.name into v_org_name from party.organization o where o.id = v_req.org_id;
    v_station_name := private.org_unit_name(v_office_unit_id);

    insert into core.outbox (kind, payload, status, enqueued_by)
    select
      'survey_request_updated_email',
      jsonb_build_object(
        'request_id', p_id,
        'request_no', v_req.request_no,
        'request_kind', v_req.request_kind,
        'recipient', rec.email,
        'ship_name', v_ship_name,
        'ship_imo_number', v_ship_imo,
        'org_name', v_org_name,
        'station_name', v_station_name,
        'port_name', v_port_name,
        'port_country', v_port_country,
        'port_code', v_port_code,
        'estimated_arrival', v_estimated_arrival,
        'estimated_departure', v_estimated_departure,
        'agent_contact', v_agent_contact,
        'changed_fields', to_jsonb(v_changed_fields),
        'reason', p_reason
      ),
      'pending',
      private.uid()
    from unnest(v_additional_emails) with ordinality as rec(email, ord)
    order by rec.ord;
  end if;

  return p_id;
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

  if private.active_role() = 'ext_user' then
    if not private.ext_can_read_ship(v_ship.id) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif private.active_role() is not null then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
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

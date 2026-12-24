-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION guard_certificate_issuance_immutability()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if (old.utn is not null and new.utn is distinct from old.utn)
     or (old.data_snapshot is not null and new.data_snapshot is distinct from old.data_snapshot)
     or (old.pdf_sha256 is not null and new.pdf_sha256 is distinct from old.pdf_sha256)
     or (old.signed_at is not null and new.signed_at is distinct from old.signed_at)
     or (old.signer_subject is not null and new.signer_subject is distinct from old.signer_subject)
     or (old.signature_level is not null and new.signature_level is distinct from old.signature_level) then
    raise exception 'certificate_issuance_immutable: issued e-Certificate snapshot and signature metadata are write-once'
      using errcode = '22023';
  end if;
  return new;
end;
$$;

REVOKE EXECUTE ON FUNCTION guard_certificate_issuance_immutability() FROM PUBLIC;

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
        'onboardLockedAt', sl.onboard_locked_at,
        'rowVersion', sl.row_version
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
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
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
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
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
        'supersededReason', cl.superseded_reason,
        'certificateTemplateCode', cl.certificate_template_code,
        'formData', cl.form_data,
        'utn', cl.utn,
        'placeOfIssue', cl.place_of_issue,
        'pdfSha256', cl.pdf_sha256,
        'signedAt', cl.signed_at,
        'signerSubject', cl.signer_subject,
        'signatureLevel', cl.signature_level,
        'rowVersion', cl.row_version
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
    ), '[]'::jsonb),
    'continuousSurveyItems', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jcsi.id,
        'shipBreakdownSurveyItemId', jcsi.ship_breakdown_survey_item_id,
        'shipBreakdownNodeId', sbsi.ship_breakdown_node_id,
        'nodeCode', sbn.code,
        'nodeName', sbn.name,
        'surveyCatalogId', sbsi.survey_catalog_id,
        'surveyCatalogCode', sac.code,
        'surveyCatalogName', sac.name,
        'scheme', sbsi.scheme,
        'intervalMonths', sbsi.interval_months,
        'ceEligible', (sbsi.ce_eligible or (sbsi.scheme = 'CMS' and coalesce(et.cms_eligible, false))),
        'lastCreditedDate', sbsi.last_credited_date,
        'nextDueDate', sbsi.next_due_date,
        'effectiveDueDate', coalesce(sbsi.postponed_to, sbsi.next_due_date),
        'postponementCount', sbsi.postponement_count,
        'action', jcsi.action,
        'creditMethod', jcsi.credit_method,
        'examinationDate', jcsi.examination_date,
        'ceOverhaulDate', jcsi.ce_overhaul_date,
        'postponeTo', jcsi.postpone_to,
        'postponementReason', jcsi.postponement_reason,
        'linkedFindingLineId', jcsi.linked_finding_line_id,
        'linkedFindingSubject', fl.subject,
        'evidenceDocumentId', jcsi.evidence_document_id,
        'evidenceDocumentTitle', doc.title,
        'remarks', jcsi.remarks,
        'postedReportId', jcsi.posted_report_id,
        'updatedByName', upd.display_name,
        'rowVersion', jcsi.row_version
      ) order by sbn.code, sac.code, jcsi.id)
      from survey.job_continuous_survey_item jcsi
      join fleet.ship_breakdown_survey_item sbsi on sbsi.id = jcsi.ship_breakdown_survey_item_id
      join fleet.ship_breakdown_node sbn on sbn.id = sbsi.ship_breakdown_node_id
      join core.survey_audit_catalog sac on sac.id = sbsi.survey_catalog_id
      left join core.equipment_type et on et.code = sbn.equipment_type
      left join survey.finding_line fl on fl.id = jcsi.linked_finding_line_id
      left join core.document doc on doc.id = jcsi.evidence_document_id
      left join iam.app_user upd on upd.id = jcsi.updated_by
      where jcsi.job_id = p_job_id
    ), '[]'::jsonb),
    'retroactiveRequirements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', srr.id,
        'requirementCode', rr.code,
        'subject', rr.title,
        'sourceAuthority', rr.source_authority,
        'regulatoryReference', rr.regulatory_reference,
        'applicabilityStatus', srr.applicability_status,
        'computedDueDate', srr.computed_due_date,
        'closedAt', srr.closed_at,
        'closedJobId', srr.closed_job_id
      ) order by srr.computed_due_date nulls last, rr.code)
      from fleet.ship_retroactive_requirement srr
      join core.retroactive_requirement rr on rr.id = srr.retroactive_requirement_id
      where v_job.ship_id is not null
        and srr.ship_id = v_job.ship_id
        and srr.applicability_status in ('applicable', 'exempted')
    ), '[]'::jsonb)
  );
end;
$$;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE OR REPLACE TRIGGER certificate_issuance_immutability
    BEFORE UPDATE ON certificate
    FOR EACH ROW
    EXECUTE FUNCTION private.guard_certificate_issuance_immutability();

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

CREATE OR REPLACE TRIGGER certificate_line_issuance_immutability
    BEFORE UPDATE ON certificate_line
    FOR EACH ROW
    EXECUTE FUNCTION private.guard_certificate_issuance_immutability();

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

REVOKE EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION certificate_template_clone(p_source_code text, p_new_code text, p_new_version text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION certificate_template_publish(p_code text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION certificate_template_retire(p_code text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION certificate_template_upsert(p_code text, p_name text, p_version text, p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text, p_category text, p_internal_category text, p_description text, p_rml_content text, p_rml_sha256 text, p_field_schema jsonb, p_expected_row_version integer) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION external_admin_certificate_record_issuance(p_id uuid, p_admin_certificate_no text, p_admin_issue_date date, p_admin_expiry_date date, p_admin_document_id uuid, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION external_admin_certificate_submit(p_id uuid, p_submission_reference text, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_case_authorization_approve(p_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_case_authorization_create(p_ship_id uuid, p_auth_scope text, p_reference_no text, p_cert_code text, p_survey_catalog_id integer, p_plan_type_code text, p_operation_code text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_max_validity_months integer, p_conditions_text text, p_source_document_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_case_authorization_submit(p_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_cert_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_cert_matrix_upsert(p_instrument_id uuid, p_cert_code text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_convention_code text, p_template_code text, p_max_validity_months integer, p_ship_type_iacs text, p_min_gt numeric, p_max_gt numeric, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_convention_applicability_approve(p_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_convention_applicability_create(p_flag_code text, p_convention_code text, p_party_status text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_entry_into_force_date date, p_domestic_legislation_ref text, p_notes text, p_source_document_id uuid, p_supersedes_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_convention_applicability_submit(p_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_national_cert_add(p_instrument_id uuid, p_cert_code text, p_description text, p_endorsement_profile text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_max_validity_months integer, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_national_plan_add(p_instrument_id uuid, p_code text, p_name text, p_category text, p_certificate_type_code text, p_auth_level text, p_description text, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_national_survey_add(p_instrument_id uuid, p_code text, p_name text, p_item_kind text, p_certificate_type_code text, p_survey_audit_type_code text, p_auth_level text, p_description text, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_plan_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_plan_matrix_upsert(p_instrument_id uuid, p_plan_type_code text, p_auth_level text, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_survey_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION flag_survey_matrix_upsert(p_instrument_id uuid, p_survey_catalog_id integer, p_auth_level text, p_notes text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_approve(p_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_create(p_flag_code text, p_instrument_type text, p_reference_no text, p_title text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_signed_date date, p_contact_name text, p_contact_email text, p_contact_phone text, p_source_document_id uuid, p_supersedes_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_submit(p_id uuid) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_suspend(p_id uuid, p_reason text) FROM int_sysadmin;

CREATE OR REPLACE FUNCTION certificate_allocate_utn(
    p_certificate_id uuid DEFAULT NULL,
    p_certificate_line_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cert fleet.certificate;
  v_line survey.certificate_line;
  v_job survey.job;
  v_utn text;
begin
  if private.active_role() not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id for update;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    if v_cert.ship_id is not null then
      perform private.assert_ship_in_scope(v_cert.ship_id);
    end if;
    if v_cert.status <> 'V'
       or v_cert.is_active is not true
       or v_cert.superseded_by_id is not null
       or (v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date) then
      raise exception 'certificate_not_issuable: only active valid non-expired certificates may be issued'
        using errcode = '22023';
    end if;
    if v_cert.pdf_sha256 is not null then
      return jsonb_build_object('utn', v_cert.utn, 'alreadyIssued', true);
    end if;
    v_utn := v_cert.utn;
    if v_utn is null then
      v_utn := 'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16));
      perform private.set_change_context('Allocate e-Certificate UTN', v_cert.org_id);
      update fleet.certificate
         set utn = v_utn,
             updated_by = private.uid(),
             updated_at = now(),
             row_version = row_version + 1
       where id = p_certificate_id
         and utn is null;
    end if;
    return jsonb_build_object('utn', v_utn, 'alreadyIssued', false);
  elsif p_certificate_line_id is not null then
    select * into v_line from survey.certificate_line where id = p_certificate_line_id for update;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    if not private.can_read_job(v_line.job_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    select * into v_job from survey.job where id = v_line.job_id;
    if v_job.ship_id is not null then
      perform private.assert_ship_in_scope(v_job.ship_id);
    end if;
    if v_line.line_status <> 'active'
       or (v_line.onboard_locked_at is null and v_line.posted_report_id is null) then
      raise exception 'certificate_line_not_issuable: only active released or onboard-locked lines may be issued'
        using errcode = '22023';
    end if;
    if v_line.pdf_sha256 is not null then
      return jsonb_build_object('utn', v_line.utn, 'alreadyIssued', true);
    end if;
    v_utn := v_line.utn;
    if v_utn is null then
      v_utn := 'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16));
      perform private.set_change_context('Allocate certificate line UTN', v_job.org_id);
      update survey.certificate_line
         set utn = v_utn,
             updated_by = private.uid(),
             updated_at = now(),
             row_version = row_version + 1
       where id = p_certificate_line_id
         and utn is null;
    end if;
    return jsonb_build_object('utn', v_utn, 'alreadyIssued', false);
  else
    raise exception 'certificate_target_required' using errcode = '22023';
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION certificate_allocate_utn(p_certificate_id uuid, p_certificate_line_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION certificate_record_issued_pdf(
    p_certificate_id uuid DEFAULT NULL,
    p_certificate_line_id uuid DEFAULT NULL,
    p_template_code text DEFAULT NULL,
    p_utn text DEFAULT NULL,
    p_data_snapshot jsonb DEFAULT NULL,
    p_form_data jsonb DEFAULT NULL,
    p_pdf_sha256 text DEFAULT NULL,
    p_signed_at timestamptz DEFAULT NULL,
    p_signer_subject text DEFAULT NULL,
    p_signature_level text DEFAULT NULL,
    p_place_of_issue text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cert fleet.certificate;
  v_line survey.certificate_line;
  v_job survey.job;
  v_utn text := nullif(upper(btrim(p_utn)), '');
begin
  if private.active_role() not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id for update;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    if v_cert.ship_id is not null then
      perform private.assert_ship_in_scope(v_cert.ship_id);
    end if;
    if v_cert.status <> 'V'
       or v_cert.is_active is not true
       or v_cert.superseded_by_id is not null
       or (v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date) then
      raise exception 'certificate_not_issuable: only active valid non-expired certificates may be issued'
        using errcode = '22023';
    end if;
    if v_cert.pdf_sha256 is not null or v_cert.data_snapshot is not null then
      raise exception 'certificate_already_issued: issuance snapshot and digest are write-once'
        using errcode = '22023';
    end if;
    if v_cert.utn is not null and v_utn is not null and v_cert.utn <> v_utn then
      raise exception 'certificate_utn_mismatch' using errcode = '22023';
    end if;
    v_utn := coalesce(
      v_cert.utn,
      v_utn,
      'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16))
    );

    perform private.set_change_context('Record issued e-Certificate PDF', v_cert.org_id);
    update fleet.certificate
       set certificate_template_code = coalesce(nullif(upper(btrim(p_template_code)), ''), certificate_template_code),
           utn = coalesce(utn, v_utn),
           data_snapshot = coalesce(data_snapshot, p_data_snapshot),
           form_data = coalesce(form_data, p_form_data),
           pdf_sha256 = coalesce(pdf_sha256, p_pdf_sha256),
           signed_at = coalesce(signed_at, p_signed_at),
           signer_subject = coalesce(signer_subject, p_signer_subject),
           signature_level = coalesce(signature_level, p_signature_level),
           place_of_issue = coalesce(place_of_issue, left(nullif(btrim(p_place_of_issue), ''), 100)),
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_certificate_id;
  elsif p_certificate_line_id is not null then
    select * into v_line from survey.certificate_line where id = p_certificate_line_id for update;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    if not private.can_read_job(v_line.job_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    select * into v_job from survey.job where id = v_line.job_id;
    if v_job.ship_id is not null then
      perform private.assert_ship_in_scope(v_job.ship_id);
    end if;
    if v_line.line_status <> 'active'
       or (v_line.onboard_locked_at is null and v_line.posted_report_id is null) then
      raise exception 'certificate_line_not_issuable: only active released or onboard-locked lines may be issued'
        using errcode = '22023';
    end if;
    if v_line.pdf_sha256 is not null or v_line.data_snapshot is not null then
      raise exception 'certificate_already_issued: issuance snapshot and digest are write-once'
        using errcode = '22023';
    end if;
    if v_line.utn is not null and v_utn is not null and v_line.utn <> v_utn then
      raise exception 'certificate_utn_mismatch' using errcode = '22023';
    end if;
    v_utn := coalesce(
      v_line.utn,
      v_utn,
      'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16))
    );

    perform private.set_change_context('Record certificate line PDF metadata', v_job.org_id);
    update survey.certificate_line
       set certificate_template_code = coalesce(nullif(upper(btrim(p_template_code)), ''), certificate_template_code),
           utn = coalesce(utn, v_utn),
           data_snapshot = coalesce(data_snapshot, p_data_snapshot),
           form_data = coalesce(form_data, p_form_data),
           pdf_sha256 = coalesce(pdf_sha256, p_pdf_sha256),
           signed_at = coalesce(signed_at, p_signed_at),
           signer_subject = coalesce(signer_subject, p_signer_subject),
           signature_level = coalesce(signature_level, p_signature_level),
           place_of_issue = coalesce(place_of_issue, left(nullif(btrim(p_place_of_issue), ''), 100)),
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_certificate_line_id;
  else
    raise exception 'certificate_target_required' using errcode = '22023';
  end if;

  return jsonb_build_object(
    'utn', v_utn,
    'pdfSha256', p_pdf_sha256,
    'signatureLevel', p_signature_level
  );
end;
$$;

CREATE OR REPLACE FUNCTION certificate_template_clone(
    p_source_code text,
    p_new_code text,
    p_new_version text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_src_code text := upper(btrim(coalesce(p_source_code, '')));
  v_new_code text := upper(btrim(coalesce(p_new_code, '')));
  v_src core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if v_new_code = '' or length(v_new_code) > 32 then
    raise exception 'invalid_template_code: code must be 1..32 characters' using errcode = '22023';
  end if;

  select * into v_src from core.certificate_template where code = v_src_code;
  if not found then
    raise exception 'certificate_template_not_found' using errcode = 'P0002';
  end if;
  if exists (select 1 from core.certificate_template where code = v_new_code) then
    raise exception 'template_code_exists: % already exists', v_new_code using errcode = '23505';
  end if;

  perform private.set_change_context('Clone certificate template ' || v_src_code || ' to ' || v_new_code, null);
  insert into core.certificate_template (
    code, name, version, cert_code, flag_code, validity_type, document_outcome_code,
    category, internal_category, status, rml_content, rml_sha256, field_schema,
    parent_template_code, description, applicability, is_active, created_by, updated_by
  ) values (
    v_new_code,
    v_src.name,
    coalesce(nullif(btrim(p_new_version), ''), v_src.version || '-rev'),
    v_src.cert_code,
    v_src.flag_code,
    v_src.validity_type,
    v_src.document_outcome_code,
    v_src.category,
    v_src.internal_category,
    'draft',
    v_src.rml_content,
    v_src.rml_sha256,
    v_src.field_schema,
    v_src.code,
    v_src.description,
    v_src.applicability,
    true,
    private.uid(),
    private.uid()
  );

  return v_new_code;
end;
$$;

CREATE OR REPLACE FUNCTION certificate_template_publish(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_row core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_row from core.certificate_template where code = v_code;
  if not found then
    raise exception 'certificate_template_not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'template_not_draft: only draft templates can be published' using errcode = '22023';
  end if;
  if v_row.updated_by = private.uid() then
    raise exception 'four_eyes_required: template publisher must differ from last author' using errcode = '42501';
  end if;
  if v_row.rml_content is null or btrim(v_row.rml_content) = '' then
    raise exception 'template_rml_required: upload or author RML content before publishing' using errcode = '22023';
  end if;
  if v_row.cert_code is null then
    raise exception 'template_cert_code_required: certificate type is required before publishing' using errcode = '22023';
  end if;

  perform private.set_change_context('Publish certificate template ' || v_code, null);
  update core.certificate_template
     set status = 'published',
         is_active = true,
         published_at = now(),
         published_by = private.uid(),
         updated_by = private.uid(),
         updated_at = now(),
         row_version = row_version + 1
   where code = v_code;

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION certificate_template_retire(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_row core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_row from core.certificate_template where code = v_code;
  if not found then
    raise exception 'certificate_template_not_found' using errcode = 'P0002';
  end if;
  if v_row.status = 'retired' then
    return v_code;
  end if;

  perform private.set_change_context('Retire certificate template ' || v_code, null);
  update core.certificate_template
     set status = 'retired',
         is_active = false,
         retired_at = now(),
         retired_by = private.uid(),
         updated_by = private.uid(),
         updated_at = now(),
         row_version = row_version + 1
   where code = v_code;

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION certificate_template_upsert(
    p_code text,
    p_name text,
    p_version text DEFAULT '1.0',
    p_cert_code text DEFAULT NULL,
    p_flag_code text DEFAULT NULL,
    p_validity_type text DEFAULT NULL,
    p_document_outcome_code text DEFAULT NULL,
    p_category text DEFAULT NULL,
    p_internal_category text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_rml_content text DEFAULT NULL,
    p_rml_sha256 text DEFAULT NULL,
    p_field_schema jsonb DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_name text := btrim(coalesce(p_name, ''));
  v_version text := coalesce(nullif(btrim(p_version), ''), '1.0');
  v_existing core.certificate_template;
  v_rml text := nullif(p_rml_content, '');
  v_sha text := coalesce(
    nullif(btrim(p_rml_sha256), ''),
    case when v_rml is not null then encode(pg_catalog.sha256(convert_to(v_rml, 'UTF8')), 'hex') else null end
  );
  v_schema jsonb := coalesce(p_field_schema, '[]'::jsonb);
begin
  if private.active_role() not in ('int_compliance', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if v_code = '' or length(v_code) > 32 then
    raise exception 'invalid_template_code: code must be 1..32 characters' using errcode = '22023';
  end if;
  if v_name = '' or length(v_name) > 100 then
    raise exception 'invalid_template_name: name must be 1..100 characters' using errcode = '22023';
  end if;
  if jsonb_typeof(v_schema) <> 'array' then
    raise exception 'invalid_field_schema: field_schema must be a JSON array' using errcode = '22023';
  end if;

  select * into v_existing from core.certificate_template where code = v_code;

  if not found then
    perform private.set_change_context('Create certificate template ' || v_code, null);
    insert into core.certificate_template (
      code, name, version, cert_code, flag_code, validity_type, document_outcome_code,
      category, internal_category, status, rml_content, rml_sha256, field_schema,
      description, is_active, created_by, updated_by
    ) values (
      v_code,
      v_name,
      v_version,
      nullif(upper(btrim(p_cert_code)), ''),
      nullif(upper(btrim(p_flag_code)), ''),
      nullif(upper(btrim(p_validity_type)), ''),
      nullif(upper(btrim(p_document_outcome_code)), ''),
      nullif(upper(btrim(p_category)), ''),
      nullif(upper(btrim(p_internal_category)), ''),
      'draft',
      v_rml,
      v_sha,
      v_schema,
      nullif(btrim(p_description), ''),
      true,
      private.uid(),
      private.uid()
    );
  else
    if v_existing.status <> 'draft' then
      raise exception 'template_immutable: published or retired templates cannot be edited directly; clone a new revision instead'
        using errcode = '22023';
    end if;
    if p_expected_row_version is not null and v_existing.row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;

    perform private.set_change_context('Update certificate template draft ' || v_code, null);
    update core.certificate_template
       set name = v_name,
           version = v_version,
           cert_code = nullif(upper(btrim(p_cert_code)), ''),
           flag_code = nullif(upper(btrim(p_flag_code)), ''),
           validity_type = nullif(upper(btrim(p_validity_type)), ''),
           document_outcome_code = nullif(upper(btrim(p_document_outcome_code)), ''),
           category = coalesce(nullif(upper(btrim(p_category)), ''), category),
           internal_category = coalesce(nullif(upper(btrim(p_internal_category)), ''), internal_category),
           description = nullif(btrim(p_description), ''),
           rml_content = coalesce(v_rml, rml_content),
           rml_sha256 = coalesce(v_sha, rml_sha256),
           field_schema = case when p_field_schema is not null then v_schema else field_schema end,
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where code = v_code;
  end if;

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION certificate_verify_public(
    p_utn text,
    p_imo_number text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_utn text := upper(btrim(coalesce(p_utn, '')));
  v_imo text := regexp_replace(coalesce(p_imo_number, ''), '[^0-9]', '', 'g');
  v_cert fleet.certificate;
  v_ship fleet.ship;
  v_flag core.flag;
  v_ct core.certificate_type;
  v_vt core.certificate_validity_type;
  v_cs core.certificate_status;
  v_superseded_utn text;
  v_endorsements jsonb;
begin
  if v_utn = '' or length(v_utn) > 64 then
    return jsonb_build_object('found', false);
  end if;

  select * into v_cert from fleet.certificate where utn = v_utn;
  if not found then
    return jsonb_build_object('found', false);
  end if;

  if v_cert.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_cert.ship_id;
  end if;

  if v_imo <> '' and (v_ship.imo_number is null or regexp_replace(v_ship.imo_number, '[^0-9]', '', 'g') <> v_imo) then
    return jsonb_build_object('found', false);
  end if;

  select * into v_flag from core.flag where code = coalesce(v_cert.flag_code_at_issuance, v_ship.flag_code);
  select * into v_ct from core.certificate_type where code = v_cert.cert_code;
  select * into v_vt from core.certificate_validity_type where code = v_cert.validity_type;
  select * into v_cs from core.certificate_status where code = v_cert.status;

  if v_cert.superseded_by_id is not null then
    select utn into v_superseded_utn from fleet.certificate where id = v_cert.superseded_by_id;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'kind', ce.endorsement_kind,
    'anniversaryIndex', ce.anniversary_index,
    'endorsedDate', ce.endorsed_date,
    'placeEndorsed', ce.place_endorsed
  ) order by ce.anniversary_index nulls last, ce.endorsed_date), '[]'::jsonb)
    into v_endorsements
    from fleet.certificate_endorsement ce
   where ce.certificate_id = v_cert.id;

  -- CE-6: Omit raw signerSubject; require IMO number match to disclose vessel particulars.
  if v_imo = '' then
    return jsonb_build_object(
      'found', true,
      'utn', v_cert.utn,
      'status', v_cert.status,
      'statusLabel', case
        when v_cert.superseded_by_id is not null then 'Superseded'
        when v_cert.status = 'V' and v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date then 'Expired'
        else coalesce(v_cs.name, v_cert.status)
      end,
      'isValid', (
        v_cert.status = 'V'
        and v_cert.is_active is true
        and v_cert.superseded_by_id is null
        and (v_cert.expiry_date is null or coalesce(v_cert.extended_date, v_cert.expiry_date) >= current_date)
      ),
      'certCode', v_cert.cert_code,
      'issuingSocietyCode', v_cert.issuing_society_code,
      'pdfSha256', v_cert.pdf_sha256,
      'signedAt', v_cert.signed_at,
      'signatureLevel', v_cert.signature_level,
      'supersededByUtn', v_superseded_utn,
      'detailsRestricted', true
    );
  end if;

  return jsonb_build_object(
    'found', true,
    'utn', v_cert.utn,
    'certificateNo', v_cert.certificate_no,
    'version', v_cert.version,
    'status', v_cert.status,
    'statusLabel', case
      when v_cert.superseded_by_id is not null then 'Superseded'
      when v_cert.status = 'V' and v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date then 'Expired'
      else coalesce(v_cs.name, v_cert.status)
    end,
    'isValid', (
      v_cert.status = 'V'
      and v_cert.is_active is true
      and v_cert.superseded_by_id is null
      and (v_cert.expiry_date is null or coalesce(v_cert.extended_date, v_cert.expiry_date) >= current_date)
    ),
    'certCode', v_cert.cert_code,
    'certTypeName', coalesce(v_ct.description, v_cert.cert_code),
    'validityType', v_cert.validity_type,
    'validityTypeName', coalesce(v_vt.name, v_cert.validity_type),
    'issuingSocietyCode', v_cert.issuing_society_code,
    'shipName', coalesce(v_cert.data_snapshot->'ship'->>'name', v_ship.name),
    'imoNumber', coalesce(v_cert.data_snapshot->'ship'->>'imoNumber', v_ship.imo_number),
    'flagCode', coalesce(v_cert.flag_code_at_issuance, v_ship.flag_code),
    'flagName', coalesce(v_flag.fullname, v_flag.name, v_cert.flag_code_at_issuance, v_ship.flag_code),
    'issueDate', v_cert.issue_date,
    'expiryDate', v_cert.expiry_date,
    'extendedDate', v_cert.extended_date,
    'placeOfIssue', v_cert.place_of_issue,
    'pdfSha256', v_cert.pdf_sha256,
    'signedAt', v_cert.signed_at,
    'signatureLevel', v_cert.signature_level,
    'supersededByUtn', v_superseded_utn,
    'endorsements', v_endorsements
  );
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_decide(
    p_assessment_id uuid,
    p_decision text,
    p_effective_date date,
    p_decision_basis text,
    p_expected_version integer,
    p_decision_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_prior_id uuid;
  v_dec_id uuid;
  v_open_blockers integer;
  v_new_status text;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  if p_decision not in ('issue_interim', 'withdraw_interim', 'final_entry', 'reject', 'defer') then
    raise exception 'invalid_admission_decision' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_decision_basis, '')), '') is null then
    raise exception 'decision_basis_required' using errcode = '22023';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  -- Enforce stage gates
  if p_decision = 'issue_interim' then
    if v_a.status <> 'scope_approved' then
      raise exception 'scope_must_be_approved_before_interim' using errcode = '22023';
    end if;
    select count(*)::int into v_open_blockers
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and blocks_stage = 'interim'
       and mandatory is true
       and status not in ('satisfied', 'waived');
    if v_open_blockers > 0 then
      raise exception 'interim_blockers_remaining: % mandatory interim requirement(s) not yet satisfied', v_open_blockers
        using errcode = '22023';
    end if;
    v_new_status := 'interim_issued';

  elsif p_decision = 'final_entry' then
    if v_a.status <> 'interim_issued' then
      raise exception 'interim_must_be_issued_before_final_entry' using errcode = '22023';
    end if;
    if v_a.status_source = 'owner' and v_a.entry_route not in ('readmission', 'flag_change_only') then
      raise exception 'cannot_finalize_on_owner_status_only: losing society Form L records required before final entry (PR1A A.1.3 / A.1.8)'
        using errcode = '22023';
    end if;
    select count(*)::int into v_open_blockers
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and blocks_stage in ('interim', 'full_term')
       and mandatory is true
       and status not in ('satisfied', 'waived');
    if v_open_blockers > 0 then
      raise exception 'full_term_blockers_remaining: % mandatory requirement(s) not yet satisfied', v_open_blockers
        using errcode = '22023';
    end if;
    if exists (
      select 1
        from survey.class_admission_requirement
       where assessment_id = p_assessment_id
         and mandatory is true
         and status = 'waived'
         and resolved_by = private.uid()
    ) then
      raise exception 'waiver_decider_sod_violation: final_entry decider cannot have waived a mandatory requirement on this assessment'
        using errcode = '42501';
    end if;
    v_new_status := 'final_entered';

  elsif p_decision = 'withdraw_interim' then
    if v_a.status <> 'interim_issued' then
      raise exception 'no_active_interim_to_withdraw' using errcode = '22023';
    end if;
    v_new_status := 'withdrawn';

  elsif p_decision = 'reject' then
    v_new_status := 'rejected';
  else
    v_new_status := v_a.status;
  end if;

  select id into v_prior_id
    from survey.class_admission_decision
   where assessment_id = p_assessment_id
   order by approved_at desc, id desc
   limit 1;

  perform private.set_change_context(p_decision_basis);

  insert into survey.class_admission_decision (
    assessment_id, decision, effective_date, decision_basis,
    decision_document_id, approved_by, prior_decision_id, created_by
  ) values (
    p_assessment_id, p_decision, coalesce(p_effective_date, current_date), btrim(p_decision_basis),
    p_decision_document_id, private.uid(), v_prior_id, private.uid()
  ) returning id into v_dec_id;

  update survey.class_admission_assessment
     set status = v_new_status,
         interim_issued_at = case when p_decision = 'issue_interim' then now() else interim_issued_at end,
         final_entry_at = case when p_decision = 'final_entry' then now() else final_entry_at end,
         updated_by = private.uid()
   where id = p_assessment_id;

  -- Controlled staged certificate issuance and fleet.ship class transition
  if p_decision = 'issue_interim' and v_a.entry_route <> 'flag_change_only' then
    insert into fleet.certificate (
      ship_id, status, issuing_society_code, cert_code, validity_type,
      category, internal_category, description, issue_date, expiry_date,
      flag_code_at_issuance, is_active, created_by
    ) values (
      v_ship.id, 'V', 'RINA', 'CL', 'I',
      'IC', 'CL',
      left('Interim Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      (coalesce(p_effective_date, current_date) + interval '5 months')::date,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    );
  elsif p_decision = 'final_entry' and v_a.entry_route <> 'flag_change_only' then
    update fleet.certificate
       set is_active = false,
           updated_by = private.uid()
     where ship_id = v_ship.id
       and cert_code = 'CL'
       and validity_type = 'I'
       and is_active is true;

    insert into fleet.certificate (
      ship_id, status, issuing_society_code, cert_code, validity_type,
      category, internal_category, description, issue_date, expiry_date,
      flag_code_at_issuance, is_active, created_by
    ) values (
      v_ship.id, 'V', 'RINA', 'CL', 'F',
      'IC', 'CL',
      left('Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      (coalesce(p_effective_date, current_date) + interval '5 years')::date,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    );

    update fleet.ship
       set classed_by = 'RINA',
           previous_society = coalesce(v_a.previous_society, previous_society),
           class_status = 'V',
           class_entry_date = coalesce(p_effective_date, current_date),
           flag_code = coalesce(v_a.proposed_flag_code, flag_code),
           updated_by = private.uid()
     where id = v_ship.id;
  elsif p_decision = 'withdraw_interim' and v_a.entry_route <> 'flag_change_only' then
    update fleet.certificate
       set status = 'W',
           is_active = false,
           updated_by = private.uid()
     where ship_id = v_ship.id
       and cert_code = 'CL'
       and validity_type = 'I'
       and is_active is true;

    update fleet.ship
       set class_status = 'W',
           updated_by = private.uid()
     where id = v_ship.id;
  end if;

  perform private.emit_event(
    'survey.class_admission.decided', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_decision_basis,
    jsonb_build_object('assessment_id', p_assessment_id, 'decision_id', v_dec_id, 'decision', p_decision, 'effective_date', coalesce(p_effective_date, current_date))
  );

  return v_dec_id;
end;
$$;

CREATE OR REPLACE FUNCTION external_admin_certificate_record_issuance(
    p_id uuid,
    p_admin_certificate_no text,
    p_admin_issue_date date,
    p_admin_expiry_date date DEFAULT NULL,
    p_admin_document_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.external_admin_certificate;
begin
  if v_role not in ('int_coordinator', 'int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.external_admin_certificate where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status not in ('pending_submission', 'submitted_to_admin') then
    raise exception 'invalid_state' using errcode = '22023';
  end if;

  if p_admin_document_id is not null then
    perform private.assert_clean_source_document(p_admin_document_id);
  end if;

  update fleet.external_admin_certificate
     set status = 'admin_issued',
         admin_response_at = now(),
         admin_certificate_no = p_admin_certificate_no,
         admin_issue_date = p_admin_issue_date,
         admin_expiry_date = p_admin_expiry_date,
         admin_document_id = p_admin_document_id,
         notes = coalesce(p_notes, notes),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'fleet.external_admin_certificate.issued', 'success', 'external_admin_certificate', p_id, null,
    format('Recorded Flag Administration %s certificate %s for flag %s', v_row.cert_code, p_admin_certificate_no, v_row.flag_code),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'cert_code', v_row.cert_code, 'admin_certificate_no', p_admin_certificate_no)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION external_admin_certificate_submit(
    p_id uuid,
    p_submission_reference text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.external_admin_certificate;
begin
  if v_role not in ('int_coordinator', 'int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.external_admin_certificate where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_submission' then
    raise exception 'invalid_state: only pending_submission records can be submitted' using errcode = '22023';
  end if;

  update fleet.external_admin_certificate
     set status = 'submitted_to_admin',
         submitted_at = now(),
         submitted_by = v_uid,
         submission_reference = p_submission_reference,
         notes = coalesce(p_notes, notes),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'fleet.external_admin_certificate.submitted', 'success', 'external_admin_certificate', p_id, null,
    format('Submitted %s survey recommendation to flag %s (ref %s)', v_row.cert_code, v_row.flag_code, p_submission_reference),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'cert_code', v_row.cert_code)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_case_authorization_approve(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.flag_case_authorization;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.flag_case_authorization where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update fleet.flag_case_authorization
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.case_authorization.approved', 'success', 'flag_case_authorization', p_id, null,
    format('Approved case-by-case flag authorization %s for ship %s', v_row.reference_no, v_row.ship_id),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'auth_scope', v_row.auth_scope)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_case_authorization_create(
    p_ship_id uuid,
    p_auth_scope text,
    p_reference_no text,
    p_cert_code text DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_plan_type_code text DEFAULT NULL,
    p_operation_code text DEFAULT NULL,
    p_effective_from timestamptz DEFAULT now(),
    p_effective_to timestamptz DEFAULT NULL,
    p_max_validity_months integer DEFAULT NULL,
    p_conditions_text text DEFAULT NULL,
    p_source_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_flag_code varchar(3);
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select flag_code into v_flag_code from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  insert into fleet.flag_case_authorization (
    flag_code, ship_id, auth_scope, cert_code, survey_catalog_id, plan_type_code,
    operation_code, reference_no, effective_period, max_validity_months,
    conditions_text, source_document_id, status, created_by, updated_by
  ) values (
    v_flag_code, p_ship_id, p_auth_scope, p_cert_code, p_survey_catalog_id, p_plan_type_code,
    p_operation_code, p_reference_no,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_max_validity_months, p_conditions_text, p_source_document_id, 'draft', v_uid, v_uid
  ) returning id into v_id;

  perform private.emit_event(
    'flag.case_authorization.created', 'success', 'flag_case_authorization', v_id, null,
    format('Created case-by-case %s flag authorization %s for ship %s', p_auth_scope, p_reference_no, p_ship_id),
    jsonb_build_object('ship_id', p_ship_id, 'flag_code', v_flag_code, 'auth_scope', p_auth_scope, 'reference_no', p_reference_no)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_case_authorization_submit(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.flag_case_authorization;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.flag_case_authorization where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update fleet.flag_case_authorization
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_cert_matrix_save_batch(
    p_instrument_id uuid,
    p_rows jsonb
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_cert_matrix_upsert(
      p_instrument_id,
      v_item->>'cert_code',
      coalesce(nullif(v_item->>'document_outcome_code', ''), 'CONVENTION_CERT'),
      coalesce(nullif(v_item->>'full_term_auth', ''), 'none'),
      coalesce(nullif(v_item->>'short_term_auth', ''), 'none'),
      coalesce(nullif(v_item->>'conditional_auth', ''), 'none'),
      coalesce(nullif(v_item->>'endorse_auth', ''), 'none'),
      coalesce(nullif(v_item->>'extend_auth', ''), 'none'),
      coalesce(nullif(v_item->>'exemption_auth', ''), 'none'),
      nullif(v_item->>'convention_code', ''),
      nullif(v_item->>'template_code', ''),
      nullif(v_item->>'max_validity_months', '')::integer,
      nullif(v_item->>'ship_type_iacs', ''),
      nullif(v_item->>'min_gt', '')::numeric,
      nullif(v_item->>'max_gt', '')::numeric,
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s certificate matrix rows for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'certificates', 'row_count', v_count)
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION flag_cert_matrix_upsert(
    p_instrument_id uuid,
    p_cert_code text,
    p_document_outcome_code text DEFAULT 'CONVENTION_CERT',
    p_full_term_auth text DEFAULT 'none',
    p_short_term_auth text DEFAULT 'none',
    p_conditional_auth text DEFAULT 'none',
    p_endorse_auth text DEFAULT 'none',
    p_extend_auth text DEFAULT 'none',
    p_exemption_auth text DEFAULT 'none',
    p_convention_code text DEFAULT NULL,
    p_template_code text DEFAULT NULL,
    p_max_validity_months integer DEFAULT NULL,
    p_ship_type_iacs text DEFAULT NULL,
    p_min_gt numeric DEFAULT NULL,
    p_max_gt numeric DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if exists (
    select 1 from core.certificate_type ct
     where ct.code = p_cert_code
       and ct.flag_code is not null
       and ct.flag_code <> v_inst.flag_code
  ) then
    raise exception 'invalid_flag_scope: certificate % belongs to another flag administration', p_cert_code using errcode = '22023';
  end if;

  if p_full_term_auth = 'none'
     and p_short_term_auth = 'none'
     and p_conditional_auth = 'none'
     and p_endorse_auth = 'none'
     and p_extend_auth = 'none'
     and p_exemption_auth = 'none'
  then
    delete from core.flag_cert_matrix
     where instrument_id = p_instrument_id
       and cert_code = p_cert_code;
    return null;
  end if;

  insert into core.flag_cert_matrix (
    instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
    full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
    template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
    created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_cert_code, p_convention_code, p_document_outcome_code,
    p_full_term_auth, p_short_term_auth, p_conditional_auth, p_endorse_auth, p_extend_auth, p_exemption_auth,
    p_template_code, p_max_validity_months, p_ship_type_iacs, p_min_gt, p_max_gt, p_notes,
    v_uid, v_uid
  )
  on conflict (instrument_id, cert_code) do update
    set convention_code = excluded.convention_code,
        document_outcome_code = excluded.document_outcome_code,
        full_term_auth = excluded.full_term_auth,
        short_term_auth = excluded.short_term_auth,
        conditional_auth = excluded.conditional_auth,
        endorse_auth = excluded.endorse_auth,
        extend_auth = excluded.extend_auth,
        exemption_auth = excluded.exemption_auth,
        template_code = excluded.template_code,
        max_validity_months = excluded.max_validity_months,
        ship_type_iacs = excluded.ship_type_iacs,
        min_gt = excluded.min_gt,
        max_gt = excluded.max_gt,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_convention_applicability_approve(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.flag_convention_applicability;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.flag_convention_applicability where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review convention applicability can be approved' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  if v_row.supersedes_id is not null then
    update core.flag_convention_applicability
       set status = 'superseded',
           updated_by = v_uid,
           updated_at = now()
     where id = v_row.supersedes_id
       and status = 'active';
  end if;

  update core.flag_convention_applicability
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.convention_applicability.approved', 'success', 'flag_convention_applicability', p_id, null,
    format('Approved convention applicability for %s / %s (%s)', v_row.flag_code, v_row.convention_code, v_row.party_status),
    jsonb_build_object('flag_code', v_row.flag_code, 'convention_code', v_row.convention_code, 'party_status', v_row.party_status)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_convention_applicability_create(
    p_flag_code text,
    p_convention_code text,
    p_party_status text,
    p_effective_from timestamptz DEFAULT now(),
    p_effective_to timestamptz DEFAULT NULL,
    p_entry_into_force_date date DEFAULT NULL,
    p_domestic_legislation_ref text DEFAULT NULL,
    p_notes text DEFAULT NULL,
    p_source_document_id uuid DEFAULT NULL,
    p_supersedes_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_id uuid;
  v_version integer := 1;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden: only compliance, manager, or sysadmin may manage convention applicability' using errcode = '42501';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  if p_supersedes_id is not null then
    select version_no + 1 into v_version from core.flag_convention_applicability where id = p_supersedes_id;
    v_version := coalesce(v_version, 1);
  end if;

  insert into core.flag_convention_applicability (
    flag_code, convention_code, party_status, entry_into_force_date,
    effective_period, domestic_legislation_ref, notes, source_document_id,
    status, version_no, supersedes_id, created_by, updated_by
  ) values (
    p_flag_code, p_convention_code, p_party_status, p_entry_into_force_date,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_domestic_legislation_ref, p_notes, p_source_document_id,
    'draft', v_version, p_supersedes_id, v_uid, v_uid
  ) returning id into v_id;

  perform private.emit_event(
    'flag.convention_applicability.created', 'success', 'flag_convention_applicability', v_id, null,
    format('Created convention applicability draft for %s / %s (%s)', p_flag_code, p_convention_code, p_party_status),
    jsonb_build_object('flag_code', p_flag_code, 'convention_code', p_convention_code, 'party_status', p_party_status)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_convention_applicability_submit(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.flag_convention_applicability;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.flag_convention_applicability where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state: only draft convention applicability can be submitted' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update core.flag_convention_applicability
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.convention_applicability.submitted', 'success', 'flag_convention_applicability', p_id, null,
    format('Submitted convention applicability for %s / %s', v_row.flag_code, v_row.convention_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'convention_code', v_row.convention_code)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_national_cert_add(
    p_instrument_id uuid,
    p_cert_code text,
    p_description text,
    p_endorsement_profile text DEFAULT 'none',
    p_document_outcome_code text DEFAULT 'NATIONAL_CERT',
    p_full_term_auth text DEFAULT 'none',
    p_short_term_auth text DEFAULT 'none',
    p_conditional_auth text DEFAULT 'none',
    p_endorse_auth text DEFAULT 'none',
    p_extend_auth text DEFAULT 'none',
    p_exemption_auth text DEFAULT 'none',
    p_max_validity_months integer DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_code text := upper(trim(coalesce(p_cert_code, '')));
  v_desc text := trim(coalesce(p_description, ''));
  v_existing_flag text;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: national items can only be added while instrument is draft' using errcode = '22023';
  end if;

  if length(v_code) = 0 or length(v_code) > 10 then
    raise exception 'invalid_cert_code: certificate code must be 1 to 10 characters' using errcode = '22023';
  end if;
  if length(v_desc) = 0 or length(v_desc) > 100 then
    raise exception 'invalid_description: description must be 1 to 100 characters' using errcode = '22023';
  end if;

  select flag_code into v_existing_flag from core.certificate_type where code = v_code;
  if found then
    if v_existing_flag is null or v_existing_flag <> v_inst.flag_code then
      raise exception 'certificate_code_in_use: certificate code % already exists outside flag %', v_code, v_inst.flag_code using errcode = '23505';
    end if;
  else
    insert into core.certificate_type (code, description, convention_code, flag_code, endorsement_profile)
    values (v_code, v_desc, null, v_inst.flag_code, coalesce(nullif(trim(p_endorsement_profile), ''), 'none'));
  end if;

  perform api.flag_cert_matrix_upsert(
    p_instrument_id,
    v_code,
    coalesce(nullif(trim(p_document_outcome_code), ''), 'NATIONAL_CERT'),
    coalesce(nullif(trim(p_full_term_auth), ''), 'none'),
    coalesce(nullif(trim(p_short_term_auth), ''), 'none'),
    coalesce(nullif(trim(p_conditional_auth), ''), 'none'),
    coalesce(nullif(trim(p_endorse_auth), ''), 'none'),
    coalesce(nullif(trim(p_extend_auth), ''), 'none'),
    coalesce(nullif(trim(p_exemption_auth), ''), 'none'),
    null,
    null,
    p_max_validity_months,
    null,
    null,
    null,
    nullif(trim(coalesce(p_notes, '')), '')
  );

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Added flag-specific national certificate %s (%s) for flag %s', v_code, v_desc, v_inst.flag_code),
    jsonb_build_object('flag_code', v_inst.flag_code, 'cert_code', v_code, 'description', v_desc)
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION flag_national_plan_add(
    p_instrument_id uuid,
    p_code text,
    p_name text,
    p_category text DEFAULT 'other',
    p_certificate_type_code text DEFAULT NULL,
    p_auth_level text DEFAULT 'full_approval',
    p_description text DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_code text := upper(trim(coalesce(p_code, '')));
  v_name text := trim(coalesce(p_name, ''));
  v_cert_code text := nullif(upper(trim(coalesce(p_certificate_type_code, ''))), '');
  v_cat text := coalesce(nullif(trim(p_category), ''), 'other');
  v_existing_flag text;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: national items can only be added while instrument is draft' using errcode = '22023';
  end if;

  if length(v_code) = 0 or length(v_code) > 40 then
    raise exception 'invalid_plan_code: plan code must be 1 to 40 characters' using errcode = '22023';
  end if;
  if length(v_name) = 0 or length(v_name) > 200 then
    raise exception 'invalid_plan_name: plan name must be 1 to 200 characters' using errcode = '22023';
  end if;
  if v_cert_code is not null then
    if not exists (
      select 1 from core.certificate_type ct
       where ct.code = v_cert_code
         and (ct.flag_code is null or ct.flag_code = v_inst.flag_code)
    ) then
      raise exception 'invalid_cert_code: certificate % is not available for flag %', v_cert_code, v_inst.flag_code using errcode = '22023';
    end if;
  end if;

  select flag_code into v_existing_flag from core.plan_approval_type where code = v_code;
  if found then
    if v_existing_flag is null or v_existing_flag <> v_inst.flag_code then
      raise exception 'plan_code_in_use: plan code % already exists outside flag %', v_code, v_inst.flag_code using errcode = '23505';
    end if;
  else
    insert into core.plan_approval_type (code, name, category, certificate_type_code, convention_code, flag_code, description)
    values (v_code, v_name, v_cat, v_cert_code, null, v_inst.flag_code, nullif(trim(coalesce(p_description, '')), ''));
  end if;

  perform api.flag_plan_matrix_upsert(
    p_instrument_id,
    v_code,
    coalesce(nullif(trim(p_auth_level), ''), 'none'),
    nullif(trim(coalesce(p_notes, '')), '')
  );

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Added flag-specific national plan %s (%s) for flag %s', v_code, v_name, v_inst.flag_code),
    jsonb_build_object('flag_code', v_inst.flag_code, 'plan_type_code', v_code, 'name', v_name)
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION flag_national_survey_add(
    p_instrument_id uuid,
    p_code text,
    p_name text,
    p_item_kind text DEFAULT 'survey',
    p_certificate_type_code text DEFAULT NULL,
    p_survey_audit_type_code text DEFAULT 'I',
    p_auth_level text DEFAULT 'full',
    p_description text DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_code text := upper(trim(coalesce(p_code, '')));
  v_name text := trim(coalesce(p_name, ''));
  v_cert_code text := nullif(upper(trim(coalesce(p_certificate_type_code, ''))), '');
  v_type_code text := nullif(trim(coalesce(p_survey_audit_type_code, '')), '');
  v_kind text := coalesce(nullif(trim(p_item_kind), ''), 'survey');
  v_catalog_id integer;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: national items can only be added while instrument is draft' using errcode = '22023';
  end if;

  if length(v_code) = 0 or length(v_code) > 20 then
    raise exception 'invalid_survey_code: survey code must be 1 to 20 characters' using errcode = '22023';
  end if;
  if length(v_name) = 0 or length(v_name) > 120 then
    raise exception 'invalid_survey_name: survey name must be 1 to 120 characters' using errcode = '22023';
  end if;
  if v_cert_code is not null then
    if not exists (
      select 1 from core.certificate_type ct
       where ct.code = v_cert_code
         and (ct.flag_code is null or ct.flag_code = v_inst.flag_code)
    ) then
      raise exception 'invalid_cert_code: certificate % is not available for flag %', v_cert_code, v_inst.flag_code using errcode = '22023';
    end if;
  end if;

  insert into core.survey_audit_catalog (
    code, name, description, item_kind, certificate_type_code, survey_audit_type_code,
    is_statutory, is_mandatory, is_periodical, flag_code
  ) values (
    v_code, v_name, nullif(trim(coalesce(p_description, '')), ''), v_kind,
    v_cert_code, coalesce(v_type_code, 'I'),
    true, false, true, v_inst.flag_code
  ) returning id into v_catalog_id;

  perform api.flag_survey_matrix_upsert(
    p_instrument_id,
    v_catalog_id,
    coalesce(nullif(trim(p_auth_level), ''), 'none'),
    nullif(trim(coalesce(p_notes, '')), '')
  );

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Added flag-specific national survey %s (%s) for flag %s', v_code, v_name, v_inst.flag_code),
    jsonb_build_object('flag_code', v_inst.flag_code, 'survey_catalog_id', v_catalog_id, 'code', v_code, 'name', v_name)
  );

  return v_catalog_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_plan_matrix_save_batch(
    p_instrument_id uuid,
    p_rows jsonb
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_plan_matrix_upsert(
      p_instrument_id,
      v_item->>'plan_type_code',
      coalesce(nullif(v_item->>'auth_level', ''), 'none'),
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s plan approval matrix rows for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'plans', 'row_count', v_count)
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION flag_plan_matrix_upsert(
    p_instrument_id uuid,
    p_plan_type_code text,
    p_auth_level text DEFAULT 'none',
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if exists (
    select 1 from core.plan_approval_type pt
     where pt.code = p_plan_type_code
       and pt.flag_code is not null
       and pt.flag_code <> v_inst.flag_code
  ) then
    raise exception 'invalid_flag_scope: plan approval type % belongs to another flag administration', p_plan_type_code using errcode = '22023';
  end if;

  if p_auth_level = 'none' then
    delete from core.flag_plan_matrix
     where instrument_id = p_instrument_id
       and plan_type_code = p_plan_type_code;
    return null;
  end if;

  insert into core.flag_plan_matrix (
    instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_plan_type_code, p_auth_level, p_notes, v_uid, v_uid
  )
  on conflict (instrument_id, plan_type_code) do update
    set auth_level = excluded.auth_level,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_survey_matrix_save_batch(
    p_instrument_id uuid,
    p_rows jsonb
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_survey_matrix_upsert(
      p_instrument_id,
      (v_item->>'survey_catalog_id')::integer,
      coalesce(nullif(v_item->>'auth_level', ''), 'none'),
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s survey matrix cells for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'surveys', 'row_count', v_count)
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION flag_survey_matrix_upsert(
    p_instrument_id uuid,
    p_survey_catalog_id integer,
    p_auth_level text DEFAULT 'none',
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if exists (
    select 1 from core.survey_audit_catalog sc
     where sc.id = p_survey_catalog_id
       and sc.flag_code is not null
       and sc.flag_code <> v_inst.flag_code
  ) then
    raise exception 'invalid_flag_scope: survey catalog item % belongs to another flag administration', p_survey_catalog_id using errcode = '22023';
  end if;

  if p_auth_level = 'none' then
    delete from core.flag_survey_matrix
     where instrument_id = p_instrument_id
       and survey_catalog_id = p_survey_catalog_id;
    return null;
  end if;

  insert into core.flag_survey_matrix (
    instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_survey_catalog_id, p_auth_level, p_notes, v_uid, v_uid
  )
  on conflict (instrument_id, survey_catalog_id) do update
    set auth_level = excluded.auth_level,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_record(
    p_job_id uuid,
    p_qualification_code text,
    p_trainee_user_id uuid,
    p_mentor_user_id uuid,
    p_activity_date date,
    p_role_performed text DEFAULT NULL,
    p_competency_rating text DEFAULT NULL,
    p_remarks text DEFAULT NULL,
    p_survey_line_id uuid DEFAULT NULL,
    p_sign_off boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_job survey.job;
  v_vessel_type text;
  v_id uuid;
  v_sign boolean := coalesce(p_sign_off, false);
begin
  perform private.assert_capability('qual.practical.record');

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;
  if p_role_performed is null or p_role_performed not in ('observed', 'assisted', 'led_under_supervision') then
    raise exception 'role_performed_required: must be observed, assisted, or led_under_supervision' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  -- S-2: Enforce job scope check
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', p_job_id, 'role', v_role)::text;
  end if;

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_trainee_user_id = p_mentor_user_id then
    raise exception 'cannot_mentor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_trainee_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'trainee_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from iam.app_user where id = p_mentor_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'mentor_not_found' using errcode = 'P0002';
  end if;

  -- S-2: Require trainee and mentor to be actual participants or attendees on the job
  if p_trainee_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_trainee_user_id)
     and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_trainee_user_id) then
    raise exception 'trainee_not_job_participant: trainee must be assigned or have recorded attendance on the job' using errcode = '22023';
  end if;

  if p_mentor_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_mentor_user_id)
     and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_mentor_user_id) then
    raise exception 'mentor_not_job_participant: mentor must be assigned or have recorded attendance on the job' using errcode = '22023';
  end if;

  -- S-2: Require mentor to hold an active qualification for the qualification code being trained
  if not exists (
    select 1
      from qual.staff_qualification sq
     where sq.user_id = p_mentor_user_id
       and sq.qualification_code = p_qualification_code
       and sq.status = 'active'
       and sq.revoked_at is null
       and sq.valid @> now()
  ) then
    raise exception 'mentor_not_qualified: mentor must hold an active qualification for %', p_qualification_code using errcode = '42501';
  end if;

  if v_sign then
    perform private.assert_capability('qual.practical.sign_off');
    if v_uid = p_trainee_user_id then
      raise exception 'cannot_sign_off_own_training' using errcode = '42501';
    end if;
    -- S-2: Restrict technical sign-off to the qualified mentor or technical manager/compliance (not HR/training)
    if v_uid <> p_mentor_user_id and v_role not in ('int_manager', 'int_compliance') then
      raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
    end if;
  end if;

  if v_job.ship_id is not null then
    select s.type_iacs into v_vessel_type from fleet.ship s where s.id = v_job.ship_id;
  end if;

  perform private.set_change_context('Practical training activity logged');

  insert into qual.practical_training_log (
    job_id, survey_line_id, qualification_code, trainee_user_id, mentor_user_id,
    activity_date, vessel_type_code, role_performed, competency_rating, remarks,
    signed_off_at, signed_off_by
  ) values (
    p_job_id,
    p_survey_line_id,
    p_qualification_code,
    p_trainee_user_id,
    p_mentor_user_id,
    coalesce(p_activity_date, current_date),
    v_vessel_type,
    p_role_performed,
    p_competency_rating,
    nullif(trim(coalesce(p_remarks, '')), ''),
    case when v_sign then now() else null end,
    case when v_sign then v_uid else null end
  ) returning id into v_id;

  perform private.emit_event(
    case when v_sign then 'qual.practical.signed_off' else 'qual.practical.logged' end,
    'success',
    'practical_training_log',
    v_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training logged'),
    jsonb_build_object(
      'job_id', p_job_id,
      'trainee_user_id', p_trainee_user_id,
      'mentor_user_id', p_mentor_user_id,
      'qualification_code', p_qualification_code,
      'signed_off', v_sign
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_sign_off(
    p_id uuid,
    p_competency_rating text DEFAULT NULL,
    p_remarks text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_row qual.practical_training_log;
  v_unit uuid;
begin
  perform private.assert_capability('qual.practical.sign_off');

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;

  select * into v_row from qual.practical_training_log where id = p_id for update;
  if not found then
    raise exception 'practical_training_log_not_found' using errcode = 'P0002';
  end if;

  if not private.can_read_job(v_row.job_id) then
    raise exception 'out_of_scope' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', v_row.job_id, 'role', v_role)::text;
  end if;

  if v_row.signed_off_at is not null then
    raise exception 'practical_training_already_signed' using errcode = '22023';
  end if;

  if v_uid = v_row.trainee_user_id then
    raise exception 'cannot_sign_off_own_training' using errcode = '42501';
  end if;

  if v_uid <> v_row.mentor_user_id and v_role not in ('int_manager', 'int_compliance') then
    raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
  end if;

  select coalesce(j.handling_unit_id, j.office_unit_id) into v_unit from survey.job j where j.id = v_row.job_id;

  perform private.set_change_context(coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'));

  update qual.practical_training_log
     set competency_rating = p_competency_rating,
         remarks = coalesce(nullif(trim(coalesce(p_remarks, '')), ''), v_row.remarks),
         signed_off_at = now(),
         signed_off_by = v_uid
   where id = p_id;

  perform private.emit_event(
    'qual.practical.signed_off', 'success', 'practical_training_log', p_id, v_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'),
    jsonb_build_object(
      'trainee_user_id', v_row.trainee_user_id,
      'qualification_code', v_row.qualification_code,
      'sign_off_basis', case when v_uid = v_row.mentor_user_id then 'technical_mentor' else 'administrative' end
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_approve(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review instruments can be approved' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  if v_row.supersedes_id is not null then
    update core.ro_delegation_instrument
       set status = 'superseded',
           updated_by = v_uid,
           updated_at = now()
     where id = v_row.supersedes_id
       and status = 'active';
  end if;

  update core.ro_delegation_instrument
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.approved', 'success', 'ro_delegation_instrument', p_id, null,
    format('Approved RO delegation instrument %s for flag %s', v_row.reference_no, v_row.flag_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_create(
    p_flag_code text,
    p_instrument_type text,
    p_reference_no text,
    p_title text,
    p_effective_from timestamptz DEFAULT now(),
    p_effective_to timestamptz DEFAULT NULL,
    p_signed_date date DEFAULT NULL,
    p_contact_name text DEFAULT NULL,
    p_contact_email text DEFAULT NULL,
    p_contact_phone text DEFAULT NULL,
    p_source_document_id uuid DEFAULT NULL,
    p_supersedes_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_id uuid;
  v_version integer := 1;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  if p_supersedes_id is not null then
    select version_no + 1 into v_version from core.ro_delegation_instrument where id = p_supersedes_id;
    v_version := coalesce(v_version, 1);
  end if;

  insert into core.ro_delegation_instrument (
    flag_code, instrument_type, reference_no, title, signed_date,
    effective_period, contact_name, contact_email, contact_phone,
    source_document_id, status, version_no, supersedes_id, created_by, updated_by
  ) values (
    p_flag_code, p_instrument_type, p_reference_no, p_title, p_signed_date,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_contact_name, p_contact_email, p_contact_phone,
    p_source_document_id, 'draft', v_version, p_supersedes_id, v_uid, v_uid
  ) returning id into v_id;

  -- If superseding an existing instrument, clone its 3 matrices into the new draft
  if p_supersedes_id is not null then
    insert into core.flag_cert_matrix (
      instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
      full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
      template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
      created_by, updated_by
    )
    select
      v_id, p_flag_code, cert_code, convention_code, document_outcome_code,
      full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
      template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
      v_uid, v_uid
    from core.flag_cert_matrix
    where instrument_id = p_supersedes_id;

    insert into core.flag_survey_matrix (
      instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
    )
    select
      v_id, p_flag_code, survey_catalog_id, auth_level, notes, v_uid, v_uid
    from core.flag_survey_matrix
    where instrument_id = p_supersedes_id;

    insert into core.flag_plan_matrix (
      instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
    )
    select
      v_id, p_flag_code, plan_type_code, auth_level, notes, v_uid, v_uid
    from core.flag_plan_matrix
    where instrument_id = p_supersedes_id;
  end if;

  perform private.emit_event(
    'flag.ro_instrument.created', 'success', 'ro_delegation_instrument', v_id, null,
    format('Created RO delegation instrument %s for flag %s', p_reference_no, p_flag_code),
    jsonb_build_object('flag_code', p_flag_code, 'reference_no', p_reference_no, 'instrument_type', p_instrument_type)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_submit(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state: only draft instruments can be submitted' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update core.ro_delegation_instrument
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.submitted', 'success', 'ro_delegation_instrument', p_id, null,
    format('Submitted RO delegation instrument %s for flag %s', v_row.reference_no, v_row.flag_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_suspend(
    p_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'suspension_reason_required' using errcode = '22023';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'active' then
    raise exception 'invalid_state: only active instruments can be suspended' using errcode = '22023';
  end if;

  update core.ro_delegation_instrument
     set status = 'suspended',
         suspension_reason = trim(p_reason),
         suspended_at = now(),
         suspended_by = v_uid,
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.suspended', 'success', 'ro_delegation_instrument', p_id, null,
    format('Suspended RO delegation instrument %s for flag %s: %s', v_row.reference_no, v_row.flag_code, trim(p_reason)),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no, 'reason', trim(p_reason))
  );

  return p_id;
end;
$$;

GRANT EXECUTE ON FUNCTION certificate_allocate_utn(p_certificate_id uuid, p_certificate_line_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION certificate_allocate_utn(p_certificate_id uuid, p_certificate_line_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_allocate_utn(p_certificate_id uuid, p_certificate_line_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION certificate_allocate_utn(p_certificate_id uuid, p_certificate_line_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_allocate_utn(p_certificate_id uuid, p_certificate_line_id uuid) TO int_surveyor;

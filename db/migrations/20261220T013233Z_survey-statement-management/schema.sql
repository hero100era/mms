-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

CREATE TABLE IF NOT EXISTS survey_statement (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    job_report_id uuid NOT NULL,
    statement_no varchar(40) NOT NULL,
    sequence_no integer NOT NULL,
    statement_kind text DEFAULT 'final_onboard' NOT NULL,
    status text DEFAULT 'issued' NOT NULL,
    class_status text DEFAULT 'maintained' NOT NULL,
    issued_place text,
    issued_at timestamptz DEFAULT now() NOT NULL,
    issued_by uuid NOT NULL,
    reason text NOT NULL,
    remarks text,
    master_name text,
    master_rank text,
    master_acknowledged_at timestamptz,
    master_acknowledged_by uuid,
    signed_document_id uuid,
    supersedes_statement_id uuid,
    superseded_at timestamptz,
    superseded_reason text,
    content_hash text NOT NULL,
    content_snapshot jsonb NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_statement_pk PRIMARY KEY (id),
    CONSTRAINT survey_statement_job_seq_uk UNIQUE (job_id, sequence_no),
    CONSTRAINT survey_statement_no_uk UNIQUE (statement_no),
    CONSTRAINT survey_statement_supersedes_fk FOREIGN KEY (supersedes_statement_id) REFERENCES survey_statement (id) ON DELETE RESTRICT,
    CONSTRAINT survey_statement_ack_ck CHECK ((status = 'acknowledged'::text) <= (master_acknowledged_at IS NOT NULL)),
    CONSTRAINT survey_statement_class_status_ck CHECK (class_status IN ('maintained'::text, 'maintained_with_conditions'::text, 'suspended'::text, 'withdrawn'::text, 'not_applicable'::text)),
    CONSTRAINT survey_statement_kind_ck CHECK (statement_kind IN ('final_onboard'::text, 'revised'::text)),
    CONSTRAINT survey_statement_seq_ck CHECK (sequence_no >= 1),
    CONSTRAINT survey_statement_status_ck CHECK (status IN ('issued'::text, 'acknowledged'::text, 'superseded'::text)),
    CONSTRAINT survey_statement_superseded_ck CHECK ((status = 'superseded'::text) = (superseded_at IS NOT NULL))
);

CREATE INDEX IF NOT EXISTS survey_statement_ack_by_ix ON survey_statement (master_acknowledged_by);

CREATE UNIQUE INDEX IF NOT EXISTS survey_statement_active_uk ON survey_statement (job_report_id) WHERE status IN ('issued'::text, 'acknowledged'::text);

CREATE INDEX IF NOT EXISTS survey_statement_issued_by_ix ON survey_statement (issued_by);

CREATE INDEX IF NOT EXISTS survey_statement_job_ix ON survey_statement (job_id, sequence_no DESC);

CREATE INDEX IF NOT EXISTS survey_statement_report_ix ON survey_statement (job_report_id, sequence_no DESC);

CREATE INDEX IF NOT EXISTS survey_statement_signed_doc_ix ON survey_statement (signed_document_id);

CREATE INDEX IF NOT EXISTS survey_statement_supersedes_ix ON survey_statement (supersedes_statement_id);

ALTER TABLE survey_statement ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_statement_staff_read ON survey_statement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

ALTER TABLE survey_statement
ADD CONSTRAINT survey_statement_ack_by_fk FOREIGN KEY (master_acknowledged_by) REFERENCES iam.app_user (id);

ALTER TABLE survey_statement
ADD CONSTRAINT survey_statement_issued_by_fk FOREIGN KEY (issued_by) REFERENCES iam.app_user (id);

ALTER TABLE survey_statement
ADD CONSTRAINT survey_statement_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT;

ALTER TABLE survey_statement
ADD CONSTRAINT survey_statement_report_fk FOREIGN KEY (job_report_id) REFERENCES job_report (id) ON DELETE RESTRICT;

ALTER TABLE survey_statement
ADD CONSTRAINT survey_statement_signed_doc_fk FOREIGN KEY (signed_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

CREATE OR REPLACE TRIGGER survey_statement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_statement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_statement_stamp
    BEFORE INSERT OR UPDATE ON survey_statement
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE job_report_event DROP CONSTRAINT job_report_event_type_ck;

ALTER TABLE survey.job_report_event
ADD CONSTRAINT job_report_event_type_ck CHECK (event_type IN ('created'::text, 'onboard_approved'::text, 'statement_acknowledged'::text, 'statement_revised'::text, 'certificate_superseded'::text, 'submitted'::text, 'countersigned'::text, 'countersign_returned'::text, 'review_approved'::text, 'revision_requested'::text, 'rejected'::text, 'released'::text, 'amendment_opened'::text, 'superseded'::text)) NOT VALID;

ALTER TABLE survey.job_report_event VALIDATE CONSTRAINT job_report_event_type_ck;

GRANT SELECT ON TABLE survey_statement TO int_auditor;

GRANT SELECT ON TABLE survey_statement TO int_compliance;

GRANT SELECT ON TABLE survey_statement TO int_coordinator;

GRANT SELECT ON TABLE survey_statement TO int_finance;

GRANT SELECT ON TABLE survey_statement TO int_hr;

GRANT SELECT ON TABLE survey_statement TO int_manager;

GRANT SELECT ON TABLE survey_statement TO int_surveyor;

GRANT SELECT ON TABLE survey_statement TO int_sysadmin;

GRANT SELECT ON TABLE survey_statement TO int_training;

GRANT SELECT ON TABLE survey_statement TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text) FROM int_surveyor;

DROP FUNCTION IF EXISTS job_report_onboard_approve(uuid, integer, text);

CREATE OR REPLACE FUNCTION job_report_onboard_approve(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_issued_place text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_master_name text DEFAULT NULL,
    p_master_rank text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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

CREATE OR REPLACE FUNCTION job_survey_statement_acknowledge(
    p_statement_id uuid,
    p_master_name text,
    p_master_rank text DEFAULT 'Master',
    p_signed_document_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_survey_statement_reissue(
    p_job_report_id uuid,
    p_reason text,
    p_issued_place text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_master_name text DEFAULT NULL,
    p_master_rank text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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

REVOKE EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_survey_statement_acknowledge(p_statement_id uuid, p_master_name text, p_master_rank text, p_signed_document_id uuid, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_survey_statement_reissue(p_job_report_id uuid, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION job_report_detail(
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

GRANT EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_onboard_approve(p_job_report_id uuid, p_expected_row_version integer, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_survey_statement_acknowledge(p_statement_id uuid, p_master_name text, p_master_rank text, p_signed_document_id uuid, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_survey_statement_acknowledge(p_statement_id uuid, p_master_name text, p_master_rank text, p_signed_document_id uuid, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_survey_statement_acknowledge(p_statement_id uuid, p_master_name text, p_master_rank text, p_signed_document_id uuid, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_survey_statement_acknowledge(p_statement_id uuid, p_master_name text, p_master_rank text, p_signed_document_id uuid, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_survey_statement_reissue(p_job_report_id uuid, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_survey_statement_reissue(p_job_report_id uuid, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_survey_statement_reissue(p_job_report_id uuid, p_reason text, p_issued_place text, p_class_status text, p_master_name text, p_master_rank text, p_remarks text) TO int_surveyor;

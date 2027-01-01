-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION pa_discipline_label(
    p_row_code text
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select r.label
    from qual.matrix_row r
   where r.section = 'plan_approval'
     and r.code = p_row_code
   limit 1;
$$;

REVOKE EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_training;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_discipline_label(p_row_code text) TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE VIEW pa_documents WITH (security_invoker=true) AS
 SELECT d.id,
    d.project_id,
    p.project_no,
    d.document_no,
    d.title,
    d.discipline_row_code,
    private.pa_discipline_label(d.discipline_row_code) AS discipline_label,
    d.plan_type_code,
    pat.name AS plan_type_name,
    d.plan_type_code IS NOT NULL AS is_statutory,
    d.purpose,
    d.primary_job_id,
    j.description AS primary_job_description,
    d.default_vessel_scope,
    d.alteration_basis_kind,
    d.alteration_basis_date,
    d.alteration_rules_edition,
    d.core_document_id,
    d.status,
    ( SELECT count(*)::integer AS count
           FROM pa.document_revision r
          WHERE r.document_id = d.id) AS revision_count,
    ( SELECT r.revision_label
           FROM pa.document_revision r
          WHERE r.document_id = d.id
          ORDER BY r.created_at DESC
         LIMIT 1) AS latest_revision_label,
    ( SELECT r.status
           FROM pa.document_revision r
          WHERE r.document_id = d.id
          ORDER BY r.created_at DESC
         LIMIT 1) AS latest_revision_status,
    d.created_at,
    d.created_by,
    d.updated_at,
    d.updated_by,
    d.row_version
   FROM pa.document d
     JOIN pa.project p ON p.id = d.project_id
     JOIN survey.job j ON j.id = d.primary_job_id
     LEFT JOIN core.plan_approval_type pat ON pat.code = d.plan_type_code;

CREATE OR REPLACE VIEW pa_project_jobs WITH (security_invoker=true) AS
 SELECT pj.job_id,
    pj.project_id,
    p.project_no,
    p.title AS project_title,
    pj.discipline_row_code,
    private.pa_discipline_label(pj.discipline_row_code) AS discipline_label,
    j.job_type,
    j.job_status,
    j.description,
    j.office_unit_id,
    j.handling_unit_id,
    j.lead_user_id,
    private.user_display_name(j.lead_user_id) AS lead_user_name,
    j.reviewer_user_id,
    private.user_display_name(j.reviewer_user_id) AS reviewer_user_name,
    j.created_at,
    j.updated_at,
    j.row_version
   FROM pa.project_job pj
     JOIN pa.project p ON p.id = pj.project_id
     JOIN survey.job j ON j.id = pj.job_id;

CREATE OR REPLACE VIEW pa_ship_approved_documents WITH (security_invoker=true) AS
 SELECT pv.ship_id,
    p.id AS project_id,
    p.project_no,
    p.project_kind,
    d.id AS document_id,
    d.document_no,
    d.title AS document_title,
    d.discipline_row_code,
    private.pa_discipline_label(d.discipline_row_code) AS discipline_label,
    d.plan_type_code,
    r.id AS revision_id,
    r.revision_label,
    r.core_version_id,
    li.id AS letter_item_id,
    l.id AS letter_id,
    l.letter_no,
    l.issued_at,
    l.pdf_document_id,
    l.pdf_version_id,
    li.determination,
    li.conditions_text,
    li.requires_survey_verification,
    li.verification_scope
   FROM pa.item_vessel iv
     JOIN pa.project_vessel pv ON pv.id = iv.project_vessel_id
     JOIN pa.letter_item li ON li.id = iv.letter_item_id
     JOIN pa.letter l ON l.id = li.letter_id
     JOIN pa.project p ON p.id = l.project_id
     JOIN pa.document d ON d.id = li.document_id
     JOIN pa.document_revision r ON r.id = li.revision_id
  WHERE l.status = 'issued'::text AND (li.determination = ANY (ARRAY['approved'::text, 'approved_with_comments'::text, 'examined_no_objection'::text]));

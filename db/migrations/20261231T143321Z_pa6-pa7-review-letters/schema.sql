-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION resolve_report_workflow_type(
    p_job_id uuid
)
RETURNS varchar
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_has_statutory boolean := false;
  v_has_periodical boolean := false;
  v_line_count integer := 0;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.report_workflow_type_code is not null then
    return v_job.report_workflow_type_code;
  end if;

  if v_job.job_type = 'audit' then
    return 'audit';
  elsif v_job.job_type = 'newbuilding' then
    return 'newbuilding_progress';
  elsif v_job.job_type = 'mc_testing' then
    return 'mc_testing';
  elsif v_job.job_type in ('manual_support', 'pac') then
    return null;
  end if;

  select
    count(*)::int,
    coalesce(bool_or(coalesce(sac.is_statutory, false)), false),
    coalesce(bool_or(coalesce(sac.is_periodical, false)), false)
  into v_line_count, v_has_statutory, v_has_periodical
  from survey.survey_line sl
  left join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
  where sl.job_id = p_job_id;

  if v_has_statutory then
    return 'statutory';
  elsif v_has_periodical or v_line_count > 0 then
    return 'class_periodical';
  else
    return 'occasional_damage';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION user_has_active_qualification(
    p_user_id uuid,
    p_action_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.staff_matrix_entry sme
      join qual.matrix_row r on r.code = sme.row_code
     where sme.user_id = p_user_id
       and sme.revoked_at is null
       and sme.status = 'active'
       and sme.valid @> now()
       and (
         (p_action_code = 'survey.report.release'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'survey.report.countersign'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level = 'L')
         or (p_action_code = 'audit_trail.report.release'
           and (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC'))
           and sme.level in ('Q', 'L'))
         or (p_action_code in ('mts.report.technical_review', 'mts.condition_of_class.approve')
           and (
             ((r.section = 'plan_approval' or r.code like 'PA_%') and sme.level in ('Q', 'L'))
             or (r.section in ('class', 'class_module', 'statutory') and sme.level = 'L')
           ))
       )
  );
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE report_workflow_type DROP CONSTRAINT report_workflow_type_job_type_ck;

ALTER TABLE core.report_workflow_type
ADD CONSTRAINT report_workflow_type_job_type_ck CHECK (job_type IN ('survey'::text, 'audit'::text, 'mc_testing'::text, 'newbuilding'::text)) NOT VALID;

ALTER TABLE core.report_workflow_type VALIDATE CONSTRAINT report_workflow_type_job_type_ck;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER POLICY job_staff_read ON job USING ((office_unit_id = ANY (private.my_handling_offices())) OR ((handling_unit_id IS NOT NULL) AND (handling_unit_id = ANY (private.my_handling_offices()))) OR ((job_type = 'pac') AND (handling_unit_id IS NOT NULL) AND (handling_unit_id = ANY (private.my_units()))));

-- ===== schema: pa  (pgschema 1.14.1) =====

set local search_path = pa;

CREATE SEQUENCE IF NOT EXISTS letter_no_seq;

CREATE TABLE IF NOT EXISTS comment (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    document_id uuid NOT NULL,
    revision_id uuid NOT NULL,
    job_id uuid,
    comment_no integer NOT NULL,
    severity text NOT NULL,
    rule_reference text,
    title text NOT NULL,
    body text NOT NULL,
    status text DEFAULT 'open' NOT NULL,
    raised_by uuid NOT NULL,
    raised_at timestamptz DEFAULT now() NOT NULL,
    closed_by uuid,
    closed_at timestamptz,
    closure_note text,
    resolved_in_revision_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT comment_pkey PRIMARY KEY (id),
    CONSTRAINT comment_doc_no_uk UNIQUE (document_id, comment_no),
    CONSTRAINT comment_no_ck CHECK (comment_no >= 1),
    CONSTRAINT comment_severity_ck CHECK (severity IN ('non_conformity'::text, 'observation'::text, 'for_information'::text, 'survey_attention'::text)),
    CONSTRAINT comment_status_ck CHECK (status IN ('open'::text, 'responded'::text, 'closed'::text, 'carried_to_survey'::text, 'withdrawn'::text))
);

CREATE INDEX IF NOT EXISTS comment_document_ix ON comment (document_id);

CREATE INDEX IF NOT EXISTS comment_project_ix ON comment (project_id);

CREATE INDEX IF NOT EXISTS comment_revision_ix ON comment (revision_id);

CREATE INDEX IF NOT EXISTS comment_status_ix ON comment (project_id, status);

ALTER TABLE comment ENABLE ROW LEVEL SECURITY;

CREATE POLICY comment_select ON comment FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE TABLE IF NOT EXISTS comment_response (
    id uuid DEFAULT uuidv7(),
    comment_id uuid NOT NULL,
    responder_org_id uuid,
    body text NOT NULL,
    proposed_revision_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT comment_response_pkey PRIMARY KEY (id),
    CONSTRAINT comment_response_comment_fk FOREIGN KEY (comment_id) REFERENCES comment (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS comment_response_comment_ix ON comment_response (comment_id);

ALTER TABLE comment_response ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS consultation (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    document_id uuid NOT NULL,
    revision_id uuid NOT NULL,
    requesting_job_id uuid NOT NULL,
    target_discipline_row_code text NOT NULL,
    assigned_user_id uuid,
    question text NOT NULL,
    status text DEFAULT 'requested' NOT NULL,
    response_text text,
    responded_by uuid,
    responded_at timestamptz,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT consultation_pkey PRIMARY KEY (id),
    CONSTRAINT consultation_status_ck CHECK (status IN ('requested'::text, 'in_progress'::text, 'completed'::text, 'cancelled'::text))
);

CREATE INDEX IF NOT EXISTS consultation_assigned_ix ON consultation (assigned_user_id) WHERE (assigned_user_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS consultation_project_ix ON consultation (project_id);

CREATE INDEX IF NOT EXISTS consultation_revision_ix ON consultation (revision_id);

ALTER TABLE consultation ENABLE ROW LEVEL SECURITY;

CREATE POLICY consultation_select ON consultation FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE TABLE IF NOT EXISTS letter (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    job_id uuid NOT NULL,
    letter_no text,
    letter_kind text DEFAULT 'approval' NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    title text NOT NULL,
    summary_notes text,
    prepared_by uuid NOT NULL,
    issued_by uuid,
    issued_at timestamptz,
    superseded_by_letter_id uuid,
    pdf_document_id uuid,
    pdf_version_id uuid,
    render_status text DEFAULT 'not_requested' NOT NULL,
    render_error text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT letter_pkey PRIMARY KEY (id),
    CONSTRAINT letter_no_uk UNIQUE (letter_no),
    CONSTRAINT letter_superseded_fk FOREIGN KEY (superseded_by_letter_id) REFERENCES letter (id),
    CONSTRAINT letter_issued_consistency_ck CHECK (status = 'draft'::text AND letter_no IS NULL AND issued_by IS NULL AND issued_at IS NULL OR status <> 'draft'::text AND letter_no IS NOT NULL AND issued_by IS NOT NULL AND issued_at IS NOT NULL),
    CONSTRAINT letter_kind_ck CHECK (letter_kind IN ('approval'::text, 'comment_sheet'::text, 'rejection'::text, 'superseding_approval'::text)),
    CONSTRAINT letter_render_status_ck CHECK (render_status IN ('not_requested'::text, 'pending'::text, 'rendered'::text, 'failed'::text)),
    CONSTRAINT letter_status_ck CHECK (status IN ('draft'::text, 'issued'::text, 'superseded'::text, 'voided'::text))
);

CREATE INDEX IF NOT EXISTS letter_job_ix ON letter (job_id);

CREATE INDEX IF NOT EXISTS letter_project_ix ON letter (project_id);

CREATE INDEX IF NOT EXISTS letter_status_ix ON letter (project_id, status);

ALTER TABLE letter ENABLE ROW LEVEL SECURITY;

CREATE POLICY letter_select ON letter FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id) AND ((private.active_role() <> 'ext_user') OR (status = ANY (ARRAY['issued', 'superseded']))));

CREATE TABLE IF NOT EXISTS letter_item (
    id uuid DEFAULT uuidv7(),
    letter_id uuid NOT NULL,
    document_id uuid NOT NULL,
    revision_id uuid NOT NULL,
    determination text NOT NULL,
    conditions_text text,
    requires_survey_verification boolean DEFAULT false NOT NULL,
    verification_scope text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT letter_item_pkey PRIMARY KEY (id),
    CONSTRAINT letter_item_rev_uk UNIQUE (letter_id, revision_id),
    CONSTRAINT letter_item_letter_fk FOREIGN KEY (letter_id) REFERENCES letter (id) ON DELETE CASCADE,
    CONSTRAINT letter_item_determination_ck CHECK (determination IN ('approved'::text, 'approved_with_comments'::text, 'examined_no_objection'::text, 'returned_for_resubmission'::text, 'rejected'::text, 'noted_for_information'::text))
);

CREATE INDEX IF NOT EXISTS letter_item_document_ix ON letter_item (document_id);

CREATE INDEX IF NOT EXISTS letter_item_letter_ix ON letter_item (letter_id);

CREATE INDEX IF NOT EXISTS letter_item_revision_ix ON letter_item (revision_id);

ALTER TABLE letter_item ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS item_vessel (
    letter_item_id uuid,
    project_vessel_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT item_vessel_pk PRIMARY KEY (letter_item_id, project_vessel_id),
    CONSTRAINT item_vessel_item_fk FOREIGN KEY (letter_item_id) REFERENCES letter_item (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS item_vessel_pv_ix ON item_vessel (project_vessel_id);

ALTER TABLE item_vessel ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION letter_child_draft_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_letter_id uuid;
  v_status text;
begin
  if tg_table_name = 'letter_item' then
    v_letter_id := coalesce(new.letter_id, old.letter_id);
  else
    select li.letter_id into v_letter_id
      from pa.letter_item li
     where li.id = coalesce(new.letter_item_id, old.letter_item_id);
  end if;

  select l.status into v_status
    from pa.letter l
   where l.id = v_letter_id;

  if v_status is distinct from 'draft' then
    raise exception 'pa_letter_immutable' using errcode = '42501';
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION letter_immutability_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE' then
    if old.status <> 'draft' then
      raise exception 'pa_letter_immutable' using errcode = '42501';
    end if;
    return old;
  end if;

  if old.status <> 'draft' then
    if new.project_id <> old.project_id
       or new.job_id <> old.job_id
       or new.letter_no is distinct from old.letter_no
       or new.letter_kind <> old.letter_kind
       or new.title <> old.title
       or new.summary_notes is distinct from old.summary_notes
       or new.prepared_by <> old.prepared_by
       or new.issued_by is distinct from old.issued_by
       or new.issued_at is distinct from old.issued_at then
      raise exception 'pa_letter_immutable' using errcode = '42501';
    end if;
    if new.status = 'draft' then
      raise exception 'pa_letter_immutable' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

ALTER TABLE comment
ADD CONSTRAINT comment_closed_by_fk FOREIGN KEY (closed_by) REFERENCES iam.app_user (id);

ALTER TABLE comment
ADD CONSTRAINT comment_document_fk FOREIGN KEY (document_id) REFERENCES document (id);

ALTER TABLE comment
ADD CONSTRAINT comment_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id);

ALTER TABLE comment
ADD CONSTRAINT comment_project_fk FOREIGN KEY (project_id) REFERENCES project (id);

ALTER TABLE comment
ADD CONSTRAINT comment_raised_by_fk FOREIGN KEY (raised_by) REFERENCES iam.app_user (id);

ALTER TABLE comment
ADD CONSTRAINT comment_resolved_rev_fk FOREIGN KEY (resolved_in_revision_id) REFERENCES document_revision (id);

ALTER TABLE comment
ADD CONSTRAINT comment_revision_fk FOREIGN KEY (revision_id) REFERENCES document_revision (id);

ALTER TABLE comment_response
ADD CONSTRAINT comment_response_org_fk FOREIGN KEY (responder_org_id) REFERENCES party.organization (id);

ALTER TABLE comment_response
ADD CONSTRAINT comment_response_rev_fk FOREIGN KEY (proposed_revision_id) REFERENCES document_revision (id);

ALTER TABLE consultation
ADD CONSTRAINT consultation_assigned_fk FOREIGN KEY (assigned_user_id) REFERENCES iam.app_user (id);

ALTER TABLE consultation
ADD CONSTRAINT consultation_discipline_fk FOREIGN KEY (target_discipline_row_code) REFERENCES qual.matrix_row (code);

ALTER TABLE consultation
ADD CONSTRAINT consultation_document_fk FOREIGN KEY (document_id) REFERENCES document (id);

ALTER TABLE consultation
ADD CONSTRAINT consultation_job_fk FOREIGN KEY (requesting_job_id) REFERENCES survey.job (id);

ALTER TABLE consultation
ADD CONSTRAINT consultation_project_fk FOREIGN KEY (project_id) REFERENCES project (id);

ALTER TABLE consultation
ADD CONSTRAINT consultation_responded_fk FOREIGN KEY (responded_by) REFERENCES iam.app_user (id);

ALTER TABLE consultation
ADD CONSTRAINT consultation_revision_fk FOREIGN KEY (revision_id) REFERENCES document_revision (id);

ALTER TABLE item_vessel
ADD CONSTRAINT item_vessel_pv_fk FOREIGN KEY (project_vessel_id) REFERENCES project_vessel (id);

ALTER TABLE letter
ADD CONSTRAINT letter_issued_by_fk FOREIGN KEY (issued_by) REFERENCES iam.app_user (id);

ALTER TABLE letter
ADD CONSTRAINT letter_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id);

ALTER TABLE letter
ADD CONSTRAINT letter_pdf_doc_fk FOREIGN KEY (pdf_document_id) REFERENCES core.document (id);

ALTER TABLE letter
ADD CONSTRAINT letter_pdf_ver_fk FOREIGN KEY (pdf_version_id) REFERENCES core.document_version (id);

ALTER TABLE letter
ADD CONSTRAINT letter_prepared_by_fk FOREIGN KEY (prepared_by) REFERENCES iam.app_user (id);

ALTER TABLE letter
ADD CONSTRAINT letter_project_fk FOREIGN KEY (project_id) REFERENCES project (id);

ALTER TABLE letter_item
ADD CONSTRAINT letter_item_document_fk FOREIGN KEY (document_id) REFERENCES document (id);

ALTER TABLE letter_item
ADD CONSTRAINT letter_item_revision_fk FOREIGN KEY (revision_id) REFERENCES document_revision (id);

CREATE POLICY comment_response_select ON comment_response FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (EXISTS ( SELECT 1 FROM comment c WHERE ((c.id = comment_response.comment_id) AND private.pa_can_read_project(c.project_id))));

CREATE POLICY item_vessel_select ON item_vessel FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (EXISTS ( SELECT 1 FROM (letter_item li JOIN letter l ON ((l.id = li.letter_id))) WHERE ((li.id = item_vessel.letter_item_id) AND private.pa_can_read_project(l.project_id) AND ((private.active_role() <> 'ext_user') OR (l.status = ANY (ARRAY['issued', 'superseded']))))));

CREATE POLICY letter_item_select ON letter_item FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (EXISTS ( SELECT 1 FROM letter l WHERE ((l.id = letter_item.letter_id) AND private.pa_can_read_project(l.project_id) AND ((private.active_role() <> 'ext_user') OR (l.status = ANY (ARRAY['issued', 'superseded']))))));

CREATE OR REPLACE TRIGGER comment_audit
    AFTER INSERT OR UPDATE OR DELETE ON comment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER comment_response_audit
    AFTER INSERT OR UPDATE OR DELETE ON comment_response
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER comment_stamp
    BEFORE INSERT OR UPDATE ON comment
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER consultation_audit
    AFTER INSERT OR UPDATE OR DELETE ON consultation
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER consultation_stamp
    BEFORE INSERT OR UPDATE ON consultation
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER item_vessel_audit
    AFTER INSERT OR UPDATE OR DELETE ON item_vessel
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER item_vessel_draft_guard
    BEFORE INSERT OR UPDATE OR DELETE ON item_vessel
    FOR EACH ROW
    EXECUTE FUNCTION letter_child_draft_guard();

CREATE OR REPLACE TRIGGER letter_audit
    AFTER INSERT OR UPDATE OR DELETE ON letter
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER letter_immutability_guard
    BEFORE UPDATE OR DELETE ON letter
    FOR EACH ROW
    EXECUTE FUNCTION letter_immutability_guard();

CREATE OR REPLACE TRIGGER letter_item_audit
    AFTER INSERT OR UPDATE OR DELETE ON letter_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER letter_item_draft_guard
    BEFORE INSERT OR UPDATE OR DELETE ON letter_item
    FOR EACH ROW
    EXECUTE FUNCTION letter_child_draft_guard();

CREATE OR REPLACE TRIGGER letter_item_stamp
    BEFORE INSERT OR UPDATE ON letter_item
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER letter_stamp
    BEFORE INSERT OR UPDATE ON letter
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

REVOKE EXECUTE ON FUNCTION letter_child_draft_guard() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION letter_immutability_guard() FROM PUBLIC;

GRANT SELECT ON TABLE comment TO ext_user;

GRANT SELECT ON TABLE comment TO int_auditor;

GRANT SELECT ON TABLE comment TO int_compliance;

GRANT SELECT ON TABLE comment TO int_coordinator;

GRANT SELECT ON TABLE comment TO int_finance;

GRANT SELECT ON TABLE comment TO int_hr;

GRANT SELECT ON TABLE comment TO int_manager;

GRANT SELECT ON TABLE comment TO int_surveyor;

GRANT SELECT ON TABLE comment TO int_sysadmin;

GRANT SELECT ON TABLE comment TO int_training;

GRANT SELECT ON TABLE comment TO int_viewer;

GRANT SELECT ON TABLE comment TO worker;

GRANT SELECT ON TABLE comment_response TO ext_user;

GRANT SELECT ON TABLE comment_response TO int_auditor;

GRANT SELECT ON TABLE comment_response TO int_compliance;

GRANT SELECT ON TABLE comment_response TO int_coordinator;

GRANT SELECT ON TABLE comment_response TO int_finance;

GRANT SELECT ON TABLE comment_response TO int_hr;

GRANT SELECT ON TABLE comment_response TO int_manager;

GRANT SELECT ON TABLE comment_response TO int_surveyor;

GRANT SELECT ON TABLE comment_response TO int_sysadmin;

GRANT SELECT ON TABLE comment_response TO int_training;

GRANT SELECT ON TABLE comment_response TO int_viewer;

GRANT SELECT ON TABLE comment_response TO worker;

GRANT SELECT ON TABLE consultation TO int_auditor;

GRANT SELECT ON TABLE consultation TO int_compliance;

GRANT SELECT ON TABLE consultation TO int_coordinator;

GRANT SELECT ON TABLE consultation TO int_finance;

GRANT SELECT ON TABLE consultation TO int_hr;

GRANT SELECT ON TABLE consultation TO int_manager;

GRANT SELECT ON TABLE consultation TO int_surveyor;

GRANT SELECT ON TABLE consultation TO int_sysadmin;

GRANT SELECT ON TABLE consultation TO int_training;

GRANT SELECT ON TABLE consultation TO int_viewer;

GRANT SELECT ON TABLE consultation TO worker;

GRANT SELECT ON TABLE item_vessel TO ext_user;

GRANT SELECT ON TABLE item_vessel TO int_auditor;

GRANT SELECT ON TABLE item_vessel TO int_compliance;

GRANT SELECT ON TABLE item_vessel TO int_coordinator;

GRANT SELECT ON TABLE item_vessel TO int_finance;

GRANT SELECT ON TABLE item_vessel TO int_hr;

GRANT SELECT ON TABLE item_vessel TO int_manager;

GRANT SELECT ON TABLE item_vessel TO int_surveyor;

GRANT SELECT ON TABLE item_vessel TO int_sysadmin;

GRANT SELECT ON TABLE item_vessel TO int_training;

GRANT SELECT ON TABLE item_vessel TO int_viewer;

GRANT SELECT ON TABLE item_vessel TO worker;

GRANT SELECT ON TABLE letter TO ext_user;

GRANT SELECT ON TABLE letter TO int_auditor;

GRANT SELECT ON TABLE letter TO int_compliance;

GRANT SELECT ON TABLE letter TO int_coordinator;

GRANT SELECT ON TABLE letter TO int_finance;

GRANT SELECT ON TABLE letter TO int_hr;

GRANT SELECT ON TABLE letter TO int_manager;

GRANT SELECT ON TABLE letter TO int_surveyor;

GRANT SELECT ON TABLE letter TO int_sysadmin;

GRANT SELECT ON TABLE letter TO int_training;

GRANT SELECT ON TABLE letter TO int_viewer;

GRANT SELECT ON TABLE letter TO worker;

GRANT SELECT ON TABLE letter_item TO ext_user;

GRANT SELECT ON TABLE letter_item TO int_auditor;

GRANT SELECT ON TABLE letter_item TO int_compliance;

GRANT SELECT ON TABLE letter_item TO int_coordinator;

GRANT SELECT ON TABLE letter_item TO int_finance;

GRANT SELECT ON TABLE letter_item TO int_hr;

GRANT SELECT ON TABLE letter_item TO int_manager;

GRANT SELECT ON TABLE letter_item TO int_surveyor;

GRANT SELECT ON TABLE letter_item TO int_sysadmin;

GRANT SELECT ON TABLE letter_item TO int_training;

GRANT SELECT ON TABLE letter_item TO int_viewer;

GRANT SELECT ON TABLE letter_item TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION pa_comment_close(
    p_comment_id uuid,
    p_status text,
    p_closure_note text,
    p_resolved_in_revision_id uuid DEFAULT NULL,
    p_expected_row_version integer DEFAULT 1,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_comment pa.comment;
  v_proj pa.project;
  v_new_ver int;
begin
  if p_status not in ('closed', 'carried_to_survey', 'withdrawn') then
    raise exception 'invalid_comment_status' using errcode = '22023';
  end if;
  if p_closure_note is null or btrim(p_closure_note) = '' then
    raise exception 'closure_note_required' using errcode = '22023';
  end if;

  select * into v_comment from pa.comment where id = p_comment_id for update;
  if not found then
    raise exception 'comment_not_found' using errcode = 'P0002';
  end if;

  if v_comment.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_comment.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.pa_assert_qualified_for_revision(private.uid(), v_comment.revision_id);

  if p_resolved_in_revision_id is not null then
    if not exists (
      select 1 from pa.document_revision r
       where r.id = p_resolved_in_revision_id
         and r.document_id = v_comment.document_id
    ) then
      raise exception 'revision_document_mismatch' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), btrim(p_closure_note)));

  update pa.comment
     set status = p_status,
         closed_by = private.uid(),
         closed_at = now(),
         closure_note = btrim(p_closure_note),
         resolved_in_revision_id = p_resolved_in_revision_id
   where id = v_comment.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.comment.closed',
    'success',
    'pa_comment',
    v_comment.id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), btrim(p_closure_note)),
    jsonb_build_object('status', p_status, 'project_id', v_proj.id)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_comment_create(
    p_revision_id uuid,
    p_severity text,
    p_title text,
    p_body text,
    p_rule_reference text DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rev pa.document_revision;
  v_doc pa.document;
  v_proj pa.project;
  v_next_no int;
  v_id uuid;
begin
  if p_severity not in ('non_conformity', 'observation', 'for_information', 'survey_attention') then
    raise exception 'invalid_comment_severity' using errcode = '22023';
  end if;
  if p_title is null or btrim(p_title) = '' then
    raise exception 'title_required' using errcode = '22023';
  end if;
  if p_body is null or btrim(p_body) = '' then
    raise exception 'body_required' using errcode = '22023';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  select * into v_doc from pa.document where id = v_rev.document_id for update;
  select * into v_proj from pa.project where id = v_doc.project_id;

  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if private.active_role() = 'ext_user' then
    raise exception 'internal_only' using errcode = '42501';
  end if;

  perform private.pa_assert_qualified_for_revision(private.uid(), p_revision_id);

  select coalesce(max(comment_no), 0) + 1 into v_next_no
    from pa.comment
   where document_id = v_doc.id;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA comment raised'));

  insert into pa.comment (
    project_id, document_id, revision_id, job_id,
    comment_no, severity, rule_reference, title, body, raised_by
  ) values (
    v_proj.id, v_doc.id, v_rev.id, coalesce(p_job_id, v_doc.primary_job_id),
    v_next_no, p_severity, nullif(btrim(p_rule_reference), ''),
    btrim(p_title), btrim(p_body), private.uid()
  )
  returning id into v_id;

  perform private.emit_event(
    'pa.comment.created',
    'success',
    'pa_comment',
    v_id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA comment raised'),
    jsonb_build_object(
      'project_id', v_proj.id,
      'document_id', v_doc.id,
      'revision_id', v_rev.id,
      'comment_no', v_next_no,
      'severity', p_severity
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_comment_respond(
    p_comment_id uuid,
    p_body text,
    p_proposed_revision_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_comment pa.comment;
  v_proj pa.project;
  v_org_id uuid;
  v_id uuid;
begin
  if p_body is null or btrim(p_body) = '' then
    raise exception 'body_required' using errcode = '22023';
  end if;

  select * into v_comment from pa.comment where id = p_comment_id for update;
  if not found then
    raise exception 'comment_not_found' using errcode = 'P0002';
  end if;

  if v_comment.status in ('closed', 'withdrawn') then
    raise exception 'comment_closed' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_comment.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if private.active_role() = 'ext_user' then
    perform private.pa_assert_project_submission_writable(v_proj.id);
    select pp.org_id into v_org_id
      from pa.project_party pp
     where pp.project_id = v_proj.id
       and pp.org_id = any (private.my_org_ids())
     limit 1;
    if v_org_id is null and v_proj.applicant_org_id = any (private.my_org_ids()) then
      v_org_id := v_proj.applicant_org_id;
    end if;
  end if;

  if p_proposed_revision_id is not null then
    if not exists (
      select 1 from pa.document_revision r
       where r.id = p_proposed_revision_id
         and r.document_id = v_comment.document_id
    ) then
      raise exception 'revision_document_mismatch' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA comment responded'));

  insert into pa.comment_response (
    comment_id, responder_org_id, body, proposed_revision_id, created_by
  ) values (
    v_comment.id, v_org_id, btrim(p_body), p_proposed_revision_id, private.uid()
  )
  returning id into v_id;

  if v_comment.status = 'open' then
    update pa.comment
       set status = 'responded'
     where id = v_comment.id;
  end if;

  perform private.emit_event(
    'pa.comment.responded',
    'success',
    'pa_comment',
    v_comment.id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA comment responded'),
    jsonb_build_object('response_id', v_id, 'project_id', v_proj.id)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_consultation_cancel(
    p_consultation_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cn pa.consultation;
  v_proj pa.project;
  v_new_ver int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_cn from pa.consultation where id = p_consultation_id for update;
  if not found then
    raise exception 'consultation_not_found' using errcode = 'P0002';
  end if;
  if v_cn.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_cn.status in ('completed', 'cancelled') then
    raise exception 'consultation_closed' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_cn.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.consultation
     set status = 'cancelled'
   where id = v_cn.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.consultation.cancelled',
    'success',
    'pa_consultation',
    v_cn.id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('project_id', v_proj.id)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_consultation_request(
    p_revision_id uuid,
    p_requesting_job_id uuid,
    p_target_discipline_row_code text,
    p_question text,
    p_assigned_user_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rev pa.document_revision;
  v_doc pa.document;
  v_proj pa.project;
  v_id uuid;
begin
  if p_question is null or btrim(p_question) = '' then
    raise exception 'question_required' using errcode = '22023';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  select * into v_doc from pa.document where id = v_rev.document_id;
  select * into v_proj from pa.project where id = v_doc.project_id;

  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if not exists (
    select 1 from pa.project_job pj
     where pj.job_id = p_requesting_job_id
       and pj.project_id = v_proj.id
  ) then
    raise exception 'job_project_mismatch' using errcode = '22023';
  end if;

  if not exists (
    select 1 from qual.matrix_row r
     where r.section = 'plan_approval'
       and r.code = p_target_discipline_row_code
       and r.active is true
  ) then
    raise exception 'invalid_discipline_row_code' using errcode = '22023';
  end if;

  if p_assigned_user_id is not null then
    if not private.pa_user_qualified_for_project_discipline(p_assigned_user_id, v_proj.id, p_target_discipline_row_code) then
      raise exception 'assignee_not_qualified_for_discipline' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA consultation requested'));

  insert into pa.consultation (
    project_id, document_id, revision_id, requesting_job_id,
    target_discipline_row_code, assigned_user_id, question
  ) values (
    v_proj.id, v_doc.id, v_rev.id, p_requesting_job_id,
    p_target_discipline_row_code, p_assigned_user_id, btrim(p_question)
  )
  returning id into v_id;

  perform private.emit_event(
    'pa.consultation.requested',
    'success',
    'pa_consultation',
    v_id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA consultation requested'),
    jsonb_build_object(
      'project_id', v_proj.id,
      'target_discipline_row_code', p_target_discipline_row_code
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_consultation_respond(
    p_consultation_id uuid,
    p_response_text text,
    p_expected_row_version integer,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cn pa.consultation;
  v_proj pa.project;
  v_new_ver int;
begin
  if p_response_text is null or btrim(p_response_text) = '' then
    raise exception 'response_required' using errcode = '22023';
  end if;

  select * into v_cn from pa.consultation where id = p_consultation_id for update;
  if not found then
    raise exception 'consultation_not_found' using errcode = 'P0002';
  end if;
  if v_cn.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_cn.status in ('completed', 'cancelled') then
    raise exception 'consultation_closed' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_cn.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if not private.pa_user_qualified_for_project_discipline(private.uid(), v_proj.id, v_cn.target_discipline_row_code) then
    raise exception 'not_qualified_for_consultation_discipline' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA consultation responded'));

  update pa.consultation
     set status = 'completed',
         response_text = btrim(p_response_text),
         responded_by = private.uid(),
         responded_at = now()
   where id = v_cn.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.consultation.completed',
    'success',
    'pa_consultation',
    v_cn.id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA consultation responded'),
    jsonb_build_object('project_id', v_proj.id)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_letter_add_item(
    p_letter_id uuid,
    p_revision_id uuid,
    p_determination text,
    p_conditions_text text DEFAULT NULL,
    p_requires_survey_verification boolean DEFAULT false,
    p_verification_scope text DEFAULT NULL,
    p_project_vessel_ids uuid[] DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_letter pa.letter;
  v_rev pa.document_revision;
  v_doc pa.document;
  v_item_id uuid;
  v_pv_id uuid;
begin
  perform private.assert_not_break_glass('pa.letter.prepare');
  perform private.assert_authority('pa.letter.prepare');

  if p_determination not in (
    'approved', 'approved_with_comments', 'examined_no_objection',
    'returned_for_resubmission', 'rejected', 'noted_for_information'
  ) then
    raise exception 'invalid_determination' using errcode = '22023';
  end if;

  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;
  if v_letter.status <> 'draft' then
    raise exception 'pa_letter_immutable' using errcode = '42501';
  end if;
  if not private.pa_can_read_project(v_letter.project_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_rev from pa.document_revision where id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;
  select * into v_doc from pa.document where id = v_rev.document_id;
  if v_doc.project_id <> v_letter.project_id then
    raise exception 'revision_project_mismatch' using errcode = '22023';
  end if;

  perform private.pa_assert_qualified_for_revision(private.uid(), p_revision_id);
  perform private.set_change_context('PA letter item added');

  insert into pa.letter_item (
    letter_id, document_id, revision_id, determination,
    conditions_text, requires_survey_verification, verification_scope
  ) values (
    v_letter.id, v_doc.id, v_rev.id, p_determination,
    nullif(btrim(p_conditions_text), ''), coalesce(p_requires_survey_verification, false),
    nullif(btrim(p_verification_scope), '')
  )
  returning id into v_item_id;

  -- Scope item to explicitly provided project vessels, or inherit from revision_vessel / active project vessels
  if p_project_vessel_ids is not null and cardinality(p_project_vessel_ids) > 0 then
    foreach v_pv_id in array p_project_vessel_ids loop
      if not exists (
        select 1 from pa.project_vessel pv
         where pv.id = v_pv_id
           and pv.project_id = v_letter.project_id
      ) then
        raise exception 'vessel_not_in_project' using errcode = '22023';
      end if;
      insert into pa.item_vessel (letter_item_id, project_vessel_id, created_by)
      values (v_item_id, v_pv_id, private.uid())
      on conflict do nothing;
    end loop;
  else
    insert into pa.item_vessel (letter_item_id, project_vessel_id, created_by)
    select v_item_id, rv.project_vessel_id, private.uid()
      from pa.revision_vessel rv
     where rv.revision_id = v_rev.id
    on conflict do nothing;
  end if;

  return v_item_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_letter_create(
    p_project_id uuid,
    p_job_id uuid,
    p_title text,
    p_letter_kind text DEFAULT 'approval',
    p_summary_notes text DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_proj pa.project;
  v_pj pa.project_job;
  v_id uuid;
begin
  perform private.assert_not_break_glass('pa.letter.prepare');
  perform private.assert_authority('pa.letter.prepare');

  if p_title is null or btrim(p_title) = '' then
    raise exception 'title_required' using errcode = '22023';
  end if;
  if p_letter_kind not in ('approval', 'comment_sheet', 'rejection', 'superseding_approval') then
    raise exception 'invalid_letter_kind' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_pj from pa.project_job where job_id = p_job_id and project_id = p_project_id;
  if not found then
    raise exception 'job_project_mismatch' using errcode = '22023';
  end if;

  if not private.pa_user_qualified_for_project_discipline(private.uid(), v_proj.id, v_pj.discipline_row_code) then
    raise exception 'preparer_not_qualified' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA letter draft created'));

  insert into pa.letter (
    project_id, job_id, letter_kind, title, summary_notes, prepared_by
  ) values (
    v_proj.id, p_job_id, p_letter_kind, btrim(p_title),
    nullif(btrim(p_summary_notes), ''), private.uid()
  )
  returning id into v_id;

  perform private.emit_event(
    'pa.letter.created',
    'success',
    'pa_letter',
    v_id,
    v_proj.handling_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'PA letter draft created'),
    jsonb_build_object('project_id', v_proj.id, 'job_id', p_job_id, 'letter_kind', p_letter_kind)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_letter_issue(
    p_letter_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_letter pa.letter;
  v_proj pa.project;
  v_item record;
  v_item_count int;
  v_letter_no text;
  v_open_nc int;
begin
  -- Step 1: Validate inputs & non-break-glass
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  perform private.assert_not_break_glass('pa.letter.issue');

  -- Step 2: Lock letter & check optimistic concurrency
  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;
  if v_letter.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_letter.status <> 'draft' then
    raise exception 'pa_letter_already_issued' using errcode = '40001';
  end if;

  -- Step 3: Scope check
  select * into v_proj from pa.project where id = v_letter.project_id;
  if not private.pa_can_read_project(v_proj.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  -- Step 4: Dual-eye SoD check for formal approval letters
  if v_letter.letter_kind in ('approval', 'superseding_approval')
     and v_letter.prepared_by = private.uid() then
    raise exception 'pa_letter_sod_violation' using errcode = '42501';
  end if;

  -- Step 5: Must contain at least one item
  select count(*)::int into v_item_count from pa.letter_item where letter_id = v_letter.id;
  if v_item_count = 0 then
    raise exception 'pa_letter_empty' using errcode = '22023';
  end if;

  -- Step 6 & 7: Verify matrix qualification & no open non-conformities on approved items
  for v_item in
    select li.*
      from pa.letter_item li
     where li.letter_id = v_letter.id
  loop
    perform private.pa_assert_qualified_for_revision(private.uid(), v_item.revision_id);

    if v_item.determination in ('approved', 'examined_no_objection') then
      select count(*)::int into v_open_nc
        from pa.comment c
       where c.revision_id = v_item.revision_id
         and c.severity = 'non_conformity'
         and c.status in ('open', 'responded');
      if v_open_nc > 0 then
        raise exception 'pa_open_non_conformity_blocks_approval' using errcode = '40001';
      end if;
    end if;
  end loop;

  -- Step 8: Assign sequential letter number
  v_letter_no := 'PAL-' || to_char(now() at time zone 'UTC', 'YYYY') || '-' || lpad(nextval('pa.letter_no_seq')::text, 5, '0');

  perform private.set_change_context(btrim(p_reason));

  -- Step 9: Mark letter issued & request background PDF rendering
  update pa.letter
     set status = 'issued',
         letter_no = v_letter_no,
         issued_by = private.uid(),
         issued_at = now(),
         render_status = 'pending',
         render_error = null
   where id = v_letter.id;

  -- Step 10: Mark each included revision as disposed
  update pa.document_revision r
     set status = 'disposed'
   where r.id in (
     select li.revision_id
       from pa.letter_item li
      where li.letter_id = v_letter.id
   );

  -- Step 11: Enqueue background PDF render job in core.outbox
  insert into core.outbox (kind, payload, enqueued_by)
  values (
    'pa_letter_render',
    jsonb_build_object(
      'letter_id', v_letter.id,
      'letter_no', v_letter_no,
      'project_id', v_proj.id
    ),
    private.uid()
  );

  -- Step 12: Emit regulated audit event
  perform private.emit_event(
    'pa.letter.issued',
    'success',
    'pa_letter',
    v_letter.id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'project_id', v_proj.id,
      'job_id', v_letter.job_id,
      'letter_no', v_letter_no,
      'letter_kind', v_letter.letter_kind,
      'item_count', v_item_count
    )
  );

  return v_letter_no;
end;
$$;

CREATE OR REPLACE FUNCTION pa_letter_remove_item(
    p_letter_item_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_item pa.letter_item;
  v_letter pa.letter;
begin
  perform private.assert_not_break_glass('pa.letter.prepare');
  perform private.assert_authority('pa.letter.prepare');

  select * into v_item from pa.letter_item where id = p_letter_item_id;
  if not found then
    raise exception 'letter_item_not_found' using errcode = 'P0002';
  end if;

  select * into v_letter from pa.letter where id = v_item.letter_id for update;
  if v_letter.status <> 'draft' then
    raise exception 'pa_letter_immutable' using errcode = '42501';
  end if;
  if not private.pa_can_read_project(v_letter.project_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  perform private.set_change_context('PA letter item removed');
  delete from pa.letter_item where id = p_letter_item_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_letter_render_complete(
    p_letter_id uuid,
    p_pdf_document_id uuid DEFAULT NULL,
    p_pdf_version_id uuid DEFAULT NULL,
    p_error text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_letter pa.letter;
begin
  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(
    case when p_error is null then 'PA letter PDF rendered' else 'PA letter PDF render failed' end
  );

  if p_error is null then
    update pa.letter
       set pdf_document_id = p_pdf_document_id,
           pdf_version_id = p_pdf_version_id,
           render_status = 'rendered',
           render_error = null
     where id = v_letter.id;
  else
    update pa.letter
       set render_status = 'failed',
           render_error = left(p_error, 2000)
     where id = v_letter.id;
  end if;
end;
$$;

CREATE OR REPLACE VIEW pa_comment_responses WITH (security_invoker=true) AS
 SELECT cr.id,
    cr.comment_id,
    c.project_id,
    c.document_id,
    cr.responder_org_id,
    o.name AS responder_org_name,
    cr.body,
    cr.proposed_revision_id,
    cr.created_at,
    cr.created_by,
    private.user_display_name(cr.created_by) AS created_by_name
   FROM pa.comment_response cr
     JOIN pa.comment c ON c.id = cr.comment_id
     LEFT JOIN party.organization o ON o.id = cr.responder_org_id;

CREATE OR REPLACE VIEW pa_comments WITH (security_invoker=true) AS
 SELECT c.id,
    c.project_id,
    p.project_no,
    c.document_id,
    d.document_no,
    d.title AS document_title,
    c.revision_id,
    r.revision_label,
    c.job_id,
    c.comment_no,
    c.severity,
    c.rule_reference,
    c.title,
    c.body,
    c.status,
    c.raised_by,
    private.user_display_name(c.raised_by) AS raised_by_name,
    c.raised_at,
    c.closed_by,
    private.user_display_name(c.closed_by) AS closed_by_name,
    c.closed_at,
    c.closure_note,
    c.resolved_in_revision_id,
    c.created_at,
    c.updated_at,
    c.row_version
   FROM pa.comment c
     JOIN pa.project p ON p.id = c.project_id
     JOIN pa.document d ON d.id = c.document_id
     JOIN pa.document_revision r ON r.id = c.revision_id;

CREATE OR REPLACE VIEW pa_consultations WITH (security_invoker=true) AS
 SELECT cn.id,
    cn.project_id,
    p.project_no,
    cn.document_id,
    d.document_no,
    d.title AS document_title,
    cn.revision_id,
    r.revision_label,
    cn.requesting_job_id,
    cn.target_discipline_row_code,
    mr.label AS target_discipline_label,
    cn.assigned_user_id,
    private.user_display_name(cn.assigned_user_id) AS assigned_user_name,
    cn.question,
    cn.status,
    cn.response_text,
    cn.responded_by,
    private.user_display_name(cn.responded_by) AS responded_by_name,
    cn.responded_at,
    cn.created_at,
    cn.updated_at,
    cn.row_version
   FROM pa.consultation cn
     JOIN pa.project p ON p.id = cn.project_id
     JOIN pa.document d ON d.id = cn.document_id
     JOIN pa.document_revision r ON r.id = cn.revision_id
     LEFT JOIN qual.matrix_row mr ON mr.section = 'plan_approval'::text AND mr.code = cn.target_discipline_row_code;

CREATE OR REPLACE VIEW pa_letter_items WITH (security_invoker=true) AS
 SELECT li.id,
    li.letter_id,
    l.project_id,
    l.letter_no,
    l.status AS letter_status,
    li.document_id,
    d.document_no,
    d.title AS document_title,
    d.discipline_row_code,
    li.revision_id,
    r.revision_label,
    li.determination,
    li.conditions_text,
    li.requires_survey_verification,
    li.verification_scope,
    COALESCE(( SELECT array_agg(iv.project_vessel_id ORDER BY iv.project_vessel_id) AS array_agg
           FROM pa.item_vessel iv
          WHERE iv.letter_item_id = li.id), '{}'::uuid[]) AS project_vessel_ids,
    li.created_at,
    li.updated_at,
    li.row_version
   FROM pa.letter_item li
     JOIN pa.letter l ON l.id = li.letter_id
     JOIN pa.document d ON d.id = li.document_id
     JOIN pa.document_revision r ON r.id = li.revision_id;

CREATE OR REPLACE VIEW pa_letters WITH (security_invoker=true) AS
 SELECT l.id,
    l.project_id,
    p.project_no,
    p.title AS project_title,
    l.job_id,
    l.letter_no,
    l.letter_kind,
    l.status,
    l.title,
    l.summary_notes,
    l.prepared_by,
    private.user_display_name(l.prepared_by) AS prepared_by_name,
    l.issued_by,
    private.user_display_name(l.issued_by) AS issued_by_name,
    l.issued_at,
    l.superseded_by_letter_id,
    l.pdf_document_id,
    l.pdf_version_id,
    l.render_status,
    l.render_error,
    ( SELECT count(*)::integer AS count
           FROM pa.letter_item li
          WHERE li.letter_id = l.id) AS item_count,
    l.created_at,
    l.updated_at,
    l.row_version
   FROM pa.letter l
     JOIN pa.project p ON p.id = l.project_id;

REVOKE EXECUTE ON FUNCTION pa_comment_close(p_comment_id uuid, p_status text, p_closure_note text, p_resolved_in_revision_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_comment_respond(p_comment_id uuid, p_body text, p_proposed_revision_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_consultation_cancel(p_consultation_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_consultation_respond(p_consultation_id uuid, p_response_text text, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_letter_add_item(p_letter_id uuid, p_revision_id uuid, p_determination text, p_conditions_text text, p_requires_survey_verification boolean, p_verification_scope text, p_project_vessel_ids uuid[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_letter_issue(p_letter_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_letter_remove_item(p_letter_item_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_letter_render_complete(p_letter_id uuid, p_pdf_document_id uuid, p_pdf_version_id uuid, p_error text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION job_report_approve_and_release(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS jsonb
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

  v_auth_code := 'survey.job.review';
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
    v_auth_code := 'survey.job.review';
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

CREATE OR REPLACE FUNCTION job_start(
    p_job_id uuid,
    p_expected_row_version integer,
    p_reason text DEFAULT 'Job execution started'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_submit_for_review(
    p_job_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_staged_payload jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION my_qualifications()
RETURNS TABLE(qualification_code text, name text, action_codes text[], valid_from timestamptz, valid_until timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select sme.row_code || ':' || sme.col_code || ' (' || sme.level || ')',
         r.label || ' — ' || coalesce(c.group_label || ' ', '') || c.label,
         case
           when r.section in ('class', 'class_module', 'statutory') and sme.level = 'L' then array['survey.report.release', 'survey.report.countersign']
           when r.section in ('class', 'class_module', 'statutory') and sme.level = 'Q' then array['survey.report.release']
           when (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC')) and sme.level in ('Q', 'L') then array['audit_trail.report.release']
           else '{}'::text[]
         end,
         lower(sme.valid),
         upper(sme.valid)
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    left join qual.matrix_column c on c.section = r.section and c.code = sme.col_code
   where sme.user_id = private.uid()
     and sme.valid @> now()
     and sme.revoked_at is null
     and sme.status = 'active'
   order by r.section, r.sort_order, sme.col_code;
$$;

GRANT EXECUTE ON FUNCTION pa_comment_close(p_comment_id uuid, p_status text, p_closure_note text, p_resolved_in_revision_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_comment_close(p_comment_id uuid, p_status text, p_closure_note text, p_resolved_in_revision_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_comment_close(p_comment_id uuid, p_status text, p_closure_note text, p_resolved_in_revision_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_comment_respond(p_comment_id uuid, p_body text, p_proposed_revision_id uuid, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_comment_respond(p_comment_id uuid, p_body text, p_proposed_revision_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_comment_respond(p_comment_id uuid, p_body text, p_proposed_revision_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_comment_respond(p_comment_id uuid, p_body text, p_proposed_revision_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_consultation_cancel(p_consultation_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_consultation_cancel(p_consultation_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_consultation_cancel(p_consultation_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_consultation_respond(p_consultation_id uuid, p_response_text text, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_consultation_respond(p_consultation_id uuid, p_response_text text, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_letter_add_item(p_letter_id uuid, p_revision_id uuid, p_determination text, p_conditions_text text, p_requires_survey_verification boolean, p_verification_scope text, p_project_vessel_ids uuid[]) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_letter_add_item(p_letter_id uuid, p_revision_id uuid, p_determination text, p_conditions_text text, p_requires_survey_verification boolean, p_verification_scope text, p_project_vessel_ids uuid[]) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_letter_add_item(p_letter_id uuid, p_revision_id uuid, p_determination text, p_conditions_text text, p_requires_survey_verification boolean, p_verification_scope text, p_project_vessel_ids uuid[]) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_letter_issue(p_letter_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_letter_issue(p_letter_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_letter_remove_item(p_letter_item_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_letter_remove_item(p_letter_item_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_letter_remove_item(p_letter_item_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_letter_render_complete(p_letter_id uuid, p_pdf_document_id uuid, p_pdf_version_id uuid, p_error text) TO worker;

GRANT SELECT ON TABLE pa_comment_responses TO ext_user;

GRANT SELECT ON TABLE pa_comment_responses TO int_auditor;

GRANT SELECT ON TABLE pa_comment_responses TO int_compliance;

GRANT SELECT ON TABLE pa_comment_responses TO int_coordinator;

GRANT SELECT ON TABLE pa_comment_responses TO int_finance;

GRANT SELECT ON TABLE pa_comment_responses TO int_hr;

GRANT SELECT ON TABLE pa_comment_responses TO int_manager;

GRANT SELECT ON TABLE pa_comment_responses TO int_surveyor;

GRANT SELECT ON TABLE pa_comment_responses TO int_sysadmin;

GRANT SELECT ON TABLE pa_comment_responses TO int_training;

GRANT SELECT ON TABLE pa_comment_responses TO int_viewer;

GRANT SELECT ON TABLE pa_comments TO ext_user;

GRANT SELECT ON TABLE pa_comments TO int_auditor;

GRANT SELECT ON TABLE pa_comments TO int_compliance;

GRANT SELECT ON TABLE pa_comments TO int_coordinator;

GRANT SELECT ON TABLE pa_comments TO int_finance;

GRANT SELECT ON TABLE pa_comments TO int_hr;

GRANT SELECT ON TABLE pa_comments TO int_manager;

GRANT SELECT ON TABLE pa_comments TO int_surveyor;

GRANT SELECT ON TABLE pa_comments TO int_sysadmin;

GRANT SELECT ON TABLE pa_comments TO int_training;

GRANT SELECT ON TABLE pa_comments TO int_viewer;

GRANT SELECT ON TABLE pa_consultations TO int_auditor;

GRANT SELECT ON TABLE pa_consultations TO int_compliance;

GRANT SELECT ON TABLE pa_consultations TO int_coordinator;

GRANT SELECT ON TABLE pa_consultations TO int_finance;

GRANT SELECT ON TABLE pa_consultations TO int_hr;

GRANT SELECT ON TABLE pa_consultations TO int_manager;

GRANT SELECT ON TABLE pa_consultations TO int_surveyor;

GRANT SELECT ON TABLE pa_consultations TO int_sysadmin;

GRANT SELECT ON TABLE pa_consultations TO int_training;

GRANT SELECT ON TABLE pa_consultations TO int_viewer;

GRANT SELECT ON TABLE pa_letter_items TO ext_user;

GRANT SELECT ON TABLE pa_letter_items TO int_auditor;

GRANT SELECT ON TABLE pa_letter_items TO int_compliance;

GRANT SELECT ON TABLE pa_letter_items TO int_coordinator;

GRANT SELECT ON TABLE pa_letter_items TO int_finance;

GRANT SELECT ON TABLE pa_letter_items TO int_hr;

GRANT SELECT ON TABLE pa_letter_items TO int_manager;

GRANT SELECT ON TABLE pa_letter_items TO int_surveyor;

GRANT SELECT ON TABLE pa_letter_items TO int_sysadmin;

GRANT SELECT ON TABLE pa_letter_items TO int_training;

GRANT SELECT ON TABLE pa_letter_items TO int_viewer;

GRANT SELECT ON TABLE pa_letter_items TO worker;

GRANT SELECT ON TABLE pa_letters TO ext_user;

GRANT SELECT ON TABLE pa_letters TO int_auditor;

GRANT SELECT ON TABLE pa_letters TO int_compliance;

GRANT SELECT ON TABLE pa_letters TO int_coordinator;

GRANT SELECT ON TABLE pa_letters TO int_finance;

GRANT SELECT ON TABLE pa_letters TO int_hr;

GRANT SELECT ON TABLE pa_letters TO int_manager;

GRANT SELECT ON TABLE pa_letters TO int_surveyor;

GRANT SELECT ON TABLE pa_letters TO int_sysadmin;

GRANT SELECT ON TABLE pa_letters TO int_training;

GRANT SELECT ON TABLE pa_letters TO int_viewer;

GRANT SELECT ON TABLE pa_letters TO worker;

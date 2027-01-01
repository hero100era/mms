-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) FROM ext_user;

REVOKE EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_job_id uuid) FROM int_surveyor;

CREATE OR REPLACE FUNCTION assert_job_assignee_eligible(
    p_job_type text,
    p_user_id uuid,
    p_role_slot text,
    p_lead_grade integer DEFAULT NULL,
    p_job_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_grade integer;
  v_family text;
  v_has_surveyor_role boolean := false;
  v_has_auditor_role boolean := false;
  v_has_ops_role boolean := false;
  v_has_release_qual boolean := false;
  v_has_countersign_qual boolean := false;
begin
  if p_role_slot not in ('lead', 'reviewer') then
    raise exception 'invalid_role_slot' using errcode = '22023';
  end if;

  if not exists (
    select 1 from iam.app_user u
     where u.id = p_user_id
       and u.kind = 'internal'
       and u.status = 'active'
  ) then
    if p_role_slot = 'lead' then
      raise exception 'invalid_lead_user' using errcode = '22023';
    else
      raise exception 'invalid_reviewer_user' using errcode = '22023';
    end if;
  end if;

  select jt.grade, sp.job_family
    into v_grade, v_family
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
   where sp.user_id = p_user_id
     and sp.valid @> now()
   order by jt.grade desc
   limit 1;

  select
    coalesce(bool_or(ra.db_role = 'int_surveyor'), false),
    coalesce(bool_or(ra.db_role = 'int_auditor'), false),
    coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false)
    into v_has_surveyor_role, v_has_auditor_role, v_has_ops_role
    from iam.role_assignment ra
   where ra.user_id = p_user_id
     and ra.valid @> now()
     and ra.revoked_at is null;

  if p_role_slot = 'lead'
     and p_job_type in ('survey', 'newbuilding', 'audit')
     and private.user_has_overdue_monitoring(p_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;

  if p_job_type in ('survey', 'newbuilding') then
    if coalesce(v_family, '') <> 'survey' and not v_has_surveyor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;

    v_has_release_qual := private.user_has_active_qualification(p_user_id, 'survey.report.release');
    v_has_countersign_qual := private.user_has_active_qualification(p_user_id, 'survey.report.countersign');

    if p_role_slot = 'lead' then
      -- Grade-1 junior surveyors may lead under a qualified Grade >= 3 countersigning reviewer;
      -- Grade >= 2 leads must hold active survey.report.release (or countersign) qualification.
      if coalesce(v_grade, 2) >= 2 and not (v_has_release_qual or v_has_countersign_qual) then
        raise exception 'unqualified_lead' using errcode = '42501';
      end if;
    else
      if p_lead_grade is not null and p_lead_grade <= 1 then
        if coalesce(v_grade, 0) < 3 then
          raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
        end if;
        if not v_has_countersign_qual then
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
      else
        if not (v_has_countersign_qual or v_has_release_qual) then
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
      end if;
    end if;

  elsif p_job_type = 'audit' then
    if coalesce(v_family, '') <> 'audit' and not v_has_auditor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;
    if not private.user_has_active_qualification(p_user_id, 'audit_trail.report.release') then
      if p_role_slot = 'lead' then
        raise exception 'unqualified_lead' using errcode = '42501';
      else
        raise exception 'unqualified_reviewer' using errcode = '42501';
      end if;
    end if;

  elsif p_job_type = 'mc_testing' then
    if coalesce(v_family, '') not in ('survey', 'mts', 'plan') and not v_has_surveyor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;

  elsif p_job_type = 'manual_support' then
    -- ADR-0029 §2: no technical qualification required; internal operational staff only.
    if coalesce(v_family, '') not in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan')
       and not v_has_ops_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION pa_assert_document_writable(
    p_document_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc record;
begin
  select d.id, d.project_id, d.primary_discipline_id, d.status
    into v_doc
    from pa.document d
   where d.id = p_document_id;
  if not found then
    raise exception 'pa_document_not_found' using errcode = 'P0002';
  end if;
  if v_doc.status <> 'active' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  perform private.pa_assert_project_submission_writable(v_doc.project_id, v_doc.primary_discipline_id);
end;
$$;

DROP FUNCTION IF EXISTS pa_assert_project_submission_writable(uuid, uuid);

CREATE OR REPLACE FUNCTION pa_assert_project_submission_writable(
    p_project_id uuid,
    p_primary_discipline_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  select p.id, p.status, p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status <> 'open' then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.party_role in ('applicant', 'designer')
         and pp.org_id = any(private.my_writable_org_ids())
    ) then
      raise exception 'unauthorized' using errcode = '42501';
    end if;
    return;
  end if;

  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;

  -- Lead of primary PA discipline may also manage documents/submissions
  if p_primary_discipline_id is not null and exists (
    select 1 from pa.project_discipline pd
     where pd.id = p_primary_discipline_id
       and pd.lead_user_id = v_uid
  ) then
    return;
  end if;

  if v_role in ('int_surveyor', 'int_manager') and exists (
    select 1
      from pa.project_discipline pd
     where pd.project_id = p_project_id
       and pd.lead_user_id = v_uid
  ) then
    return;
  end if;

  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');
end;
$$;

CREATE OR REPLACE FUNCTION pa_can_read_project(
    p_project_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_uid uuid := private.uid();
  v_proj record;
begin
  if p_project_id is null then
    return false;
  end if;
  if private.is_worker() then
    return true;
  end if;
  if v_uid is null then
    return false;
  end if;
  if v_role in ('int_compliance', 'int_sysadmin') then
    return true;
  end if;

  if v_role = 'ext_user' then
    return exists (
      select 1
        from pa.project_party pp
       where pp.project_id = p_project_id
         and pp.org_id = any(private.my_org_ids())
    );
  end if;

  select p.office_unit_id, p.handling_unit_id
    into v_proj
    from pa.project p
   where p.id = p_project_id;
  if not found then
    return false;
  end if;

  if v_proj.handling_unit_id = any(private.my_units())
     or v_proj.office_unit_id = any(private.my_handling_offices()) then
    return true;
  end if;

  if exists (
    select 1
      from pa.project_discipline pd
     where pd.project_id = p_project_id
       and (
         pd.lead_user_id = v_uid
         or pd.reviewer_user_id = v_uid
         or exists (
           select 1
             from pa.project_discipline_member pm
            where pm.discipline_id = pd.id
              and pm.user_id = v_uid
         )
       )
  ) then
    return true;
  end if;

  return false;
end;
$$;

CREATE OR REPLACE FUNCTION resolve_job_handling_unit(
    p_job_type text,
    p_office_unit_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_unit_id uuid;
begin
  if p_job_type = 'manual_support' then
    select rr.handling_unit_id
      into v_unit_id
      from core.routing_rule rr
      join core.org_unit u on u.id = rr.handling_unit_id
     where rr.work_type = 'manual_support.job'
       and rr.valid @> now()
       and u.active is true
     order by u.code asc
     limit 1;
    return v_unit_id;
  end if;

  return null;
end;
$$;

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
  elsif v_job.job_type = 'manual_support' then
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

REVOKE EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_discipline_id uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_discipline_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_discipline_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_discipline_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_assert_project_submission_writable(p_project_id uuid, p_primary_discipline_id uuid) TO int_surveyor;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE job DROP CONSTRAINT job_type_ck;

ALTER TABLE survey.job
ADD CONSTRAINT job_type_ck CHECK (job_type IN ('survey'::text, 'audit'::text, 'mc_testing'::text, 'newbuilding'::text, 'manual_support'::text)) NOT VALID;

ALTER TABLE survey.job VALIDATE CONSTRAINT job_type_ck;

ALTER POLICY job_staff_read ON job USING ((office_unit_id = ANY (private.my_handling_offices())) OR ((handling_unit_id IS NOT NULL) AND (handling_unit_id = ANY (private.my_handling_offices()))));

-- ===== schema: pa  (pgschema 1.14.1) =====

set local search_path = pa;

GRANT EXECUTE ON FUNCTION project_job_validate() TO PUBLIC;

REVOKE SELECT ON TABLE project_job FROM ext_user;

REVOKE SELECT ON TABLE project_job FROM int_auditor;

REVOKE SELECT ON TABLE project_job FROM int_compliance;

REVOKE SELECT ON TABLE project_job FROM int_coordinator;

REVOKE SELECT ON TABLE project_job FROM int_finance;

REVOKE SELECT ON TABLE project_job FROM int_hr;

REVOKE SELECT ON TABLE project_job FROM int_manager;

REVOKE SELECT ON TABLE project_job FROM int_surveyor;

REVOKE SELECT ON TABLE project_job FROM int_sysadmin;

REVOKE SELECT ON TABLE project_job FROM int_training;

REVOKE SELECT ON TABLE project_job FROM int_viewer;

REVOKE SELECT ON TABLE project_job FROM worker;

DROP TRIGGER IF EXISTS project_job_audit ON project_job;

DROP TRIGGER IF EXISTS project_job_validate_trg ON project_job;

DROP FUNCTION IF EXISTS project_job_validate();

DROP TABLE IF EXISTS project_job CASCADE;

CREATE TABLE IF NOT EXISTS project_discipline (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    discipline_row_code text NOT NULL,
    description text,
    status text DEFAULT 'open' NOT NULL,
    lead_user_id uuid,
    reviewer_user_id uuid,
    closed_at timestamptz,
    closed_by uuid,
    close_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT project_discipline_pkey PRIMARY KEY (id),
    CONSTRAINT project_discipline_sod_ck CHECK (lead_user_id IS NULL OR reviewer_user_id IS NULL OR lead_user_id <> reviewer_user_id),
    CONSTRAINT project_discipline_status_ck CHECK (status IN ('open'::text, 'closed'::text))
);

CREATE INDEX IF NOT EXISTS project_discipline_lead_ix ON project_discipline (lead_user_id) WHERE (lead_user_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS project_discipline_project_ix ON project_discipline (project_id, discipline_row_code);

CREATE INDEX IF NOT EXISTS project_discipline_reviewer_ix ON project_discipline (reviewer_user_id) WHERE (reviewer_user_id IS NOT NULL);

ALTER TABLE project_discipline ENABLE ROW LEVEL SECURITY;

CREATE POLICY project_discipline_select ON project_discipline FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE TABLE IF NOT EXISTS project_discipline_member (
    discipline_id uuid,
    user_id uuid,
    member_role text DEFAULT 'participant' NOT NULL,
    added_at timestamptz DEFAULT now() NOT NULL,
    added_by uuid,
    CONSTRAINT project_discipline_member_pk PRIMARY KEY (discipline_id, user_id),
    CONSTRAINT project_discipline_member_disc_fk FOREIGN KEY (discipline_id) REFERENCES project_discipline (id) ON DELETE CASCADE,
    CONSTRAINT project_discipline_member_role_ck CHECK (member_role IN ('participant'::text, 'trainee'::text))
);

CREATE INDEX IF NOT EXISTS project_discipline_member_user_ix ON project_discipline_member (user_id);

ALTER TABLE project_discipline_member ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION project_discipline_validate()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not exists (
    select 1 from qual.matrix_row r
     where r.section = 'plan_approval'
       and r.code = new.discipline_row_code
       and r.active is true
  ) then
    raise exception 'discipline_not_plan_approval' using errcode = '22023';
  end if;
  return new;
end;
$$;

ALTER TABLE project_discipline
ADD CONSTRAINT project_discipline_closed_by_fk FOREIGN KEY (closed_by) REFERENCES iam.app_user (id);

ALTER TABLE project_discipline
ADD CONSTRAINT project_discipline_lead_fk FOREIGN KEY (lead_user_id) REFERENCES iam.app_user (id);

ALTER TABLE project_discipline
ADD CONSTRAINT project_discipline_project_fk FOREIGN KEY (project_id) REFERENCES project (id);

ALTER TABLE project_discipline
ADD CONSTRAINT project_discipline_reviewer_fk FOREIGN KEY (reviewer_user_id) REFERENCES iam.app_user (id);

ALTER TABLE project_discipline
ADD CONSTRAINT project_discipline_row_fk FOREIGN KEY (discipline_row_code) REFERENCES qual.matrix_row (code);

ALTER TABLE project_discipline_member
ADD CONSTRAINT project_discipline_member_added_by_fk FOREIGN KEY (added_by) REFERENCES iam.app_user (id);

ALTER TABLE project_discipline_member
ADD CONSTRAINT project_discipline_member_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

CREATE POLICY project_discipline_member_select ON project_discipline_member FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (EXISTS ( SELECT 1 FROM project_discipline pd WHERE ((pd.id = project_discipline_member.discipline_id) AND private.pa_can_read_project(pd.project_id))));

CREATE OR REPLACE TRIGGER project_discipline_audit
    AFTER INSERT OR UPDATE OR DELETE ON project_discipline
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER project_discipline_member_audit
    AFTER INSERT OR UPDATE OR DELETE ON project_discipline_member
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER project_discipline_stamp
    BEFORE INSERT OR UPDATE ON project_discipline
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER project_discipline_validate_trg
    BEFORE INSERT OR UPDATE ON project_discipline
    FOR EACH ROW
    EXECUTE FUNCTION project_discipline_validate();

REVOKE EXECUTE ON FUNCTION project_discipline_validate() FROM PUBLIC;

DROP VIEW IF EXISTS api.pa_comments, api.pa_consultations, api.pa_document_revisions, api.pa_documents, api.pa_letters, api.pa_project_jobs;

ALTER TABLE comment DROP COLUMN job_id;

ALTER TABLE comment
ADD COLUMN discipline_id uuid CONSTRAINT comment_discipline_fk REFERENCES project_discipline (id);

ALTER TABLE consultation DROP COLUMN requesting_job_id;

ALTER TABLE consultation
ADD COLUMN requesting_discipline_id uuid NOT NULL CONSTRAINT consultation_discipline_req_fk REFERENCES project_discipline (id);

ALTER TABLE document DROP COLUMN primary_job_id;

ALTER TABLE document
ADD COLUMN primary_discipline_id uuid NOT NULL CONSTRAINT document_primary_discipline_fk REFERENCES project_discipline (id);

DROP INDEX IF EXISTS document_primary_job_ix;



ALTER TABLE letter DROP COLUMN job_id;

ALTER TABLE letter
ADD COLUMN discipline_id uuid NOT NULL CONSTRAINT letter_discipline_fk REFERENCES project_discipline (id);

DROP INDEX IF EXISTS letter_job_ix;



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
       or new.discipline_id <> old.discipline_id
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

GRANT SELECT ON TABLE project_discipline TO ext_user;

GRANT SELECT ON TABLE project_discipline TO int_auditor;

GRANT SELECT ON TABLE project_discipline TO int_compliance;

GRANT SELECT ON TABLE project_discipline TO int_coordinator;

GRANT SELECT ON TABLE project_discipline TO int_finance;

GRANT SELECT ON TABLE project_discipline TO int_hr;

GRANT SELECT ON TABLE project_discipline TO int_manager;

GRANT SELECT ON TABLE project_discipline TO int_surveyor;

GRANT SELECT ON TABLE project_discipline TO int_sysadmin;

GRANT SELECT ON TABLE project_discipline TO int_training;

GRANT SELECT ON TABLE project_discipline TO int_viewer;

GRANT SELECT ON TABLE project_discipline TO worker;

GRANT SELECT ON TABLE project_discipline_member TO ext_user;

GRANT SELECT ON TABLE project_discipline_member TO int_auditor;

GRANT SELECT ON TABLE project_discipline_member TO int_compliance;

GRANT SELECT ON TABLE project_discipline_member TO int_coordinator;

GRANT SELECT ON TABLE project_discipline_member TO int_finance;

GRANT SELECT ON TABLE project_discipline_member TO int_hr;

GRANT SELECT ON TABLE project_discipline_member TO int_manager;

GRANT SELECT ON TABLE project_discipline_member TO int_surveyor;

GRANT SELECT ON TABLE project_discipline_member TO int_sysadmin;

GRANT SELECT ON TABLE project_discipline_member TO int_training;

GRANT SELECT ON TABLE project_discipline_member TO int_viewer;

GRANT SELECT ON TABLE project_discipline_member TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION pa_project_job_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_job_id uuid, p_reason text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_job_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) FROM ext_user;

REVOKE EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_job_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_job_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION pa_project_job_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION pa_project_job_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_reason text) FROM int_manager;












DROP FUNCTION IF EXISTS pa_project_job_create(uuid, text, text, text);

DROP VIEW IF EXISTS pa_project_jobs CASCADE;

CREATE OR REPLACE FUNCTION pa_assignable_staff(
    p_project_id uuid,
    p_discipline_row_code text
)
RETURNS TABLE(user_id uuid, display_name text, email text, unit_code text, job_title_code text, job_family text, can_lead boolean, can_review boolean, monitoring_status text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.pa_can_read_project(p_project_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  return query
  with active_pos as (
    select distinct on (sp.user_id)
      sp.user_id,
      sp.job_title_code,
      sp.job_family,
      u.code as unit_code
    from iam.staff_position sp
    join core.org_unit u on u.id = sp.unit_id
    where sp.valid @> now()
    order by sp.user_id, lower(sp.valid) desc
  )
  select
    au.id as user_id,
    au.display_name,
    au.email,
    ap.unit_code,
    ap.job_title_code,
    ap.job_family,
    (
      not private.user_has_overdue_monitoring(au.id)
      and private.pa_user_qualified_for_project_discipline(au.id, p_project_id, p_discipline_row_code)
    ) as can_lead,
    (
      not private.user_has_overdue_monitoring(au.id)
      and private.pa_user_qualified_for_project_discipline(au.id, p_project_id, p_discipline_row_code)
    ) as can_review,
    case when private.user_has_overdue_monitoring(au.id) then 'overdue' else 'current' end as monitoring_status
  from iam.app_user au
  join active_pos ap on ap.user_id = au.id
  where au.kind = 'internal'
    and au.status = 'active'
    and (
      private.pa_user_qualified_for_project_discipline(au.id, p_project_id, p_discipline_row_code)
      or ap.job_family in ('plan', 'management')
    )
  order by can_lead desc, au.display_name asc;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_discipline_assign(
    p_discipline_id uuid,
    p_lead_user_id uuid,
    p_reviewer_user_id uuid,
    p_member_ids uuid[] DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_disc pa.project_discipline%rowtype;
  v_proj pa.project%rowtype;
  v_uid uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval discipline team assigned');
begin
  select * into v_disc from pa.project_discipline where id = p_discipline_id for update;
  if not found then
    raise exception 'discipline_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_disc.project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = v_disc.project_id;
  if v_proj.status <> 'open' or v_disc.status <> 'open' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if p_expected_row_version is not null and v_disc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if p_lead_user_id is null or p_reviewer_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if p_lead_user_id = p_reviewer_user_id then
    raise exception 'lead_and_reviewer_must_differ' using errcode = '42501';
  end if;
  if not exists (select 1 from iam.app_user where id = p_lead_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_lead_user' using errcode = '22023';
  end if;
  if not exists (select 1 from iam.app_user where id = p_reviewer_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_reviewer_user' using errcode = '22023';
  end if;
  if p_member_ids is not null and p_reviewer_user_id = any(p_member_ids) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if private.user_has_overdue_monitoring(p_lead_user_id) or private.user_has_overdue_monitoring(p_reviewer_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;
  if not private.pa_user_qualified_for_project_discipline(p_lead_user_id, v_disc.project_id, v_disc.discipline_row_code) then
    raise exception 'unqualified_lead' using errcode = '42501';
  end if;
  if not private.pa_user_qualified_for_project_discipline(p_reviewer_user_id, v_disc.project_id, v_disc.discipline_row_code) then
    raise exception 'unqualified_reviewer' using errcode = '42501';
  end if;

  perform private.set_change_context(v_reason);

  update pa.project_discipline
     set lead_user_id = p_lead_user_id,
         reviewer_user_id = p_reviewer_user_id,
         row_version = row_version + 1
   where id = p_discipline_id;

  if p_member_ids is not null then
    delete from pa.project_discipline_member
     where discipline_id = p_discipline_id
       and not (user_id = any(p_member_ids));

    foreach v_uid in array p_member_ids loop
      if v_uid is not null and v_uid <> p_lead_user_id and v_uid <> p_reviewer_user_id then
        insert into pa.project_discipline_member (discipline_id, user_id, member_role, added_by)
        values (p_discipline_id, v_uid, 'participant', private.uid())
        on conflict (discipline_id, user_id) do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'pa.discipline.assigned',
    'success',
    'pa.project_discipline',
    p_discipline_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', v_disc.project_id,
      'discipline_row_code', v_disc.discipline_row_code,
      'lead_user_id', p_lead_user_id,
      'reviewer_user_id', p_reviewer_user_id
    )
  );

  return p_discipline_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_discipline_close(
    p_discipline_id uuid,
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
  v_disc pa.project_discipline%rowtype;
  v_proj pa.project%rowtype;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_disc from pa.project_discipline where id = p_discipline_id for update;
  if not found then
    raise exception 'discipline_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_disc.project_id, 'pa.project.manage');

  if v_disc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_disc.status <> 'open' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  if exists (
    select 1
      from pa.document d
      join pa.document_revision r on r.document_id = d.id
     where d.primary_discipline_id = p_discipline_id
       and d.status = 'active'
       and r.status in ('submitted', 'under_review')
  ) then
    raise exception 'pa_discipline_has_open_revisions' using errcode = '40001';
  end if;

  if exists (
    select 1
      from pa.letter l
     where l.discipline_id = p_discipline_id
       and l.status = 'draft'
  ) then
    raise exception 'pa_discipline_has_draft_letters' using errcode = '40001';
  end if;

  if exists (
    select 1
      from pa.comment c
     where c.discipline_id = p_discipline_id
       and c.severity = 'non_conformity'
       and c.status in ('open', 'responded')
  ) then
    raise exception 'pa_discipline_has_open_non_conformities' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_disc.project_id;
  perform private.set_change_context(btrim(p_reason));

  update pa.project_discipline
     set status = 'closed',
         closed_at = now(),
         closed_by = private.uid(),
         close_reason = btrim(p_reason),
         row_version = row_version + 1
   where id = p_discipline_id;

  perform private.emit_event(
    'pa.discipline.closed',
    'success',
    'pa.project_discipline',
    p_discipline_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'project_id', v_disc.project_id,
      'discipline_row_code', v_disc.discipline_row_code
    )
  );

  return p_discipline_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_discipline_create(
    p_project_id uuid,
    p_discipline_row_code text,
    p_description text DEFAULT NULL,
    p_lead_user_id uuid DEFAULT NULL,
    p_reviewer_user_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_proj pa.project%rowtype;
  v_disc_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval discipline created');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status <> 'open' then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  if p_discipline_row_code is null or not exists (
    select 1 from qual.matrix_row r
     where r.section = 'plan_approval'
       and r.code = p_discipline_row_code
       and r.active is true
  ) then
    raise exception 'discipline_not_plan_approval' using errcode = '22023';
  end if;

  if p_lead_user_id is not null and p_reviewer_user_id is not null and p_lead_user_id = p_reviewer_user_id then
    raise exception 'lead_and_reviewer_must_differ' using errcode = '42501';
  end if;

  if p_lead_user_id is not null then
    if not exists (select 1 from iam.app_user where id = p_lead_user_id and kind = 'internal' and status = 'active') then
      raise exception 'invalid_lead_user' using errcode = '22023';
    end if;
    if private.user_has_overdue_monitoring(p_lead_user_id) then
      raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
    end if;
    if not private.pa_user_qualified_for_project_discipline(p_lead_user_id, p_project_id, p_discipline_row_code) then
      raise exception 'unqualified_lead' using errcode = '42501';
    end if;
  end if;

  if p_reviewer_user_id is not null then
    if not exists (select 1 from iam.app_user where id = p_reviewer_user_id and kind = 'internal' and status = 'active') then
      raise exception 'invalid_reviewer_user' using errcode = '22023';
    end if;
    if private.user_has_overdue_monitoring(p_reviewer_user_id) then
      raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
    end if;
    if not private.pa_user_qualified_for_project_discipline(p_reviewer_user_id, p_project_id, p_discipline_row_code) then
      raise exception 'unqualified_reviewer' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.project_discipline (
    project_id, discipline_row_code, description, status,
    lead_user_id, reviewer_user_id
  )
  values (
    p_project_id,
    p_discipline_row_code,
    left(coalesce(nullif(btrim(p_description), ''), v_proj.project_no || ' — ' || p_discipline_row_code), 200),
    'open',
    p_lead_user_id,
    p_reviewer_user_id
  )
  returning id into v_disc_id;

  perform private.emit_event(
    'pa.discipline.created',
    'success',
    'pa.project_discipline',
    v_disc_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', p_project_id,
      'discipline_row_code', p_discipline_row_code,
      'lead_user_id', p_lead_user_id,
      'reviewer_user_id', p_reviewer_user_id
    )
  );

  return v_disc_id;
end;
$$;

CREATE OR REPLACE VIEW pa_project_discipline_members WITH (security_invoker=true) AS
 SELECT pm.discipline_id,
    pd.project_id,
    pm.user_id,
    private.user_display_name(pm.user_id) AS user_name,
    pm.member_role,
    pm.added_at
   FROM pa.project_discipline_member pm
     JOIN pa.project_discipline pd ON pd.id = pm.discipline_id;

CREATE OR REPLACE VIEW pa_project_disciplines WITH (security_invoker=true) AS
 SELECT pd.id,
    pd.project_id,
    p.project_no,
    p.title AS project_title,
    pd.discipline_row_code,
    private.pa_discipline_label(pd.discipline_row_code) AS discipline_label,
    pd.description,
    pd.status,
    p.office_unit_id,
    p.handling_unit_id,
    pd.lead_user_id,
    private.user_display_name(pd.lead_user_id) AS lead_user_name,
    pd.reviewer_user_id,
    private.user_display_name(pd.reviewer_user_id) AS reviewer_user_name,
    pd.closed_at,
    pd.closed_by,
    pd.close_reason,
    pd.created_at,
    pd.updated_at,
    pd.row_version
   FROM pa.project_discipline pd
     JOIN pa.project p ON p.id = pd.project_id;

REVOKE EXECUTE ON FUNCTION pa_assignable_staff(p_project_id uuid, p_discipline_row_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_discipline_assign(p_discipline_id uuid, p_lead_user_id uuid, p_reviewer_user_id uuid, p_member_ids uuid[], p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_discipline_close(p_discipline_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_discipline_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_lead_user_id uuid, p_reviewer_user_id uuid, p_reason text) FROM PUBLIC;

DROP VIEW IF EXISTS pa_comments RESTRICT;

CREATE OR REPLACE VIEW pa_comments WITH (security_invoker=true) AS
 SELECT c.id,
    c.project_id,
    p.project_no,
    c.document_id,
    d.document_no,
    d.title AS document_title,
    c.revision_id,
    r.revision_label,
    c.discipline_id,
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

DROP VIEW IF EXISTS pa_consultations RESTRICT;

CREATE OR REPLACE VIEW pa_consultations WITH (security_invoker=true) AS
 SELECT cn.id,
    cn.project_id,
    p.project_no,
    cn.document_id,
    d.document_no,
    d.title AS document_title,
    cn.revision_id,
    r.revision_label,
    cn.requesting_discipline_id,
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

DROP VIEW IF EXISTS pa_document_revisions RESTRICT;

CREATE OR REPLACE VIEW pa_document_revisions WITH (security_invoker=true) AS
 SELECT r.id,
    r.document_id,
    d.project_id,
    d.document_no,
    d.title AS document_title,
    d.discipline_row_code,
    d.plan_type_code,
    d.primary_discipline_id,
    r.revision_label,
    r.core_version_id,
    cv.document_id AS core_document_id,
    cv.revision_no AS core_revision_no,
    cv.file_name,
    cv.mime_type,
    cv.byte_size,
    cv.scan_status,
    cv.storage_path,
    r.submission_id,
    sub.submission_no,
    sub.status AS submission_status,
    r.status,
    COALESCE(( SELECT array_agg(rv.project_vessel_id ORDER BY rv.project_vessel_id) AS array_agg
           FROM pa.revision_vessel rv
          WHERE rv.revision_id = r.id), '{}'::uuid[]) AS project_vessel_ids,
    ( SELECT count(*)::integer AS count
           FROM pa.revision_vessel rv
          WHERE rv.revision_id = r.id) AS vessel_count,
    r.created_at,
    r.created_by,
    r.updated_at,
    r.updated_by,
    r.row_version
   FROM pa.document_revision r
     JOIN pa.document d ON d.id = r.document_id
     JOIN core.document_version cv ON cv.id = r.core_version_id
     JOIN pa.submission sub ON sub.id = r.submission_id;

DROP VIEW IF EXISTS pa_documents RESTRICT;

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
    d.primary_discipline_id,
    pd.description AS primary_discipline_description,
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
     JOIN pa.project_discipline pd ON pd.id = d.primary_discipline_id
     LEFT JOIN core.plan_approval_type pat ON pat.code = d.plan_type_code;

DROP VIEW IF EXISTS pa_letters RESTRICT;

CREATE OR REPLACE VIEW pa_letters WITH (security_invoker=true) AS
 SELECT l.id,
    l.project_id,
    p.project_no,
    p.title AS project_title,
    l.discipline_id,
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

CREATE OR REPLACE FUNCTION job_assign(
    p_job_id uuid,
    p_expected_row_version integer,
    p_lead_user_id uuid,
    p_reviewer_user_id uuid,
    p_participant_ids uuid[] DEFAULT '{}'::uuid[],
    p_reason text DEFAULT 'Assigned lead and reviewer'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

  perform private.assert_authority('survey.job.assign');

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

CREATE OR REPLACE FUNCTION job_assignable_staff(
    p_job_id uuid
)
RETURNS TABLE(id uuid, display_name text, unit_id uuid, unit_code text, unit_name text, job_title_code text, job_title_label text, job_family text, grade integer, scope_tier text, can_lead boolean, can_review boolean, has_countersign_qual boolean, has_release_qual boolean, qualifications text[], monitoring_status text, next_monitoring_due date, flag_codes text[], matrix_match_status text, matrix_matched_cells text[], matrix_missing_cells text[], has_suspended_matrix boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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
        when v_job.job_type in ('survey', 'newbuilding', 'audit')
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
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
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

CREATE OR REPLACE FUNCTION job_create(
    p_job_type text,
    p_office_unit_id uuid,
    p_ship_id uuid DEFAULT NULL,
    p_org_id uuid DEFAULT NULL,
    p_parent_job_id uuid DEFAULT NULL,
    p_handling_unit_id uuid DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_location text DEFAULT NULL,
    p_staged_payload jsonb DEFAULT NULL,
    p_reason text DEFAULT 'Job created'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_job_id uuid;
  v_handling_unit_id uuid := p_handling_unit_id;
  v_parent survey.job;
  v_action_kind text;
  v_ship_id uuid := p_ship_id;
  v_org_id uuid := p_org_id;
begin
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

CREATE OR REPLACE FUNCTION job_review_submit(
    p_job_id uuid,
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

  if v_job.job_type <> 'manual_support'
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

DROP FUNCTION IF EXISTS pa_comment_create(uuid, text, text, text, text, uuid, text);

CREATE OR REPLACE FUNCTION pa_comment_create(
    p_revision_id uuid,
    p_severity text,
    p_title text,
    p_body text,
    p_rule_reference text DEFAULT NULL,
    p_discipline_id uuid DEFAULT NULL,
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
    project_id, document_id, revision_id, discipline_id,
    comment_no, severity, rule_reference, title, body, raised_by
  ) values (
    v_proj.id, v_doc.id, v_rev.id, coalesce(p_discipline_id, v_doc.primary_discipline_id),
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

DROP FUNCTION IF EXISTS pa_consultation_request(uuid, uuid, text, text, uuid, text);

CREATE OR REPLACE FUNCTION pa_consultation_request(
    p_revision_id uuid,
    p_requesting_discipline_id uuid,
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
    select 1 from pa.project_discipline pd
     where pd.id = p_requesting_discipline_id
       and pd.project_id = v_proj.id
  ) then
    raise exception 'discipline_project_mismatch' using errcode = '22023';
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
    project_id, document_id, revision_id, requesting_discipline_id,
    target_discipline_row_code, assigned_user_id, question
  ) values (
    v_proj.id, v_doc.id, v_rev.id, p_requesting_discipline_id,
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

DROP FUNCTION IF EXISTS pa_document_register(uuid, text, text, text, uuid, text, text, text, text, date, text, text);

CREATE OR REPLACE FUNCTION pa_document_register(
    p_project_id uuid,
    p_document_no text,
    p_title text,
    p_discipline_row_code text,
    p_primary_discipline_id uuid,
    p_plan_type_code text DEFAULT NULL,
    p_purpose text DEFAULT 'approval',
    p_default_vessel_scope text DEFAULT 'all',
    p_alteration_basis_kind text DEFAULT NULL,
    p_alteration_basis_date date DEFAULT NULL,
    p_alteration_rules_edition text DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_pd pa.project_discipline%rowtype;
  v_proj pa.project%rowtype;
  v_doc_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval document registered');
begin
  perform private.pa_assert_project_submission_writable(p_project_id, p_primary_discipline_id);

  select * into v_proj from pa.project where id = p_project_id;
  select * into v_pd from pa.project_discipline where id = p_primary_discipline_id and project_id = p_project_id;
  if not found then
    raise exception 'primary_discipline_not_in_project' using errcode = '22023';
  end if;
  if v_pd.discipline_row_code <> p_discipline_row_code then
    raise exception 'primary_discipline_mismatch' using errcode = '22023';
  end if;
  if p_document_no is null or length(btrim(p_document_no)) < 1 then
    raise exception 'document_no_required' using errcode = '22023';
  end if;
  if p_title is null or length(btrim(p_title)) < 2 or length(btrim(p_title)) > 300 then
    raise exception 'invalid_document_title' using errcode = '22023';
  end if;
  if p_purpose not in ('approval', 'information') then
    raise exception 'invalid_document_purpose' using errcode = '22023';
  end if;
  if p_default_vessel_scope not in ('all', 'selected') then
    raise exception 'invalid_vessel_scope' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.document (
    project_id, document_no, title, discipline_row_code, plan_type_code,
    purpose, primary_discipline_id, default_vessel_scope,
    alteration_basis_kind, alteration_basis_date, alteration_rules_edition, status
  )
  values (
    p_project_id, btrim(p_document_no), btrim(p_title), p_discipline_row_code, nullif(btrim(p_plan_type_code), ''),
    p_purpose, p_primary_discipline_id, p_default_vessel_scope,
    nullif(btrim(p_alteration_basis_kind), ''), p_alteration_basis_date, nullif(btrim(p_alteration_rules_edition), ''), 'active'
  )
  returning id into v_doc_id;

  perform private.emit_event(
    'pa.document.registered',
    'success',
    'pa.document',
    v_doc_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', p_project_id,
      'document_no', btrim(p_document_no),
      'discipline_row_code', p_discipline_row_code,
      'plan_type_code', nullif(btrim(p_plan_type_code), ''),
      'primary_discipline_id', p_primary_discipline_id
    )
  );

  return v_doc_id;
end;
$$;

DROP FUNCTION IF EXISTS pa_letter_create(uuid, uuid, text, text, text, text);

CREATE OR REPLACE FUNCTION pa_letter_create(
    p_project_id uuid,
    p_discipline_id uuid,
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
  v_pd pa.project_discipline;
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

  select * into v_pd from pa.project_discipline where id = p_discipline_id and project_id = p_project_id;
  if not found then
    raise exception 'discipline_project_mismatch' using errcode = '22023';
  end if;

  if not private.pa_user_qualified_for_project_discipline(private.uid(), v_proj.id, v_pd.discipline_row_code) then
    raise exception 'preparer_not_qualified' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'PA letter draft created'));

  insert into pa.letter (
    project_id, discipline_id, letter_kind, title, summary_notes, prepared_by
  ) values (
    v_proj.id, p_discipline_id, p_letter_kind, btrim(p_title),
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
    jsonb_build_object('project_id', v_proj.id, 'discipline_id', p_discipline_id, 'letter_kind', p_letter_kind)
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

  -- Step 10b: Create survey attention verification items for any letter item requiring survey verification
  insert into pa.survey_attention_verification (
    letter_item_id, project_vessel_id, ship_id, created_by
  )
  select li.id, iv.project_vessel_id, pv.ship_id, private.uid()
    from pa.letter_item li
    join pa.item_vessel iv on iv.letter_item_id = li.id
    join pa.project_vessel pv on pv.id = iv.project_vessel_id
   where li.letter_id = v_letter.id
     and li.requires_survey_verification is true
  on conflict (letter_item_id, project_vessel_id) do nothing;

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
      'discipline_id', v_letter.discipline_id,
      'letter_no', v_letter_no,
      'letter_kind', v_letter.letter_kind,
      'item_count', v_item_count
    )
  );

  return v_letter_no;
end;
$$;

REVOKE EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_discipline_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_discipline_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_discipline_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_discipline_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION pa_assignable_staff(p_project_id uuid, p_discipline_row_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_assignable_staff(p_project_id uuid, p_discipline_row_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_assignable_staff(p_project_id uuid, p_discipline_row_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_assignable_staff(p_project_id uuid, p_discipline_row_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_discipline_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_discipline_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_comment_create(p_revision_id uuid, p_severity text, p_title text, p_body text, p_rule_reference text, p_discipline_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_discipline_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_discipline_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_consultation_request(p_revision_id uuid, p_requesting_discipline_id uuid, p_target_discipline_row_code text, p_question text, p_assigned_user_id uuid, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_discipline_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_discipline_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_discipline_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_document_register(p_project_id uuid, p_document_no text, p_title text, p_discipline_row_code text, p_primary_discipline_id uuid, p_plan_type_code text, p_purpose text, p_default_vessel_scope text, p_alteration_basis_kind text, p_alteration_basis_date date, p_alteration_rules_edition text, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_discipline_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_discipline_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_letter_create(p_project_id uuid, p_discipline_id uuid, p_title text, p_letter_kind text, p_summary_notes text, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_project_discipline_assign(p_discipline_id uuid, p_lead_user_id uuid, p_reviewer_user_id uuid, p_member_ids uuid[], p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_discipline_assign(p_discipline_id uuid, p_lead_user_id uuid, p_reviewer_user_id uuid, p_member_ids uuid[], p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_discipline_close(p_discipline_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_discipline_close(p_discipline_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_discipline_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_lead_user_id uuid, p_reviewer_user_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_discipline_create(p_project_id uuid, p_discipline_row_code text, p_description text, p_lead_user_id uuid, p_reviewer_user_id uuid, p_reason text) TO int_manager;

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

GRANT SELECT ON TABLE pa_document_revisions TO ext_user;

GRANT SELECT ON TABLE pa_document_revisions TO int_auditor;

GRANT SELECT ON TABLE pa_document_revisions TO int_compliance;

GRANT SELECT ON TABLE pa_document_revisions TO int_coordinator;

GRANT SELECT ON TABLE pa_document_revisions TO int_finance;

GRANT SELECT ON TABLE pa_document_revisions TO int_hr;

GRANT SELECT ON TABLE pa_document_revisions TO int_manager;

GRANT SELECT ON TABLE pa_document_revisions TO int_surveyor;

GRANT SELECT ON TABLE pa_document_revisions TO int_sysadmin;

GRANT SELECT ON TABLE pa_document_revisions TO int_training;

GRANT SELECT ON TABLE pa_document_revisions TO int_viewer;

GRANT SELECT ON TABLE pa_documents TO ext_user;

GRANT SELECT ON TABLE pa_documents TO int_auditor;

GRANT SELECT ON TABLE pa_documents TO int_compliance;

GRANT SELECT ON TABLE pa_documents TO int_coordinator;

GRANT SELECT ON TABLE pa_documents TO int_finance;

GRANT SELECT ON TABLE pa_documents TO int_hr;

GRANT SELECT ON TABLE pa_documents TO int_manager;

GRANT SELECT ON TABLE pa_documents TO int_surveyor;

GRANT SELECT ON TABLE pa_documents TO int_sysadmin;

GRANT SELECT ON TABLE pa_documents TO int_training;

GRANT SELECT ON TABLE pa_documents TO int_viewer;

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

GRANT SELECT ON TABLE pa_project_discipline_members TO ext_user;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_auditor;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_compliance;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_coordinator;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_finance;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_hr;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_manager;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_surveyor;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_sysadmin;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_training;

GRANT SELECT ON TABLE pa_project_discipline_members TO int_viewer;

GRANT SELECT ON TABLE pa_project_disciplines TO ext_user;

GRANT SELECT ON TABLE pa_project_disciplines TO int_auditor;

GRANT SELECT ON TABLE pa_project_disciplines TO int_compliance;

GRANT SELECT ON TABLE pa_project_disciplines TO int_coordinator;

GRANT SELECT ON TABLE pa_project_disciplines TO int_finance;

GRANT SELECT ON TABLE pa_project_disciplines TO int_hr;

GRANT SELECT ON TABLE pa_project_disciplines TO int_manager;

GRANT SELECT ON TABLE pa_project_disciplines TO int_surveyor;

GRANT SELECT ON TABLE pa_project_disciplines TO int_sysadmin;

GRANT SELECT ON TABLE pa_project_disciplines TO int_training;

GRANT SELECT ON TABLE pa_project_disciplines TO int_viewer;

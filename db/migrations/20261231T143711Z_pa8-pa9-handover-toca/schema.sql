-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION pa_project_appraisal_complete(
    p_project_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_active_docs int;
  v_undisposed_docs int;
  v_open_ncs int;
begin
  select count(*)::int into v_active_docs
    from pa.document d
   where d.project_id = p_project_id
     and d.status = 'active';

  if v_active_docs = 0 then
    return false;
  end if;

  -- Every active document must have at least one issued positive determination on a non-superseded/non-withdrawn revision
  select count(*)::int into v_undisposed_docs
    from pa.document d
   where d.project_id = p_project_id
     and d.status = 'active'
     and not exists (
       select 1
         from pa.letter_item li
         join pa.letter l on l.id = li.letter_id
         join pa.document_revision r on r.id = li.revision_id
        where li.document_id = d.id
          and l.status = 'issued'
          and r.status = 'disposed'
          and li.determination in ('approved', 'approved_with_comments', 'examined_no_objection', 'noted_for_information')
     );

  if v_undisposed_docs > 0 then
    return false;
  end if;

  select count(*)::int into v_open_ncs
    from pa.comment c
   where c.project_id = p_project_id
     and c.severity = 'non_conformity'
     and c.status in ('open', 'responded');

  return v_open_ncs = 0;
end;
$$;

REVOKE EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION ext_can_read_ship(
    p_ship_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if exists (
    select 1
      from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
     where sp.ship_id = p_ship_id
       and sp.org_id = any (private.my_org_ids())
       and sp.valid @> now()
       and sp.party_role = any (o.portal_visible_party_roles)
  ) then
    return true;
  end if;

  -- ADR-0046 (PA-8): external orgs participating in a PA project covering this ship
  if exists (
    select 1
      from pa.project_vessel pv
      join pa.project p on p.id = pv.project_id
     where pv.ship_id = p_ship_id
       and (
         p.applicant_org_id = any (private.my_org_ids())
         or exists (
           select 1 from pa.project_party pp
            where pp.project_id = p.id
              and pp.org_id = any (private.my_org_ids())
         )
       )
  ) then
    return true;
  end if;

  return false;
end;
$$;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION pa_project_appraisal_complete(p_project_id uuid) TO int_viewer;

-- ===== schema: pa  (pgschema 1.14.1) =====

set local search_path = pa;

CREATE TABLE IF NOT EXISTS survey_attention_verification (
    id uuid DEFAULT uuidv7(),
    letter_item_id uuid NOT NULL,
    project_vessel_id uuid NOT NULL,
    ship_id uuid NOT NULL,
    survey_job_id uuid,
    status text DEFAULT 'open' NOT NULL,
    verified_by uuid,
    verified_at timestamptz,
    verification_note text,
    evidence_document_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_attention_verification_pkey PRIMARY KEY (id),
    CONSTRAINT sav_item_vessel_uk UNIQUE (letter_item_id, project_vessel_id),
    CONSTRAINT sav_status_ck CHECK (status IN ('open'::text, 'verified'::text, 'waived'::text))
);

CREATE INDEX IF NOT EXISTS sav_letter_item_ix ON survey_attention_verification (letter_item_id);

CREATE INDEX IF NOT EXISTS sav_ship_status_ix ON survey_attention_verification (ship_id, status);

ALTER TABLE survey_attention_verification ENABLE ROW LEVEL SECURITY;

CREATE POLICY sav_select ON survey_attention_verification FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING ((EXISTS ( SELECT 1 FROM (letter_item li JOIN letter l ON ((l.id = li.letter_id))) WHERE ((li.id = survey_attention_verification.letter_item_id) AND private.pa_can_read_project(l.project_id)))) OR ((private.active_role() <> 'ext_user') AND (EXISTS ( SELECT 1 FROM fleet.ship s WHERE ((s.id = survey_attention_verification.ship_id) AND (s.responsible_office_unit_id = ANY (private.my_handling_offices())))))) OR ((private.active_role() = 'ext_user') AND private.ext_can_read_ship(ship_id)));

ALTER TABLE survey_attention_verification
ADD CONSTRAINT sav_evidence_doc_fk FOREIGN KEY (evidence_document_id) REFERENCES core.document (id);

ALTER TABLE survey_attention_verification
ADD CONSTRAINT sav_letter_item_fk FOREIGN KEY (letter_item_id) REFERENCES letter_item (id) ON DELETE CASCADE;

ALTER TABLE survey_attention_verification
ADD CONSTRAINT sav_project_vessel_fk FOREIGN KEY (project_vessel_id) REFERENCES project_vessel (id);

ALTER TABLE survey_attention_verification
ADD CONSTRAINT sav_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id);

ALTER TABLE survey_attention_verification
ADD CONSTRAINT sav_survey_job_fk FOREIGN KEY (survey_job_id) REFERENCES survey.job (id);

ALTER TABLE survey_attention_verification
ADD CONSTRAINT sav_verified_by_fk FOREIGN KEY (verified_by) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER sav_audit
    AFTER INSERT OR UPDATE OR DELETE ON survey_attention_verification
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER sav_stamp
    BEFORE INSERT OR UPDATE ON survey_attention_verification
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE survey_attention_verification TO ext_user;

GRANT SELECT ON TABLE survey_attention_verification TO int_auditor;

GRANT SELECT ON TABLE survey_attention_verification TO int_compliance;

GRANT SELECT ON TABLE survey_attention_verification TO int_coordinator;

GRANT SELECT ON TABLE survey_attention_verification TO int_finance;

GRANT SELECT ON TABLE survey_attention_verification TO int_hr;

GRANT SELECT ON TABLE survey_attention_verification TO int_manager;

GRANT SELECT ON TABLE survey_attention_verification TO int_surveyor;

GRANT SELECT ON TABLE survey_attention_verification TO int_sysadmin;

GRANT SELECT ON TABLE survey_attention_verification TO int_training;

GRANT SELECT ON TABLE survey_attention_verification TO int_viewer;

GRANT SELECT ON TABLE survey_attention_verification TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION pa_survey_attention_verify(
    p_verification_id uuid,
    p_status text,
    p_verification_note text,
    p_survey_job_id uuid DEFAULT NULL,
    p_evidence_document_id uuid DEFAULT NULL,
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
  v_sav pa.survey_attention_verification;
  v_ship fleet.ship;
  v_new_ver int;
begin
  perform private.assert_not_break_glass('pa.survey_attention.verify');
  perform private.assert_authority('pa.survey_attention.verify');

  if p_status not in ('verified', 'waived') then
    raise exception 'invalid_verification_status' using errcode = '22023';
  end if;
  if p_verification_note is null or btrim(p_verification_note) = '' then
    raise exception 'verification_note_required' using errcode = '22023';
  end if;

  select * into v_sav from pa.survey_attention_verification where id = p_verification_id for update;
  if not found then
    raise exception 'survey_attention_not_found' using errcode = 'P0002';
  end if;
  if v_sav.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_sav.status <> 'open' then
    raise exception 'survey_attention_already_closed' using errcode = '40001';
  end if;

  select * into v_ship from fleet.ship where id = v_sav.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if p_survey_job_id is not null then
    if not exists (
      select 1 from survey.job j
       where j.id = p_survey_job_id
         and j.ship_id = v_sav.ship_id
    ) then
      raise exception 'survey_job_ship_mismatch' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), btrim(p_verification_note)));

  update pa.survey_attention_verification
     set status = p_status,
         verified_by = private.uid(),
         verified_at = now(),
         verification_note = btrim(p_verification_note),
         survey_job_id = coalesce(p_survey_job_id, survey_job_id),
         evidence_document_id = coalesce(p_evidence_document_id, evidence_document_id)
   where id = v_sav.id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.survey_attention.verified',
    'success',
    'pa_survey_attention',
    v_sav.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(p_reason), ''), btrim(p_verification_note)),
    jsonb_build_object(
      'ship_id', v_sav.ship_id,
      'letter_item_id', v_sav.letter_item_id,
      'status', p_status,
      'survey_job_id', p_survey_job_id
    )
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE VIEW pa_ship_approved_documents WITH (security_invoker=true) AS
 SELECT pv.ship_id,
    p.id AS project_id,
    p.project_no,
    p.project_kind,
    d.id AS document_id,
    d.document_no,
    d.title AS document_title,
    d.discipline_row_code,
    mr.label AS discipline_label,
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
     LEFT JOIN qual.matrix_row mr ON mr.section = 'plan_approval'::text AND mr.code = d.discipline_row_code
  WHERE l.status = 'issued'::text AND (li.determination = ANY (ARRAY['approved'::text, 'approved_with_comments'::text, 'examined_no_objection'::text]));

CREATE OR REPLACE VIEW pa_survey_attention WITH (security_invoker=true) AS
 SELECT sav.id,
    sav.letter_item_id,
    li.letter_id,
    l.letter_no,
    l.project_id,
    p.project_no,
    p.title AS project_title,
    li.document_id,
    d.document_no,
    d.title AS document_title,
    d.discipline_row_code,
    li.revision_id,
    r.revision_label,
    li.determination,
    li.conditions_text,
    li.verification_scope,
    sav.project_vessel_id,
    sav.ship_id,
    s.name AS ship_name,
    s.imo_number,
    s.yard_hull_no,
    sav.survey_job_id,
    sav.status,
    sav.verified_by,
    private.user_display_name(sav.verified_by) AS verified_by_name,
    sav.verified_at,
    sav.verification_note,
    sav.evidence_document_id,
    sav.created_at,
    sav.updated_at,
    sav.row_version
   FROM pa.survey_attention_verification sav
     JOIN pa.letter_item li ON li.id = sav.letter_item_id
     JOIN pa.letter l ON l.id = li.letter_id
     JOIN pa.project p ON p.id = l.project_id
     JOIN pa.document d ON d.id = li.document_id
     JOIN pa.document_revision r ON r.id = li.revision_id
     JOIN fleet.ship s ON s.id = sav.ship_id;

REVOKE EXECUTE ON FUNCTION pa_survey_attention_verify(p_verification_id uuid, p_status text, p_verification_note text, p_survey_job_id uuid, p_evidence_document_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION class_admission_update_requirement(
    p_requirement_id uuid,
    p_status text,
    p_reason text,
    p_evidence_document_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.class_admission_requirement;
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_role text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance']);
  if p_status not in ('open', 'in_progress', 'satisfied', 'waived', 'carried_over') then
    raise exception 'invalid_requirement_status' using errcode = '22023';
  end if;
  if p_status = 'waived' and v_role not in ('int_manager', 'int_compliance') then
    raise exception 'waiver_requires_ho_manager' using errcode = '42501';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.class_admission_requirement where id = p_requirement_id for update;
  if not found then
    raise exception 'requirement_not_found' using errcode = 'P0002';
  end if;
  if p_status = 'satisfied'
     and (v_req.survey_catalog_id is not null or v_req.kind in ('class_survey', 'statutory_survey')) then
    raise exception 'survey_requirement_requires_report: survey requirements can only be satisfied by releasing a completed job report'
      using errcode = '22023';
  end if;
  -- ADR-0046 (PA-9): TOCA plan_appraisal gate when a linked PA project exists
  if p_status = 'satisfied' and v_req.requirement_code = 'plan_appraisal' then
    if exists (
      select 1 from pa.project p
       where p.class_admission_requirement_id = v_req.id
         and not private.pa_project_appraisal_complete(p.id)
    ) then
      raise exception 'pa_project_appraisal_incomplete' using errcode = '40001';
    end if;
  end if;
  select * into v_a from survey.class_admission_assessment where id = v_req.assessment_id;
  select * into v_ship from fleet.ship where id = v_a.ship_id;

  -- Enforce department-routed sign-off ownership (HO TOCA vs Regional Plan Approval Centre vs Local Office)
  if v_req.owner_department_type = 'ho_toca' then
    if not (private.user_in_department('ho_toca') or v_role = 'int_compliance') then
      raise exception 'ho_toca_department_required: only HO TOCA / Compliance department may update this requirement'
        using errcode = '42501';
    end if;
  elsif v_req.owner_department_type = 'plan_approval_centre' then
    if not private.user_in_department('plan_approval_centre') then
      raise exception 'plan_approval_centre_required: only Regional Plan Approval Centre may update this requirement'
        using errcode = '42501';
    end if;
  else
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  perform private.set_change_context(p_reason);

  update survey.class_admission_requirement
     set status = p_status,
         evidence_document_id = coalesce(p_evidence_document_id, evidence_document_id),
         resolution_remarks = left(btrim(p_reason), 500),
         resolved_by = case when p_status in ('satisfied', 'waived') then private.uid() else resolved_by end,
         waived_by = case when p_status = 'waived' then private.uid() else waived_by end,
         resolved_at = case when p_status in ('satisfied', 'waived') then now() else resolved_at end,
         updated_by = private.uid()
   where id = p_requirement_id;

  -- When losing-society Annex 3 records are verified, upgrade status_source from 'owner' to 'losing_society'
  if v_req.requirement_code = 'pr1a_annex3_record_review' and p_status = 'satisfied' and v_a.status_source = 'owner' then
    update survey.class_admission_assessment
       set status_source = 'losing_society',
           updated_by = private.uid()
     where id = v_a.id;
  end if;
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
      'job_id', v_letter.job_id,
      'letter_no', v_letter_no,
      'letter_kind', v_letter.letter_kind,
      'item_count', v_item_count
    )
  );

  return v_letter_no;
end;
$$;

CREATE OR REPLACE FUNCTION pa_submission_acknowledge(
    p_submission_id uuid,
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
  v_sub pa.submission%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
  v_rec record;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Submission acknowledged by PAC');
begin
  select * into v_sub from pa.submission where id = p_submission_id for update;
  if not found then
    raise exception 'submission_not_found' using errcode = 'P0002';
  end if;
  perform private.pa_assert_project_manage_access(v_sub.project_id, 'pa.project.manage');

  if v_sub.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_sub.status <> 'submitted' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = v_sub.project_id;

  perform private.set_change_context(v_reason);

  update pa.submission
     set status = 'acknowledged',
         acknowledged_at = now(),
         acknowledged_by = private.uid()
   where id = p_submission_id
   returning row_version into v_new_ver;

  -- Move attached revisions from submitted -> under_review
  update pa.document_revision
     set status = 'under_review'
   where submission_id = p_submission_id
     and status = 'submitted';

  -- Enqueue one outbox row per recipient email (C10 strict single-recipient payload)
  for v_rec in
    select distinct coalesce(nullif(btrim(m.work_email), ''), nullif(btrim(u.email), '')) as email
      from pa.project_party pp
      join iam.org_membership m on m.org_id = pp.org_id
      join iam.app_user u on u.id = m.user_id
     where pp.project_id = v_sub.project_id
       and pp.party_role = 'applicant'
       and m.revoked_at is null
       and m.valid @> now()
       and u.status = 'active'
       and coalesce(nullif(btrim(m.work_email), ''), nullif(btrim(u.email), '')) is not null
  loop
    insert into core.outbox (kind, payload, status, enqueued_by)
    values (
      'pa_submission_acknowledged_email',
      jsonb_build_object(
        'recipient', v_rec.email,
        'projectId', v_sub.project_id,
        'projectNo', v_proj.project_no,
        'submissionId', v_sub.id,
        'submissionNo', v_sub.submission_no
      ),
      'pending',
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'pa.submission.acknowledged',
    'success',
    'pa.submission',
    p_submission_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object('project_id', v_sub.project_id, 'submission_no', v_sub.submission_no)
  );

  return v_new_ver;
end;
$$;

GRANT EXECUTE ON FUNCTION pa_survey_attention_verify(p_verification_id uuid, p_status text, p_verification_note text, p_survey_job_id uuid, p_evidence_document_id uuid, p_expected_row_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_survey_attention_verify(p_verification_id uuid, p_status text, p_verification_note text, p_survey_job_id uuid, p_evidence_document_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_survey_attention_verify(p_verification_id uuid, p_status text, p_verification_note text, p_survey_job_id uuid, p_evidence_document_id uuid, p_expected_row_version integer, p_reason text) TO int_surveyor;

GRANT SELECT ON TABLE pa_ship_approved_documents TO ext_user;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_auditor;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_compliance;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_coordinator;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_finance;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_hr;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_manager;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_surveyor;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_sysadmin;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_training;

GRANT SELECT ON TABLE pa_ship_approved_documents TO int_viewer;

GRANT SELECT ON TABLE pa_survey_attention TO ext_user;

GRANT SELECT ON TABLE pa_survey_attention TO int_auditor;

GRANT SELECT ON TABLE pa_survey_attention TO int_compliance;

GRANT SELECT ON TABLE pa_survey_attention TO int_coordinator;

GRANT SELECT ON TABLE pa_survey_attention TO int_finance;

GRANT SELECT ON TABLE pa_survey_attention TO int_hr;

GRANT SELECT ON TABLE pa_survey_attention TO int_manager;

GRANT SELECT ON TABLE pa_survey_attention TO int_surveyor;

GRANT SELECT ON TABLE pa_survey_attention TO int_sysadmin;

GRANT SELECT ON TABLE pa_survey_attention TO int_training;

GRANT SELECT ON TABLE pa_survey_attention TO int_viewer;

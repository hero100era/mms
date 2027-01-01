-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION pa_assert_project_manage_access(
    p_project_id uuid,
    p_action_code text DEFAULT 'pa.project.manage'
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
  if v_role = 'int_sysadmin' then
    raise exception 'sysadmin_cannot_manage_pa_project' using errcode = '42501';
  end if;
  if v_role not in ('int_coordinator', 'int_manager') then
    raise exception 'not_authorized' using errcode = '42501';
  end if;

  perform private.assert_not_break_glass(p_action_code);
  perform private.assert_authority(p_action_code);

  if not private.user_in_department('plan_approval_centre') then
    raise exception 'pac_department_required' using errcode = '42501';
  end if;

  if p_project_id is not null then
    select p.office_unit_id, p.handling_unit_id
      into v_proj
      from pa.project p
     where p.id = p_project_id;
    if not found then
      raise exception 'project_not_found' using errcode = 'P0002';
    end if;
    if not (
      v_proj.handling_unit_id = any(private.my_units())
      or v_proj.office_unit_id = any(private.my_handling_offices())
    ) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;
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

  return false;
end;
$$;

CREATE OR REPLACE FUNCTION pa_scope_col(
    p_type_mms text
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_col text;
begin
  if p_type_mms is null then
    return null;
  end if;
  select m.col_code
    into v_col
    from pa.ship_scope_map m
   where m.type_mms = p_type_mms;
  return v_col;
end;
$$;

CREATE OR REPLACE FUNCTION qual_has_matrix_cell(
    p_user_id uuid,
    p_row_code text,
    p_col_code text,
    p_levels text[],
    p_at timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_user_id is null or p_row_code is null or p_col_code is null or p_levels is null then
    return false;
  end if;
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = e.section
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.section = 'plan_approval'
       and e.row_code = p_row_code
       and e.col_code = p_col_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level = any(p_levels)
       and r.active is true
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION pa_assert_project_manage_access(p_project_id uuid, p_action_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION pa_assert_project_manage_access(p_project_id uuid, p_action_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_assert_project_manage_access(p_project_id uuid, p_action_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_can_read_project(p_project_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_training;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO worker;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_auditor;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_compliance;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_coordinator;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_finance;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_hr;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_manager;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_surveyor;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_training;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO int_viewer;

GRANT EXECUTE ON FUNCTION qual_has_matrix_cell(p_user_id uuid, p_row_code text, p_col_code text, p_levels text[], p_at timestamp with time zone) TO worker;

-- ===== schema: pa  (pgschema 1.14.1) =====

set local search_path = pa;

CREATE SEQUENCE IF NOT EXISTS project_no_seq;

CREATE TABLE IF NOT EXISTS project (
    id uuid DEFAULT uuidv7(),
    project_no text NOT NULL,
    project_kind text NOT NULL,
    title varchar(200) NOT NULL,
    office_unit_id uuid NOT NULL,
    handling_unit_id uuid NOT NULL,
    class_admission_requirement_id uuid,
    status text DEFAULT 'open' NOT NULL,
    closed_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT project_pkey PRIMARY KEY (id),
    CONSTRAINT project_admission_uk UNIQUE (class_admission_requirement_id),
    CONSTRAINT project_no_uk UNIQUE (project_no),
    CONSTRAINT project_admission_ck CHECK ((project_kind = 'class_admission'::text) = (class_admission_requirement_id IS NOT NULL)),
    CONSTRAINT project_closed_reason_ck CHECK ((status <> ALL (ARRAY['closed'::text, 'cancelled'::text])) OR length(btrim(COALESCE(closed_reason, ''::text))) >= 3),
    CONSTRAINT project_kind_ck CHECK (project_kind IN ('newbuilding'::text, 'alteration'::text, 'class_admission'::text)),
    CONSTRAINT project_status_ck CHECK (status IN ('open'::text, 'on_hold'::text, 'closed'::text, 'cancelled'::text))
);

CREATE INDEX IF NOT EXISTS project_handling_status_ix ON project (handling_unit_id, status);

CREATE INDEX IF NOT EXISTS project_office_status_ix ON project (office_unit_id, status);

ALTER TABLE project ENABLE ROW LEVEL SECURITY;

CREATE POLICY project_select ON project FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(id));

CREATE TABLE IF NOT EXISTS construction_contract (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    contract_kind text NOT NULL,
    contract_ref text NOT NULL,
    signed_date date NOT NULL,
    parent_contract_id uuid,
    class_rules_edition text NOT NULL,
    evidence_document_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT construction_contract_pkey PRIMARY KEY (id),
    CONSTRAINT contract_ref_uk UNIQUE (project_id, contract_ref),
    CONSTRAINT contract_parent_fk FOREIGN KEY (parent_contract_id) REFERENCES construction_contract (id),
    CONSTRAINT contract_project_fk FOREIGN KEY (project_id) REFERENCES project (id),
    CONSTRAINT contract_kind_ck CHECK (contract_kind IN ('original'::text, 'amendment_additional_vessels'::text, 'type_change'::text)),
    CONSTRAINT contract_parent_ck CHECK ((contract_kind = 'original'::text) = (parent_contract_id IS NULL))
);

CREATE INDEX IF NOT EXISTS construction_contract_project_ix ON construction_contract (project_id);

ALTER TABLE construction_contract ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS project_party (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    org_id uuid NOT NULL,
    party_role text NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT project_party_pkey PRIMARY KEY (id),
    CONSTRAINT project_party_uk UNIQUE (project_id, org_id, party_role),
    CONSTRAINT project_party_project_fk FOREIGN KEY (project_id) REFERENCES project (id),
    CONSTRAINT project_party_role_ck CHECK (party_role IN ('applicant'::text, 'builder'::text, 'designer'::text, 'owner'::text))
);

CREATE INDEX IF NOT EXISTS project_party_org_ix ON project_party (org_id, project_id);

ALTER TABLE project_party ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS project_vessel (
    id uuid DEFAULT uuidv7(),
    project_id uuid NOT NULL,
    ship_id uuid NOT NULL,
    contract_id uuid,
    contract_basis text,
    option_exercised_date date,
    rules_edition text NOT NULL,
    basis_note text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT project_vessel_pkey PRIMARY KEY (id),
    CONSTRAINT project_vessel_uk UNIQUE (project_id, ship_id),
    CONSTRAINT project_vessel_contract_fk FOREIGN KEY (contract_id) REFERENCES construction_contract (id),
    CONSTRAINT project_vessel_project_fk FOREIGN KEY (project_id) REFERENCES project (id),
    CONSTRAINT project_vessel_basis_ck CHECK (contract_id IS NULL AND contract_basis IS NULL AND option_exercised_date IS NULL OR contract_id IS NOT NULL AND contract_basis = 'contract_vessel'::text AND option_exercised_date IS NULL OR contract_id IS NOT NULL AND contract_basis = 'exercised_option'::text AND option_exercised_date IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS project_vessel_contract_ix ON project_vessel (contract_id);

CREATE INDEX IF NOT EXISTS project_vessel_ship_ix ON project_vessel (ship_id);

ALTER TABLE project_vessel ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS ship_scope_map (
    type_mms varchar(2),
    section text DEFAULT 'plan_approval' NOT NULL,
    col_code text NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_scope_map_pkey PRIMARY KEY (type_mms),
    CONSTRAINT ship_scope_map_section_ck CHECK (section = 'plan_approval'::text)
);

ALTER TABLE ship_scope_map ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_scope_map_select ON ship_scope_map FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (true);

ALTER TABLE construction_contract
ADD CONSTRAINT contract_evidence_doc_fk FOREIGN KEY (evidence_document_id) REFERENCES core.document (id);

ALTER TABLE project
ADD CONSTRAINT project_admission_req_fk FOREIGN KEY (class_admission_requirement_id) REFERENCES survey.class_admission_requirement (id);

ALTER TABLE project
ADD CONSTRAINT project_handling_unit_fk FOREIGN KEY (handling_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE project
ADD CONSTRAINT project_office_unit_fk FOREIGN KEY (office_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE project_party
ADD CONSTRAINT project_party_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id);

ALTER TABLE project_vessel
ADD CONSTRAINT project_vessel_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id);

ALTER TABLE ship_scope_map
ADD CONSTRAINT ship_scope_map_col_fk FOREIGN KEY (section, col_code) REFERENCES qual.matrix_column (section, code);

CREATE POLICY construction_contract_select ON construction_contract FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE POLICY project_party_select ON project_party FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE POLICY project_vessel_select ON project_vessel FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (private.pa_can_read_project(project_id));

CREATE OR REPLACE TRIGGER construction_contract_audit
    AFTER INSERT OR UPDATE OR DELETE ON construction_contract
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER construction_contract_stamp
    BEFORE INSERT OR UPDATE ON construction_contract
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER project_audit
    AFTER INSERT OR UPDATE OR DELETE ON project
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER project_party_audit
    AFTER INSERT OR UPDATE OR DELETE ON project_party
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER project_party_stamp
    BEFORE INSERT OR UPDATE ON project_party
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER project_stamp
    BEFORE INSERT OR UPDATE ON project
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER project_vessel_audit
    AFTER INSERT OR UPDATE OR DELETE ON project_vessel
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER project_vessel_stamp
    BEFORE INSERT OR UPDATE ON project_vessel
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_scope_map_audit
    AFTER INSERT OR UPDATE OR DELETE ON ship_scope_map
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_scope_map_stamp
    BEFORE INSERT OR UPDATE ON ship_scope_map
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE construction_contract TO ext_user;

GRANT SELECT ON TABLE construction_contract TO int_auditor;

GRANT SELECT ON TABLE construction_contract TO int_compliance;

GRANT SELECT ON TABLE construction_contract TO int_coordinator;

GRANT SELECT ON TABLE construction_contract TO int_finance;

GRANT SELECT ON TABLE construction_contract TO int_hr;

GRANT SELECT ON TABLE construction_contract TO int_manager;

GRANT SELECT ON TABLE construction_contract TO int_surveyor;

GRANT SELECT ON TABLE construction_contract TO int_sysadmin;

GRANT SELECT ON TABLE construction_contract TO int_training;

GRANT SELECT ON TABLE construction_contract TO int_viewer;

GRANT SELECT ON TABLE construction_contract TO worker;

GRANT SELECT ON TABLE project TO ext_user;

GRANT SELECT ON TABLE project TO int_auditor;

GRANT SELECT ON TABLE project TO int_compliance;

GRANT SELECT ON TABLE project TO int_coordinator;

GRANT SELECT ON TABLE project TO int_finance;

GRANT SELECT ON TABLE project TO int_hr;

GRANT SELECT ON TABLE project TO int_manager;

GRANT SELECT ON TABLE project TO int_surveyor;

GRANT SELECT ON TABLE project TO int_sysadmin;

GRANT SELECT ON TABLE project TO int_training;

GRANT SELECT ON TABLE project TO int_viewer;

GRANT SELECT ON TABLE project TO worker;

GRANT SELECT ON TABLE project_party TO ext_user;

GRANT SELECT ON TABLE project_party TO int_auditor;

GRANT SELECT ON TABLE project_party TO int_compliance;

GRANT SELECT ON TABLE project_party TO int_coordinator;

GRANT SELECT ON TABLE project_party TO int_finance;

GRANT SELECT ON TABLE project_party TO int_hr;

GRANT SELECT ON TABLE project_party TO int_manager;

GRANT SELECT ON TABLE project_party TO int_surveyor;

GRANT SELECT ON TABLE project_party TO int_sysadmin;

GRANT SELECT ON TABLE project_party TO int_training;

GRANT SELECT ON TABLE project_party TO int_viewer;

GRANT SELECT ON TABLE project_party TO worker;

GRANT SELECT ON TABLE project_vessel TO ext_user;

GRANT SELECT ON TABLE project_vessel TO int_auditor;

GRANT SELECT ON TABLE project_vessel TO int_compliance;

GRANT SELECT ON TABLE project_vessel TO int_coordinator;

GRANT SELECT ON TABLE project_vessel TO int_finance;

GRANT SELECT ON TABLE project_vessel TO int_hr;

GRANT SELECT ON TABLE project_vessel TO int_manager;

GRANT SELECT ON TABLE project_vessel TO int_surveyor;

GRANT SELECT ON TABLE project_vessel TO int_sysadmin;

GRANT SELECT ON TABLE project_vessel TO int_training;

GRANT SELECT ON TABLE project_vessel TO int_viewer;

GRANT SELECT ON TABLE project_vessel TO worker;

GRANT SELECT ON TABLE ship_scope_map TO ext_user;

GRANT SELECT ON TABLE ship_scope_map TO int_auditor;

GRANT SELECT ON TABLE ship_scope_map TO int_compliance;

GRANT SELECT ON TABLE ship_scope_map TO int_coordinator;

GRANT SELECT ON TABLE ship_scope_map TO int_finance;

GRANT SELECT ON TABLE ship_scope_map TO int_hr;

GRANT SELECT ON TABLE ship_scope_map TO int_manager;

GRANT SELECT ON TABLE ship_scope_map TO int_surveyor;

GRANT SELECT ON TABLE ship_scope_map TO int_sysadmin;

GRANT SELECT ON TABLE ship_scope_map TO int_training;

GRANT SELECT ON TABLE ship_scope_map TO int_viewer;

GRANT SELECT ON TABLE ship_scope_map TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION pa_contract_create(
    p_project_id uuid,
    p_contract_kind text,
    p_contract_ref text,
    p_signed_date date,
    p_class_rules_edition text,
    p_parent_contract_id uuid DEFAULT NULL,
    p_evidence_document_id uuid DEFAULT NULL,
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
  v_contract_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Construction contract recorded');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  if v_proj.project_kind <> 'newbuilding' then
    raise exception 'contract_only_for_newbuilding' using errcode = '22023';
  end if;
  if p_contract_kind is null or p_contract_kind not in ('original', 'amendment_additional_vessels', 'type_change') then
    raise exception 'invalid_contract_kind' using errcode = '22023';
  end if;
  if p_contract_ref is null or length(btrim(p_contract_ref)) < 1 then
    raise exception 'contract_ref_required' using errcode = '22023';
  end if;
  if p_signed_date is null then
    raise exception 'signed_date_required' using errcode = '22023';
  end if;
  if p_class_rules_edition is null or length(btrim(p_class_rules_edition)) < 1 then
    raise exception 'class_rules_edition_required' using errcode = '22023';
  end if;
  if p_contract_kind = 'original' and p_parent_contract_id is not null then
    raise exception 'original_contract_cannot_have_parent' using errcode = '22023';
  end if;
  if p_contract_kind <> 'original' then
    if p_parent_contract_id is null or not exists (
      select 1 from pa.construction_contract where id = p_parent_contract_id and project_id = p_project_id
    ) then
      raise exception 'parent_contract_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.construction_contract (
    project_id, contract_kind, contract_ref, signed_date,
    parent_contract_id, class_rules_edition, evidence_document_id
  )
  values (
    p_project_id, p_contract_kind, btrim(p_contract_ref), p_signed_date,
    p_parent_contract_id, btrim(p_class_rules_edition), p_evidence_document_id
  )
  returning id into v_contract_id;

  perform private.emit_event(
    'pa.contract.created',
    'success',
    'pa.construction_contract',
    v_contract_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_id', p_project_id,
      'contract_kind', p_contract_kind,
      'contract_ref', btrim(p_contract_ref),
      'signed_date', p_signed_date,
      'class_rules_edition', btrim(p_class_rules_edition)
    )
  );

  return v_contract_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_contract_update(
    p_contract_id uuid,
    p_contract_ref text,
    p_signed_date date,
    p_class_rules_edition text,
    p_evidence_document_id uuid,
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
  v_cc pa.construction_contract%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  select * into v_cc from pa.construction_contract where id = p_contract_id for update;
  if not found then
    raise exception 'contract_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_cc.project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_cc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_cc.project_id;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  if p_contract_ref is null or length(btrim(p_contract_ref)) < 1 then
    raise exception 'contract_ref_required' using errcode = '22023';
  end if;
  if p_signed_date is null then
    raise exception 'signed_date_required' using errcode = '22023';
  end if;
  if p_class_rules_edition is null or length(btrim(p_class_rules_edition)) < 1 then
    raise exception 'class_rules_edition_required' using errcode = '22023';
  end if;

  -- Check existing active vessels on this contract still satisfy PR 29 signed_date / option rules
  if exists (
    select 1
      from pa.project_vessel pv
      join fleet.ship s on s.id = pv.ship_id
     where pv.contract_id = p_contract_id
       and pv.is_active is true
       and s.contract_date is distinct from p_signed_date
  ) then
    raise exception 'contract_date_mismatch' using errcode = '22023';
  end if;

  if exists (
    select 1
      from pa.project_vessel pv
     where pv.contract_id = p_contract_id
       and pv.is_active is true
       and pv.contract_basis = 'exercised_option'
       and pv.option_exercised_date > (p_signed_date + interval '1 year')::date
  ) then
    raise exception 'option_outside_series' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.construction_contract
     set contract_ref = btrim(p_contract_ref),
         signed_date = p_signed_date,
         class_rules_edition = btrim(p_class_rules_edition),
         evidence_document_id = p_evidence_document_id
   where id = p_contract_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.contract.updated',
    'success',
    'pa.construction_contract',
    p_contract_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'project_id', v_cc.project_id,
      'contract_ref', btrim(p_contract_ref),
      'signed_date', p_signed_date,
      'class_rules_edition', btrim(p_class_rules_edition)
    )
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_create(
    p_project_kind text,
    p_title text,
    p_office_unit_id uuid,
    p_handling_unit_id uuid,
    p_applicant_org_id uuid,
    p_class_admission_requirement_id uuid DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_project_id uuid;
  v_project_no text;
  v_req record;
  v_handling record;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Plan approval project created');
begin
  perform private.pa_assert_project_manage_access(null, 'pa.project.manage');

  if p_project_kind is null or p_project_kind not in ('newbuilding', 'alteration', 'class_admission') then
    raise exception 'invalid_project_kind' using errcode = '22023';
  end if;
  if p_title is null or length(btrim(p_title)) < 3 or length(btrim(p_title)) > 200 then
    raise exception 'invalid_project_title' using errcode = '22023';
  end if;
  if p_office_unit_id is null or not exists (select 1 from core.org_unit where id = p_office_unit_id and active is true) then
    raise exception 'invalid_office_unit' using errcode = '22023';
  end if;

  select id, unit_type, active
    into v_handling
    from core.org_unit
   where id = p_handling_unit_id;
  if not found or v_handling.active is not true or v_handling.unit_type <> 'plan_approval_centre' then
    raise exception 'invalid_handling_unit' using errcode = '22023';
  end if;

  if not (
    p_handling_unit_id = any(private.my_units())
    or p_office_unit_id = any(private.my_handling_offices())
  ) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_applicant_org_id is null or not exists (select 1 from party.organization where id = p_applicant_org_id) then
    raise exception 'applicant_org_not_found' using errcode = '22023';
  end if;

  if p_project_kind = 'class_admission' then
    if p_class_admission_requirement_id is null then
      raise exception 'class_admission_requirement_required' using errcode = '22023';
    end if;
    select r.id, r.kind, r.owner_department_type, r.status, a.ship_id
      into v_req
      from survey.class_admission_requirement r
      join survey.class_admission_assessment a on a.id = r.assessment_id
     where r.id = p_class_admission_requirement_id
     for update of r;
    if not found then
      raise exception 'class_admission_requirement_not_found' using errcode = 'P0002';
    end if;
    if v_req.kind <> 'plan_appraisal' or v_req.owner_department_type <> 'plan_approval_centre' then
      raise exception 'invalid_class_admission_requirement' using errcode = '22023';
    end if;
  elsif p_class_admission_requirement_id is not null then
    raise exception 'class_admission_requirement_forbidden' using errcode = '22023';
  end if;

  v_project_no := 'PA-' || to_char(now() at time zone 'UTC', 'YYYY') || '-'
                  || lpad(nextval('pa.project_no_seq')::text, 5, '0');

  perform private.set_change_context(v_reason);

  insert into pa.project (
    project_no, project_kind, title, office_unit_id, handling_unit_id,
    class_admission_requirement_id, status
  )
  values (
    v_project_no, p_project_kind, btrim(p_title), p_office_unit_id, p_handling_unit_id,
    p_class_admission_requirement_id, 'open'
  )
  returning id into v_project_id;

  insert into pa.project_party (project_id, org_id, party_role)
  values (v_project_id, p_applicant_org_id, 'applicant');

  if p_project_kind = 'class_admission' then
    if v_req.status = 'pending' then
      update survey.class_admission_requirement
         set status = 'in_progress'
       where id = p_class_admission_requirement_id;
    end if;
  end if;

  perform private.emit_event(
    'pa.project.created',
    'success',
    'pa.project',
    v_project_id,
    p_handling_unit_id,
    v_reason,
    jsonb_build_object(
      'project_no', v_project_no,
      'project_kind', p_project_kind,
      'handling_unit_id', p_handling_unit_id,
      'applicant_org_id', p_applicant_org_id,
      'created_by', v_uid
    )
  );

  return v_project_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_party_remove(
    p_project_id uuid,
    p_party_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_proj pa.project%rowtype;
  v_party pa.project_party%rowtype;
  v_applicant_count int;
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  select * into v_party
    from pa.project_party
   where id = p_party_id and project_id = p_project_id
   for update;
  if not found then
    raise exception 'project_party_not_found' using errcode = 'P0002';
  end if;

  if v_party.party_role = 'applicant' then
    select count(*)::int into v_applicant_count
      from pa.project_party
     where project_id = p_project_id and party_role = 'applicant';
    if v_applicant_count <= 1 then
      raise exception 'applicant_party_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(btrim(p_reason));

  delete from pa.project_party where id = p_party_id;

  perform private.emit_event(
    'pa.project.party_updated',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('action', 'remove', 'party_id', p_party_id, 'org_id', v_party.org_id, 'party_role', v_party.party_role)
  );
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_party_set(
    p_project_id uuid,
    p_org_id uuid,
    p_party_role text,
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
  v_party_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Project party added');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  if p_party_role is null or p_party_role not in ('applicant', 'builder', 'designer', 'owner') then
    raise exception 'invalid_party_role' using errcode = '22023';
  end if;
  if p_org_id is null or not exists (select 1 from party.organization where id = p_org_id) then
    raise exception 'org_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.project_party (project_id, org_id, party_role)
  values (p_project_id, p_org_id, p_party_role)
  on conflict (project_id, org_id, party_role) do update
    set updated_at = now()
  returning id into v_party_id;

  perform private.emit_event(
    'pa.project.party_updated',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object('action', 'set', 'party_id', v_party_id, 'org_id', p_org_id, 'party_role', p_party_role)
  );

  return v_party_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_set_status(
    p_project_id uuid,
    p_status text,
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
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_status is null or p_status not in ('open', 'on_hold', 'closed', 'cancelled') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_proj.status = p_status then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_proj.status = 'on_hold' and p_status not in ('open', 'closed', 'cancelled') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project
     set status = p_status,
         closed_reason = case when p_status in ('closed', 'cancelled') then btrim(p_reason) else closed_reason end
   where id = p_project_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.status_changed',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('from_status', v_proj.status, 'to_status', p_status)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_update(
    p_project_id uuid,
    p_title text,
    p_office_unit_id uuid,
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
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_title is null or length(btrim(p_title)) < 3 or length(btrim(p_title)) > 200 then
    raise exception 'invalid_project_title' using errcode = '22023';
  end if;
  if p_office_unit_id is null or not exists (select 1 from core.org_unit where id = p_office_unit_id and active is true) then
    raise exception 'invalid_office_unit' using errcode = '22023';
  end if;

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project
     set title = btrim(p_title),
         office_unit_id = p_office_unit_id
   where id = p_project_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.updated',
    'success',
    'pa.project',
    p_project_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('title', btrim(p_title), 'office_unit_id', p_office_unit_id)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_vessel_add(
    p_project_id uuid,
    p_ship_id uuid,
    p_rules_edition text,
    p_contract_id uuid DEFAULT NULL,
    p_contract_basis text DEFAULT NULL,
    p_option_exercised_date date DEFAULT NULL,
    p_basis_note text DEFAULT NULL,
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
  v_ship fleet.ship%rowtype;
  v_cc pa.construction_contract%rowtype;
  v_other_active_on_contract int;
  v_pv_id uuid;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Vessel added to plan approval project');
begin
  perform private.pa_assert_project_manage_access(p_project_id, 'pa.project.manage');

  select * into v_proj from pa.project where id = p_project_id for update;
  if not found then
    raise exception 'project_not_found' using errcode = 'P0002';
  end if;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if p_rules_edition is null or length(btrim(p_rules_edition)) < 1 then
    raise exception 'rules_edition_required' using errcode = '22023';
  end if;

  if v_proj.project_kind = 'newbuilding' then
    -- PR 29: contract_id required
    if p_contract_id is null then
      raise exception 'contract_required_for_newbuilding' using errcode = '22023';
    end if;
    select * into v_cc from pa.construction_contract where id = p_contract_id and project_id = p_project_id;
    if not found then
      raise exception 'contract_not_found' using errcode = 'P0002';
    end if;

    -- One active newbuilding project per ship
    if exists (
      select 1
        from pa.project_vessel pv
        join pa.project pr on pr.id = pv.project_id
       where pv.ship_id = p_ship_id
         and pv.is_active is true
         and pr.project_kind = 'newbuilding'
         and pr.status in ('open', 'on_hold')
         and pr.id <> p_project_id
    ) then
      raise exception 'ship_already_in_active_newbuilding_project' using errcode = '23505';
    end if;

    -- PR 29: ship.contract_date must match contract.signed_date
    if v_ship.contract_date is distinct from v_cc.signed_date then
      raise exception 'contract_date_mismatch' using errcode = '22023';
    end if;

    -- PR 29: exercised option within 1 year of contract signed_date
    if p_contract_basis = 'exercised_option' then
      if p_option_exercised_date is null or p_option_exercised_date > (v_cc.signed_date + interval '1 year')::date then
        raise exception 'option_outside_series' using errcode = '22023';
      end if;
    elsif p_contract_basis <> 'contract_vessel' or p_option_exercised_date is not null then
      raise exception 'invalid_contract_basis' using errcode = '22023';
    end if;

    -- PR 29: rules edition consistency
    select count(*)::int into v_other_active_on_contract
      from pa.project_vessel
     where contract_id = p_contract_id
       and is_active is true
       and ship_id <> p_ship_id;

    if btrim(p_rules_edition) <> v_cc.class_rules_edition then
      if not (
        (v_cc.contract_kind <> 'original' or v_other_active_on_contract = 0)
        and length(btrim(coalesce(p_basis_note, ''))) >= 3
      ) then
        raise exception 'series_rules_edition_mismatch' using errcode = '22023';
      end if;
    end if;
  else
    -- alteration / class_admission: contract forbidden, basis_note required
    if p_contract_id is not null or p_contract_basis is not null or p_option_exercised_date is not null then
      raise exception 'contract_forbidden_for_project_kind' using errcode = '22023';
    end if;
    if length(btrim(coalesce(p_basis_note, ''))) < 3 then
      raise exception 'basis_note_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(v_reason);

  insert into pa.project_vessel (
    project_id, ship_id, contract_id, contract_basis,
    option_exercised_date, rules_edition, basis_note, is_active
  )
  values (
    p_project_id, p_ship_id, p_contract_id, p_contract_basis,
    p_option_exercised_date, btrim(p_rules_edition), nullif(btrim(p_basis_note), ''), true
  )
  returning id into v_pv_id;

  perform private.emit_event(
    'pa.project.vessel_updated',
    'success',
    'pa.project_vessel',
    v_pv_id,
    v_proj.handling_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'add',
      'project_id', p_project_id,
      'ship_id', p_ship_id,
      'contract_id', p_contract_id,
      'rules_edition', btrim(p_rules_edition)
    )
  );

  return v_pv_id;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_vessel_deactivate(
    p_project_vessel_id uuid,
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
  v_pv pa.project_vessel%rowtype;
  v_proj pa.project%rowtype;
  v_new_ver int;
begin
  select * into v_pv from pa.project_vessel where id = p_project_vessel_id for update;
  if not found then
    raise exception 'project_vessel_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_pv.project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_pv.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_pv.project_id;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project_vessel
     set is_active = false
   where id = p_project_vessel_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.vessel_updated',
    'success',
    'pa.project_vessel',
    p_project_vessel_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object('action', 'deactivate', 'project_id', v_pv.project_id, 'ship_id', v_pv.ship_id)
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION pa_project_vessel_update(
    p_project_vessel_id uuid,
    p_rules_edition text,
    p_contract_id uuid,
    p_contract_basis text,
    p_option_exercised_date date,
    p_basis_note text,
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
  v_pv pa.project_vessel%rowtype;
  v_proj pa.project%rowtype;
  v_ship fleet.ship%rowtype;
  v_cc pa.construction_contract%rowtype;
  v_other_active_on_contract int;
  v_new_ver int;
begin
  select * into v_pv from pa.project_vessel where id = p_project_vessel_id for update;
  if not found then
    raise exception 'project_vessel_not_found' using errcode = 'P0002';
  end if;

  perform private.pa_assert_project_manage_access(v_pv.project_id, 'pa.project.manage');

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_pv.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  select * into v_proj from pa.project where id = v_pv.project_id;
  if v_proj.status in ('closed', 'cancelled') then
    raise exception 'project_not_open' using errcode = '22023';
  end if;
  select * into v_ship from fleet.ship where id = v_pv.ship_id;

  if p_rules_edition is null or length(btrim(p_rules_edition)) < 1 then
    raise exception 'rules_edition_required' using errcode = '22023';
  end if;

  if v_proj.project_kind = 'newbuilding' then
    if p_contract_id is null then
      raise exception 'contract_required_for_newbuilding' using errcode = '22023';
    end if;
    select * into v_cc from pa.construction_contract where id = p_contract_id and project_id = v_pv.project_id;
    if not found then
      raise exception 'contract_not_found' using errcode = 'P0002';
    end if;
    if v_ship.contract_date is distinct from v_cc.signed_date then
      raise exception 'contract_date_mismatch' using errcode = '22023';
    end if;
    if p_contract_basis = 'exercised_option' then
      if p_option_exercised_date is null or p_option_exercised_date > (v_cc.signed_date + interval '1 year')::date then
        raise exception 'option_outside_series' using errcode = '22023';
      end if;
    elsif p_contract_basis <> 'contract_vessel' or p_option_exercised_date is not null then
      raise exception 'invalid_contract_basis' using errcode = '22023';
    end if;

    select count(*)::int into v_other_active_on_contract
      from pa.project_vessel
     where contract_id = p_contract_id
       and is_active is true
       and id <> p_project_vessel_id;

    if btrim(p_rules_edition) <> v_cc.class_rules_edition then
      if not (
        (v_cc.contract_kind <> 'original' or v_other_active_on_contract = 0)
        and length(btrim(coalesce(p_basis_note, ''))) >= 3
      ) then
        raise exception 'series_rules_edition_mismatch' using errcode = '22023';
      end if;
    end if;
  else
    if p_contract_id is not null or p_contract_basis is not null or p_option_exercised_date is not null then
      raise exception 'contract_forbidden_for_project_kind' using errcode = '22023';
    end if;
    if length(btrim(coalesce(p_basis_note, ''))) < 3 then
      raise exception 'basis_note_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(btrim(p_reason));

  update pa.project_vessel
     set contract_id = p_contract_id,
         contract_basis = p_contract_basis,
         option_exercised_date = p_option_exercised_date,
         rules_edition = btrim(p_rules_edition),
         basis_note = nullif(btrim(p_basis_note), '')
   where id = p_project_vessel_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'pa.project.vessel_updated',
    'success',
    'pa.project_vessel',
    p_project_vessel_id,
    v_proj.handling_unit_id,
    btrim(p_reason),
    jsonb_build_object(
      'action', 'update',
      'project_id', v_pv.project_id,
      'ship_id', v_pv.ship_id,
      'contract_id', p_contract_id,
      'rules_edition', btrim(p_rules_edition)
    )
  );

  return v_new_ver;
end;
$$;

CREATE OR REPLACE VIEW pa_construction_contracts WITH (security_invoker=true) AS
 SELECT cc.id,
    cc.project_id,
    cc.contract_kind,
    cc.contract_ref,
    cc.signed_date,
    cc.parent_contract_id,
    pcc.contract_ref AS parent_contract_ref,
    cc.class_rules_edition,
    cc.evidence_document_id,
    ( SELECT count(*)::integer AS count
           FROM pa.project_vessel pv
          WHERE pv.contract_id = cc.id AND pv.is_active IS TRUE) AS active_vessel_count,
    cc.created_at,
    cc.created_by,
    cc.updated_at,
    cc.updated_by,
    cc.row_version
   FROM pa.construction_contract cc
     LEFT JOIN pa.construction_contract pcc ON pcc.id = cc.parent_contract_id;

CREATE OR REPLACE VIEW pa_project_parties WITH (security_invoker=true) AS
 SELECT pp.id,
    pp.project_id,
    pp.org_id,
    o.name AS org_name,
    o.org_type,
    pp.party_role,
    pp.created_at,
    pp.created_by,
    pp.updated_at,
    pp.updated_by,
    pp.row_version
   FROM pa.project_party pp
     JOIN party.organization o ON o.id = pp.org_id;

CREATE OR REPLACE VIEW pa_project_vessels WITH (security_invoker=true) AS
 SELECT pv.id,
    pv.project_id,
    pv.ship_id,
    s.name AS ship_name,
    private.ship_identity_label(s.id) AS identity_label,
    s.imo_number,
    s.yard_hull_no,
    s.builder_org_id,
    bo.name AS builder_name,
    s.flag_code,
    s.type_iacs,
    s.type_mms,
    private.pa_scope_col(s.type_mms::text) AS scope_col_code,
    s.status AS ship_status,
    s.contract_date,
    s.keel_laid_date,
    s.delivery_date,
    pv.contract_id,
    cc.contract_ref,
    cc.contract_kind,
    cc.signed_date AS contract_signed_date,
    cc.class_rules_edition AS contract_rules_edition,
    pv.contract_basis,
    pv.option_exercised_date,
    pv.rules_edition,
    pv.basis_note,
    pv.is_active,
        CASE
            WHEN pv.contract_id IS NOT NULL THEN ( SELECT count(*)::integer AS count
               FROM pa.project_vessel pv2
              WHERE pv2.contract_id = pv.contract_id AND pv2.is_active IS TRUE)
            ELSE 1
        END AS series_size,
    pv.created_at,
    pv.created_by,
    pv.updated_at,
    pv.updated_by,
    pv.row_version
   FROM pa.project_vessel pv
     JOIN fleet.ship s ON s.id = pv.ship_id
     LEFT JOIN party.organization bo ON bo.id = s.builder_org_id
     LEFT JOIN pa.construction_contract cc ON cc.id = pv.contract_id;

CREATE OR REPLACE VIEW pa_projects WITH (security_invoker=true) AS
 SELECT p.id,
    p.project_no,
    p.project_kind,
    p.title,
    p.office_unit_id,
    ou.code AS office_unit_code,
    ou.name AS office_unit_name,
    p.handling_unit_id,
    hu.code AS handling_unit_code,
    hu.name AS handling_unit_name,
    p.class_admission_requirement_id,
    p.status,
    p.closed_reason,
    ( SELECT count(*)::integer AS count
           FROM pa.project_vessel pv
          WHERE pv.project_id = p.id AND pv.is_active IS TRUE) AS active_vessel_count,
    ( SELECT count(*)::integer AS count
           FROM pa.construction_contract cc
          WHERE cc.project_id = p.id) AS contract_count,
    ( SELECT o.name
           FROM pa.project_party pp
             JOIN party.organization o ON o.id = pp.org_id
          WHERE pp.project_id = p.id AND pp.party_role = 'applicant'::text
          ORDER BY pp.created_at
         LIMIT 1) AS primary_applicant_name,
    p.created_at,
    p.created_by,
    p.updated_at,
    p.updated_by,
    p.row_version
   FROM pa.project p
     JOIN core.org_unit ou ON ou.id = p.office_unit_id
     JOIN core.org_unit hu ON hu.id = p.handling_unit_id;

REVOKE EXECUTE ON FUNCTION pa_contract_create(p_project_id uuid, p_contract_kind text, p_contract_ref text, p_signed_date date, p_class_rules_edition text, p_parent_contract_id uuid, p_evidence_document_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_contract_update(p_contract_id uuid, p_contract_ref text, p_signed_date date, p_class_rules_edition text, p_evidence_document_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_create(p_project_kind text, p_title text, p_office_unit_id uuid, p_handling_unit_id uuid, p_applicant_org_id uuid, p_class_admission_requirement_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_party_remove(p_project_id uuid, p_party_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_party_set(p_project_id uuid, p_org_id uuid, p_party_role text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_set_status(p_project_id uuid, p_status text, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_update(p_project_id uuid, p_title text, p_office_unit_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_vessel_add(p_project_id uuid, p_ship_id uuid, p_rules_edition text, p_contract_id uuid, p_contract_basis text, p_option_exercised_date date, p_basis_note text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_vessel_deactivate(p_project_vessel_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_project_vessel_update(p_project_vessel_id uuid, p_rules_edition text, p_contract_id uuid, p_contract_basis text, p_option_exercised_date date, p_basis_note text, p_expected_row_version integer, p_reason text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION pa_contract_create(p_project_id uuid, p_contract_kind text, p_contract_ref text, p_signed_date date, p_class_rules_edition text, p_parent_contract_id uuid, p_evidence_document_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_contract_create(p_project_id uuid, p_contract_kind text, p_contract_ref text, p_signed_date date, p_class_rules_edition text, p_parent_contract_id uuid, p_evidence_document_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_contract_update(p_contract_id uuid, p_contract_ref text, p_signed_date date, p_class_rules_edition text, p_evidence_document_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_contract_update(p_contract_id uuid, p_contract_ref text, p_signed_date date, p_class_rules_edition text, p_evidence_document_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_create(p_project_kind text, p_title text, p_office_unit_id uuid, p_handling_unit_id uuid, p_applicant_org_id uuid, p_class_admission_requirement_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_create(p_project_kind text, p_title text, p_office_unit_id uuid, p_handling_unit_id uuid, p_applicant_org_id uuid, p_class_admission_requirement_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_party_remove(p_project_id uuid, p_party_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_party_remove(p_project_id uuid, p_party_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_party_set(p_project_id uuid, p_org_id uuid, p_party_role text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_party_set(p_project_id uuid, p_org_id uuid, p_party_role text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_set_status(p_project_id uuid, p_status text, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_set_status(p_project_id uuid, p_status text, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_update(p_project_id uuid, p_title text, p_office_unit_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_update(p_project_id uuid, p_title text, p_office_unit_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_vessel_add(p_project_id uuid, p_ship_id uuid, p_rules_edition text, p_contract_id uuid, p_contract_basis text, p_option_exercised_date date, p_basis_note text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_vessel_add(p_project_id uuid, p_ship_id uuid, p_rules_edition text, p_contract_id uuid, p_contract_basis text, p_option_exercised_date date, p_basis_note text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_vessel_deactivate(p_project_vessel_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_vessel_deactivate(p_project_vessel_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_project_vessel_update(p_project_vessel_id uuid, p_rules_edition text, p_contract_id uuid, p_contract_basis text, p_option_exercised_date date, p_basis_note text, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_project_vessel_update(p_project_vessel_id uuid, p_rules_edition text, p_contract_id uuid, p_contract_basis text, p_option_exercised_date date, p_basis_note text, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT SELECT ON TABLE pa_construction_contracts TO ext_user;

GRANT SELECT ON TABLE pa_construction_contracts TO int_auditor;

GRANT SELECT ON TABLE pa_construction_contracts TO int_compliance;

GRANT SELECT ON TABLE pa_construction_contracts TO int_coordinator;

GRANT SELECT ON TABLE pa_construction_contracts TO int_finance;

GRANT SELECT ON TABLE pa_construction_contracts TO int_hr;

GRANT SELECT ON TABLE pa_construction_contracts TO int_manager;

GRANT SELECT ON TABLE pa_construction_contracts TO int_surveyor;

GRANT SELECT ON TABLE pa_construction_contracts TO int_sysadmin;

GRANT SELECT ON TABLE pa_construction_contracts TO int_training;

GRANT SELECT ON TABLE pa_construction_contracts TO int_viewer;

GRANT SELECT ON TABLE pa_project_parties TO ext_user;

GRANT SELECT ON TABLE pa_project_parties TO int_auditor;

GRANT SELECT ON TABLE pa_project_parties TO int_compliance;

GRANT SELECT ON TABLE pa_project_parties TO int_coordinator;

GRANT SELECT ON TABLE pa_project_parties TO int_finance;

GRANT SELECT ON TABLE pa_project_parties TO int_hr;

GRANT SELECT ON TABLE pa_project_parties TO int_manager;

GRANT SELECT ON TABLE pa_project_parties TO int_surveyor;

GRANT SELECT ON TABLE pa_project_parties TO int_sysadmin;

GRANT SELECT ON TABLE pa_project_parties TO int_training;

GRANT SELECT ON TABLE pa_project_parties TO int_viewer;

GRANT SELECT ON TABLE pa_project_vessels TO ext_user;

GRANT SELECT ON TABLE pa_project_vessels TO int_auditor;

GRANT SELECT ON TABLE pa_project_vessels TO int_compliance;

GRANT SELECT ON TABLE pa_project_vessels TO int_coordinator;

GRANT SELECT ON TABLE pa_project_vessels TO int_finance;

GRANT SELECT ON TABLE pa_project_vessels TO int_hr;

GRANT SELECT ON TABLE pa_project_vessels TO int_manager;

GRANT SELECT ON TABLE pa_project_vessels TO int_surveyor;

GRANT SELECT ON TABLE pa_project_vessels TO int_sysadmin;

GRANT SELECT ON TABLE pa_project_vessels TO int_training;

GRANT SELECT ON TABLE pa_project_vessels TO int_viewer;

GRANT SELECT ON TABLE pa_projects TO ext_user;

GRANT SELECT ON TABLE pa_projects TO int_auditor;

GRANT SELECT ON TABLE pa_projects TO int_compliance;

GRANT SELECT ON TABLE pa_projects TO int_coordinator;

GRANT SELECT ON TABLE pa_projects TO int_finance;

GRANT SELECT ON TABLE pa_projects TO int_hr;

GRANT SELECT ON TABLE pa_projects TO int_manager;

GRANT SELECT ON TABLE pa_projects TO int_surveyor;

GRANT SELECT ON TABLE pa_projects TO int_sysadmin;

GRANT SELECT ON TABLE pa_projects TO int_training;

GRANT SELECT ON TABLE pa_projects TO int_viewer;

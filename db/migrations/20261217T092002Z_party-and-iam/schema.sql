-- ===== schema: party  (pgschema 1.14.1) =====

set local search_path = party;

CREATE TABLE IF NOT EXISTS organization (
    id uuid DEFAULT uuidv7(),
    name text NOT NULL,
    org_type text NOT NULL,
    status text DEFAULT 'active' NOT NULL,
    responsible_office_unit_id uuid,
    imo_company_number text,
    primary_email text,
    billing_email text,
    primary_phone text,
    emergency_phone_24h text,
    website text,
    registration_no text,
    tax_id text,
    portal_visible_party_roles text[] DEFAULT ARRAY['registered_owner', 'bareboat_charterer', 'doc_company', 'ism_manager', 'isps_operator', 'commercial_operator', 'builder', 'agent', 'mlc_owner'] NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT organization_pkey PRIMARY KEY (id),
    CONSTRAINT organization_billing_email_lower_ck CHECK (billing_email IS NULL OR billing_email = lower(billing_email)),
    CONSTRAINT organization_imo_company_ck CHECK (imo_company_number IS NULL OR private.is_valid_imo_number(imo_company_number)),
    CONSTRAINT organization_org_type_ck CHECK (org_type IN ('company'::text, 'other'::text)),
    CONSTRAINT organization_portal_visible_party_roles_ck CHECK (portal_visible_party_roles <@ ARRAY['registered_owner'::text, 'bareboat_charterer'::text, 'doc_company'::text, 'ism_manager'::text, 'isps_operator'::text, 'commercial_operator'::text, 'builder'::text, 'agent'::text, 'mlc_owner'::text]),
    CONSTRAINT organization_primary_email_lower_ck CHECK (primary_email IS NULL OR primary_email = lower(primary_email)),
    CONSTRAINT organization_status_ck CHECK (status IN ('active'::text, 'inactive'::text))
);

CREATE UNIQUE INDEX IF NOT EXISTS organization_imo_company_uk ON organization (imo_company_number) WHERE (imo_company_number IS NOT NULL) AND (status = 'active'::text);

CREATE INDEX IF NOT EXISTS organization_responsible_office_ix ON organization (responsible_office_unit_id);

ALTER TABLE organization ENABLE ROW LEVEL SECURITY;

CREATE POLICY organization_ext_read ON organization FOR SELECT TO ext_user USING (id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]));

CREATE POLICY organization_staff_read ON organization FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS organization_address (
    id uuid DEFAULT uuidv7(),
    org_id uuid NOT NULL,
    address_type text NOT NULL,
    address_line_1 text NOT NULL,
    address_line_2 text,
    city text NOT NULL,
    state_province text,
    postal_code text,
    country_code varchar(3) NOT NULL,
    is_primary boolean DEFAULT false NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT organization_address_pkey PRIMARY KEY (id),
    CONSTRAINT organization_address_org_id_uk UNIQUE (org_id, id),
    CONSTRAINT organization_address_org_fk FOREIGN KEY (org_id) REFERENCES organization (id),
    CONSTRAINT organization_address_city_ck CHECK (btrim(city) <> ''::text),
    CONSTRAINT organization_address_line1_ck CHECK (btrim(address_line_1) <> ''::text),
    CONSTRAINT organization_address_type_ck CHECK (address_type IN ('registered'::text, 'operations'::text, 'billing'::text)),
    CONSTRAINT organization_address_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid))
);

CREATE INDEX IF NOT EXISTS organization_address_org_ix ON organization_address (org_id);

CREATE UNIQUE INDEX IF NOT EXISTS organization_address_primary_uk ON organization_address (org_id, address_type) WHERE (is_primary AND upper_inf(valid));

ALTER TABLE organization_address ENABLE ROW LEVEL SECURITY;

CREATE POLICY organization_address_ext_read ON organization_address FOR SELECT TO ext_user USING (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]));

CREATE POLICY organization_address_staff_read ON organization_address FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE organization
ADD CONSTRAINT organization_responsible_office_fk FOREIGN KEY (responsible_office_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE organization_address
ADD CONSTRAINT organization_address_country_fk FOREIGN KEY (country_code) REFERENCES core.flag (code);

CREATE OR REPLACE TRIGGER organization_address_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON organization_address
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER organization_address_stamp
    BEFORE INSERT OR UPDATE ON organization_address
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER organization_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON organization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER organization_stamp
    BEFORE INSERT OR UPDATE ON organization
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE organization TO ext_user;

GRANT SELECT ON TABLE organization TO int_auditor;

GRANT SELECT ON TABLE organization TO int_compliance;

GRANT SELECT ON TABLE organization TO int_coordinator;

GRANT SELECT ON TABLE organization TO int_finance;

GRANT SELECT ON TABLE organization TO int_hr;

GRANT SELECT ON TABLE organization TO int_manager;

GRANT SELECT ON TABLE organization TO int_surveyor;

GRANT SELECT ON TABLE organization TO int_sysadmin;

GRANT SELECT ON TABLE organization TO int_training;

GRANT SELECT ON TABLE organization TO int_viewer;

GRANT SELECT ON TABLE organization_address TO ext_user;

GRANT SELECT ON TABLE organization_address TO int_auditor;

GRANT SELECT ON TABLE organization_address TO int_compliance;

GRANT SELECT ON TABLE organization_address TO int_coordinator;

GRANT SELECT ON TABLE organization_address TO int_finance;

GRANT SELECT ON TABLE organization_address TO int_hr;

GRANT SELECT ON TABLE organization_address TO int_manager;

GRANT SELECT ON TABLE organization_address TO int_surveyor;

GRANT SELECT ON TABLE organization_address TO int_sysadmin;

GRANT SELECT ON TABLE organization_address TO int_training;

GRANT SELECT ON TABLE organization_address TO int_viewer;

-- ===== schema: iam  (pgschema 1.14.1) =====

set local search_path = iam;

CREATE TABLE IF NOT EXISTS app_user (
    id uuid DEFAULT uuidv7(),
    kind text NOT NULL,
    display_name text NOT NULL,
    email text,
    email_verified_at timestamptz,
    status text DEFAULT 'invited' NOT NULL,
    entra_tenant_id uuid,
    entra_object_id uuid,
    service_name text,
    preferred_locale text DEFAULT 'en' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT app_user_pkey PRIMARY KEY (id),
    CONSTRAINT app_user_entra_uk UNIQUE (entra_tenant_id, entra_object_id),
    CONSTRAINT app_user_id_kind_uk UNIQUE (id, kind),
    CONSTRAINT app_user_service_uk UNIQUE (service_name),
    CONSTRAINT app_user_email_lower_ck CHECK (email IS NULL OR email = lower(email)),
    CONSTRAINT app_user_kind_ck CHECK (kind IN ('internal'::text, 'external'::text, 'service'::text)),
    CONSTRAINT app_user_kind_shape_ck CHECK (kind = 'internal'::text AND entra_tenant_id IS NOT NULL AND entra_object_id IS NOT NULL AND service_name IS NULL OR kind = 'external'::text AND entra_tenant_id IS NULL AND entra_object_id IS NULL AND service_name IS NULL AND email IS NOT NULL OR kind = 'service'::text AND service_name IS NOT NULL AND entra_tenant_id IS NULL AND entra_object_id IS NULL AND email IS NULL AND (status IN ('active'::text, 'deactivated'::text))),
    CONSTRAINT app_user_status_ck CHECK (status IN ('invited'::text, 'active'::text, 'suspended'::text, 'deactivated'::text))
);

CREATE UNIQUE INDEX IF NOT EXISTS app_user_ext_email_uk ON app_user (email) WHERE (kind = 'external'::text) AND (status <> 'deactivated'::text);

CREATE INDEX IF NOT EXISTS app_user_internal_search_tsv_ix ON app_user USING gin (to_tsvector('simple'::regconfig, (COALESCE(display_name, ''::text) || ' '::text) || COALESCE(email, ''::text))) WHERE (kind = 'internal'::text) AND (status IN ('active'::text, 'invited'::text));

ALTER TABLE app_user ENABLE ROW LEVEL SECURITY;

CREATE POLICY app_user_admin_read ON app_user FOR SELECT TO int_hr, int_sysadmin USING (true);

CREATE POLICY app_user_internal_read ON app_user FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_manager, int_surveyor, int_training, int_viewer USING ((kind = 'internal') AND (status = ANY (ARRAY['active', 'invited'])));

CREATE TABLE IF NOT EXISTS break_glass_account (
    user_id uuid,
    label text NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    activated_at timestamptz,
    valid_until timestamptz,
    reason text,
    last_drill_at timestamptz,
    CONSTRAINT break_glass_account_pkey PRIMARY KEY (user_id),
    CONSTRAINT break_glass_account_user_fk FOREIGN KEY (user_id) REFERENCES app_user (id),
    CONSTRAINT break_glass_account_cap_ck CHECK (valid_until IS NULL OR valid_until <= (activated_at + '04:00:00'::interval)),
    CONSTRAINT break_glass_account_label_ck CHECK (btrim(label) <> ''::text),
    CONSTRAINT break_glass_account_window_ck CHECK (activated_at IS NULL AND valid_until IS NULL AND reason IS NULL OR activated_at IS NOT NULL AND valid_until IS NOT NULL AND reason IS NOT NULL AND btrim(reason) <> ''::text),
    CONSTRAINT break_glass_account_window_order_ck CHECK (valid_until IS NULL OR valid_until > activated_at)
);

ALTER TABLE break_glass_account ENABLE ROW LEVEL SECURITY;

CREATE POLICY break_glass_account_compliance_read ON break_glass_account FOR SELECT TO int_compliance, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS break_glass_forbidden_action (
    action_code text,
    description text NOT NULL,
    CONSTRAINT break_glass_forbidden_action_pkey PRIMARY KEY (action_code),
    CONSTRAINT break_glass_forbidden_action_code_ck CHECK (btrim(action_code) <> ''::text),
    CONSTRAINT break_glass_forbidden_action_description_ck CHECK (btrim(description) <> ''::text)
);

ALTER TABLE break_glass_forbidden_action ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS capability (
    action_code text,
    role text,
    description text,
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT capability_pk PRIMARY KEY (action_code, role),
    CONSTRAINT capability_action_ck CHECK (btrim(action_code) <> ''::text),
    CONSTRAINT capability_role_ck CHECK (btrim(role) <> ''::text)
);

ALTER TABLE capability ENABLE ROW LEVEL SECURITY;

CREATE POLICY capability_authenticated_read ON capability FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training USING (true);

CREATE TABLE IF NOT EXISTS db_role (
    role_name text,
    kind text NOT NULL,
    description text NOT NULL,
    CONSTRAINT db_role_pk PRIMARY KEY (role_name),
    CONSTRAINT db_role_kind_ck CHECK (kind IN ('anon'::text, 'external'::text, 'internal'::text))
);

ALTER TABLE db_role ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_family (
    code text,
    label_en text NOT NULL,
    label_zh text,
    CONSTRAINT job_family_pk PRIMARY KEY (code)
);

ALTER TABLE job_family ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS authority_rule (
    id uuid DEFAULT uuidv7(),
    action_code text NOT NULL,
    db_role text NOT NULL,
    job_family text,
    unit_type text,
    min_grade integer NOT NULL,
    max_amount numeric(18,2),
    currency character(3),
    requires_qualification boolean DEFAULT false NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    note text,
    CONSTRAINT authority_rule_pkey PRIMARY KEY (id),
    CONSTRAINT authority_rule_family_fk FOREIGN KEY (job_family) REFERENCES job_family (code),
    CONSTRAINT authority_rule_role_fk FOREIGN KEY (db_role) REFERENCES db_role (role_name),
    CONSTRAINT authority_rule_amount_ck CHECK ((max_amount IS NULL) = (currency IS NULL)),
    CONSTRAINT authority_rule_min_grade_ck CHECK (min_grade >= 1),
    CONSTRAINT authority_rule_sysadmin_ck CHECK (NOT (db_role = 'int_sysadmin'::text AND (action_code IN ('survey.request.triage'::text, 'survey.job.assign'::text, 'survey.report.release'::text, 'survey.report.countersign'::text, 'audit_trail.report.release'::text, 'billing.credit_note.approve'::text, 'hr.position.set'::text, 'qual.grant'::text, 'qual.revoke'::text, 'cert.issue'::text, 'cert.cancel'::text, 'cert.revoke'::text, 'compliance.record.hold'::text))))
);

CREATE INDEX IF NOT EXISTS authority_rule_action_ix ON authority_rule (action_code, db_role);

ALTER TABLE authority_rule ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS default_role_rule (
    id uuid DEFAULT uuidv7(),
    unit_type text,
    unit_function text,
    job_family text,
    min_grade integer NOT NULL,
    max_grade integer NOT NULL,
    db_role text NOT NULL,
    scope_target text NOT NULL,
    CONSTRAINT default_role_rule_pkey PRIMARY KEY (id),
    CONSTRAINT default_role_rule_family_fk FOREIGN KEY (job_family) REFERENCES job_family (code),
    CONSTRAINT default_role_rule_role_fk FOREIGN KEY (db_role) REFERENCES db_role (role_name),
    CONSTRAINT default_role_rule_grade_ck CHECK (min_grade <= max_grade),
    CONSTRAINT default_role_rule_scope_ck CHECK (scope_target IN ('own_unit'::text, 'parent_unit'::text, 'global'::text))
);

ALTER TABLE default_role_rule ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_grade (
    grade integer,
    label_en text NOT NULL,
    CONSTRAINT job_grade_pk PRIMARY KEY (grade),
    CONSTRAINT job_grade_range_ck CHECK (grade >= 0 AND grade <= 8)
);

ALTER TABLE job_grade ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_title (
    code text,
    label_en text NOT NULL,
    label_zh text,
    job_family text,
    grade integer NOT NULL,
    active boolean DEFAULT true NOT NULL,
    CONSTRAINT job_title_pk PRIMARY KEY (code),
    CONSTRAINT job_title_family_fk FOREIGN KEY (job_family) REFERENCES job_family (code),
    CONSTRAINT job_title_grade_fk FOREIGN KEY (grade) REFERENCES job_grade (grade)
);

ALTER TABLE job_title ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_title_read ON job_title FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS login_attempt (
    id bigint GENERATED ALWAYS AS IDENTITY,
    at timestamptz DEFAULT now() NOT NULL,
    login_name text,
    client_ip inet,
    outcome text NOT NULL,
    reason text,
    CONSTRAINT login_attempt_pk PRIMARY KEY (id),
    CONSTRAINT login_attempt_name_lower_ck CHECK (login_name IS NULL OR login_name = lower(login_name))
);

CREATE INDEX IF NOT EXISTS login_attempt_ip_at_ix ON login_attempt (client_ip, at);

CREATE INDEX IF NOT EXISTS login_attempt_name_at_ix ON login_attempt (login_name, at);

ALTER TABLE login_attempt ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS one_time_token (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    purpose text NOT NULL,
    token_hash bytea NOT NULL,
    expires_at timestamptz NOT NULL,
    used_at timestamptz,
    created_by uuid,
    CONSTRAINT one_time_token_pkey PRIMARY KEY (id),
    CONSTRAINT one_time_token_hash_uk UNIQUE (token_hash),
    CONSTRAINT one_time_token_created_by_fk FOREIGN KEY (created_by) REFERENCES app_user (id),
    CONSTRAINT one_time_token_user_fk FOREIGN KEY (user_id) REFERENCES app_user (id),
    CONSTRAINT one_time_token_purpose_ck CHECK (purpose IN ('invite'::text, 'password_reset'::text))
);

ALTER TABLE one_time_token ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS org_membership (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    user_kind text DEFAULT 'external' NOT NULL,
    org_id uuid NOT NULL,
    member_role text NOT NULL,
    maritime_designation text DEFAULT 'general' NOT NULL,
    job_title text,
    department text,
    work_email text,
    work_phone text,
    emergency_phone_24h text,
    office_address_id uuid,
    based_port_code text,
    is_primary_contact boolean DEFAULT false NOT NULL,
    notify_survey_updates boolean DEFAULT true NOT NULL,
    notify_certificate_alerts boolean DEFAULT true NOT NULL,
    notify_billing boolean DEFAULT false NOT NULL,
    authorization_ref text,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    granted_by uuid NOT NULL,
    revoked_at timestamptz,
    revoked_by uuid,
    CONSTRAINT org_membership_pkey PRIMARY KEY (id),
    CONSTRAINT org_membership_granted_by_fk FOREIGN KEY (granted_by) REFERENCES app_user (id),
    CONSTRAINT org_membership_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES app_user (id),
    CONSTRAINT org_membership_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT org_membership_designation_ck CHECK (maritime_designation IN ('dpa'::text, 'alternate_dpa'::text, 'cso'::text, 'technical_superintendent'::text, 'marine_superintendent'::text, 'fleet_manager'::text, 'port_agent'::text, 'crew_mlc_manager'::text, 'finance_billing'::text, 'authorized_signatory'::text, 'general'::text)),
    CONSTRAINT org_membership_role_ck CHECK (member_role IN ('org_admin'::text, 'requester'::text, 'viewer'::text)),
    CONSTRAINT org_membership_user_kind_ck CHECK (user_kind = 'external'::text),
    CONSTRAINT org_membership_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT org_membership_work_email_lower_ck CHECK (work_email IS NULL OR work_email = lower(work_email)),
    CONSTRAINT org_membership_ex EXCLUDE USING gist (user_id WITH =, org_id WITH =, valid WITH &&) WHERE (revoked_at IS NULL),
    CONSTRAINT org_membership_single_admin_ex EXCLUDE USING gist (org_id WITH =, valid WITH &&) WHERE (member_role = 'org_admin'::text AND revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS org_membership_org_active_ix ON org_membership (org_id, member_role) WHERE (revoked_at IS NULL);

CREATE UNIQUE INDEX IF NOT EXISTS org_membership_primary_contact_uk ON org_membership (org_id) WHERE (is_primary_contact AND (revoked_at IS NULL));

ALTER TABLE org_membership ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_membership_admin_read ON org_membership FOR SELECT TO int_compliance, int_sysadmin USING (true);

CREATE POLICY org_membership_ext_read ON org_membership FOR SELECT TO ext_user USING ((user_id = private.uid()) AND (revoked_at IS NULL) AND (valid @> now()));

CREATE POLICY org_membership_staff_read ON org_membership FOR SELECT TO int_coordinator, int_manager USING (( SELECT s.is_global FROM private.my_scope() s(is_global, unit_ids)) OR (EXISTS ( SELECT 1 FROM party.organization o WHERE ((o.id = org_membership.org_id) AND (o.responsible_office_unit_id = ANY (private.my_units()))))));

CREATE TABLE IF NOT EXISTS password_credential (
    user_id uuid,
    user_kind text DEFAULT 'external' NOT NULL,
    hash text NOT NULL,
    set_at timestamptz DEFAULT now() NOT NULL,
    must_change boolean DEFAULT false NOT NULL,
    CONSTRAINT password_credential_pk PRIMARY KEY (user_id),
    CONSTRAINT password_credential_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT password_credential_user_kind_ck CHECK (user_kind = 'external'::text)
);

ALTER TABLE password_credential ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS pre_auth_session (
    id text,
    data jsonb DEFAULT '{}' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    expires_at timestamptz DEFAULT (now() + '00:10:00'::interval) NOT NULL,
    CONSTRAINT pre_auth_session_pkey PRIMARY KEY (id),
    CONSTRAINT pre_auth_session_id_ck CHECK (btrim(id) <> ''::text)
);

CREATE INDEX IF NOT EXISTS pre_auth_session_expires_ix ON pre_auth_session (expires_at);

ALTER TABLE pre_auth_session ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS privileged_change (
    id uuid DEFAULT uuidv7(),
    change_kind text NOT NULL,
    target_entity_type text NOT NULL,
    target_entity_id uuid,
    target_user_id uuid,
    payload jsonb DEFAULT '{}' NOT NULL,
    reason text NOT NULL,
    status text DEFAULT 'pending' NOT NULL,
    proposed_by uuid NOT NULL,
    proposed_at timestamptz DEFAULT now() NOT NULL,
    expires_at timestamptz DEFAULT (now() + '7 days'::interval) NOT NULL,
    decided_by uuid,
    decided_at timestamptz,
    decision_note text,
    executed_at timestamptz,
    execution_result jsonb,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT privileged_change_pkey PRIMARY KEY (id),
    CONSTRAINT privileged_change_decided_by_fk FOREIGN KEY (decided_by) REFERENCES app_user (id),
    CONSTRAINT privileged_change_proposed_by_fk FOREIGN KEY (proposed_by) REFERENCES app_user (id),
    CONSTRAINT privileged_change_target_user_fk FOREIGN KEY (target_user_id) REFERENCES app_user (id),
    CONSTRAINT privileged_change_kind_ck CHECK (change_kind IN ('role_grant'::text, 'role_revoke'::text, 'competence_bypass'::text, 'authority_rule_change'::text, 'break_glass_register'::text, 'staff_matrix_override'::text)),
    CONSTRAINT privileged_change_reason_ck CHECK (btrim(reason) <> ''::text),
    CONSTRAINT privileged_change_sod_approver_ck CHECK (decided_by IS NULL OR decided_by <> proposed_by),
    CONSTRAINT privileged_change_sod_approver_target_ck CHECK (decided_by IS NULL OR target_user_id IS NULL OR decided_by <> target_user_id),
    CONSTRAINT privileged_change_sod_proposer_target_ck CHECK (target_user_id IS NULL OR proposed_by <> target_user_id),
    CONSTRAINT privileged_change_status_ck CHECK (status IN ('pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text, 'expired'::text))
);

CREATE INDEX IF NOT EXISTS privileged_change_kind_ix ON privileged_change (change_kind, status);

CREATE INDEX IF NOT EXISTS privileged_change_status_ix ON privileged_change (status, proposed_at DESC);

CREATE INDEX IF NOT EXISTS privileged_change_target_user_ix ON privileged_change (target_user_id) WHERE (target_user_id IS NOT NULL);

ALTER TABLE privileged_change ENABLE ROW LEVEL SECURITY;

CREATE POLICY privileged_change_governance_read ON privileged_change FOR SELECT TO int_compliance, int_hr, int_manager, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS session (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    user_kind text NOT NULL,
    active_role text NOT NULL,
    auth_method text NOT NULL,
    data jsonb DEFAULT '{}' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    last_seen_at timestamptz DEFAULT now() NOT NULL,
    idle_expires_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    revoke_reason text,
    client_ip inet,
    user_agent text,
    CONSTRAINT session_pkey PRIMARY KEY (id),
    CONSTRAINT session_role_fk FOREIGN KEY (active_role) REFERENCES db_role (role_name),
    CONSTRAINT session_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT session_auth_method_ck CHECK (auth_method IN ('entra'::text, 'microsoft'::text, 'google'::text, 'pwd'::text)),
    CONSTRAINT session_external_role_ck CHECK ((user_kind = 'external'::text) = (active_role = 'ext_user'::text)),
    CONSTRAINT session_user_kind_ck CHECK (user_kind IN ('internal'::text, 'external'::text))
);

CREATE INDEX IF NOT EXISTS session_user_active_ix ON session (user_id) WHERE (revoked_at IS NULL);

ALTER TABLE session ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS staff_position (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    user_kind text DEFAULT 'internal' NOT NULL,
    job_title_code text NOT NULL,
    job_family text NOT NULL,
    unit_id uuid NOT NULL,
    line_manager_id uuid,
    valid tstzrange NOT NULL,
    set_by uuid NOT NULL,
    reason text NOT NULL,
    CONSTRAINT staff_position_pkey PRIMARY KEY (id),
    CONSTRAINT staff_position_family_fk FOREIGN KEY (job_family) REFERENCES job_family (code),
    CONSTRAINT staff_position_line_manager_fk FOREIGN KEY (line_manager_id) REFERENCES app_user (id),
    CONSTRAINT staff_position_set_by_fk FOREIGN KEY (set_by) REFERENCES app_user (id),
    CONSTRAINT staff_position_title_fk FOREIGN KEY (job_title_code) REFERENCES job_title (code),
    CONSTRAINT staff_position_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT staff_position_line_manager_ck CHECK (line_manager_id IS DISTINCT FROM user_id),
    CONSTRAINT staff_position_set_by_ck CHECK (set_by <> user_id),
    CONSTRAINT staff_position_user_kind_ck CHECK (user_kind = 'internal'::text),
    CONSTRAINT staff_position_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT staff_position_ex EXCLUDE USING gist (user_id WITH =, valid WITH &&)
);

CREATE INDEX IF NOT EXISTS staff_position_active_mgr_ix ON staff_position (line_manager_id, user_id) WHERE (line_manager_id IS NOT NULL) AND (NOT isempty(valid));

CREATE INDEX IF NOT EXISTS staff_position_active_unit_ix ON staff_position (unit_id, user_id) WHERE (NOT isempty(valid));

CREATE INDEX IF NOT EXISTS staff_position_line_manager_ix ON staff_position (line_manager_id);

CREATE INDEX IF NOT EXISTS staff_position_unit_ix ON staff_position (unit_id);

ALTER TABLE staff_position ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_position_admin_read ON staff_position FOR SELECT TO int_hr USING (true);

CREATE POLICY staff_position_staff_read ON staff_position FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (valid @> now());

CREATE TABLE IF NOT EXISTS position_proposal (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    user_kind text DEFAULT 'internal' NOT NULL,
    job_title_code text,
    unit_id uuid,
    entra_job_title text,
    entra_department text,
    entra_office text,
    source text DEFAULT 'entra' NOT NULL,
    source_payload jsonb DEFAULT '{}' NOT NULL,
    status text DEFAULT 'pending' NOT NULL,
    proposed_at timestamptz DEFAULT now() NOT NULL,
    decided_at timestamptz,
    decided_by uuid,
    decision_reason text,
    staff_position_id uuid,
    proposed_by uuid,
    line_manager_id uuid,
    entra_manager_oid uuid,
    proposal_kind text DEFAULT 'initial' NOT NULL,
    CONSTRAINT position_proposal_pkey PRIMARY KEY (id),
    CONSTRAINT position_proposal_decided_by_fk FOREIGN KEY (decided_by) REFERENCES app_user (id),
    CONSTRAINT position_proposal_manager_fk FOREIGN KEY (line_manager_id) REFERENCES app_user (id),
    CONSTRAINT position_proposal_position_fk FOREIGN KEY (staff_position_id) REFERENCES staff_position (id),
    CONSTRAINT position_proposal_proposed_by_fk FOREIGN KEY (proposed_by) REFERENCES app_user (id),
    CONSTRAINT position_proposal_title_fk FOREIGN KEY (job_title_code) REFERENCES job_title (code),
    CONSTRAINT position_proposal_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT position_proposal_decision_ck CHECK ((status = 'pending'::text) = (decided_at IS NULL) AND (status <> 'rejected'::text OR staff_position_id IS NULL)),
    CONSTRAINT position_proposal_kind_ck CHECK (proposal_kind IN ('initial'::text, 'transfer_drift'::text)),
    CONSTRAINT position_proposal_source_ck CHECK (source IN ('entra'::text, 'hr'::text)),
    CONSTRAINT position_proposal_status_ck CHECK (status IN ('pending'::text, 'confirmed'::text, 'rejected'::text)),
    CONSTRAINT position_proposal_user_kind_ck CHECK (user_kind = 'internal'::text)
);

CREATE UNIQUE INDEX IF NOT EXISTS position_proposal_pending_ix ON position_proposal (user_id) WHERE (status = 'pending'::text);

CREATE INDEX IF NOT EXISTS position_proposal_status_ix ON position_proposal (status, proposed_at);

ALTER TABLE position_proposal ENABLE ROW LEVEL SECURITY;

CREATE POLICY position_proposal_hr_read ON position_proposal FOR SELECT TO int_hr, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS role_assignment (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    user_kind text DEFAULT 'internal' NOT NULL,
    db_role text NOT NULL,
    scope_type text NOT NULL,
    scope_unit_id uuid,
    source text NOT NULL,
    position_id uuid,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    granted_by uuid NOT NULL,
    grant_reason text NOT NULL,
    revoked_at timestamptz,
    revoked_by uuid,
    revoke_reason text,
    CONSTRAINT role_assignment_pkey PRIMARY KEY (id),
    CONSTRAINT role_assignment_granted_by_fk FOREIGN KEY (granted_by) REFERENCES app_user (id),
    CONSTRAINT role_assignment_position_fk FOREIGN KEY (position_id) REFERENCES staff_position (id),
    CONSTRAINT role_assignment_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES app_user (id),
    CONSTRAINT role_assignment_role_fk FOREIGN KEY (db_role) REFERENCES db_role (role_name),
    CONSTRAINT role_assignment_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT role_assignment_granted_by_ck CHECK (granted_by <> user_id OR source = 'break_glass'::text AND db_role = 'int_sysadmin'::text AND scope_type = 'global'::text),
    CONSTRAINT role_assignment_scope_ck CHECK ((scope_type = 'global'::text) = (scope_unit_id IS NULL)),
    CONSTRAINT role_assignment_scope_type_ck CHECK (scope_type IN ('global'::text, 'unit'::text)),
    CONSTRAINT role_assignment_source_ck CHECK (source IN ('position'::text, 'manual'::text, 'break_glass'::text)),
    CONSTRAINT role_assignment_source_position_ck CHECK ((source = 'position'::text) = (position_id IS NOT NULL)),
    CONSTRAINT role_assignment_user_kind_ck CHECK (user_kind = 'internal'::text),
    CONSTRAINT role_assignment_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT role_assignment_ex EXCLUDE USING gist (user_id WITH =, db_role WITH =, COALESCE(scope_unit_id, '00000000-0000-0000-0000-000000000000'::uuid) WITH =, valid WITH &&) WHERE (revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS role_assignment_active_ix ON role_assignment (user_id, db_role) WHERE (revoked_at IS NULL);

ALTER TABLE role_assignment ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS step_up_attempt (
    id bigint GENERATED ALWAYS AS IDENTITY,
    at timestamptz DEFAULT now() NOT NULL,
    user_id text NOT NULL,
    client_ip text NOT NULL,
    session_id text,
    outcome text NOT NULL,
    CONSTRAINT step_up_attempt_pk PRIMARY KEY (id),
    CONSTRAINT step_up_attempt_outcome_ck CHECK (outcome IN ('success'::text, 'failure'::text))
);

CREATE INDEX IF NOT EXISTS step_up_attempt_at_ix ON step_up_attempt (at);

CREATE INDEX IF NOT EXISTS step_up_attempt_user_at_ix ON step_up_attempt (user_id, at);

ALTER TABLE step_up_attempt ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS totp_credential (
    user_id uuid,
    user_kind text DEFAULT 'external' NOT NULL,
    secret bytea NOT NULL,
    digits integer DEFAULT 6 NOT NULL,
    period integer DEFAULT 30 NOT NULL,
    algorithm text DEFAULT 'sha1' NOT NULL,
    enrolled_at timestamptz DEFAULT now() NOT NULL,
    confirmed_at timestamptz,
    last_step bigint,
    failed_attempts integer DEFAULT 0 NOT NULL,
    locked_until timestamptz,
    CONSTRAINT totp_credential_pk PRIMARY KEY (user_id),
    CONSTRAINT totp_credential_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT totp_credential_algorithm_ck CHECK (algorithm IN ('sha1'::text, 'sha256'::text, 'sha512'::text)),
    CONSTRAINT totp_credential_digits_ck CHECK (digits >= 6 AND digits <= 8),
    CONSTRAINT totp_credential_period_ck CHECK (period >= 15 AND period <= 120),
    CONSTRAINT totp_credential_secret_ck CHECK (octet_length(secret) >= 10),
    CONSTRAINT totp_credential_user_kind_ck CHECK (user_kind = 'external'::text)
);

ALTER TABLE totp_credential ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS user_contact (
    user_id uuid,
    user_kind text DEFAULT 'external' NOT NULL,
    salutation text,
    mobile_phone text,
    alternate_phone text,
    timezone text DEFAULT 'UTC' NOT NULL,
    mailing_address_line_1 text,
    mailing_address_line_2 text,
    mailing_city text,
    mailing_state_province text,
    mailing_postal_code text,
    mailing_country_code varchar(3),
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT user_contact_pkey PRIMARY KEY (user_id),
    CONSTRAINT user_contact_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT user_contact_timezone_ck CHECK (btrim(timezone) <> ''::text),
    CONSTRAINT user_contact_user_kind_ck CHECK (user_kind = 'external'::text)
);

ALTER TABLE user_contact ENABLE ROW LEVEL SECURITY;

CREATE POLICY user_contact_ext_read ON user_contact FOR SELECT TO ext_user USING ((user_id = private.uid()) OR private.shares_active_org(user_id));

CREATE POLICY user_contact_staff_read ON user_contact FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_manager, int_surveyor, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS user_identity (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    user_kind text DEFAULT 'external' NOT NULL,
    provider text NOT NULL,
    issuer text NOT NULL,
    subject text NOT NULL,
    tenant_id uuid,
    object_id uuid,
    email_at_link text,
    linked_at timestamptz DEFAULT now() NOT NULL,
    last_used_at timestamptz,
    unlinked_at timestamptz,
    CONSTRAINT user_identity_pkey PRIMARY KEY (id),
    CONSTRAINT user_identity_user_fk FOREIGN KEY (user_id, user_kind) REFERENCES app_user (id, kind),
    CONSTRAINT user_identity_email_lower_ck CHECK (email_at_link IS NULL OR email_at_link = lower(email_at_link)),
    CONSTRAINT user_identity_provider_ck CHECK (provider IN ('microsoft'::text, 'google'::text)),
    CONSTRAINT user_identity_user_kind_ck CHECK (user_kind = 'external'::text)
);

CREATE UNIQUE INDEX IF NOT EXISTS user_identity_active_uk ON user_identity (issuer, subject) WHERE (unlinked_at IS NULL);

ALTER TABLE user_identity ENABLE ROW LEVEL SECURITY;

ALTER TABLE authority_rule
ADD CONSTRAINT authority_rule_unit_type_fk FOREIGN KEY (unit_type) REFERENCES core.org_unit_type (code);

ALTER TABLE default_role_rule
ADD CONSTRAINT default_role_rule_unit_type_fk FOREIGN KEY (unit_type) REFERENCES core.org_unit_type (code);

ALTER TABLE org_membership
ADD CONSTRAINT org_membership_office_address_fk FOREIGN KEY (org_id, office_address_id) REFERENCES party.organization_address (org_id, id);

ALTER TABLE org_membership
ADD CONSTRAINT org_membership_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id);

ALTER TABLE position_proposal
ADD CONSTRAINT position_proposal_unit_fk FOREIGN KEY (unit_id) REFERENCES core.org_unit (id);

ALTER TABLE role_assignment
ADD CONSTRAINT role_assignment_unit_fk FOREIGN KEY (scope_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE staff_position
ADD CONSTRAINT staff_position_unit_fk FOREIGN KEY (unit_id) REFERENCES core.org_unit (id);

ALTER TABLE user_contact
ADD CONSTRAINT user_contact_country_fk FOREIGN KEY (mailing_country_code) REFERENCES core.flag (code);

CREATE OR REPLACE TRIGGER app_user_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON app_user
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER app_user_revoke_sessions
    AFTER UPDATE OF status ON app_user
    FOR EACH ROW
    EXECUTE FUNCTION private.app_user_revoke_sessions();

CREATE OR REPLACE TRIGGER app_user_stamp
    BEFORE INSERT OR UPDATE ON app_user
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER break_glass_account_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON break_glass_account
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER one_time_token_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON one_time_token
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER org_membership_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON org_membership
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER password_credential_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON password_credential
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER position_proposal_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON position_proposal
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER privileged_change_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON privileged_change
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER privileged_change_stamp
    BEFORE INSERT OR UPDATE ON privileged_change
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER role_assignment_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON role_assignment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER role_assignment_sod
    BEFORE INSERT OR UPDATE ON role_assignment
    FOR EACH ROW
    EXECUTE FUNCTION private.role_assignment_sod();

CREATE OR REPLACE TRIGGER staff_position_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_position
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER totp_credential_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON totp_credential
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER user_contact_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON user_contact
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER user_contact_stamp
    BEFORE INSERT OR UPDATE ON user_contact
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER user_identity_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON user_identity
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

GRANT SELECT ON TABLE app_user TO int_hr;

GRANT SELECT ON TABLE app_user TO int_sysadmin;

GRANT SELECT ON TABLE break_glass_account TO int_compliance;

GRANT SELECT ON TABLE break_glass_account TO int_sysadmin;

GRANT SELECT ON TABLE capability TO ext_user;

GRANT SELECT ON TABLE capability TO int_auditor;

GRANT SELECT ON TABLE capability TO int_compliance;

GRANT SELECT ON TABLE capability TO int_coordinator;

GRANT SELECT ON TABLE capability TO int_finance;

GRANT SELECT ON TABLE capability TO int_hr;

GRANT SELECT ON TABLE capability TO int_manager;

GRANT SELECT ON TABLE capability TO int_surveyor;

GRANT SELECT ON TABLE capability TO int_sysadmin;

GRANT SELECT ON TABLE capability TO int_training;

GRANT SELECT ON TABLE job_title TO int_hr;

GRANT SELECT ON TABLE org_membership TO ext_user;

GRANT SELECT ON TABLE org_membership TO int_compliance;

GRANT SELECT ON TABLE org_membership TO int_coordinator;

GRANT SELECT ON TABLE org_membership TO int_manager;

GRANT SELECT ON TABLE org_membership TO int_sysadmin;

GRANT SELECT ON TABLE position_proposal TO int_hr;

GRANT SELECT ON TABLE position_proposal TO int_sysadmin;

GRANT SELECT ON TABLE privileged_change TO int_compliance;

GRANT SELECT ON TABLE privileged_change TO int_hr;

GRANT SELECT ON TABLE privileged_change TO int_manager;

GRANT SELECT ON TABLE privileged_change TO int_sysadmin;

GRANT SELECT ON TABLE staff_position TO int_hr;

GRANT SELECT ON TABLE user_contact TO ext_user;

GRANT SELECT ON TABLE user_contact TO int_auditor;

GRANT SELECT ON TABLE user_contact TO int_compliance;

GRANT SELECT ON TABLE user_contact TO int_coordinator;

GRANT SELECT ON TABLE user_contact TO int_manager;

GRANT SELECT ON TABLE user_contact TO int_surveyor;

GRANT SELECT ON TABLE user_contact TO int_sysadmin;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_auditor;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_compliance;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_coordinator;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_finance;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_manager;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_surveyor;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_training;

GRANT SELECT (display_name, email, id, kind, status) ON TABLE app_user TO int_viewer;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_auditor;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_compliance;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_coordinator;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_finance;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_manager;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_surveyor;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_sysadmin;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_training;

GRANT SELECT (active, code, job_family, label_en, label_zh) ON TABLE job_title TO int_viewer;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_auditor;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_compliance;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_coordinator;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_finance;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_manager;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_surveyor;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_sysadmin;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_training;

GRANT SELECT (id, job_family, job_title_code, reason, set_by, unit_id, user_id, user_kind, valid) ON TABLE staff_position TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE SEQUENCE IF NOT EXISTS certificate_no_seq START WITH 100000;

CREATE SEQUENCE IF NOT EXISTS class_number_seq AS integer START WITH 10000;

CREATE TABLE IF NOT EXISTS ship (
    id uuid DEFAULT uuidv7(),
    class_number integer DEFAULT nextval('class_number_seq'::regclass) NOT NULL,
    imo_number text NOT NULL,
    name text NOT NULL,
    previous_names varchar(500),
    gross_tonnage numeric(9,2),
    build_year integer,
    build_date date,
    commissioning_date date,
    keel_laid_date date,
    contract_date date,
    class_entry_date date,
    administration_type varchar(2) DEFAULT 'C' NOT NULL,
    classed_by varchar(20),
    port_of_registry varchar(50),
    date_of_registry date,
    registry_number varchar(20),
    call_sign varchar(10),
    official_number varchar(10),
    type_iacs varchar(2) DEFAULT 'BC' NOT NULL,
    type_other varchar(50),
    type_mms varchar(2) DEFAULT 'OC' NOT NULL,
    class_status varchar(2),
    national_tons numeric(9,2),
    deadweight integer,
    flag_code varchar(3) DEFAULT 'PA' NOT NULL,
    mmsi_number varchar(10),
    main_class varchar(30),
    net_tons numeric(9,2),
    light_ship numeric(9,2),
    ballast_capacity numeric(9,2),
    equipment_number integer,
    length numeric(9,2),
    length_oa numeric(9,2),
    length_bp numeric(9,2),
    moulded_depth numeric(9,2),
    moulded_breadth numeric(9,2),
    moulded_draft numeric(9,2),
    design_draft numeric(9,2),
    dual_class varchar(20),
    signal_letter varchar(10),
    breakdown_template_id integer,
    status varchar(20) DEFAULT 'in_service' NOT NULL,
    responsible_mts_unit_id uuid,
    responsible_office_unit_id uuid,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_pk PRIMARY KEY (id),
    CONSTRAINT ship_class_number_uk UNIQUE (class_number),
    CONSTRAINT ship_imo_number_uk UNIQUE (imo_number),
    CONSTRAINT ship_build_year_ck CHECK (build_year IS NULL OR build_year >= 1900 AND build_year <= 2100),
    CONSTRAINT ship_gross_tonnage_ck CHECK (gross_tonnage IS NULL OR gross_tonnage > 0::numeric),
    CONSTRAINT ship_imo_number_ck CHECK (imo_number ~ '^[0-9]{7}$'::text)
);

CREATE INDEX IF NOT EXISTS ship_breakdown_template_ix ON ship (breakdown_template_id);

CREATE INDEX IF NOT EXISTS ship_responsible_mts_ix ON ship (responsible_mts_unit_id);

CREATE INDEX IF NOT EXISTS ship_responsible_office_ix ON ship (responsible_office_unit_id);

ALTER TABLE ship ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_staff_read ON ship FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate (
    id uuid DEFAULT uuidv7(),
    certificate_no bigint DEFAULT nextval('certificate_no_seq'::regclass) NOT NULL,
    version integer DEFAULT 1 NOT NULL,
    ship_id uuid,
    org_id uuid,
    certificate_template_code varchar(10),
    status varchar(2) NOT NULL,
    remarks text,
    issuing_society_code varchar(20) NOT NULL,
    cert_code varchar(10) NOT NULL,
    validity_type varchar(2) NOT NULL,
    category varchar(3) NOT NULL,
    internal_category varchar(3) NOT NULL,
    description varchar(120),
    issue_date date NOT NULL,
    expiry_date date,
    extended_date date,
    mlc_declaration_date date,
    mlc_declaration_place varchar(50),
    doc_administration varchar(3),
    cert_document_id uuid,
    draft_document_id uuid,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT certificate_pk PRIMARY KEY (id),
    CONSTRAINT certificate_no_version_uk UNIQUE (certificate_no, version),
    CONSTRAINT certificate_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT certificate_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL),
    CONSTRAINT certificate_version_ck CHECK (version >= 1)
);

CREATE UNIQUE INDEX IF NOT EXISTS certificate_active_no_uk ON certificate (certificate_no) WHERE (is_active IS TRUE);

CREATE INDEX IF NOT EXISTS certificate_cert_code_ix ON certificate (cert_code);

CREATE INDEX IF NOT EXISTS certificate_doc_admin_ix ON certificate (doc_administration);

CREATE INDEX IF NOT EXISTS certificate_org_ix ON certificate (org_id);

CREATE INDEX IF NOT EXISTS certificate_ship_ix ON certificate (ship_id);

ALTER TABLE certificate ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_staff_read ON certificate FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS finding_comment (
    id uuid DEFAULT uuidv7(),
    ship_id uuid,
    org_id uuid,
    finding_type varchar(2) NOT NULL,
    is_private boolean DEFAULT false NOT NULL,
    date_issued date NOT NULL,
    place_issued varchar(50),
    due_date date,
    status varchar(1) NOT NULL,
    postponed_due_date date,
    mms_reference varchar(20),
    subject varchar(500) NOT NULL,
    body text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT finding_comment_pk PRIMARY KEY (id),
    CONSTRAINT finding_comment_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT finding_comment_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS finding_comment_org_ix ON finding_comment (org_id);

CREATE INDEX IF NOT EXISTS finding_comment_ship_ix ON finding_comment (ship_id);

CREATE INDEX IF NOT EXISTS finding_comment_status_ix ON finding_comment (status) WHERE (is_active IS TRUE);

ALTER TABLE finding_comment ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_comment_staff_read ON finding_comment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS finding_comment_certificate (
    finding_comment_id uuid,
    certificate_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT finding_comment_certificate_pk PRIMARY KEY (finding_comment_id, certificate_id),
    CONSTRAINT finding_comment_certificate_certificate_id_fkey FOREIGN KEY (certificate_id) REFERENCES certificate (id) ON DELETE CASCADE,
    CONSTRAINT finding_comment_certificate_finding_comment_id_fkey FOREIGN KEY (finding_comment_id) REFERENCES finding_comment (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS finding_comment_cert_cert_ix ON finding_comment_certificate (certificate_id);

ALTER TABLE finding_comment_certificate ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_comment_certificate_staff_read ON finding_comment_certificate FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown (
    id integer GENERATED ALWAYS AS IDENTITY,
    ship_id uuid NOT NULL,
    template_id integer,
    name varchar(200) NOT NULL,
    description text,
    revision integer DEFAULT 1 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    applied_at timestamptz,
    applied_by uuid,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT ship_breakdown_pkey PRIMARY KEY (id),
    CONSTRAINT ship_breakdown_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS ship_breakdown_active_uk ON ship_breakdown (ship_id) WHERE (is_active IS TRUE);

CREATE INDEX IF NOT EXISTS ship_breakdown_ship_ix ON ship_breakdown (ship_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_template_fk_ix ON ship_breakdown (template_id);

ALTER TABLE ship_breakdown ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_staff_read ON ship_breakdown FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_node (
    id integer GENERATED ALWAYS AS IDENTITY,
    ship_breakdown_id integer NOT NULL,
    parent_node_id integer,
    template_node_id integer,
    code varchar(50) NOT NULL,
    name varchar(200) NOT NULL,
    description text,
    category varchar(100),
    node_type varchar(50),
    level integer DEFAULT 0 NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_from_template boolean DEFAULT true NOT NULL,
    is_modified boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    metadata jsonb DEFAULT '{}',
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT ship_breakdown_node_pkey PRIMARY KEY (id),
    CONSTRAINT uq_ship_node_breakdown_id_id UNIQUE (ship_breakdown_id, id),
    CONSTRAINT uq_ship_node_code UNIQUE (ship_breakdown_id, code),
    CONSTRAINT ship_breakdown_node_ship_breakdown_id_fkey FOREIGN KEY (ship_breakdown_id) REFERENCES ship_breakdown (id) ON DELETE CASCADE,
    CONSTRAINT chk_no_self_parent_ship CHECK (id <> parent_node_id)
);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_breakdown_ix ON ship_breakdown_node (ship_breakdown_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_parent_ix ON ship_breakdown_node (parent_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_template_ix ON ship_breakdown_node (template_node_id);

ALTER TABLE ship_breakdown_node ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_node_staff_read ON ship_breakdown_node FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_node_particular (
    id integer GENERATED ALWAYS AS IDENTITY,
    ship_breakdown_node_id integer NOT NULL,
    template_particular_id integer,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(200) NOT NULL,
    attr_value text,
    selection_options jsonb,
    data_type core.data_type_enum DEFAULT 'text'::core.data_type_enum NOT NULL,
    unit varchar(20),
    is_modified boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT ship_breakdown_node_particular_pkey PRIMARY KEY (id),
    CONSTRAINT uq_snode_attr UNIQUE (ship_breakdown_node_id, attr_key),
    CONSTRAINT ship_breakdown_node_particular_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_part_node_ix ON ship_breakdown_node_particular (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_part_tmpl_ix ON ship_breakdown_node_particular (template_particular_id);

ALTER TABLE ship_breakdown_node_particular ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_node_particular_staff_read ON ship_breakdown_node_particular FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_class_notation (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    notation_id integer NOT NULL,
    society_code varchar(20) NOT NULL,
    group_id integer NOT NULL,
    status core.notation_status_enum DEFAULT 'pending'::core.notation_status_enum NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    assigned_date date NOT NULL,
    effective_date date,
    expiry_date date,
    suspended_date date,
    withdrawn_date date,
    reinstated_date date,
    parameter_values jsonb,
    resolved_notation varchar(200),
    last_survey_date date,
    next_survey_due date,
    survey_cycle_months integer,
    approved_by uuid,
    approval_reference varchar(200),
    remarks text,
    is_current boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_class_notation_pk PRIMARY KEY (id),
    CONSTRAINT ship_class_notation_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT ship_class_notation_cycle_ck CHECK (survey_cycle_months IS NULL OR survey_cycle_months > 0)
);

CREATE UNIQUE INDEX IF NOT EXISTS ship_class_notation_current_uk ON ship_class_notation (ship_id, notation_id, society_code) WHERE (is_current IS TRUE);

CREATE INDEX IF NOT EXISTS ship_class_notation_notation_ix ON ship_class_notation (notation_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_ship_ix ON ship_class_notation (ship_id);

ALTER TABLE ship_class_notation ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_class_notation_staff_read ON ship_class_notation FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_party (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    org_id uuid NOT NULL,
    party_role text NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_party_pk PRIMARY KEY (id),
    CONSTRAINT ship_party_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id),
    CONSTRAINT ship_party_role_ck CHECK (party_role IN ('registered_owner'::text, 'bareboat_charterer'::text, 'doc_company'::text, 'ism_manager'::text, 'isps_operator'::text, 'commercial_operator'::text, 'builder'::text, 'agent'::text, 'mlc_owner'::text)),
    CONSTRAINT ship_party_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT ship_party_ex EXCLUDE USING gist (ship_id WITH =, org_id WITH =, party_role WITH =, valid WITH &&)
);

CREATE INDEX IF NOT EXISTS ship_party_org_ix ON ship_party (org_id);

CREATE INDEX IF NOT EXISTS ship_party_ship_ix ON ship_party (ship_id);

ALTER TABLE ship_party ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_party_ext_read ON ship_party FOR SELECT TO ext_user USING (org_id = ANY (private.my_org_ids()));

CREATE POLICY ship_party_staff_read ON ship_party FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit (
    id uuid DEFAULT uuidv7(),
    ship_id uuid,
    org_id uuid,
    certificate_type_code varchar(10),
    certificate_id uuid,
    survey_catalog_id integer,
    description varchar(120) NOT NULL,
    last_held_date date NOT NULL,
    place_held varchar(50) NOT NULL,
    next_due_date date,
    postponement_date date,
    schedule_status varchar(2),
    range_from_date date,
    range_to_date date,
    fee numeric(9,2),
    is_ordered boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_audit_pk PRIMARY KEY (id),
    CONSTRAINT survey_audit_certificate_fk FOREIGN KEY (certificate_id) REFERENCES certificate (id) ON DELETE CASCADE,
    CONSTRAINT survey_audit_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT survey_audit_range_ck CHECK (range_from_date IS NULL OR range_to_date IS NULL OR range_to_date >= range_from_date),
    CONSTRAINT survey_audit_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL OR certificate_id IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS survey_audit_catalog_ix ON survey_audit (survey_catalog_id);

CREATE INDEX IF NOT EXISTS survey_audit_certificate_ix ON survey_audit (certificate_id);

CREATE INDEX IF NOT EXISTS survey_audit_due_ix ON survey_audit (next_due_date) WHERE (is_active IS TRUE);

CREATE INDEX IF NOT EXISTS survey_audit_org_ix ON survey_audit (org_id);

CREATE INDEX IF NOT EXISTS survey_audit_ship_ix ON survey_audit (ship_id);

ALTER TABLE survey_audit ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_staff_read ON survey_audit FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS finding_comment_survey_audit (
    finding_comment_id uuid,
    survey_audit_id uuid,
    is_postponed boolean DEFAULT false NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT finding_comment_survey_audit_pk PRIMARY KEY (finding_comment_id, survey_audit_id),
    CONSTRAINT finding_comment_survey_audit_finding_comment_id_fkey FOREIGN KEY (finding_comment_id) REFERENCES finding_comment (id) ON DELETE CASCADE,
    CONSTRAINT finding_comment_survey_audit_survey_audit_id_fkey FOREIGN KEY (survey_audit_id) REFERENCES survey_audit (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS finding_comment_sa_audit_ix ON finding_comment_survey_audit (survey_audit_id);

ALTER TABLE finding_comment_survey_audit ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_comment_survey_audit_staff_read ON finding_comment_survey_audit FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

ALTER TABLE certificate
ADD CONSTRAINT certificate_category_fk FOREIGN KEY (category) REFERENCES core.certificate_category (code);

ALTER TABLE certificate
ADD CONSTRAINT certificate_cert_code_fk FOREIGN KEY (cert_code) REFERENCES core.certificate_type (code);

ALTER TABLE certificate
ADD CONSTRAINT certificate_cert_doc_fk FOREIGN KEY (cert_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE certificate
ADD CONSTRAINT certificate_doc_admin_fk FOREIGN KEY (doc_administration) REFERENCES core.flag (code);

ALTER TABLE certificate
ADD CONSTRAINT certificate_draft_doc_fk FOREIGN KEY (draft_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE certificate
ADD CONSTRAINT certificate_internal_category_fk FOREIGN KEY (internal_category) REFERENCES core.certificate_internal_category (code);

ALTER TABLE certificate
ADD CONSTRAINT certificate_issuing_society_fk FOREIGN KEY (issuing_society_code) REFERENCES core.classification_society (code);

ALTER TABLE certificate
ADD CONSTRAINT certificate_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE RESTRICT;

ALTER TABLE certificate
ADD CONSTRAINT certificate_status_fk FOREIGN KEY (status) REFERENCES core.certificate_status (code);

ALTER TABLE certificate
ADD CONSTRAINT certificate_template_fk FOREIGN KEY (certificate_template_code) REFERENCES core.certificate_template (code) ON DELETE SET NULL;

ALTER TABLE certificate
ADD CONSTRAINT certificate_validity_type_fk FOREIGN KEY (validity_type) REFERENCES core.certificate_validity_type (code);

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE CASCADE;

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_status_fk FOREIGN KEY (status) REFERENCES core.finding_status (code);

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_type_fk FOREIGN KEY (finding_type) REFERENCES core.finding_type (code);

ALTER TABLE ship
ADD CONSTRAINT ship_administration_type_fkey FOREIGN KEY (administration_type) REFERENCES core.administration_type (code);

ALTER TABLE ship
ADD CONSTRAINT ship_breakdown_template_id_fkey FOREIGN KEY (breakdown_template_id) REFERENCES core.breakdown_template (id) ON DELETE SET NULL;

ALTER TABLE ship
ADD CONSTRAINT ship_class_status_fkey FOREIGN KEY (class_status) REFERENCES core.class_status (code);

ALTER TABLE ship
ADD CONSTRAINT ship_classed_by_fkey FOREIGN KEY (classed_by) REFERENCES core.classification_society (code);

ALTER TABLE ship
ADD CONSTRAINT ship_dual_class_fkey FOREIGN KEY (dual_class) REFERENCES core.classification_society (code);

ALTER TABLE ship
ADD CONSTRAINT ship_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES core.flag (code);

ALTER TABLE ship
ADD CONSTRAINT ship_responsible_mts_fk FOREIGN KEY (responsible_mts_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE ship
ADD CONSTRAINT ship_responsible_office_fk FOREIGN KEY (responsible_office_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE ship
ADD CONSTRAINT ship_status_fk FOREIGN KEY (status) REFERENCES core.ship_status (code);

ALTER TABLE ship
ADD CONSTRAINT ship_type_iacs_fkey FOREIGN KEY (type_iacs) REFERENCES core.vessel_type_iacs (code);

ALTER TABLE ship
ADD CONSTRAINT ship_type_mms_fkey FOREIGN KEY (type_mms) REFERENCES core.vessel_type_mms (code);

ALTER TABLE ship_breakdown
ADD CONSTRAINT ship_breakdown_applied_by_fkey FOREIGN KEY (applied_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_breakdown
ADD CONSTRAINT ship_breakdown_template_id_fkey1 FOREIGN KEY (template_id) REFERENCES core.breakdown_template (id) ON DELETE SET NULL;

ALTER TABLE ship_breakdown_node
ADD CONSTRAINT ship_breakdown_node_template_node_id_fkey FOREIGN KEY (template_node_id) REFERENCES core.breakdown_template_node (id) ON DELETE SET NULL;

ALTER TABLE ship_breakdown_node
ADD CONSTRAINT fk_ship_node_parent_same_breakdown FOREIGN KEY (ship_breakdown_id, parent_node_id) REFERENCES ship_breakdown_node (ship_breakdown_id, id) ON DELETE CASCADE;

ALTER TABLE ship_breakdown_node_particular
ADD CONSTRAINT ship_breakdown_node_particular_template_particular_id_fkey FOREIGN KEY (template_particular_id) REFERENCES core.breakdown_template_node_particular (id) ON DELETE SET NULL;

ALTER TABLE ship_class_notation
ADD CONSTRAINT ship_class_notation_approved_by_fk FOREIGN KEY (approved_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_class_notation
ADD CONSTRAINT ship_class_notation_group_fk FOREIGN KEY (group_id) REFERENCES core.notation_group (id);

ALTER TABLE ship_class_notation
ADD CONSTRAINT ship_class_notation_notation_fk FOREIGN KEY (notation_id) REFERENCES core.class_notation (id);

ALTER TABLE ship_class_notation
ADD CONSTRAINT ship_class_notation_society_fk FOREIGN KEY (society_code) REFERENCES core.classification_society (code);

ALTER TABLE ship_party
ADD CONSTRAINT ship_party_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id);

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_catalog_fk FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE SET NULL;

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_certificate_type_fk FOREIGN KEY (certificate_type_code) REFERENCES core.certificate_type (code) ON DELETE SET NULL;

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE CASCADE;

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_schedule_status_fkey FOREIGN KEY (schedule_status) REFERENCES core.survey_audit_status (code);

CREATE POLICY certificate_ext_read ON certificate FOR SELECT TO ext_user USING ((org_id = ANY (private.my_org_ids())) OR (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = certificate.ship_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now())))));

CREATE POLICY finding_comment_ext_read ON finding_comment FOR SELECT TO ext_user USING ((is_private IS FALSE) AND ((org_id = ANY (private.my_org_ids())) OR (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = finding_comment.ship_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now()))))));

CREATE POLICY finding_comment_certificate_ext_read ON finding_comment_certificate FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM finding_comment fc WHERE (fc.id = finding_comment_certificate.finding_comment_id)));

CREATE POLICY finding_comment_survey_audit_ext_read ON finding_comment_survey_audit FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM finding_comment fc WHERE (fc.id = finding_comment_survey_audit.finding_comment_id)));

CREATE POLICY ship_ext_read ON ship FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship.id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now()))));

CREATE POLICY ship_breakdown_ext_read ON ship_breakdown FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_breakdown.ship_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now()))));

CREATE POLICY ship_breakdown_node_ext_read ON ship_breakdown_node FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM (ship_breakdown sb JOIN ship_party sp ON ((sp.ship_id = sb.ship_id))) WHERE ((sb.id = ship_breakdown_node.ship_breakdown_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now()))));

CREATE POLICY ship_breakdown_node_particular_ext_read ON ship_breakdown_node_particular FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ((ship_breakdown_node sbn JOIN ship_breakdown sb ON ((sb.id = sbn.ship_breakdown_id))) JOIN ship_party sp ON ((sp.ship_id = sb.ship_id))) WHERE ((sbn.id = ship_breakdown_node_particular.ship_breakdown_node_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now()))));

CREATE POLICY ship_class_notation_ext_read ON ship_class_notation FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = ship_class_notation.ship_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now()))));

CREATE POLICY survey_audit_ext_read ON survey_audit FOR SELECT TO ext_user USING ((org_id = ANY (private.my_org_ids())) OR (EXISTS ( SELECT 1 FROM ship_party sp WHERE ((sp.ship_id = survey_audit.ship_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now())))) OR (EXISTS ( SELECT 1 FROM certificate c WHERE (c.id = survey_audit.certificate_id))));

CREATE OR REPLACE TRIGGER certificate_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON certificate
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER certificate_stamp
    BEFORE INSERT OR UPDATE ON certificate
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER finding_comment_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON finding_comment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER finding_comment_certificate_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON finding_comment_certificate
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER finding_comment_stamp
    BEFORE INSERT OR UPDATE ON finding_comment
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER finding_comment_survey_audit_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON finding_comment_survey_audit
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_node_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_node
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_node_particular_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_node_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_class_notation_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_class_notation
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_class_notation_stamp
    BEFORE INSERT OR UPDATE ON ship_class_notation
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_party_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_party
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_party_stamp
    BEFORE INSERT OR UPDATE ON ship_party
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_stamp
    BEFORE INSERT OR UPDATE ON ship
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER survey_audit_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_audit
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_audit_stamp
    BEFORE INSERT OR UPDATE ON survey_audit
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE certificate TO ext_user;

GRANT SELECT ON TABLE certificate TO int_auditor;

GRANT SELECT ON TABLE certificate TO int_compliance;

GRANT SELECT ON TABLE certificate TO int_coordinator;

GRANT SELECT ON TABLE certificate TO int_finance;

GRANT SELECT ON TABLE certificate TO int_hr;

GRANT SELECT ON TABLE certificate TO int_manager;

GRANT SELECT ON TABLE certificate TO int_surveyor;

GRANT SELECT ON TABLE certificate TO int_sysadmin;

GRANT SELECT ON TABLE certificate TO int_viewer;

GRANT SELECT ON TABLE finding_comment TO ext_user;

GRANT SELECT ON TABLE finding_comment TO int_auditor;

GRANT SELECT ON TABLE finding_comment TO int_compliance;

GRANT SELECT ON TABLE finding_comment TO int_coordinator;

GRANT SELECT ON TABLE finding_comment TO int_finance;

GRANT SELECT ON TABLE finding_comment TO int_hr;

GRANT SELECT ON TABLE finding_comment TO int_manager;

GRANT SELECT ON TABLE finding_comment TO int_surveyor;

GRANT SELECT ON TABLE finding_comment TO int_sysadmin;

GRANT SELECT ON TABLE finding_comment TO int_viewer;

GRANT SELECT ON TABLE finding_comment_certificate TO ext_user;

GRANT SELECT ON TABLE finding_comment_certificate TO int_auditor;

GRANT SELECT ON TABLE finding_comment_certificate TO int_compliance;

GRANT SELECT ON TABLE finding_comment_certificate TO int_coordinator;

GRANT SELECT ON TABLE finding_comment_certificate TO int_finance;

GRANT SELECT ON TABLE finding_comment_certificate TO int_hr;

GRANT SELECT ON TABLE finding_comment_certificate TO int_manager;

GRANT SELECT ON TABLE finding_comment_certificate TO int_surveyor;

GRANT SELECT ON TABLE finding_comment_certificate TO int_sysadmin;

GRANT SELECT ON TABLE finding_comment_certificate TO int_viewer;

GRANT SELECT ON TABLE finding_comment_survey_audit TO ext_user;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_auditor;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_compliance;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_coordinator;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_finance;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_hr;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_manager;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_surveyor;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_sysadmin;

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_viewer;

GRANT SELECT ON TABLE ship TO ext_user;

GRANT SELECT ON TABLE ship TO int_auditor;

GRANT SELECT ON TABLE ship TO int_compliance;

GRANT SELECT ON TABLE ship TO int_coordinator;

GRANT SELECT ON TABLE ship TO int_finance;

GRANT SELECT ON TABLE ship TO int_hr;

GRANT SELECT ON TABLE ship TO int_manager;

GRANT SELECT ON TABLE ship TO int_surveyor;

GRANT SELECT ON TABLE ship TO int_sysadmin;

GRANT SELECT ON TABLE ship TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown TO ext_user;

GRANT SELECT ON TABLE ship_breakdown TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown TO int_finance;

GRANT SELECT ON TABLE ship_breakdown TO int_hr;

GRANT SELECT ON TABLE ship_breakdown TO int_manager;

GRANT SELECT ON TABLE ship_breakdown TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_node TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_node TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_node TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_node TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_node TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_node TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_node TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_node TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_node TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_node TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_viewer;

GRANT SELECT ON TABLE ship_class_notation TO ext_user;

GRANT SELECT ON TABLE ship_class_notation TO int_auditor;

GRANT SELECT ON TABLE ship_class_notation TO int_compliance;

GRANT SELECT ON TABLE ship_class_notation TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notation TO int_finance;

GRANT SELECT ON TABLE ship_class_notation TO int_hr;

GRANT SELECT ON TABLE ship_class_notation TO int_manager;

GRANT SELECT ON TABLE ship_class_notation TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notation TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notation TO int_viewer;

GRANT SELECT ON TABLE ship_party TO ext_user;

GRANT SELECT ON TABLE ship_party TO int_auditor;

GRANT SELECT ON TABLE ship_party TO int_compliance;

GRANT SELECT ON TABLE ship_party TO int_coordinator;

GRANT SELECT ON TABLE ship_party TO int_finance;

GRANT SELECT ON TABLE ship_party TO int_hr;

GRANT SELECT ON TABLE ship_party TO int_manager;

GRANT SELECT ON TABLE ship_party TO int_surveyor;

GRANT SELECT ON TABLE ship_party TO int_sysadmin;

GRANT SELECT ON TABLE ship_party TO int_viewer;

GRANT SELECT ON TABLE survey_audit TO ext_user;

GRANT SELECT ON TABLE survey_audit TO int_auditor;

GRANT SELECT ON TABLE survey_audit TO int_compliance;

GRANT SELECT ON TABLE survey_audit TO int_coordinator;

GRANT SELECT ON TABLE survey_audit TO int_finance;

GRANT SELECT ON TABLE survey_audit TO int_hr;

GRANT SELECT ON TABLE survey_audit TO int_manager;

GRANT SELECT ON TABLE survey_audit TO int_surveyor;

GRANT SELECT ON TABLE survey_audit TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

CREATE SEQUENCE IF NOT EXISTS request_no_seq START WITH 1000;

CREATE TABLE IF NOT EXISTS survey_request (
    id uuid DEFAULT uuidv7(),
    request_no text NOT NULL,
    request_kind text DEFAULT 'ship' NOT NULL,
    ship_id uuid,
    org_id uuid NOT NULL,
    office_unit_id uuid NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    survey_types text[] DEFAULT '{}' NOT NULL,
    port_name text NOT NULL,
    port_country text DEFAULT 'CN' NOT NULL,
    port_code text,
    estimated_arrival timestamptz DEFAULT now() NOT NULL,
    estimated_departure timestamptz DEFAULT (now() + '3 days'::interval) NOT NULL,
    agent_contact jsonb DEFAULT '{}' NOT NULL,
    scope_description text,
    triage_notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_request_pk PRIMARY KEY (id),
    CONSTRAINT survey_request_request_no_uk UNIQUE (request_no),
    CONSTRAINT survey_request_dates_ck CHECK (estimated_departure >= estimated_arrival),
    CONSTRAINT survey_request_kind_ck CHECK (request_kind IN ('ship'::text, 'doc'::text)),
    CONSTRAINT survey_request_status_ck CHECK (status IN ('draft'::text, 'submitted'::text, 'accepted'::text, 'clarification_requested'::text, 'rejected'::text)),
    CONSTRAINT survey_request_target_ck CHECK (request_kind = 'ship'::text AND ship_id IS NOT NULL OR request_kind = 'doc'::text AND ship_id IS NULL)
);

CREATE INDEX IF NOT EXISTS survey_request_office_ix ON survey_request (office_unit_id);

CREATE INDEX IF NOT EXISTS survey_request_org_ix ON survey_request (org_id);

CREATE INDEX IF NOT EXISTS survey_request_ship_ix ON survey_request (ship_id);

CREATE INDEX IF NOT EXISTS survey_request_status_ix ON survey_request (status);

ALTER TABLE survey_request ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_request_ext_read ON survey_request FOR SELECT TO ext_user USING (org_id = ANY (private.my_org_ids()));

CREATE POLICY survey_request_staff_read ON survey_request FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (office_unit_id = ANY (private.my_handling_offices()));

CREATE TABLE IF NOT EXISTS job (
    id uuid DEFAULT uuidv7(),
    job_type text DEFAULT 'survey' NOT NULL,
    parent_job_id uuid,
    survey_request_id uuid,
    ship_id uuid,
    org_id uuid,
    office_unit_id uuid NOT NULL,
    lead_user_id uuid,
    reviewer_user_id uuid,
    job_status core.task_status_enum DEFAULT 'draft'::core.task_status_enum NOT NULL,
    description varchar(200),
    location varchar(100),
    fee numeric(9,2),
    comments text,
    additional text,
    report_document_id uuid,
    draft_document_id uuid,
    initialized boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_pk PRIMARY KEY (id),
    CONSTRAINT job_parent_fk FOREIGN KEY (parent_job_id) REFERENCES job (id) ON DELETE CASCADE,
    CONSTRAINT job_request_fk FOREIGN KEY (survey_request_id) REFERENCES survey_request (id) ON DELETE SET NULL,
    CONSTRAINT job_no_self_parent_ck CHECK (parent_job_id IS NULL OR parent_job_id <> id),
    CONSTRAINT job_sod_ck CHECK (lead_user_id IS NULL OR reviewer_user_id IS NULL OR lead_user_id <> reviewer_user_id),
    CONSTRAINT job_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL),
    CONSTRAINT job_type_ck CHECK (job_type IN ('survey'::text, 'audit'::text, 'doc'::text))
);

CREATE INDEX IF NOT EXISTS job_office_ix ON job (office_unit_id);

CREATE INDEX IF NOT EXISTS job_org_ix ON job (org_id);

CREATE INDEX IF NOT EXISTS job_parent_ix ON job (parent_job_id);

CREATE INDEX IF NOT EXISTS job_request_ix ON job (survey_request_id);

CREATE INDEX IF NOT EXISTS job_ship_ix ON job (ship_id);

CREATE INDEX IF NOT EXISTS job_status_ix ON job (job_status);

ALTER TABLE job ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_ext_read ON job FOR SELECT TO ext_user USING ((org_id = ANY (private.my_org_ids())) OR (EXISTS ( SELECT 1 FROM fleet.ship_party sp WHERE ((sp.ship_id = job.ship_id) AND (sp.org_id = ANY (private.my_org_ids())) AND (sp.valid @> now())))));

CREATE POLICY job_staff_read ON job FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (office_unit_id = ANY (private.my_handling_offices()));

CREATE TABLE IF NOT EXISTS certificate_line (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    certificate_no bigint DEFAULT private.next_certificate_no() NOT NULL,
    ref_certificate_id uuid,
    action_code varchar(3) NOT NULL,
    certificate_template_code varchar(10),
    cert_code varchar(10) NOT NULL,
    validity_type varchar(2) NOT NULL,
    category varchar(3) NOT NULL,
    internal_category varchar(3) NOT NULL,
    issued_by_user_id uuid,
    description varchar(120),
    expiry_date date,
    extended_date date,
    mlc_declaration_date date,
    mlc_declaration_place varchar(50),
    doc_administration varchar(3),
    version integer DEFAULT 1 NOT NULL,
    draft_document_id uuid,
    cert_document_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT certificate_line_pk PRIMARY KEY (id),
    CONSTRAINT certificate_line_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE,
    CONSTRAINT certificate_line_version_ck CHECK (version >= 1)
);

CREATE INDEX IF NOT EXISTS certificate_line_doc_admin_ix ON certificate_line (doc_administration);

CREATE INDEX IF NOT EXISTS certificate_line_job_ix ON certificate_line (job_id);

CREATE INDEX IF NOT EXISTS certificate_line_ref_cert_ix ON certificate_line (ref_certificate_id);

ALTER TABLE certificate_line ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS finding_line (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    finding_comment_id uuid,
    finding_type varchar(2),
    is_private boolean DEFAULT false NOT NULL,
    due_date date,
    status varchar(1),
    postponed_due_date date,
    mms_reference varchar(20),
    subject varchar(500),
    body text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT finding_line_pk PRIMARY KEY (id),
    CONSTRAINT finding_line_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS finding_line_fc_ix ON finding_line (finding_comment_id);

CREATE INDEX IF NOT EXISTS finding_line_job_ix ON finding_line (job_id);

ALTER TABLE finding_line ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_participant (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    user_id uuid NOT NULL,
    is_monitor boolean DEFAULT false NOT NULL,
    is_trainee boolean DEFAULT false NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_participant_pk PRIMARY KEY (id),
    CONSTRAINT job_participant_uk UNIQUE (job_id, user_id),
    CONSTRAINT job_participant_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS job_participant_job_ix ON job_participant (job_id);

CREATE INDEX IF NOT EXISTS job_participant_user_ix ON job_participant (user_id);

ALTER TABLE job_participant ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS survey_line (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    survey_audit_id uuid,
    survey_catalog_id integer,
    description varchar(120),
    next_due_date date,
    postponement_date date,
    execution_status core.survey_execution_status_enum,
    range_from_date date,
    range_to_date date,
    initialized boolean DEFAULT false NOT NULL,
    credit_periodical boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_line_pk PRIMARY KEY (id),
    CONSTRAINT survey_line_job_id_id_uk UNIQUE (job_id, id),
    CONSTRAINT survey_line_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE,
    CONSTRAINT survey_line_range_ck CHECK (range_from_date IS NULL OR range_to_date IS NULL OR range_to_date >= range_from_date)
);

CREATE INDEX IF NOT EXISTS survey_line_catalog_ix ON survey_line (survey_catalog_id);

CREATE INDEX IF NOT EXISTS survey_line_job_ix ON survey_line (job_id);

CREATE INDEX IF NOT EXISTS survey_line_sa_ix ON survey_line (survey_audit_id);

ALTER TABLE survey_line ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS checklist_entry (
    id bigint GENERATED ALWAYS AS IDENTITY,
    job_id uuid NOT NULL,
    survey_line_id uuid NOT NULL,
    survey_audit_id uuid,
    item_id integer,
    ship_breakdown_node_id integer,
    result varchar(2),
    metadata jsonb DEFAULT '{}' NOT NULL,
    report_by uuid,
    report_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT checklist_entry_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_entry_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE CASCADE,
    CONSTRAINT checklist_entry_line_fk FOREIGN KEY (job_id, survey_line_id) REFERENCES survey_line (job_id, id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_entry_job_ix ON checklist_entry (job_id);

CREATE INDEX IF NOT EXISTS checklist_entry_line_ix ON checklist_entry (survey_line_id);

CREATE INDEX IF NOT EXISTS checklist_entry_node_ix ON checklist_entry (ship_breakdown_node_id);

ALTER TABLE checklist_entry ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS checklist_entry_particular (
    id bigint GENERATED ALWAYS AS IDENTITY,
    checklist_entry_id bigint NOT NULL,
    source_particular_id integer,
    ship_breakdown_node_id integer,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(300) NOT NULL,
    data_type core.data_type_enum DEFAULT 'text'::core.data_type_enum NOT NULL,
    unit varchar(50),
    selection_options jsonb,
    is_required boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    attr_result text,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT checklist_entry_particular_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_entry_particular_uk UNIQUE NULLS NOT DISTINCT (checklist_entry_id, attr_key, ship_breakdown_node_id),
    CONSTRAINT checklist_entry_particular_entry_fk FOREIGN KEY (checklist_entry_id) REFERENCES checklist_entry (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_entry_particular_entry_ix ON checklist_entry_particular (checklist_entry_id);

CREATE INDEX IF NOT EXISTS checklist_entry_particular_node_ix ON checklist_entry_particular (ship_breakdown_node_id);

ALTER TABLE checklist_entry_particular ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS survey_request_item (
    id uuid DEFAULT uuidv7(),
    survey_request_id uuid NOT NULL,
    survey_audit_id uuid,
    finding_comment_id uuid,
    survey_catalog_id integer,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_request_item_pk PRIMARY KEY (id),
    CONSTRAINT survey_request_item_req_fk FOREIGN KEY (survey_request_id) REFERENCES survey_request (id) ON DELETE CASCADE,
    CONSTRAINT survey_request_item_target_ck CHECK (num_nonnulls(survey_audit_id, finding_comment_id, survey_catalog_id) = 1)
);

CREATE INDEX IF NOT EXISTS survey_request_item_cat_ix ON survey_request_item (survey_catalog_id);

CREATE INDEX IF NOT EXISTS survey_request_item_fc_ix ON survey_request_item (finding_comment_id);

CREATE UNIQUE INDEX IF NOT EXISTS survey_request_item_req_cat_uk ON survey_request_item (survey_request_id, survey_catalog_id) WHERE (survey_catalog_id IS NOT NULL);

CREATE UNIQUE INDEX IF NOT EXISTS survey_request_item_req_fc_uk ON survey_request_item (survey_request_id, finding_comment_id) WHERE (finding_comment_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS survey_request_item_req_ix ON survey_request_item (survey_request_id);

CREATE UNIQUE INDEX IF NOT EXISTS survey_request_item_req_sa_uk ON survey_request_item (survey_request_id, survey_audit_id) WHERE (survey_audit_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS survey_request_item_sa_ix ON survey_request_item (survey_audit_id);

ALTER TABLE survey_request_item ENABLE ROW LEVEL SECURITY;

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_action_fk FOREIGN KEY (action_code) REFERENCES core.certificate_action (code);

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_category_fk FOREIGN KEY (category) REFERENCES core.certificate_category (code);

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_cert_code_fk FOREIGN KEY (cert_code) REFERENCES core.certificate_type (code);

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_cert_doc_fk FOREIGN KEY (cert_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_doc_admin_fk FOREIGN KEY (doc_administration) REFERENCES core.flag (code);

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_draft_doc_fk FOREIGN KEY (draft_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_int_cat_fk FOREIGN KEY (internal_category) REFERENCES core.certificate_internal_category (code);

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_issued_by_fk FOREIGN KEY (issued_by_user_id) REFERENCES iam.app_user (id);

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_ref_cert_fk FOREIGN KEY (ref_certificate_id) REFERENCES fleet.certificate (id) ON DELETE SET NULL;

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_template_fk FOREIGN KEY (certificate_template_code) REFERENCES core.certificate_template (code) ON DELETE SET NULL;

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_validity_fk FOREIGN KEY (validity_type) REFERENCES core.certificate_validity_type (code);

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_item_fk FOREIGN KEY (item_id) REFERENCES core.checklist_item (id) ON DELETE SET NULL;

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES fleet.ship_breakdown_node (id) ON DELETE CASCADE;

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_report_by_fk FOREIGN KEY (report_by) REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_result_fk FOREIGN KEY (result) REFERENCES core.checklist_result (code);

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES fleet.survey_audit (id) ON DELETE SET NULL;

ALTER TABLE checklist_entry_particular
ADD CONSTRAINT checklist_entry_particular_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES fleet.ship_breakdown_node (id) ON DELETE CASCADE;

ALTER TABLE checklist_entry_particular
ADD CONSTRAINT checklist_entry_particular_src_fk FOREIGN KEY (source_particular_id) REFERENCES core.checklist_item_particular (id) ON DELETE SET NULL;

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_fc_fk FOREIGN KEY (finding_comment_id) REFERENCES fleet.finding_comment (id) ON DELETE SET NULL;

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_status_fk FOREIGN KEY (status) REFERENCES core.finding_status (code);

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_type_fk FOREIGN KEY (finding_type) REFERENCES core.finding_type (code);

ALTER TABLE job
ADD CONSTRAINT job_draft_doc_fk FOREIGN KEY (draft_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE job
ADD CONSTRAINT job_lead_fk FOREIGN KEY (lead_user_id) REFERENCES iam.app_user (id);

ALTER TABLE job
ADD CONSTRAINT job_office_fk FOREIGN KEY (office_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE job
ADD CONSTRAINT job_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE RESTRICT;

ALTER TABLE job
ADD CONSTRAINT job_report_doc_fk FOREIGN KEY (report_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE job
ADD CONSTRAINT job_reviewer_fk FOREIGN KEY (reviewer_user_id) REFERENCES iam.app_user (id);

ALTER TABLE job
ADD CONSTRAINT job_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id) ON DELETE RESTRICT;

ALTER TABLE job_participant
ADD CONSTRAINT job_participant_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id) ON DELETE CASCADE;

ALTER TABLE survey_line
ADD CONSTRAINT survey_line_catalog_fk FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE SET NULL;

ALTER TABLE survey_line
ADD CONSTRAINT survey_line_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES fleet.survey_audit (id) ON DELETE SET NULL;

ALTER TABLE survey_request
ADD CONSTRAINT survey_request_office_fk FOREIGN KEY (office_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE survey_request
ADD CONSTRAINT survey_request_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id);

ALTER TABLE survey_request
ADD CONSTRAINT survey_request_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id);

ALTER TABLE survey_request_item
ADD CONSTRAINT survey_request_item_catalog_fk FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE RESTRICT;

ALTER TABLE survey_request_item
ADD CONSTRAINT survey_request_item_fc_fk FOREIGN KEY (finding_comment_id) REFERENCES fleet.finding_comment (id) ON DELETE RESTRICT;

ALTER TABLE survey_request_item
ADD CONSTRAINT survey_request_item_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES fleet.survey_audit (id) ON DELETE RESTRICT;

CREATE POLICY certificate_line_staff_read ON certificate_line FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = certificate_line.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

CREATE POLICY checklist_entry_staff_read ON checklist_entry FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = checklist_entry.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

CREATE POLICY checklist_entry_particular_staff_read ON checklist_entry_particular FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM (checklist_entry ce JOIN job j ON ((j.id = ce.job_id))) WHERE ((ce.id = checklist_entry_particular.checklist_entry_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

CREATE POLICY finding_line_ext_read ON finding_line FOR SELECT TO ext_user USING ((is_private IS FALSE) AND (EXISTS ( SELECT 1 FROM job j WHERE (j.id = finding_line.job_id))));

CREATE POLICY finding_line_staff_read ON finding_line FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = finding_line.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

CREATE POLICY job_participant_staff_read ON job_participant FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = job_participant.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

CREATE POLICY survey_line_staff_read ON survey_line FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM job j WHERE ((j.id = survey_line.job_id) AND (j.office_unit_id = ANY (private.my_handling_offices())))));

CREATE POLICY survey_request_item_ext_read ON survey_request_item FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM survey_request sr WHERE ((sr.id = survey_request_item.survey_request_id) AND (sr.org_id = ANY (private.my_org_ids())))));

CREATE POLICY survey_request_item_staff_read ON survey_request_item FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (EXISTS ( SELECT 1 FROM survey_request sr WHERE ((sr.id = survey_request_item.survey_request_id) AND (sr.office_unit_id = ANY (private.my_handling_offices())))));

CREATE OR REPLACE TRIGGER certificate_line_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON certificate_line
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER certificate_line_stamp
    BEFORE INSERT OR UPDATE ON certificate_line
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER checklist_entry_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_entry
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_entry_particular_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_entry_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER finding_line_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON finding_line
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER finding_line_stamp
    BEFORE INSERT OR UPDATE ON finding_line
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER job_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_participant_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_participant
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_participant_stamp
    BEFORE INSERT OR UPDATE ON job_participant
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER job_stamp
    BEFORE INSERT OR UPDATE ON job
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER survey_line_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_line
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_line_stamp
    BEFORE INSERT OR UPDATE ON survey_line
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER survey_request_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_request
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_request_item_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_request_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_request_item_stamp
    BEFORE INSERT OR UPDATE ON survey_request_item
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER survey_request_office_check
    BEFORE INSERT OR UPDATE OF office_unit_id ON survey_request
    FOR EACH ROW
    EXECUTE FUNCTION private.survey_request_office_check();

CREATE OR REPLACE TRIGGER survey_request_stamp
    BEFORE INSERT OR UPDATE ON survey_request
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT USAGE ON SEQUENCE request_no_seq TO ext_user;

GRANT USAGE ON SEQUENCE request_no_seq TO int_coordinator;

GRANT USAGE ON SEQUENCE request_no_seq TO int_manager;

GRANT USAGE ON SEQUENCE request_no_seq TO int_sysadmin;

GRANT SELECT ON TABLE certificate_line TO int_auditor;

GRANT SELECT ON TABLE certificate_line TO int_compliance;

GRANT SELECT ON TABLE certificate_line TO int_coordinator;

GRANT SELECT ON TABLE certificate_line TO int_finance;

GRANT SELECT ON TABLE certificate_line TO int_hr;

GRANT SELECT ON TABLE certificate_line TO int_manager;

GRANT SELECT ON TABLE certificate_line TO int_surveyor;

GRANT SELECT ON TABLE certificate_line TO int_sysadmin;

GRANT SELECT ON TABLE certificate_line TO int_viewer;

GRANT SELECT ON TABLE checklist_entry TO int_auditor;

GRANT SELECT ON TABLE checklist_entry TO int_compliance;

GRANT SELECT ON TABLE checklist_entry TO int_coordinator;

GRANT SELECT ON TABLE checklist_entry TO int_finance;

GRANT SELECT ON TABLE checklist_entry TO int_hr;

GRANT SELECT ON TABLE checklist_entry TO int_manager;

GRANT SELECT ON TABLE checklist_entry TO int_surveyor;

GRANT SELECT ON TABLE checklist_entry TO int_sysadmin;

GRANT SELECT ON TABLE checklist_entry TO int_viewer;

GRANT SELECT ON TABLE checklist_entry_particular TO int_auditor;

GRANT SELECT ON TABLE checklist_entry_particular TO int_compliance;

GRANT SELECT ON TABLE checklist_entry_particular TO int_coordinator;

GRANT SELECT ON TABLE checklist_entry_particular TO int_finance;

GRANT SELECT ON TABLE checklist_entry_particular TO int_hr;

GRANT SELECT ON TABLE checklist_entry_particular TO int_manager;

GRANT SELECT ON TABLE checklist_entry_particular TO int_surveyor;

GRANT SELECT ON TABLE checklist_entry_particular TO int_sysadmin;

GRANT SELECT ON TABLE checklist_entry_particular TO int_viewer;

GRANT SELECT ON TABLE finding_line TO ext_user;

GRANT SELECT ON TABLE finding_line TO int_auditor;

GRANT SELECT ON TABLE finding_line TO int_compliance;

GRANT SELECT ON TABLE finding_line TO int_coordinator;

GRANT SELECT ON TABLE finding_line TO int_finance;

GRANT SELECT ON TABLE finding_line TO int_hr;

GRANT SELECT ON TABLE finding_line TO int_manager;

GRANT SELECT ON TABLE finding_line TO int_surveyor;

GRANT SELECT ON TABLE finding_line TO int_sysadmin;

GRANT SELECT ON TABLE finding_line TO int_viewer;

GRANT SELECT ON TABLE job TO ext_user;

GRANT SELECT ON TABLE job TO int_auditor;

GRANT SELECT ON TABLE job TO int_compliance;

GRANT SELECT ON TABLE job TO int_coordinator;

GRANT SELECT ON TABLE job TO int_finance;

GRANT SELECT ON TABLE job TO int_hr;

GRANT SELECT ON TABLE job TO int_manager;

GRANT SELECT ON TABLE job TO int_surveyor;

GRANT SELECT ON TABLE job TO int_sysadmin;

GRANT SELECT ON TABLE job TO int_viewer;

GRANT SELECT ON TABLE job_participant TO int_auditor;

GRANT SELECT ON TABLE job_participant TO int_compliance;

GRANT SELECT ON TABLE job_participant TO int_coordinator;

GRANT SELECT ON TABLE job_participant TO int_finance;

GRANT SELECT ON TABLE job_participant TO int_hr;

GRANT SELECT ON TABLE job_participant TO int_manager;

GRANT SELECT ON TABLE job_participant TO int_surveyor;

GRANT SELECT ON TABLE job_participant TO int_sysadmin;

GRANT SELECT ON TABLE job_participant TO int_viewer;

GRANT SELECT ON TABLE survey_line TO int_auditor;

GRANT SELECT ON TABLE survey_line TO int_compliance;

GRANT SELECT ON TABLE survey_line TO int_coordinator;

GRANT SELECT ON TABLE survey_line TO int_finance;

GRANT SELECT ON TABLE survey_line TO int_hr;

GRANT SELECT ON TABLE survey_line TO int_manager;

GRANT SELECT ON TABLE survey_line TO int_surveyor;

GRANT SELECT ON TABLE survey_line TO int_sysadmin;

GRANT SELECT ON TABLE survey_line TO int_viewer;

GRANT SELECT ON TABLE survey_request TO ext_user;

GRANT SELECT ON TABLE survey_request TO int_auditor;

GRANT SELECT ON TABLE survey_request TO int_compliance;

GRANT SELECT ON TABLE survey_request TO int_coordinator;

GRANT SELECT ON TABLE survey_request TO int_finance;

GRANT SELECT ON TABLE survey_request TO int_hr;

GRANT SELECT ON TABLE survey_request TO int_manager;

GRANT SELECT ON TABLE survey_request TO int_surveyor;

GRANT SELECT ON TABLE survey_request TO int_sysadmin;

GRANT SELECT ON TABLE survey_request TO int_viewer;

GRANT SELECT ON TABLE survey_request_item TO ext_user;

GRANT SELECT ON TABLE survey_request_item TO int_auditor;

GRANT SELECT ON TABLE survey_request_item TO int_compliance;

GRANT SELECT ON TABLE survey_request_item TO int_coordinator;

GRANT SELECT ON TABLE survey_request_item TO int_finance;

GRANT SELECT ON TABLE survey_request_item TO int_hr;

GRANT SELECT ON TABLE survey_request_item TO int_manager;

GRANT SELECT ON TABLE survey_request_item TO int_surveyor;

GRANT SELECT ON TABLE survey_request_item TO int_sysadmin;

GRANT SELECT ON TABLE survey_request_item TO int_viewer;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS qualification (
    code text,
    name text NOT NULL,
    job_family text,
    description text,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT qualification_pk PRIMARY KEY (code)
);

CREATE INDEX IF NOT EXISTS qualification_family_ix ON qualification (job_family);

ALTER TABLE qualification ENABLE ROW LEVEL SECURITY;

CREATE POLICY qualification_read ON qualification FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS qualification_action (
    qualification_code text,
    action_code text,
    CONSTRAINT qualification_action_pk PRIMARY KEY (qualification_code, action_code),
    CONSTRAINT qualification_action_code_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS qualification_action_action_ix ON qualification_action (action_code);

ALTER TABLE qualification_action ENABLE ROW LEVEL SECURITY;

CREATE POLICY qualification_action_read ON qualification_action FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS staff_qualification (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    qualification_code text NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    granted_by uuid NOT NULL,
    grant_reason text NOT NULL,
    revoked_at timestamptz,
    revoked_by uuid,
    revoke_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_qualification_pk PRIMARY KEY (id),
    CONSTRAINT staff_qualification_code_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code),
    CONSTRAINT staff_qualification_grant_reason_ck CHECK (length(TRIM(BOTH FROM grant_reason)) >= 3),
    CONSTRAINT staff_qualification_granted_by_ck CHECK (granted_by <> user_id),
    CONSTRAINT staff_qualification_revocation_ck CHECK ((revoked_at IS NULL) = (revoked_by IS NULL) AND (revoked_at IS NULL) = (revoke_reason IS NULL)),
    CONSTRAINT staff_qualification_revoke_reason_ck CHECK (revoke_reason IS NULL OR length(TRIM(BOTH FROM revoke_reason)) >= 3),
    CONSTRAINT staff_qualification_revoked_by_ck CHECK (revoked_by IS NULL OR revoked_by <> user_id),
    CONSTRAINT staff_qualification_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT staff_qualification_ex EXCLUDE USING gist (user_id WITH =, qualification_code WITH =, valid WITH &&) WHERE (revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS staff_qualification_code_ix ON staff_qualification (qualification_code);

CREATE INDEX IF NOT EXISTS staff_qualification_user_ix ON staff_qualification (user_id);

ALTER TABLE staff_qualification ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_qualification_admin_read ON staff_qualification FOR SELECT TO int_compliance, int_hr, int_sysadmin USING (true);

CREATE POLICY staff_qualification_report_read ON staff_qualification FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_qualification_self_read ON staff_qualification FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (user_id = private.uid());

ALTER TABLE qualification
ADD CONSTRAINT qualification_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE qualification
ADD CONSTRAINT qualification_job_family_fk FOREIGN KEY (job_family) REFERENCES iam.job_family (code);

ALTER TABLE qualification
ADD CONSTRAINT qualification_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER qualification_action_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification_action
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER qualification_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER qualification_stamp
    BEFORE INSERT OR UPDATE ON qualification
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_qualification_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_qualification
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_qualification_stamp
    BEFORE INSERT OR UPDATE ON staff_qualification
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE qualification TO int_auditor;

GRANT SELECT ON TABLE qualification TO int_compliance;

GRANT SELECT ON TABLE qualification TO int_coordinator;

GRANT SELECT ON TABLE qualification TO int_finance;

GRANT SELECT ON TABLE qualification TO int_hr;

GRANT SELECT ON TABLE qualification TO int_manager;

GRANT SELECT ON TABLE qualification TO int_surveyor;

GRANT SELECT ON TABLE qualification TO int_sysadmin;

GRANT SELECT ON TABLE qualification TO int_viewer;

GRANT SELECT ON TABLE qualification_action TO int_auditor;

GRANT SELECT ON TABLE qualification_action TO int_compliance;

GRANT SELECT ON TABLE qualification_action TO int_coordinator;

GRANT SELECT ON TABLE qualification_action TO int_finance;

GRANT SELECT ON TABLE qualification_action TO int_hr;

GRANT SELECT ON TABLE qualification_action TO int_manager;

GRANT SELECT ON TABLE qualification_action TO int_surveyor;

GRANT SELECT ON TABLE qualification_action TO int_sysadmin;

GRANT SELECT ON TABLE qualification_action TO int_viewer;

GRANT SELECT ON TABLE staff_qualification TO int_auditor;

GRANT SELECT ON TABLE staff_qualification TO int_compliance;

GRANT SELECT ON TABLE staff_qualification TO int_coordinator;

GRANT SELECT ON TABLE staff_qualification TO int_finance;

GRANT SELECT ON TABLE staff_qualification TO int_hr;

GRANT SELECT ON TABLE staff_qualification TO int_manager;

GRANT SELECT ON TABLE staff_qualification TO int_surveyor;

GRANT SELECT ON TABLE staff_qualification TO int_sysadmin;

GRANT SELECT ON TABLE staff_qualification TO int_viewer;

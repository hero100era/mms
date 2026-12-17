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
    previous_society varchar(20),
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
    status varchar(20) DEFAULT 'in_service' NOT NULL,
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

CREATE INDEX IF NOT EXISTS ship_responsible_office_ix ON ship (responsible_office_unit_id);

CREATE INDEX IF NOT EXISTS ship_search_fts_ix ON ship USING gin (to_tsvector('simple'::regconfig, (((((((COALESCE(name, ''::text) || ' '::text) || COALESCE(imo_number, ''::text)) || ' '::text) || COALESCE(call_sign, ''::character varying)::text) || ' '::text) || COALESCE(mmsi_number, ''::character varying)::text) || ' '::text) || COALESCE(port_of_registry, ''::character varying)::text));

ALTER TABLE ship ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_ext_read ON ship FOR SELECT TO ext_user USING (private.ext_can_read_ship(id));

CREATE POLICY ship_staff_read ON ship FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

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
    class_notation_text text,
    notation_reissue_required boolean DEFAULT false NOT NULL,
    superseded_by_id uuid,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT certificate_pk PRIMARY KEY (id),
    CONSTRAINT certificate_no_version_uk UNIQUE (certificate_no, version),
    CONSTRAINT certificate_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT certificate_superseded_by_fk FOREIGN KEY (superseded_by_id) REFERENCES certificate (id) ON DELETE SET NULL,
    CONSTRAINT certificate_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL),
    CONSTRAINT certificate_version_ck CHECK (version >= 1)
);

CREATE UNIQUE INDEX IF NOT EXISTS certificate_active_no_uk ON certificate (certificate_no) WHERE (is_active IS TRUE);

CREATE INDEX IF NOT EXISTS certificate_cert_code_ix ON certificate (cert_code);

CREATE INDEX IF NOT EXISTS certificate_doc_admin_ix ON certificate (doc_administration);

CREATE INDEX IF NOT EXISTS certificate_org_ix ON certificate (org_id);

CREATE INDEX IF NOT EXISTS certificate_ship_ix ON certificate (ship_id);

CREATE INDEX IF NOT EXISTS certificate_superseded_by_ix ON certificate (superseded_by_id);

ALTER TABLE certificate ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_staff_read ON certificate FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    template_id integer,
    instantiated_at timestamptz DEFAULT now() NOT NULL,
    instantiated_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_breakdown_pkey PRIMARY KEY (id),
    CONSTRAINT ship_breakdown_ship_uk UNIQUE (ship_id),
    CONSTRAINT ship_breakdown_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS ship_breakdown_template_fk_ix ON ship_breakdown (template_id);

ALTER TABLE ship_breakdown ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_staff_read ON ship_breakdown FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_node (
    id uuid DEFAULT uuidv7(),
    ship_breakdown_id uuid NOT NULL,
    ship_id uuid NOT NULL,
    parent_node_id uuid,
    template_node_id integer,
    node_kind varchar(30) DEFAULT 'system' NOT NULL,
    space_type varchar(30),
    equipment_type varchar(30),
    code varchar(50) NOT NULL,
    instance_no integer,
    name varchar(200) NOT NULL,
    description text,
    depth integer DEFAULT 0 NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    status varchar(20) DEFAULT 'active' NOT NULL,
    installed_date date,
    removed_date date,
    replaces_node_id uuid,
    is_from_template boolean DEFAULT true NOT NULL,
    is_modified boolean DEFAULT false NOT NULL,
    metadata jsonb DEFAULT '{}' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_breakdown_node_pkey PRIMARY KEY (id),
    CONSTRAINT uq_ship_node_breakdown_id_id UNIQUE (ship_breakdown_id, id),
    CONSTRAINT ship_breakdown_node_replaces_node_id_fkey FOREIGN KEY (replaces_node_id) REFERENCES ship_breakdown_node (id) ON DELETE SET NULL,
    CONSTRAINT ship_breakdown_node_ship_breakdown_id_fkey FOREIGN KEY (ship_breakdown_id) REFERENCES ship_breakdown (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_node_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT chk_no_self_parent_ship CHECK (parent_node_id IS NULL OR id <> parent_node_id),
    CONSTRAINT chk_ship_node_removed_date CHECK (status::text = 'removed'::text AND removed_date IS NOT NULL OR status::text = 'active'::text AND removed_date IS NULL),
    CONSTRAINT chk_ship_node_status CHECK (status::text IN ('active'::character varying, 'removed'::character varying))
);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_breakdown_ix ON ship_breakdown_node (ship_breakdown_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_parent_ix ON ship_breakdown_node (parent_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_replaces_ix ON ship_breakdown_node (replaces_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_ship_ix ON ship_breakdown_node (ship_id, status);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_template_ix ON ship_breakdown_node (template_node_id);

CREATE UNIQUE INDEX IF NOT EXISTS uq_ship_node_live_code ON ship_breakdown_node (ship_breakdown_id, code) WHERE ((status)::text = 'active'::text);

ALTER TABLE ship_breakdown_node ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_node_staff_read ON ship_breakdown_node FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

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
    risk_mitigation text,
    regulatory_reference text,
    severity text,
    raised_by uuid,
    closed_by uuid,
    closed_at timestamptz,
    closing_job_id uuid,
    flag_concurrence_doc_id uuid,
    ship_breakdown_node_id uuid,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT finding_comment_pk PRIMARY KEY (id),
    CONSTRAINT finding_comment_breakdown_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE RESTRICT,
    CONSTRAINT finding_comment_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT finding_comment_severity_ck CHECK (severity IS NULL OR (severity IN ('detainable'::text, 'major_non_conformity'::text, 'action_required_prior_to_departure'::text, 'rectify_within_14_days'::text, 'rectify_within_30_days'::text, 'next_scheduled_survey'::text))),
    CONSTRAINT finding_comment_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS finding_comment_breakdown_node_ix ON finding_comment (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS finding_comment_org_ix ON finding_comment (org_id);

CREATE INDEX IF NOT EXISTS finding_comment_ship_ix ON finding_comment (ship_id);

CREATE INDEX IF NOT EXISTS finding_comment_status_ix ON finding_comment (status) WHERE (is_active IS TRUE);

ALTER TABLE finding_comment ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_comment_staff_read ON finding_comment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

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

CREATE POLICY finding_comment_certificate_staff_read ON finding_comment_certificate FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_condition (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    ship_breakdown_node_id uuid NOT NULL,
    assessed_date date NOT NULL,
    coating_condition varchar(20),
    coating_type varchar(20),
    corrosion_level varchar(20),
    wastage_pct numeric(5,2),
    job_id uuid,
    assessed_by uuid,
    remarks text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_breakdown_condition_pkey PRIMARY KEY (id),
    CONSTRAINT ship_breakdown_condition_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_condition_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT chk_sbc_coating_condition CHECK (coating_condition IS NULL OR (coating_condition::text IN ('good'::character varying, 'fair'::character varying, 'poor'::character varying, 'not_coated'::character varying))),
    CONSTRAINT chk_sbc_coating_type CHECK (coating_type IS NULL OR (coating_type::text IN ('hard'::character varying, 'soft'::character varying, 'semi_hard'::character varying, 'none'::character varying))),
    CONSTRAINT chk_sbc_corrosion_level CHECK (corrosion_level IS NULL OR (corrosion_level::text IN ('none'::character varying, 'slight'::character varying, 'moderate'::character varying, 'substantial'::character varying, 'excessive'::character varying))),
    CONSTRAINT chk_sbc_wastage_pct CHECK (wastage_pct IS NULL OR wastage_pct >= 0::numeric AND wastage_pct <= 100::numeric)
);

CREATE INDEX IF NOT EXISTS ship_breakdown_condition_job_ix ON ship_breakdown_condition (job_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_condition_node_ix ON ship_breakdown_condition (ship_breakdown_node_id, assessed_date DESC);

CREATE INDEX IF NOT EXISTS ship_breakdown_condition_ship_ix ON ship_breakdown_condition (ship_id, assessed_date DESC);

ALTER TABLE ship_breakdown_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_condition_staff_read ON ship_breakdown_condition FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_event (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    ship_breakdown_id uuid NOT NULL,
    ship_breakdown_node_id uuid,
    event_type varchar(40) NOT NULL,
    reason_code varchar(40),
    public_summary text,
    internal_note text,
    reference_no varchar(100),
    job_id uuid,
    old_values jsonb,
    new_values jsonb,
    recorded_by uuid,
    recorded_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT ship_breakdown_event_pkey PRIMARY KEY (id),
    CONSTRAINT ship_breakdown_event_ship_breakdown_id_fkey FOREIGN KEY (ship_breakdown_id) REFERENCES ship_breakdown (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_event_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE SET NULL,
    CONSTRAINT ship_breakdown_event_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_event_type_ck CHECK (event_type::text IN ('instantiated'::character varying, 'cloned'::character varying, 'node_added'::character varying, 'node_updated'::character varying, 'node_moved'::character varying, 'particulars_updated'::character varying, 'node_removed'::character varying, 'node_replaced'::character varying, 'template_upgraded'::character varying, 'condition_recorded'::character varying))
);

CREATE INDEX IF NOT EXISTS ship_breakdown_event_breakdown_ix ON ship_breakdown_event (ship_breakdown_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_event_job_ix ON ship_breakdown_event (job_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_event_node_ix ON ship_breakdown_event (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_event_ship_ix ON ship_breakdown_event (ship_id, recorded_at DESC);

ALTER TABLE ship_breakdown_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_event_staff_read ON ship_breakdown_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_node_particular (
    id uuid DEFAULT uuidv7(),
    ship_breakdown_node_id uuid NOT NULL,
    template_particular_id integer,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(200) NOT NULL,
    attr_value text,
    data_type core.data_type_enum DEFAULT 'text'::core.data_type_enum NOT NULL,
    unit varchar(20),
    selection_options jsonb,
    is_internal boolean DEFAULT false NOT NULL,
    is_modified boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_breakdown_node_particular_pkey PRIMARY KEY (id),
    CONSTRAINT uq_snode_attr UNIQUE (ship_breakdown_node_id, attr_key),
    CONSTRAINT ship_breakdown_node_particular_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_part_node_ix ON ship_breakdown_node_particular (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_node_part_tmpl_ix ON ship_breakdown_node_particular (template_particular_id);

ALTER TABLE ship_breakdown_node_particular ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_node_particular_staff_read ON ship_breakdown_node_particular FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_breakdown_survey_item (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    ship_breakdown_node_id uuid NOT NULL,
    survey_catalog_id integer NOT NULL,
    scheme varchar(20) DEFAULT 'CMS' NOT NULL,
    interval_months integer DEFAULT 60 NOT NULL,
    last_credited_date date,
    last_credited_job_id uuid,
    next_due_date date,
    postponed_to date,
    status varchar(20) DEFAULT 'active' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_breakdown_survey_item_pkey PRIMARY KEY (id),
    CONSTRAINT uq_ship_breakdown_survey_item UNIQUE (ship_breakdown_node_id, survey_catalog_id, scheme),
    CONSTRAINT ship_breakdown_survey_item_ship_breakdown_node_id_fkey FOREIGN KEY (ship_breakdown_node_id) REFERENCES ship_breakdown_node (id) ON DELETE CASCADE,
    CONSTRAINT ship_breakdown_survey_item_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE,
    CONSTRAINT chk_sbsi_interval CHECK (interval_months >= 1 AND interval_months <= 120),
    CONSTRAINT chk_sbsi_scheme CHECK (scheme::text IN ('CMS'::character varying, 'CHS'::character varying, 'PERIODIC'::character varying)),
    CONSTRAINT chk_sbsi_status CHECK (status::text IN ('active'::character varying, 'retired'::character varying))
);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_cat_ix ON ship_breakdown_survey_item (survey_catalog_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_job_ix ON ship_breakdown_survey_item (last_credited_job_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_node_ix ON ship_breakdown_survey_item (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS ship_breakdown_survey_item_ship_ix ON ship_breakdown_survey_item (ship_id, status, next_due_date);

ALTER TABLE ship_breakdown_survey_item ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_breakdown_survey_item_staff_read ON ship_breakdown_survey_item FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_class_notation (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    notation_id integer NOT NULL,
    status text DEFAULT 'requested' NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    assigned_date date,
    effective_date date,
    expiry_date date,
    parameter_values jsonb,
    approved_by uuid,
    approval_reference varchar(200),
    survey_request_id uuid,
    job_id uuid,
    remarks text,
    is_current boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_class_notation_pk PRIMARY KEY (id),
    CONSTRAINT ship_class_notation_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT ship_class_notation_assigned_date_ck CHECK ((status IN ('requested'::text, 'cancelled'::text)) OR assigned_date IS NOT NULL),
    CONSTRAINT ship_class_notation_is_current_ck CHECK ((status IN ('requested'::text, 'active'::text, 'suspended'::text)) AND is_current IS TRUE OR (status = ANY (ARRAY['withdrawn'::text, 'cancelled'::text])) AND is_current IS FALSE),
    CONSTRAINT ship_class_notation_status_ck CHECK (status IN ('requested'::text, 'active'::text, 'suspended'::text, 'withdrawn'::text, 'cancelled'::text))
);

CREATE INDEX IF NOT EXISTS ship_class_notation_approved_by_ix ON ship_class_notation (approved_by);

CREATE UNIQUE INDEX IF NOT EXISTS ship_class_notation_current_uk ON ship_class_notation (ship_id, notation_id) WHERE (is_current IS TRUE);

CREATE INDEX IF NOT EXISTS ship_class_notation_job_ix ON ship_class_notation (job_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_notation_ix ON ship_class_notation (notation_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_ship_ix ON ship_class_notation (ship_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_survey_req_ix ON ship_class_notation (survey_request_id);

ALTER TABLE ship_class_notation ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_class_notation_staff_read ON ship_class_notation FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_class_notation_event (
    id uuid DEFAULT uuidv7(),
    ship_class_notation_id uuid NOT NULL,
    ship_id uuid NOT NULL,
    event_type text NOT NULL,
    from_status text,
    to_status text NOT NULL,
    effective_date date NOT NULL,
    reason_code varchar(40),
    reason_text text,
    internal_note text,
    parameter_values_before jsonb,
    parameter_values_after jsonb,
    approval_reference varchar(200),
    survey_request_id uuid,
    job_id uuid,
    finding_id uuid,
    actor_id uuid NOT NULL,
    occurred_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT ship_class_notation_event_pk PRIMARY KEY (id),
    CONSTRAINT ship_class_notation_event_finding_fk FOREIGN KEY (finding_id) REFERENCES finding_comment (id) ON DELETE SET NULL,
    CONSTRAINT ship_class_notation_event_scn_fk FOREIGN KEY (ship_class_notation_id) REFERENCES ship_class_notation (id) ON DELETE RESTRICT,
    CONSTRAINT ship_class_notation_event_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT ship_class_notation_event_type_ck CHECK (event_type IN ('requested'::text, 'assigned'::text, 'suspended'::text, 'reinstated'::text, 'withdrawn'::text, 'cancelled'::text, 'amended'::text, 'superseded'::text))
);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_actor_ix ON ship_class_notation_event (actor_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_finding_ix ON ship_class_notation_event (finding_id);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_reason_ix ON ship_class_notation_event (reason_code);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_scn_ix ON ship_class_notation_event (ship_class_notation_id, occurred_at DESC);

CREATE INDEX IF NOT EXISTS ship_class_notation_event_ship_ix ON ship_class_notation_event (ship_id, occurred_at DESC);

ALTER TABLE ship_class_notation_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_class_notation_event_staff_read ON ship_class_notation_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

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

CREATE POLICY ship_party_ext_read ON ship_party FOR SELECT TO ext_user USING (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]));

CREATE POLICY ship_party_staff_read ON ship_party FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_cycle (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    cycle_kind text NOT NULL,
    certificate_id uuid,
    anniversary_month smallint NOT NULL,
    anniversary_day smallint NOT NULL,
    cycle_start_date date NOT NULL,
    cycle_expiry_date date NOT NULL,
    harmonised_with_id uuid,
    status text DEFAULT 'active' NOT NULL,
    is_provisional boolean DEFAULT false NOT NULL,
    supersedes_id uuid,
    basis_note text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_cycle_pk PRIMARY KEY (id),
    CONSTRAINT survey_cycle_certificate_fk FOREIGN KEY (certificate_id) REFERENCES certificate (id) ON DELETE RESTRICT,
    CONSTRAINT survey_cycle_harmonised_fk FOREIGN KEY (harmonised_with_id) REFERENCES survey_cycle (id) ON DELETE SET NULL,
    CONSTRAINT survey_cycle_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT survey_cycle_supersedes_fk FOREIGN KEY (supersedes_id) REFERENCES survey_cycle (id) ON DELETE SET NULL,
    CONSTRAINT survey_cycle_anniv_ck CHECK (anniversary_month >= 1 AND anniversary_month <= 12 AND anniversary_day >= 1 AND anniversary_day <= 31),
    CONSTRAINT survey_cycle_cert_scope_ck CHECK (cycle_kind = 'certificate'::text AND certificate_id IS NOT NULL OR cycle_kind <> 'certificate'::text AND certificate_id IS NULL),
    CONSTRAINT survey_cycle_dates_ck CHECK (cycle_expiry_date > cycle_start_date),
    CONSTRAINT survey_cycle_kind_ck CHECK (cycle_kind IN ('hssc'::text, 'class'::text, 'certificate'::text, 'ism'::text, 'isps'::text, 'mlc'::text, 'tailshaft'::text, 'boiler'::text)),
    CONSTRAINT survey_cycle_status_ck CHECK (status IN ('active'::text, 'superseded'::text))
);

CREATE UNIQUE INDEX IF NOT EXISTS survey_cycle_active_cert_uk ON survey_cycle (certificate_id) WHERE (status = 'active'::text) AND (certificate_id IS NOT NULL);

CREATE UNIQUE INDEX IF NOT EXISTS survey_cycle_active_ship_kind_uk ON survey_cycle (ship_id, cycle_kind) WHERE (status = 'active'::text) AND (certificate_id IS NULL);

CREATE INDEX IF NOT EXISTS survey_cycle_harmonised_ix ON survey_cycle (harmonised_with_id);

CREATE INDEX IF NOT EXISTS survey_cycle_ship_ix ON survey_cycle (ship_id);

ALTER TABLE survey_cycle ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_cycle_staff_read ON survey_cycle FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit (
    id uuid DEFAULT uuidv7(),
    ship_id uuid,
    org_id uuid,
    certificate_type_code varchar(10),
    certificate_id uuid,
    survey_catalog_id integer,
    ship_class_notation_id uuid,
    survey_cycle_id uuid,
    obligation_kind text,
    cycle_anniversary_index smallint,
    description varchar(120) NOT NULL,
    last_held_date date,
    place_held varchar(50) NOT NULL,
    completed_for_cycle boolean DEFAULT false NOT NULL,
    commenced_date date,
    commenced_job_id uuid,
    last_completed_job_id uuid,
    due_date date,
    postponement_date date,
    extension_until date,
    extension_basis text,
    extension_document_id uuid,
    satisfied_by_survey_audit_id uuid,
    schedule_status varchar(2),
    window_from date,
    window_to date,
    fee numeric(9,2),
    is_ordered boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_audit_pk PRIMARY KEY (id),
    CONSTRAINT survey_audit_certificate_fk FOREIGN KEY (certificate_id) REFERENCES certificate (id) ON DELETE RESTRICT,
    CONSTRAINT survey_audit_cycle_fk FOREIGN KEY (survey_cycle_id) REFERENCES survey_cycle (id) ON DELETE RESTRICT,
    CONSTRAINT survey_audit_satisfied_by_fk FOREIGN KEY (satisfied_by_survey_audit_id) REFERENCES survey_audit (id) ON DELETE SET NULL,
    CONSTRAINT survey_audit_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT survey_audit_ship_notation_fk FOREIGN KEY (ship_class_notation_id) REFERENCES ship_class_notation (id) ON DELETE SET NULL,
    CONSTRAINT survey_audit_anniv_idx_ck CHECK (cycle_anniversary_index IS NULL OR cycle_anniversary_index >= 1 AND cycle_anniversary_index <= 5),
    CONSTRAINT survey_audit_extension_basis_ck CHECK (extension_basis IS NULL OR (extension_basis IN ('solas_i_14_e'::text, 'solas_i_14_f'::text, 'class_postponement'::text, 'iacs_ur_z21'::text, 'force_majeure_class'::text))),
    CONSTRAINT survey_audit_obligation_kind_ck CHECK (obligation_kind IS NULL OR (obligation_kind IN ('annual'::text, 'intermediate'::text, 'periodical'::text, 'renewal'::text, 'bottom'::text, 'continuous_item'::text, 'audit_initial'::text, 'audit_intermediate'::text, 'audit_renewal'::text, 'tailshaft'::text, 'boiler'::text, 'other'::text))),
    CONSTRAINT survey_audit_range_ck CHECK (window_from IS NULL OR window_to IS NULL OR window_to >= window_from),
    CONSTRAINT survey_audit_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL OR certificate_id IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS survey_audit_catalog_ix ON survey_audit (survey_catalog_id);

CREATE INDEX IF NOT EXISTS survey_audit_certificate_ix ON survey_audit (certificate_id);

CREATE INDEX IF NOT EXISTS survey_audit_cycle_ix ON survey_audit (survey_cycle_id);

CREATE INDEX IF NOT EXISTS survey_audit_due_ix ON survey_audit (due_date) WHERE (is_active IS TRUE);

CREATE INDEX IF NOT EXISTS survey_audit_org_ix ON survey_audit (org_id);

CREATE INDEX IF NOT EXISTS survey_audit_satisfied_by_ix ON survey_audit (satisfied_by_survey_audit_id);

CREATE INDEX IF NOT EXISTS survey_audit_ship_ix ON survey_audit (ship_id);

CREATE INDEX IF NOT EXISTS survey_audit_ship_notation_ix ON survey_audit (ship_class_notation_id);

ALTER TABLE survey_audit ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_staff_read ON survey_audit FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_endorsement (
    id uuid DEFAULT uuidv7(),
    certificate_id uuid NOT NULL,
    endorsement_kind text NOT NULL,
    anniversary_index smallint,
    survey_audit_id uuid,
    endorsed_date date NOT NULL,
    place_endorsed varchar(100),
    endorsed_by_user_id uuid,
    job_id uuid,
    job_report_id uuid,
    certificate_line_id uuid,
    remarks text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT certificate_endorsement_pk PRIMARY KEY (id),
    CONSTRAINT certificate_endorsement_cert_fk FOREIGN KEY (certificate_id) REFERENCES certificate (id) ON DELETE RESTRICT,
    CONSTRAINT certificate_endorsement_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES survey_audit (id) ON DELETE SET NULL,
    CONSTRAINT certificate_endorsement_anniv_ck CHECK (anniversary_index IS NULL OR anniversary_index >= 1 AND anniversary_index <= 4),
    CONSTRAINT certificate_endorsement_interm_window_ck CHECK (endorsement_kind <> 'intermediate'::text OR anniversary_index IS NULL OR (anniversary_index IN (2, 3))),
    CONSTRAINT certificate_endorsement_kind_ck CHECK (endorsement_kind IN ('annual'::text, 'intermediate'::text, 'periodical'::text, 'bottom'::text, 'extension'::text, 'statement'::text))
);

CREATE INDEX IF NOT EXISTS certificate_endorsement_cert_ix ON certificate_endorsement (certificate_id);

CREATE UNIQUE INDEX IF NOT EXISTS certificate_endorsement_cert_line_uk ON certificate_endorsement (certificate_line_id) WHERE (certificate_line_id IS NOT NULL);

CREATE UNIQUE INDEX IF NOT EXISTS certificate_endorsement_intermediate_uk ON certificate_endorsement (certificate_id) WHERE (endorsement_kind = 'intermediate'::text);

CREATE INDEX IF NOT EXISTS certificate_endorsement_job_ix ON certificate_endorsement (job_id);

CREATE UNIQUE INDEX IF NOT EXISTS certificate_endorsement_slot_uk ON certificate_endorsement (certificate_id, anniversary_index) WHERE (endorsement_kind IN ('annual'::text, 'intermediate'::text, 'periodical'::text)) AND (anniversary_index IS NOT NULL);

ALTER TABLE certificate_endorsement ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_endorsement_staff_read ON certificate_endorsement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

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

CREATE POLICY finding_comment_survey_audit_staff_read ON finding_comment_survey_audit FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_schedule_event (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    survey_cycle_id uuid,
    survey_audit_id uuid,
    event_type text NOT NULL,
    legal_basis text,
    before_values jsonb,
    after_values jsonb,
    job_id uuid,
    job_report_id uuid,
    authorisation_document_id uuid,
    actor_id uuid,
    occurred_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT survey_schedule_event_pk PRIMARY KEY (id),
    CONSTRAINT survey_schedule_event_cycle_fk FOREIGN KEY (survey_cycle_id) REFERENCES survey_cycle (id) ON DELETE RESTRICT,
    CONSTRAINT survey_schedule_event_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES survey_audit (id) ON DELETE RESTRICT,
    CONSTRAINT survey_schedule_event_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT survey_schedule_event_type_ck CHECK (event_type IN ('credited'::text, 'partial_credited'::text, 'renewal_commenced'::text, 'cycle_created'::text, 'cycle_rebased'::text, 'anniversary_amended'::text, 'extension_granted'::text, 'postponement_granted'::text, 'became_overdue'::text, 'overdue_cleared'::text, 'obligation_waived_by_intermediate'::text, 'manual_correction'::text, 'window_recomputed'::text, 'completed_overdue'::text, 'harmonisation_broken'::text))
);

CREATE INDEX IF NOT EXISTS survey_schedule_event_cycle_ix ON survey_schedule_event (survey_cycle_id, occurred_at DESC);

CREATE INDEX IF NOT EXISTS survey_schedule_event_sa_ix ON survey_schedule_event (survey_audit_id, occurred_at DESC);

CREATE INDEX IF NOT EXISTS survey_schedule_event_ship_ix ON survey_schedule_event (ship_id, occurred_at DESC);

ALTER TABLE survey_schedule_event ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_schedule_event_staff_read ON survey_schedule_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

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

ALTER TABLE certificate_endorsement
ADD CONSTRAINT certificate_endorsement_user_fk FOREIGN KEY (endorsed_by_user_id) REFERENCES iam.app_user (id) ON DELETE SET NULL;

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_closed_by_fk FOREIGN KEY (closed_by) REFERENCES iam.app_user (id);

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_flag_doc_fk FOREIGN KEY (flag_concurrence_doc_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE CASCADE;

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_raised_by_fk FOREIGN KEY (raised_by) REFERENCES iam.app_user (id);

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_status_fk FOREIGN KEY (status) REFERENCES core.finding_status (code);

ALTER TABLE finding_comment
ADD CONSTRAINT finding_comment_type_fk FOREIGN KEY (finding_type) REFERENCES core.finding_type (code);

ALTER TABLE ship
ADD CONSTRAINT ship_administration_type_fkey FOREIGN KEY (administration_type) REFERENCES core.administration_type (code);

ALTER TABLE ship
ADD CONSTRAINT ship_class_status_fkey FOREIGN KEY (class_status) REFERENCES core.class_status (code);

ALTER TABLE ship
ADD CONSTRAINT ship_classed_by_fkey FOREIGN KEY (classed_by) REFERENCES core.classification_society (code);

ALTER TABLE ship
ADD CONSTRAINT ship_dual_class_fkey FOREIGN KEY (dual_class) REFERENCES core.classification_society (code);

ALTER TABLE ship
ADD CONSTRAINT ship_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES core.flag (code);

ALTER TABLE ship
ADD CONSTRAINT ship_previous_society_fkey FOREIGN KEY (previous_society) REFERENCES core.classification_society (code);

ALTER TABLE ship
ADD CONSTRAINT ship_responsible_office_fk FOREIGN KEY (responsible_office_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE ship
ADD CONSTRAINT ship_status_fk FOREIGN KEY (status) REFERENCES core.ship_status (code);

ALTER TABLE ship
ADD CONSTRAINT ship_type_iacs_fkey FOREIGN KEY (type_iacs) REFERENCES core.vessel_type_iacs (code);

ALTER TABLE ship
ADD CONSTRAINT ship_type_mms_fkey FOREIGN KEY (type_mms) REFERENCES core.vessel_type_mms (code);

ALTER TABLE ship_breakdown
ADD CONSTRAINT ship_breakdown_instantiated_by_fkey FOREIGN KEY (instantiated_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_breakdown
ADD CONSTRAINT ship_breakdown_template_id_fkey FOREIGN KEY (template_id) REFERENCES core.breakdown_template (id) ON DELETE SET NULL;

ALTER TABLE ship_breakdown_condition
ADD CONSTRAINT ship_breakdown_condition_assessed_by_fkey FOREIGN KEY (assessed_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_breakdown_event
ADD CONSTRAINT ship_breakdown_event_reason_code_fkey FOREIGN KEY (reason_code) REFERENCES core.breakdown_change_reason (code);

ALTER TABLE ship_breakdown_event
ADD CONSTRAINT ship_breakdown_event_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_breakdown_node
ADD CONSTRAINT ship_breakdown_node_equipment_type_fkey FOREIGN KEY (equipment_type) REFERENCES core.equipment_type (code);

ALTER TABLE ship_breakdown_node
ADD CONSTRAINT ship_breakdown_node_node_kind_fkey FOREIGN KEY (node_kind) REFERENCES core.breakdown_node_kind (code);

ALTER TABLE ship_breakdown_node
ADD CONSTRAINT ship_breakdown_node_space_type_fkey FOREIGN KEY (space_type) REFERENCES core.space_type (code);

ALTER TABLE ship_breakdown_node
ADD CONSTRAINT ship_breakdown_node_template_node_id_fkey FOREIGN KEY (template_node_id) REFERENCES core.breakdown_template_node (id) ON DELETE SET NULL;

ALTER TABLE ship_breakdown_node
ADD CONSTRAINT fk_ship_node_parent_same_breakdown FOREIGN KEY (ship_breakdown_id, parent_node_id) REFERENCES ship_breakdown_node (ship_breakdown_id, id) ON DELETE RESTRICT;

ALTER TABLE ship_breakdown_node_particular
ADD CONSTRAINT ship_breakdown_node_particular_template_particular_id_fkey FOREIGN KEY (template_particular_id) REFERENCES core.breakdown_template_node_particular (id) ON DELETE SET NULL;

ALTER TABLE ship_breakdown_survey_item
ADD CONSTRAINT ship_breakdown_survey_item_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE RESTRICT;

ALTER TABLE ship_class_notation
ADD CONSTRAINT ship_class_notation_approved_by_fk FOREIGN KEY (approved_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_class_notation
ADD CONSTRAINT ship_class_notation_notation_fk FOREIGN KEY (notation_id) REFERENCES core.class_notation (id) ON DELETE RESTRICT;

ALTER TABLE ship_class_notation_event
ADD CONSTRAINT ship_class_notation_event_actor_fk FOREIGN KEY (actor_id) REFERENCES iam.app_user (id);

ALTER TABLE ship_class_notation_event
ADD CONSTRAINT ship_class_notation_event_reason_fk FOREIGN KEY (reason_code) REFERENCES core.notation_status_reason (code);

ALTER TABLE ship_party
ADD CONSTRAINT ship_party_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id);

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_catalog_fk FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE SET NULL;

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_certificate_type_fk FOREIGN KEY (certificate_type_code) REFERENCES core.certificate_type (code) ON DELETE SET NULL;

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_extension_doc_fk FOREIGN KEY (extension_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE RESTRICT;

ALTER TABLE survey_audit
ADD CONSTRAINT survey_audit_schedule_status_fkey FOREIGN KEY (schedule_status) REFERENCES core.survey_audit_status (code);

ALTER TABLE survey_schedule_event
ADD CONSTRAINT survey_schedule_event_actor_fk FOREIGN KEY (actor_id) REFERENCES iam.app_user (id);

ALTER TABLE survey_schedule_event
ADD CONSTRAINT survey_schedule_event_auth_doc_fk FOREIGN KEY (authorisation_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

CREATE POLICY certificate_ext_read ON certificate FOR SELECT TO ext_user USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]))));

CREATE POLICY certificate_endorsement_ext_read ON certificate_endorsement FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM certificate c WHERE (c.id = certificate_endorsement.certificate_id)));

CREATE POLICY finding_comment_ext_read ON finding_comment FOR SELECT TO ext_user USING ((is_private IS FALSE) AND (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])))));

CREATE POLICY finding_comment_certificate_ext_read ON finding_comment_certificate FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM finding_comment fc WHERE (fc.id = finding_comment_certificate.finding_comment_id)));

CREATE POLICY finding_comment_survey_audit_ext_read ON finding_comment_survey_audit FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM finding_comment fc WHERE (fc.id = finding_comment_survey_audit.finding_comment_id)));

CREATE POLICY ship_breakdown_ext_read ON ship_breakdown FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_breakdown_condition_ext_read ON ship_breakdown_condition FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_breakdown_event_ext_read ON ship_breakdown_event FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_breakdown_node_ext_read ON ship_breakdown_node FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_breakdown sb WHERE ((sb.id = ship_breakdown_node.ship_breakdown_id) AND private.ext_can_read_ship(sb.ship_id))));

CREATE POLICY ship_breakdown_node_particular_ext_read ON ship_breakdown_node_particular FOR SELECT TO ext_user USING ((is_internal IS FALSE) AND (EXISTS ( SELECT 1 FROM (ship_breakdown_node sbn JOIN ship_breakdown sb ON ((sb.id = sbn.ship_breakdown_id))) WHERE ((sbn.id = ship_breakdown_node_particular.ship_breakdown_node_id) AND private.ext_can_read_ship(sb.ship_id)))));

CREATE POLICY ship_breakdown_survey_item_ext_read ON ship_breakdown_survey_item FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_class_notation_ext_read ON ship_class_notation FOR SELECT TO ext_user USING ((status = ANY (ARRAY['active', 'suspended', 'withdrawn'])) AND private.ext_can_read_ship(ship_id));

CREATE POLICY ship_class_notation_event_ext_read ON ship_class_notation_event FOR SELECT TO ext_user USING ((event_type = ANY (ARRAY['assigned', 'suspended', 'reinstated', 'withdrawn', 'amended', 'superseded'])) AND private.ext_can_read_ship(ship_id));

CREATE POLICY survey_audit_ext_read ON survey_audit FOR SELECT TO ext_user USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (EXISTS ( SELECT 1 FROM certificate c WHERE (c.id = survey_audit.certificate_id))))));

CREATE POLICY survey_cycle_ext_read ON survey_cycle FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY survey_schedule_event_ext_read ON survey_schedule_event FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE OR REPLACE TRIGGER certificate_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON certificate
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER certificate_endorsement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON certificate_endorsement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER certificate_endorsement_stamp
    BEFORE INSERT OR UPDATE ON certificate_endorsement
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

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

CREATE OR REPLACE TRIGGER ship_breakdown_condition_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_condition_stamp
    BEFORE INSERT OR UPDATE ON ship_breakdown_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_breakdown_event_append_only
    BEFORE UPDATE OR DELETE ON ship_breakdown_event
    FOR EACH ROW
    EXECUTE FUNCTION private.breakdown_event_append_only();

CREATE OR REPLACE TRIGGER ship_breakdown_node_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_node
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_node_particular_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_node_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_node_particular_stamp
    BEFORE INSERT OR UPDATE ON ship_breakdown_node_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_breakdown_node_stamp
    BEFORE INSERT OR UPDATE ON ship_breakdown_node
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_breakdown_node_tree_check
    BEFORE INSERT OR UPDATE ON ship_breakdown_node
    FOR EACH ROW
    EXECUTE FUNCTION private.ship_breakdown_node_tree_check();

CREATE OR REPLACE TRIGGER ship_breakdown_stamp
    BEFORE INSERT OR UPDATE ON ship_breakdown
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_breakdown_survey_item_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_breakdown_survey_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_breakdown_survey_item_stamp
    BEFORE INSERT OR UPDATE ON ship_breakdown_survey_item
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_class_notation_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_class_notation
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_class_notation_event_append_only
    BEFORE UPDATE OR DELETE ON ship_class_notation_event
    FOR EACH ROW
    EXECUTE FUNCTION private.notation_event_append_only();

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

CREATE OR REPLACE TRIGGER survey_cycle_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_cycle
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_cycle_stamp
    BEFORE INSERT OR UPDATE ON survey_cycle
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER survey_schedule_event_append_only
    BEFORE UPDATE OR DELETE ON survey_schedule_event
    FOR EACH ROW
    EXECUTE FUNCTION private.survey_schedule_event_append_only();

GRANT SELECT ON TABLE certificate TO ext_user;

GRANT SELECT ON TABLE certificate TO int_auditor;

GRANT SELECT ON TABLE certificate TO int_compliance;

GRANT SELECT ON TABLE certificate TO int_coordinator;

GRANT SELECT ON TABLE certificate TO int_finance;

GRANT SELECT ON TABLE certificate TO int_hr;

GRANT SELECT ON TABLE certificate TO int_manager;

GRANT SELECT ON TABLE certificate TO int_surveyor;

GRANT SELECT ON TABLE certificate TO int_sysadmin;

GRANT SELECT ON TABLE certificate TO int_training;

GRANT SELECT ON TABLE certificate TO int_viewer;

GRANT SELECT ON TABLE certificate_endorsement TO ext_user;

GRANT SELECT ON TABLE certificate_endorsement TO int_auditor;

GRANT SELECT ON TABLE certificate_endorsement TO int_compliance;

GRANT SELECT ON TABLE certificate_endorsement TO int_coordinator;

GRANT SELECT ON TABLE certificate_endorsement TO int_finance;

GRANT SELECT ON TABLE certificate_endorsement TO int_hr;

GRANT SELECT ON TABLE certificate_endorsement TO int_manager;

GRANT SELECT ON TABLE certificate_endorsement TO int_surveyor;

GRANT SELECT ON TABLE certificate_endorsement TO int_sysadmin;

GRANT SELECT ON TABLE certificate_endorsement TO int_training;

GRANT SELECT ON TABLE certificate_endorsement TO int_viewer;

GRANT SELECT ON TABLE finding_comment TO ext_user;

GRANT SELECT ON TABLE finding_comment TO int_auditor;

GRANT SELECT ON TABLE finding_comment TO int_compliance;

GRANT SELECT ON TABLE finding_comment TO int_coordinator;

GRANT SELECT ON TABLE finding_comment TO int_finance;

GRANT SELECT ON TABLE finding_comment TO int_hr;

GRANT SELECT ON TABLE finding_comment TO int_manager;

GRANT SELECT ON TABLE finding_comment TO int_surveyor;

GRANT SELECT ON TABLE finding_comment TO int_sysadmin;

GRANT SELECT ON TABLE finding_comment TO int_training;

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

GRANT SELECT ON TABLE finding_comment_certificate TO int_training;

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

GRANT SELECT ON TABLE finding_comment_survey_audit TO int_training;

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

GRANT SELECT ON TABLE ship TO int_training;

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

GRANT SELECT ON TABLE ship_breakdown TO int_training;

GRANT SELECT ON TABLE ship_breakdown TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_condition TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_training;

GRANT SELECT ON TABLE ship_breakdown_condition TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_event TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_event TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_event TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_event TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_event TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_event TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_event TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_event TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_event TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_event TO int_training;

GRANT SELECT ON TABLE ship_breakdown_event TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_node TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_node TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_node TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_node TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_node TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_node TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_node TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_node TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_node TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_node TO int_training;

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

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_training;

GRANT SELECT ON TABLE ship_breakdown_node_particular TO int_viewer;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO ext_user;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_auditor;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_compliance;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_coordinator;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_finance;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_hr;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_manager;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_surveyor;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_sysadmin;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_training;

GRANT SELECT ON TABLE ship_breakdown_survey_item TO int_viewer;

GRANT SELECT ON TABLE ship_class_notation TO ext_user;

GRANT SELECT ON TABLE ship_class_notation TO int_auditor;

GRANT SELECT ON TABLE ship_class_notation TO int_compliance;

GRANT SELECT ON TABLE ship_class_notation TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notation TO int_finance;

GRANT SELECT ON TABLE ship_class_notation TO int_hr;

GRANT SELECT ON TABLE ship_class_notation TO int_manager;

GRANT SELECT ON TABLE ship_class_notation TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notation TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notation TO int_training;

GRANT SELECT ON TABLE ship_class_notation TO int_viewer;

GRANT SELECT ON TABLE ship_class_notation_event TO ext_user;

GRANT SELECT ON TABLE ship_class_notation_event TO int_auditor;

GRANT SELECT ON TABLE ship_class_notation_event TO int_compliance;

GRANT SELECT ON TABLE ship_class_notation_event TO int_coordinator;

GRANT SELECT ON TABLE ship_class_notation_event TO int_finance;

GRANT SELECT ON TABLE ship_class_notation_event TO int_hr;

GRANT SELECT ON TABLE ship_class_notation_event TO int_manager;

GRANT SELECT ON TABLE ship_class_notation_event TO int_surveyor;

GRANT SELECT ON TABLE ship_class_notation_event TO int_sysadmin;

GRANT SELECT ON TABLE ship_class_notation_event TO int_training;

GRANT SELECT ON TABLE ship_class_notation_event TO int_viewer;

GRANT SELECT ON TABLE ship_party TO ext_user;

GRANT SELECT ON TABLE ship_party TO int_auditor;

GRANT SELECT ON TABLE ship_party TO int_compliance;

GRANT SELECT ON TABLE ship_party TO int_coordinator;

GRANT SELECT ON TABLE ship_party TO int_finance;

GRANT SELECT ON TABLE ship_party TO int_hr;

GRANT SELECT ON TABLE ship_party TO int_manager;

GRANT SELECT ON TABLE ship_party TO int_surveyor;

GRANT SELECT ON TABLE ship_party TO int_sysadmin;

GRANT SELECT ON TABLE ship_party TO int_training;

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

GRANT SELECT ON TABLE survey_audit TO int_training;

GRANT SELECT ON TABLE survey_audit TO int_viewer;

GRANT SELECT ON TABLE survey_cycle TO ext_user;

GRANT SELECT ON TABLE survey_cycle TO int_auditor;

GRANT SELECT ON TABLE survey_cycle TO int_compliance;

GRANT SELECT ON TABLE survey_cycle TO int_coordinator;

GRANT SELECT ON TABLE survey_cycle TO int_finance;

GRANT SELECT ON TABLE survey_cycle TO int_hr;

GRANT SELECT ON TABLE survey_cycle TO int_manager;

GRANT SELECT ON TABLE survey_cycle TO int_surveyor;

GRANT SELECT ON TABLE survey_cycle TO int_sysadmin;

GRANT SELECT ON TABLE survey_cycle TO int_training;

GRANT SELECT ON TABLE survey_cycle TO int_viewer;

GRANT SELECT ON TABLE survey_schedule_event TO ext_user;

GRANT SELECT ON TABLE survey_schedule_event TO int_auditor;

GRANT SELECT ON TABLE survey_schedule_event TO int_compliance;

GRANT SELECT ON TABLE survey_schedule_event TO int_coordinator;

GRANT SELECT ON TABLE survey_schedule_event TO int_finance;

GRANT SELECT ON TABLE survey_schedule_event TO int_hr;

GRANT SELECT ON TABLE survey_schedule_event TO int_manager;

GRANT SELECT ON TABLE survey_schedule_event TO int_surveyor;

GRANT SELECT ON TABLE survey_schedule_event TO int_sysadmin;

GRANT SELECT ON TABLE survey_schedule_event TO int_training;

GRANT SELECT ON TABLE survey_schedule_event TO int_viewer;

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
    additional_emails text[] DEFAULT '{}' NOT NULL,
    scope_description text,
    triage_notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_request_pk PRIMARY KEY (id),
    CONSTRAINT survey_request_request_no_uk UNIQUE (request_no),
    CONSTRAINT survey_request_additional_emails_ck CHECK (cardinality(additional_emails) <= 20),
    CONSTRAINT survey_request_dates_ck CHECK (estimated_departure >= estimated_arrival),
    CONSTRAINT survey_request_kind_ck CHECK (request_kind IN ('ship'::text, 'doc'::text)),
    CONSTRAINT survey_request_status_ck CHECK (status IN ('draft'::text, 'submitted'::text, 'accepted'::text, 'clarification_requested'::text, 'rejected'::text, 'cancelled'::text)),
    CONSTRAINT survey_request_target_ck CHECK (request_kind = 'ship'::text AND ship_id IS NOT NULL OR request_kind = 'doc'::text AND ship_id IS NULL)
);

CREATE INDEX IF NOT EXISTS survey_request_office_ix ON survey_request (office_unit_id);

CREATE INDEX IF NOT EXISTS survey_request_org_ix ON survey_request (org_id);

CREATE INDEX IF NOT EXISTS survey_request_ship_ix ON survey_request (ship_id);

CREATE INDEX IF NOT EXISTS survey_request_status_ix ON survey_request (status);

ALTER TABLE survey_request ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_request_ext_read ON survey_request FOR SELECT TO ext_user USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[]))));

CREATE POLICY survey_request_staff_read ON survey_request FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (office_unit_id = ANY (private.my_handling_offices()));

CREATE TABLE IF NOT EXISTS job (
    id uuid DEFAULT uuidv7(),
    job_type text DEFAULT 'survey' NOT NULL,
    report_workflow_type_code varchar(30),
    parent_job_id uuid,
    survey_request_id uuid,
    ship_id uuid,
    org_id uuid,
    office_unit_id uuid NOT NULL,
    handling_unit_id uuid,
    lead_user_id uuid,
    reviewer_user_id uuid,
    job_status core.task_status_enum DEFAULT 'draft'::core.task_status_enum NOT NULL,
    review_status text,
    reviewed_by uuid,
    reviewed_at timestamptz,
    review_notes text,
    staged_payload jsonb,
    description varchar(200),
    location varchar(100),
    commenced_date date,
    completed_date date,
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
    CONSTRAINT job_parent_fk FOREIGN KEY (parent_job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT job_request_fk FOREIGN KEY (survey_request_id) REFERENCES survey_request (id) ON DELETE SET NULL,
    CONSTRAINT job_dates_ck CHECK (commenced_date IS NULL OR completed_date IS NULL OR completed_date >= commenced_date),
    CONSTRAINT job_no_self_parent_ck CHECK (parent_job_id IS NULL OR parent_job_id <> id),
    CONSTRAINT job_review_status_ck CHECK (review_status IS NULL OR (review_status IN ('pending'::text, 'approved'::text, 'revision_requested'::text))),
    CONSTRAINT job_sod_ck CHECK (lead_user_id IS NULL OR reviewer_user_id IS NULL OR lead_user_id <> reviewer_user_id),
    CONSTRAINT job_target_ck CHECK (ship_id IS NOT NULL OR org_id IS NOT NULL),
    CONSTRAINT job_type_ck CHECK (job_type IN ('survey'::text, 'audit'::text, 'mc_testing'::text, 'newbuilding'::text, 'pac'::text, 'manual_support'::text))
);

CREATE INDEX IF NOT EXISTS job_handling_unit_ix ON job (handling_unit_id);

CREATE INDEX IF NOT EXISTS job_office_ix ON job (office_unit_id);

CREATE INDEX IF NOT EXISTS job_org_ix ON job (org_id);

CREATE INDEX IF NOT EXISTS job_parent_ix ON job (parent_job_id);

CREATE INDEX IF NOT EXISTS job_request_ix ON job (survey_request_id);

CREATE INDEX IF NOT EXISTS job_ship_ix ON job (ship_id);

CREATE INDEX IF NOT EXISTS job_status_ix ON job (job_status);

CREATE INDEX IF NOT EXISTS job_workflow_type_ix ON job (report_workflow_type_code);

ALTER TABLE job ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_ext_read ON job FOR SELECT TO ext_user USING (((ship_id IS NOT NULL) AND private.ext_can_read_ship(ship_id)) OR ((ship_id IS NULL) AND (org_id = ANY (private.my_org_ids()))));

CREATE POLICY job_staff_read ON job FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING ((office_unit_id = ANY (private.my_handling_offices())) OR ((handling_unit_id IS NOT NULL) AND (handling_unit_id = ANY (private.my_handling_offices()))));

CREATE TABLE IF NOT EXISTS attendance_record (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    user_id uuid NOT NULL,
    attended_from timestamptz NOT NULL,
    attended_to timestamptz NOT NULL,
    attended_local_date date,
    attendance_mode text NOT NULL,
    port_code text,
    location_detail text,
    boarding_evidence_doc_id uuid,
    notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT attendance_record_pk PRIMARY KEY (id),
    CONSTRAINT attendance_record_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT attendance_record_dates_ck CHECK (attended_to >= attended_from),
    CONSTRAINT attendance_record_mode_ck CHECK (attendance_mode IN ('onboard_afloat'::text, 'drydock'::text, 'in_water'::text, 'yard_site'::text, 'factory'::text, 'remote'::text))
);

CREATE INDEX IF NOT EXISTS attendance_record_job_ix ON attendance_record (job_id);

CREATE INDEX IF NOT EXISTS attendance_record_user_ix ON attendance_record (user_id);

ALTER TABLE attendance_record ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS billing_milestone (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    fee_type text NOT NULL,
    description text,
    amount numeric(12,2) NOT NULL,
    currency character(3) DEFAULT 'USD' NOT NULL,
    billed_status text DEFAULT 'unbilled' NOT NULL,
    invoiced_at timestamptz,
    paid_at timestamptz,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT billing_milestone_pk PRIMARY KEY (id),
    CONSTRAINT billing_milestone_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT billing_milestone_amount_ck CHECK (amount >= 0::numeric),
    CONSTRAINT billing_milestone_fee_type_ck CHECK (fee_type IN ('intake_fee'::text, 'attendance_hourly'::text, 'statutory_certificate_fee'::text, 'plan_appraisal_fee'::text, 'manual_support_fee'::text, 'travel_disbursement'::text)),
    CONSTRAINT billing_milestone_status_ck CHECK (billed_status IN ('unbilled'::text, 'invoiced'::text, 'paid'::text, 'waived'::text))
);

CREATE INDEX IF NOT EXISTS billing_milestone_job_ix ON billing_milestone (job_id);

ALTER TABLE billing_milestone ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_competence_bypass (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    user_id uuid NOT NULL,
    assignment_role text NOT NULL,
    missing_cells text[] NOT NULL,
    reason text NOT NULL,
    requested_by uuid NOT NULL,
    approved_by uuid NOT NULL,
    valid_until timestamptz NOT NULL,
    privileged_change_id uuid,
    revoked_at timestamptz,
    revoked_by uuid,
    revoke_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_competence_bypass_pk PRIMARY KEY (id),
    CONSTRAINT job_competence_bypass_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT job_competence_bypass_cells_ck CHECK (cardinality(missing_cells) > 0),
    CONSTRAINT job_competence_bypass_reason_ck CHECK (btrim(reason) <> ''::text),
    CONSTRAINT job_competence_bypass_role_ck CHECK (assignment_role IN ('lead'::text, 'reviewer'::text)),
    CONSTRAINT job_competence_bypass_sod_ck CHECK (approved_by <> requested_by AND approved_by <> user_id AND requested_by <> user_id)
);

CREATE INDEX IF NOT EXISTS job_competence_bypass_lookup_ix ON job_competence_bypass (job_id, user_id, assignment_role) WHERE (revoked_at IS NULL);

ALTER TABLE job_competence_bypass ENABLE ROW LEVEL SECURITY;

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

CREATE TABLE IF NOT EXISTS job_report (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    revision_no integer NOT NULL,
    workflow_type_code varchar(30) NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    supersedes_report_id uuid,
    amendment_reason_code varchar(30),
    amendment_reason_text text,
    prepared_by uuid NOT NULL,
    onboard_approved_by uuid,
    onboard_approved_at timestamptz,
    onboard_content_hash text,
    onboard_snapshot jsonb,
    submitted_at timestamptz,
    countersign_required boolean DEFAULT false NOT NULL,
    countersigned_by uuid,
    countersigned_at timestamptz,
    reviewed_by uuid,
    reviewed_at timestamptz,
    last_review_decision text,
    last_review_comments text,
    released_by uuid,
    released_at timestamptz,
    content_hash text,
    content_snapshot jsonb,
    report_document_id uuid,
    draft_document_id uuid,
    last_attendance_date date,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_report_pk PRIMARY KEY (id),
    CONSTRAINT job_report_job_rev_uk UNIQUE (job_id, revision_no),
    CONSTRAINT job_report_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT job_report_supersedes_fk FOREIGN KEY (supersedes_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT job_report_amend_ck CHECK (revision_no = 1 OR supersedes_report_id IS NOT NULL AND amendment_reason_code IS NOT NULL),
    CONSTRAINT job_report_released_ck CHECK ((status IN ('released'::text, 'superseded'::text)) = (released_at IS NOT NULL)),
    CONSTRAINT job_report_rev_ck CHECK (revision_no >= 1),
    CONSTRAINT job_report_sod_countersign_ck CHECK (countersigned_by IS NULL OR countersigned_by <> prepared_by),
    CONSTRAINT job_report_sod_release_ck CHECK (released_by IS NULL OR released_by <> prepared_by),
    CONSTRAINT job_report_sod_review_ck CHECK (reviewed_by IS NULL OR reviewed_by <> prepared_by),
    CONSTRAINT job_report_status_ck CHECK (status IN ('draft'::text, 'onboard_approved'::text, 'countersign_pending'::text, 'under_review'::text, 'approved'::text, 'released'::text, 'superseded'::text))
);

CREATE INDEX IF NOT EXISTS job_report_amend_reason_ix ON job_report (amendment_reason_code);

CREATE INDEX IF NOT EXISTS job_report_countersigned_by_ix ON job_report (countersigned_by);

CREATE INDEX IF NOT EXISTS job_report_doc_ix ON job_report (report_document_id);

CREATE INDEX IF NOT EXISTS job_report_draft_doc_ix ON job_report (draft_document_id);

CREATE INDEX IF NOT EXISTS job_report_job_ix ON job_report (job_id);

CREATE INDEX IF NOT EXISTS job_report_onboard_approved_by_ix ON job_report (onboard_approved_by);

CREATE UNIQUE INDEX IF NOT EXISTS job_report_open_uk ON job_report (job_id) WHERE status IN ('draft'::text, 'onboard_approved'::text, 'countersign_pending'::text, 'under_review'::text, 'approved'::text);

CREATE INDEX IF NOT EXISTS job_report_prepared_by_ix ON job_report (prepared_by);

CREATE INDEX IF NOT EXISTS job_report_released_by_ix ON job_report (released_by);

CREATE UNIQUE INDEX IF NOT EXISTS job_report_released_uk ON job_report (job_id) WHERE (status = 'released'::text);

CREATE INDEX IF NOT EXISTS job_report_reviewed_by_ix ON job_report (reviewed_by);

CREATE INDEX IF NOT EXISTS job_report_status_ix ON job_report (status);

CREATE INDEX IF NOT EXISTS job_report_supersedes_ix ON job_report (supersedes_report_id);

CREATE INDEX IF NOT EXISTS job_report_wf_ix ON job_report (workflow_type_code);

ALTER TABLE job_report ENABLE ROW LEVEL SECURITY;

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
    issued_onboard_at timestamptz,
    onboard_locked_at timestamptz,
    line_status text DEFAULT 'active' NOT NULL,
    supersedes_line_id uuid,
    superseded_reason text,
    description varchar(120),
    expiry_date date,
    extended_date date,
    endorsement_kind text,
    anniversary_index smallint,
    survey_audit_id uuid,
    mlc_declaration_date date,
    mlc_declaration_place varchar(50),
    doc_administration varchar(3),
    version integer DEFAULT 1 NOT NULL,
    draft_document_id uuid,
    cert_document_id uuid,
    posted_report_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT certificate_line_pk PRIMARY KEY (id),
    CONSTRAINT certificate_line_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT certificate_line_posted_report_fk FOREIGN KEY (posted_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT certificate_line_supersedes_fk FOREIGN KEY (supersedes_line_id) REFERENCES certificate_line (id) ON DELETE SET NULL,
    CONSTRAINT certificate_line_anniv_ck CHECK (anniversary_index IS NULL OR anniversary_index >= 1 AND anniversary_index <= 4),
    CONSTRAINT certificate_line_endorsement_kind_ck CHECK (endorsement_kind IS NULL OR (endorsement_kind IN ('annual'::text, 'intermediate'::text, 'periodical'::text, 'bottom'::text, 'extension'::text, 'statement'::text))),
    CONSTRAINT certificate_line_status_ck CHECK (line_status IN ('active'::text, 'superseded'::text, 'withdrawn'::text)),
    CONSTRAINT certificate_line_version_ck CHECK (version >= 1)
);

CREATE INDEX IF NOT EXISTS certificate_line_doc_admin_ix ON certificate_line (doc_administration);

CREATE INDEX IF NOT EXISTS certificate_line_job_ix ON certificate_line (job_id);

CREATE INDEX IF NOT EXISTS certificate_line_posted_report_ix ON certificate_line (posted_report_id);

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
    risk_mitigation text,
    regulatory_reference text,
    severity text,
    raised_by uuid,
    closed_by uuid,
    flag_concurrence_doc_id uuid,
    ship_breakdown_node_id uuid,
    issued_onboard_at timestamptz,
    onboard_locked_at timestamptz,
    posted_report_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT finding_line_pk PRIMARY KEY (id),
    CONSTRAINT finding_line_job_id_id_uk UNIQUE (job_id, id),
    CONSTRAINT finding_line_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT finding_line_posted_report_fk FOREIGN KEY (posted_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT finding_line_severity_ck CHECK (severity IS NULL OR (severity IN ('detainable'::text, 'major_non_conformity'::text, 'action_required_prior_to_departure'::text, 'rectify_within_14_days'::text, 'rectify_within_30_days'::text, 'next_scheduled_survey'::text)))
);

CREATE INDEX IF NOT EXISTS finding_line_breakdown_node_ix ON finding_line (ship_breakdown_node_id);

CREATE INDEX IF NOT EXISTS finding_line_fc_ix ON finding_line (finding_comment_id);

CREATE INDEX IF NOT EXISTS finding_line_job_ix ON finding_line (job_id);

CREATE INDEX IF NOT EXISTS finding_line_posted_report_ix ON finding_line (posted_report_id);

ALTER TABLE finding_line ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_report_event (
    id uuid DEFAULT uuidv7(),
    job_report_id uuid NOT NULL,
    event_type text NOT NULL,
    from_status text,
    to_status text NOT NULL,
    reason text,
    notes text,
    actor_id uuid NOT NULL,
    occurred_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT job_report_event_pk PRIMARY KEY (id),
    CONSTRAINT job_report_event_report_fk FOREIGN KEY (job_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT job_report_event_type_ck CHECK (event_type IN ('created'::text, 'onboard_approved'::text, 'certificate_superseded'::text, 'submitted'::text, 'countersigned'::text, 'countersign_returned'::text, 'review_approved'::text, 'revision_requested'::text, 'rejected'::text, 'released'::text, 'amendment_opened'::text, 'superseded'::text))
);

CREATE INDEX IF NOT EXISTS job_report_event_actor_ix ON job_report_event (actor_id);

CREATE INDEX IF NOT EXISTS job_report_event_report_ix ON job_report_event (job_report_id, occurred_at);

ALTER TABLE job_report_event ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_review (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    job_report_id uuid,
    round_no integer NOT NULL,
    reviewer_user_id uuid NOT NULL,
    decision text NOT NULL,
    reason text NOT NULL,
    notes text,
    reviewed_at timestamptz DEFAULT now() NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_review_pk PRIMARY KEY (id),
    CONSTRAINT job_review_round_uk UNIQUE (job_id, round_no),
    CONSTRAINT job_review_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT job_review_report_fk FOREIGN KEY (job_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT job_review_decision_ck CHECK (decision IN ('approve'::text, 'request_revision'::text, 'reject'::text)),
    CONSTRAINT job_review_round_ck CHECK (round_no >= 1)
);

CREATE INDEX IF NOT EXISTS job_review_job_ix ON job_review (job_id);

CREATE INDEX IF NOT EXISTS job_review_report_ix ON job_review (job_report_id);

CREATE INDEX IF NOT EXISTS job_review_reviewer_ix ON job_review (reviewer_user_id);

ALTER TABLE job_review ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS survey_line (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    survey_audit_id uuid,
    survey_catalog_id integer,
    description varchar(120),
    due_date date,
    postponement_date date,
    execution_status core.survey_execution_status_enum,
    window_from date,
    window_to date,
    completed_date date,
    initialized boolean DEFAULT false NOT NULL,
    credit_periodical boolean DEFAULT true NOT NULL,
    is_advance_survey boolean DEFAULT false NOT NULL,
    advance_mode text,
    amended_anniversary_date date,
    advance_reason varchar(255),
    dispensation_i_14_g boolean DEFAULT false NOT NULL,
    onboard_locked_at timestamptz,
    posted_report_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_line_pk PRIMARY KEY (id),
    CONSTRAINT survey_line_job_id_id_uk UNIQUE (job_id, id),
    CONSTRAINT survey_line_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT survey_line_posted_report_fk FOREIGN KEY (posted_report_id) REFERENCES job_report (id) ON DELETE RESTRICT,
    CONSTRAINT survey_line_advance_mode_ck CHECK (advance_mode IS NULL OR (advance_mode IN ('keep_expiry_add_surveys'::text, 'amend_expiry'::text))),
    CONSTRAINT survey_line_range_ck CHECK (window_from IS NULL OR window_to IS NULL OR window_to >= window_from)
);

CREATE INDEX IF NOT EXISTS survey_line_catalog_ix ON survey_line (survey_catalog_id);

CREATE INDEX IF NOT EXISTS survey_line_job_ix ON survey_line (job_id);

CREATE INDEX IF NOT EXISTS survey_line_posted_report_ix ON survey_line (posted_report_id);

CREATE INDEX IF NOT EXISTS survey_line_sa_ix ON survey_line (survey_audit_id);

ALTER TABLE survey_line ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS job_checklist (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    survey_line_id uuid NOT NULL,
    template_version_id uuid,
    template_code varchar(10),
    template_version_number integer,
    target_flag_code varchar(3),
    applicability_snapshot jsonb DEFAULT '{}' NOT NULL,
    generated_by uuid,
    generated_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_checklist_pk PRIMARY KEY (id),
    CONSTRAINT job_checklist_line_uk UNIQUE (job_id, survey_line_id),
    CONSTRAINT job_checklist_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT job_checklist_line_fk FOREIGN KEY (job_id, survey_line_id) REFERENCES survey_line (job_id, id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS job_checklist_job_ix ON job_checklist (job_id);

CREATE INDEX IF NOT EXISTS job_checklist_tpl_ver_ix ON job_checklist (template_version_id);

ALTER TABLE job_checklist ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS checklist_entry (
    id bigint GENERATED ALWAYS AS IDENTITY,
    job_id uuid NOT NULL,
    survey_line_id uuid NOT NULL,
    job_checklist_id uuid,
    survey_audit_id uuid,
    item_id integer,
    ship_breakdown_node_id uuid,
    is_ad_hoc boolean DEFAULT false NOT NULL,
    section_code varchar(50),
    section_number varchar(20),
    section_title text,
    item_code varchar(100),
    item_content text,
    reg_reference text,
    is_mandatory boolean DEFAULT true NOT NULL,
    completion_stage varchar(20) DEFAULT 'before_approval' NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_applicable boolean DEFAULT true NOT NULL,
    applicable_reason text,
    result varchar(2),
    result_outcome varchar(20),
    remark text,
    not_applicable_reason text,
    finding_line_id uuid,
    completed_by uuid,
    completed_at timestamptz,
    carried_from_job_id uuid,
    source_template_code varchar(10),
    scope_origin varchar(20) DEFAULT 'primary' NOT NULL,
    metadata jsonb DEFAULT '{}' NOT NULL,
    recorded_by uuid,
    recorded_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT checklist_entry_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_entry_carried_job_fk FOREIGN KEY (carried_from_job_id) REFERENCES job (id) ON DELETE SET NULL,
    CONSTRAINT checklist_entry_finding_fk FOREIGN KEY (job_id, finding_line_id) REFERENCES finding_line (job_id, id) ON DELETE SET NULL (finding_line_id),
    CONSTRAINT checklist_entry_jc_fk FOREIGN KEY (job_checklist_id) REFERENCES job_checklist (id) ON DELETE RESTRICT,
    CONSTRAINT checklist_entry_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT,
    CONSTRAINT checklist_entry_line_fk FOREIGN KEY (job_id, survey_line_id) REFERENCES survey_line (job_id, id) ON DELETE CASCADE,
    CONSTRAINT checklist_entry_ad_hoc_ck CHECK (is_ad_hoc IS FALSE OR is_ad_hoc IS TRUE AND item_id IS NULL AND NULLIF(btrim(COALESCE(item_content, ''::text)), ''::text) IS NOT NULL),
    CONSTRAINT checklist_entry_completion_stage_ck CHECK (completion_stage::text IN ('before_approval'::character varying, 'after_approval'::character varying)),
    CONSTRAINT checklist_entry_result_outcome_ck CHECK (result_outcome IS NULL OR (result_outcome::text IN ('satisfactory'::character varying, 'deficient'::character varying, 'not_applicable'::character varying, 'not_examined'::character varying))),
    CONSTRAINT checklist_entry_scope_origin_ck CHECK (scope_origin::text IN ('primary'::character varying, 'inherited'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_entry_carried_job_ix ON checklist_entry (carried_from_job_id) WHERE (carried_from_job_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS checklist_entry_finding_ix ON checklist_entry (finding_line_id);

CREATE INDEX IF NOT EXISTS checklist_entry_jc_ix ON checklist_entry (job_checklist_id);

CREATE INDEX IF NOT EXISTS checklist_entry_job_ix ON checklist_entry (job_id);

CREATE UNIQUE INDEX IF NOT EXISTS checklist_entry_line_item_node_uk ON checklist_entry (survey_line_id, item_id, COALESCE(ship_breakdown_node_id, '00000000-0000-0000-0000-000000000000'::uuid)) WHERE (item_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS checklist_entry_line_ix ON checklist_entry (survey_line_id);

CREATE INDEX IF NOT EXISTS checklist_entry_node_ix ON checklist_entry (ship_breakdown_node_id);

ALTER TABLE checklist_entry ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS checklist_entry_evidence (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    checklist_entry_id bigint NOT NULL,
    document_id uuid NOT NULL,
    caption text,
    sort_order integer DEFAULT 0 NOT NULL,
    uploaded_by uuid NOT NULL,
    uploaded_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT checklist_entry_evidence_pk PRIMARY KEY (id),
    CONSTRAINT checklist_entry_evidence_entry_doc_uk UNIQUE (checklist_entry_id, document_id),
    CONSTRAINT checklist_entry_evidence_entry_fk FOREIGN KEY (checklist_entry_id) REFERENCES checklist_entry (id) ON DELETE RESTRICT,
    CONSTRAINT checklist_entry_evidence_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS checklist_entry_evidence_doc_ix ON checklist_entry_evidence (document_id);

CREATE INDEX IF NOT EXISTS checklist_entry_evidence_entry_ix ON checklist_entry_evidence (checklist_entry_id);

CREATE INDEX IF NOT EXISTS checklist_entry_evidence_job_ix ON checklist_entry_evidence (job_id);

ALTER TABLE checklist_entry_evidence ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS checklist_entry_particular (
    id bigint GENERATED ALWAYS AS IDENTITY,
    checklist_entry_id bigint NOT NULL,
    source_particular_id integer,
    ship_breakdown_node_id uuid,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(300) NOT NULL,
    data_type core.data_type_enum DEFAULT 'text'::core.data_type_enum NOT NULL,
    unit varchar(50),
    selection_options jsonb,
    min_value numeric,
    max_value numeric,
    is_required boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    attr_result text,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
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
    ship_breakdown_survey_item_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT survey_request_item_pk PRIMARY KEY (id),
    CONSTRAINT survey_request_item_req_fk FOREIGN KEY (survey_request_id) REFERENCES survey_request (id) ON DELETE CASCADE,
    CONSTRAINT survey_request_item_target_ck CHECK (num_nonnulls(survey_audit_id, finding_comment_id, survey_catalog_id, ship_breakdown_survey_item_id) = 1)
);

CREATE INDEX IF NOT EXISTS survey_request_item_cat_ix ON survey_request_item (survey_catalog_id);

CREATE INDEX IF NOT EXISTS survey_request_item_fc_ix ON survey_request_item (finding_comment_id);

CREATE UNIQUE INDEX IF NOT EXISTS survey_request_item_req_cat_uk ON survey_request_item (survey_request_id, survey_catalog_id) WHERE (survey_catalog_id IS NOT NULL);

CREATE UNIQUE INDEX IF NOT EXISTS survey_request_item_req_fc_uk ON survey_request_item (survey_request_id, finding_comment_id) WHERE (finding_comment_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS survey_request_item_req_ix ON survey_request_item (survey_request_id);

CREATE UNIQUE INDEX IF NOT EXISTS survey_request_item_req_sa_uk ON survey_request_item (survey_request_id, survey_audit_id) WHERE (survey_audit_id IS NOT NULL);

CREATE UNIQUE INDEX IF NOT EXISTS survey_request_item_req_sbsi_uk ON survey_request_item (survey_request_id, ship_breakdown_survey_item_id) WHERE (ship_breakdown_survey_item_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS survey_request_item_sa_ix ON survey_request_item (survey_audit_id);

CREATE INDEX IF NOT EXISTS survey_request_item_sbsi_ix ON survey_request_item (ship_breakdown_survey_item_id);

ALTER TABLE survey_request_item ENABLE ROW LEVEL SECURITY;

ALTER TABLE attendance_record
ADD CONSTRAINT attendance_record_doc_fk FOREIGN KEY (boarding_evidence_doc_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE attendance_record
ADD CONSTRAINT attendance_record_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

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
ADD CONSTRAINT certificate_line_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES fleet.survey_audit (id) ON DELETE SET NULL;

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_template_fk FOREIGN KEY (certificate_template_code) REFERENCES core.certificate_template (code) ON DELETE SET NULL;

ALTER TABLE certificate_line
ADD CONSTRAINT certificate_line_validity_fk FOREIGN KEY (validity_type) REFERENCES core.certificate_validity_type (code);

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_completed_by_fk FOREIGN KEY (completed_by) REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_item_fk FOREIGN KEY (item_id) REFERENCES core.checklist_item (id) ON DELETE SET NULL;

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES fleet.ship_breakdown_node (id) ON DELETE RESTRICT;

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_recorded_by_fk FOREIGN KEY (recorded_by) REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_result_fk FOREIGN KEY (result) REFERENCES core.checklist_result (code);

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_sa_fk FOREIGN KEY (survey_audit_id) REFERENCES fleet.survey_audit (id) ON DELETE SET NULL;

ALTER TABLE checklist_entry
ADD CONSTRAINT checklist_entry_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry_evidence
ADD CONSTRAINT checklist_entry_evidence_doc_fk FOREIGN KEY (document_id) REFERENCES core.document (id) ON DELETE RESTRICT;

ALTER TABLE checklist_entry_evidence
ADD CONSTRAINT checklist_entry_evidence_user_fk FOREIGN KEY (uploaded_by) REFERENCES iam.app_user (id);

ALTER TABLE checklist_entry_particular
ADD CONSTRAINT checklist_entry_particular_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES fleet.ship_breakdown_node (id) ON DELETE RESTRICT;

ALTER TABLE checklist_entry_particular
ADD CONSTRAINT checklist_entry_particular_src_fk FOREIGN KEY (source_particular_id) REFERENCES core.checklist_item_particular (id) ON DELETE SET NULL;

ALTER TABLE checklist_entry_particular
ADD CONSTRAINT checklist_entry_particular_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_breakdown_node_fk FOREIGN KEY (ship_breakdown_node_id) REFERENCES fleet.ship_breakdown_node (id) ON DELETE RESTRICT;

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_closed_by_fk FOREIGN KEY (closed_by) REFERENCES iam.app_user (id);

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_fc_fk FOREIGN KEY (finding_comment_id) REFERENCES fleet.finding_comment (id) ON DELETE SET NULL;

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_flag_doc_fk FOREIGN KEY (flag_concurrence_doc_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_raised_by_fk FOREIGN KEY (raised_by) REFERENCES iam.app_user (id);

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_status_fk FOREIGN KEY (status) REFERENCES core.finding_status (code);

ALTER TABLE finding_line
ADD CONSTRAINT finding_line_type_fk FOREIGN KEY (finding_type) REFERENCES core.finding_type (code);

ALTER TABLE job
ADD CONSTRAINT job_draft_doc_fk FOREIGN KEY (draft_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE job
ADD CONSTRAINT job_handling_unit_fk FOREIGN KEY (handling_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE job
ADD CONSTRAINT job_lead_fk FOREIGN KEY (lead_user_id) REFERENCES iam.app_user (id);

ALTER TABLE job
ADD CONSTRAINT job_office_fk FOREIGN KEY (office_unit_id) REFERENCES core.org_unit (id);

ALTER TABLE job
ADD CONSTRAINT job_org_fk FOREIGN KEY (org_id) REFERENCES party.organization (id) ON DELETE RESTRICT;

ALTER TABLE job
ADD CONSTRAINT job_report_doc_fk FOREIGN KEY (report_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE job
ADD CONSTRAINT job_reviewed_by_fk FOREIGN KEY (reviewed_by) REFERENCES iam.app_user (id);

ALTER TABLE job
ADD CONSTRAINT job_reviewer_fk FOREIGN KEY (reviewer_user_id) REFERENCES iam.app_user (id);

ALTER TABLE job
ADD CONSTRAINT job_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id) ON DELETE RESTRICT;

ALTER TABLE job
ADD CONSTRAINT job_workflow_type_fk FOREIGN KEY (report_workflow_type_code) REFERENCES core.report_workflow_type (code) ON DELETE RESTRICT;

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_generated_by_fk FOREIGN KEY (generated_by) REFERENCES iam.app_user (id);

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_target_flag_fk FOREIGN KEY (target_flag_code) REFERENCES core.flag (code);

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_tpl_ver_fk FOREIGN KEY (template_version_id) REFERENCES core.checklist_template_version (id) ON DELETE RESTRICT;

ALTER TABLE job_checklist
ADD CONSTRAINT job_checklist_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_approved_by_fk FOREIGN KEY (approved_by) REFERENCES iam.app_user (id);

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_pc_fk FOREIGN KEY (privileged_change_id) REFERENCES iam.privileged_change (id) ON DELETE SET NULL;

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_requested_by_fk FOREIGN KEY (requested_by) REFERENCES iam.app_user (id);

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE job_participant
ADD CONSTRAINT job_participant_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id) ON DELETE CASCADE;

ALTER TABLE job_report
ADD CONSTRAINT job_report_amend_reason_fk FOREIGN KEY (amendment_reason_code) REFERENCES core.report_amendment_reason (code) ON DELETE RESTRICT;

ALTER TABLE job_report
ADD CONSTRAINT job_report_countersigned_by_fk FOREIGN KEY (countersigned_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_doc_fk FOREIGN KEY (report_document_id) REFERENCES core.document (id) ON DELETE RESTRICT;

ALTER TABLE job_report
ADD CONSTRAINT job_report_draft_doc_fk FOREIGN KEY (draft_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE job_report
ADD CONSTRAINT job_report_onboard_approved_by_fk FOREIGN KEY (onboard_approved_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_prepared_by_fk FOREIGN KEY (prepared_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_released_by_fk FOREIGN KEY (released_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_reviewed_by_fk FOREIGN KEY (reviewed_by) REFERENCES iam.app_user (id);

ALTER TABLE job_report
ADD CONSTRAINT job_report_wf_fk FOREIGN KEY (workflow_type_code) REFERENCES core.report_workflow_type (code) ON DELETE RESTRICT;

ALTER TABLE job_report_event
ADD CONSTRAINT job_report_event_actor_fk FOREIGN KEY (actor_id) REFERENCES iam.app_user (id);

ALTER TABLE job_review
ADD CONSTRAINT job_review_reviewer_fk FOREIGN KEY (reviewer_user_id) REFERENCES iam.app_user (id);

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

ALTER TABLE survey_request_item
ADD CONSTRAINT survey_request_item_sbsi_fk FOREIGN KEY (ship_breakdown_survey_item_id) REFERENCES fleet.ship_breakdown_survey_item (id) ON DELETE RESTRICT;

CREATE POLICY attendance_record_staff_read ON attendance_record FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY billing_milestone_staff_read ON billing_milestone FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY certificate_line_staff_read ON certificate_line FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY checklist_entry_staff_read ON checklist_entry FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY checklist_entry_evidence_staff_read ON checklist_entry_evidence FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY checklist_entry_particular_staff_read ON checklist_entry_particular FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM checklist_entry ce WHERE ((ce.id = checklist_entry_particular.checklist_entry_id) AND private.can_read_job(ce.job_id))));

CREATE POLICY finding_line_staff_read ON finding_line FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY job_checklist_staff_read ON job_checklist FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY job_competence_bypass_staff_read ON job_competence_bypass FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY job_participant_staff_read ON job_participant FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY job_report_staff_read ON job_report FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY job_report_event_staff_read ON job_report_event FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM job_report jr WHERE ((jr.id = job_report_event.job_report_id) AND private.can_read_job(jr.job_id))));

CREATE POLICY job_review_staff_read ON job_review FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY survey_line_staff_read ON survey_line FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

CREATE POLICY survey_request_item_ext_read ON survey_request_item FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM survey_request sr WHERE ((sr.id = survey_request_item.survey_request_id) AND (((sr.ship_id IS NOT NULL) AND private.ext_can_read_ship(sr.ship_id)) OR ((sr.ship_id IS NULL) AND (sr.org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])))))));

CREATE POLICY survey_request_item_staff_read ON survey_request_item FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM survey_request sr WHERE ((sr.id = survey_request_item.survey_request_id) AND (sr.office_unit_id = ANY (private.my_handling_offices())))));

CREATE OR REPLACE TRIGGER attendance_record_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON attendance_record
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER attendance_record_stamp
    BEFORE INSERT OR UPDATE ON attendance_record
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER billing_milestone_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON billing_milestone
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER billing_milestone_stamp
    BEFORE INSERT OR UPDATE ON billing_milestone
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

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

CREATE OR REPLACE TRIGGER checklist_entry_evidence_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_entry_evidence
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

CREATE OR REPLACE TRIGGER job_checklist_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_checklist
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_competence_bypass_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_competence_bypass
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_competence_bypass_stamp
    BEFORE INSERT OR UPDATE ON job_competence_bypass
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER job_participant_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_participant
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_participant_sod_check
    BEFORE INSERT OR UPDATE OF user_id ON job_participant
    FOR EACH ROW
    EXECUTE FUNCTION private.job_participant_sod_check();

CREATE OR REPLACE TRIGGER job_participant_stamp
    BEFORE INSERT OR UPDATE ON job_participant
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER job_report_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_report
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_report_event_append_only
    BEFORE UPDATE OR DELETE ON job_report_event
    FOR EACH ROW
    EXECUTE FUNCTION private.job_report_event_append_only();

CREATE OR REPLACE TRIGGER job_report_stamp
    BEFORE INSERT OR UPDATE ON job_report
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER job_review_append_only
    BEFORE UPDATE OR DELETE ON job_review
    FOR EACH ROW
    EXECUTE FUNCTION private.job_review_append_only();

CREATE OR REPLACE TRIGGER job_review_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_review
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_review_stamp
    BEFORE INSERT OR UPDATE ON job_review
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER job_reviewer_sod_check
    BEFORE INSERT OR UPDATE OF reviewer_user_id ON job
    FOR EACH ROW
    EXECUTE FUNCTION private.job_reviewer_sod_check();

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

GRANT SELECT ON TABLE attendance_record TO int_auditor;

GRANT SELECT ON TABLE attendance_record TO int_compliance;

GRANT SELECT ON TABLE attendance_record TO int_coordinator;

GRANT SELECT ON TABLE attendance_record TO int_finance;

GRANT SELECT ON TABLE attendance_record TO int_hr;

GRANT SELECT ON TABLE attendance_record TO int_manager;

GRANT SELECT ON TABLE attendance_record TO int_surveyor;

GRANT SELECT ON TABLE attendance_record TO int_sysadmin;

GRANT SELECT ON TABLE attendance_record TO int_training;

GRANT SELECT ON TABLE attendance_record TO int_viewer;

GRANT SELECT ON TABLE billing_milestone TO int_auditor;

GRANT SELECT ON TABLE billing_milestone TO int_compliance;

GRANT SELECT ON TABLE billing_milestone TO int_coordinator;

GRANT SELECT ON TABLE billing_milestone TO int_finance;

GRANT SELECT ON TABLE billing_milestone TO int_hr;

GRANT SELECT ON TABLE billing_milestone TO int_manager;

GRANT SELECT ON TABLE billing_milestone TO int_surveyor;

GRANT SELECT ON TABLE billing_milestone TO int_sysadmin;

GRANT SELECT ON TABLE billing_milestone TO int_training;

GRANT SELECT ON TABLE billing_milestone TO int_viewer;

GRANT SELECT ON TABLE certificate_line TO int_auditor;

GRANT SELECT ON TABLE certificate_line TO int_compliance;

GRANT SELECT ON TABLE certificate_line TO int_coordinator;

GRANT SELECT ON TABLE certificate_line TO int_finance;

GRANT SELECT ON TABLE certificate_line TO int_hr;

GRANT SELECT ON TABLE certificate_line TO int_manager;

GRANT SELECT ON TABLE certificate_line TO int_surveyor;

GRANT SELECT ON TABLE certificate_line TO int_sysadmin;

GRANT SELECT ON TABLE certificate_line TO int_training;

GRANT SELECT ON TABLE certificate_line TO int_viewer;

GRANT SELECT ON TABLE checklist_entry TO int_auditor;

GRANT SELECT ON TABLE checklist_entry TO int_compliance;

GRANT SELECT ON TABLE checklist_entry TO int_coordinator;

GRANT SELECT ON TABLE checklist_entry TO int_finance;

GRANT SELECT ON TABLE checklist_entry TO int_hr;

GRANT SELECT ON TABLE checklist_entry TO int_manager;

GRANT SELECT ON TABLE checklist_entry TO int_surveyor;

GRANT SELECT ON TABLE checklist_entry TO int_sysadmin;

GRANT SELECT ON TABLE checklist_entry TO int_training;

GRANT SELECT ON TABLE checklist_entry TO int_viewer;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_auditor;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_compliance;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_coordinator;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_finance;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_hr;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_manager;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_surveyor;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_sysadmin;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_training;

GRANT SELECT ON TABLE checklist_entry_evidence TO int_viewer;

GRANT SELECT ON TABLE checklist_entry_particular TO int_auditor;

GRANT SELECT ON TABLE checklist_entry_particular TO int_compliance;

GRANT SELECT ON TABLE checklist_entry_particular TO int_coordinator;

GRANT SELECT ON TABLE checklist_entry_particular TO int_finance;

GRANT SELECT ON TABLE checklist_entry_particular TO int_hr;

GRANT SELECT ON TABLE checklist_entry_particular TO int_manager;

GRANT SELECT ON TABLE checklist_entry_particular TO int_surveyor;

GRANT SELECT ON TABLE checklist_entry_particular TO int_sysadmin;

GRANT SELECT ON TABLE checklist_entry_particular TO int_training;

GRANT SELECT ON TABLE checklist_entry_particular TO int_viewer;

GRANT SELECT ON TABLE finding_line TO int_auditor;

GRANT SELECT ON TABLE finding_line TO int_compliance;

GRANT SELECT ON TABLE finding_line TO int_coordinator;

GRANT SELECT ON TABLE finding_line TO int_finance;

GRANT SELECT ON TABLE finding_line TO int_hr;

GRANT SELECT ON TABLE finding_line TO int_manager;

GRANT SELECT ON TABLE finding_line TO int_surveyor;

GRANT SELECT ON TABLE finding_line TO int_sysadmin;

GRANT SELECT ON TABLE finding_line TO int_training;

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

GRANT SELECT ON TABLE job TO int_training;

GRANT SELECT ON TABLE job TO int_viewer;

GRANT SELECT ON TABLE job_checklist TO int_auditor;

GRANT SELECT ON TABLE job_checklist TO int_compliance;

GRANT SELECT ON TABLE job_checklist TO int_coordinator;

GRANT SELECT ON TABLE job_checklist TO int_finance;

GRANT SELECT ON TABLE job_checklist TO int_hr;

GRANT SELECT ON TABLE job_checklist TO int_manager;

GRANT SELECT ON TABLE job_checklist TO int_surveyor;

GRANT SELECT ON TABLE job_checklist TO int_sysadmin;

GRANT SELECT ON TABLE job_checklist TO int_training;

GRANT SELECT ON TABLE job_checklist TO int_viewer;

GRANT SELECT ON TABLE job_competence_bypass TO int_auditor;

GRANT SELECT ON TABLE job_competence_bypass TO int_compliance;

GRANT SELECT ON TABLE job_competence_bypass TO int_coordinator;

GRANT SELECT ON TABLE job_competence_bypass TO int_finance;

GRANT SELECT ON TABLE job_competence_bypass TO int_hr;

GRANT SELECT ON TABLE job_competence_bypass TO int_manager;

GRANT SELECT ON TABLE job_competence_bypass TO int_surveyor;

GRANT SELECT ON TABLE job_competence_bypass TO int_sysadmin;

GRANT SELECT ON TABLE job_competence_bypass TO int_training;

GRANT SELECT ON TABLE job_competence_bypass TO int_viewer;

GRANT SELECT ON TABLE job_participant TO int_auditor;

GRANT SELECT ON TABLE job_participant TO int_compliance;

GRANT SELECT ON TABLE job_participant TO int_coordinator;

GRANT SELECT ON TABLE job_participant TO int_finance;

GRANT SELECT ON TABLE job_participant TO int_hr;

GRANT SELECT ON TABLE job_participant TO int_manager;

GRANT SELECT ON TABLE job_participant TO int_surveyor;

GRANT SELECT ON TABLE job_participant TO int_sysadmin;

GRANT SELECT ON TABLE job_participant TO int_training;

GRANT SELECT ON TABLE job_participant TO int_viewer;

GRANT SELECT ON TABLE job_report TO int_auditor;

GRANT SELECT ON TABLE job_report TO int_compliance;

GRANT SELECT ON TABLE job_report TO int_coordinator;

GRANT SELECT ON TABLE job_report TO int_finance;

GRANT SELECT ON TABLE job_report TO int_hr;

GRANT SELECT ON TABLE job_report TO int_manager;

GRANT SELECT ON TABLE job_report TO int_surveyor;

GRANT SELECT ON TABLE job_report TO int_sysadmin;

GRANT SELECT ON TABLE job_report TO int_training;

GRANT SELECT ON TABLE job_report TO int_viewer;

GRANT SELECT ON TABLE job_report_event TO int_auditor;

GRANT SELECT ON TABLE job_report_event TO int_compliance;

GRANT SELECT ON TABLE job_report_event TO int_coordinator;

GRANT SELECT ON TABLE job_report_event TO int_finance;

GRANT SELECT ON TABLE job_report_event TO int_hr;

GRANT SELECT ON TABLE job_report_event TO int_manager;

GRANT SELECT ON TABLE job_report_event TO int_surveyor;

GRANT SELECT ON TABLE job_report_event TO int_sysadmin;

GRANT SELECT ON TABLE job_report_event TO int_training;

GRANT SELECT ON TABLE job_report_event TO int_viewer;

GRANT SELECT ON TABLE job_review TO int_auditor;

GRANT SELECT ON TABLE job_review TO int_compliance;

GRANT SELECT ON TABLE job_review TO int_coordinator;

GRANT SELECT ON TABLE job_review TO int_finance;

GRANT SELECT ON TABLE job_review TO int_hr;

GRANT SELECT ON TABLE job_review TO int_manager;

GRANT SELECT ON TABLE job_review TO int_surveyor;

GRANT SELECT ON TABLE job_review TO int_sysadmin;

GRANT SELECT ON TABLE job_review TO int_training;

GRANT SELECT ON TABLE job_review TO int_viewer;

GRANT SELECT ON TABLE survey_line TO int_auditor;

GRANT SELECT ON TABLE survey_line TO int_compliance;

GRANT SELECT ON TABLE survey_line TO int_coordinator;

GRANT SELECT ON TABLE survey_line TO int_finance;

GRANT SELECT ON TABLE survey_line TO int_hr;

GRANT SELECT ON TABLE survey_line TO int_manager;

GRANT SELECT ON TABLE survey_line TO int_surveyor;

GRANT SELECT ON TABLE survey_line TO int_sysadmin;

GRANT SELECT ON TABLE survey_line TO int_training;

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

GRANT SELECT ON TABLE survey_request TO int_training;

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

GRANT SELECT ON TABLE survey_request_item TO int_training;

GRANT SELECT ON TABLE survey_request_item TO int_viewer;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS flag_authorization (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    flag_code text NOT NULL,
    scope_codes text[] DEFAULT '{}' NOT NULL,
    status text DEFAULT 'active' NOT NULL,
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
    CONSTRAINT flag_authorization_pk PRIMARY KEY (id),
    CONSTRAINT flag_authorization_flag_ck CHECK (flag_code ~ '^[A-Z]{2,3}$'::text),
    CONSTRAINT flag_authorization_grant_reason_ck CHECK (length(TRIM(BOTH FROM grant_reason)) >= 3),
    CONSTRAINT flag_authorization_granted_by_ck CHECK (granted_by <> user_id),
    CONSTRAINT flag_authorization_revocation_ck CHECK ((revoked_at IS NULL) = (revoked_by IS NULL) AND (revoked_at IS NULL) = (revoke_reason IS NULL)),
    CONSTRAINT flag_authorization_revoke_reason_ck CHECK (revoke_reason IS NULL OR length(TRIM(BOTH FROM revoke_reason)) >= 3),
    CONSTRAINT flag_authorization_revoked_by_ck CHECK (revoked_by IS NULL OR revoked_by <> user_id),
    CONSTRAINT flag_authorization_status_ck CHECK (status IN ('active'::text, 'suspended'::text, 'revoked'::text)),
    CONSTRAINT flag_authorization_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT flag_authorization_ex EXCLUDE USING gist (user_id WITH =, flag_code WITH =, valid WITH &&) WHERE (revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS flag_authorization_flag_ix ON flag_authorization (flag_code);

CREATE INDEX IF NOT EXISTS flag_authorization_status_ix ON flag_authorization (status);

CREATE INDEX IF NOT EXISTS flag_authorization_user_ix ON flag_authorization (user_id);

ALTER TABLE flag_authorization ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_authorization_admin_read ON flag_authorization FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY flag_authorization_report_read ON flag_authorization FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY flag_authorization_self_read ON flag_authorization FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS matrix_column (
    section text,
    code text,
    group_label text,
    label text NOT NULL,
    survey_audit_type_codes text[] DEFAULT '{}' NOT NULL,
    sort_order integer DEFAULT 100 NOT NULL,
    CONSTRAINT matrix_column_pk PRIMARY KEY (section, code),
    CONSTRAINT matrix_column_code_ck CHECK (code ~ '^[A-Z0-9][A-Z0-9_-]{0,31}$'::text),
    CONSTRAINT matrix_column_label_ck CHECK (length(TRIM(BOTH FROM label)) >= 1),
    CONSTRAINT matrix_column_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text))
);

CREATE INDEX IF NOT EXISTS matrix_column_section_ix ON matrix_column (section, sort_order, code);

ALTER TABLE matrix_column ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_column_read ON matrix_column FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS matrix_row (
    code text,
    section text NOT NULL,
    label text NOT NULL,
    description text,
    sort_order integer DEFAULT 100 NOT NULL,
    vessel_type_iacs_codes text[] DEFAULT '{}' NOT NULL,
    vessel_type_mms_codes text[] DEFAULT '{}' NOT NULL,
    certificate_type_code text,
    survey_catalog_codes text[] DEFAULT '{}' NOT NULL,
    reverification_months integer,
    inactivity_limit_months integer,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT matrix_row_pk PRIMARY KEY (code),
    CONSTRAINT matrix_row_code_ck CHECK (code ~ '^[A-Z0-9][A-Z0-9_-]{0,31}$'::text),
    CONSTRAINT matrix_row_inactivity_ck CHECK (inactivity_limit_months IS NULL OR inactivity_limit_months >= 6 AND inactivity_limit_months <= 60),
    CONSTRAINT matrix_row_label_ck CHECK (length(TRIM(BOTH FROM label)) >= 1),
    CONSTRAINT matrix_row_reverification_ck CHECK (reverification_months IS NULL OR reverification_months > 0),
    CONSTRAINT matrix_row_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text))
);

CREATE INDEX IF NOT EXISTS matrix_row_cert_ix ON matrix_row (certificate_type_code) WHERE (certificate_type_code IS NOT NULL);

CREATE INDEX IF NOT EXISTS matrix_row_section_ix ON matrix_row (section, sort_order, code);

ALTER TABLE matrix_row ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_row_read ON matrix_row FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS matrix_cell_rule (
    row_code text,
    section text NOT NULL,
    col_code text,
    is_applicable boolean DEFAULT true NOT NULL,
    min_practical_count integer DEFAULT 0 NOT NULL,
    note text,
    CONSTRAINT matrix_cell_rule_pk PRIMARY KEY (row_code, col_code),
    CONSTRAINT matrix_cell_rule_col_fk FOREIGN KEY (section, col_code) REFERENCES matrix_column (section, code) ON DELETE CASCADE,
    CONSTRAINT matrix_cell_rule_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code) ON DELETE CASCADE,
    CONSTRAINT matrix_cell_rule_practical_ck CHECK (min_practical_count >= 0)
);

CREATE INDEX IF NOT EXISTS matrix_cell_rule_section_ix ON matrix_cell_rule (section, row_code, col_code);

ALTER TABLE matrix_cell_rule ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_cell_rule_read ON matrix_cell_rule FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS qualification (
    code text,
    name text NOT NULL,
    job_family text,
    category text DEFAULT 'role_signoff' NOT NULL,
    validity_months integer,
    monitoring_interval_months integer,
    min_practical_count integer DEFAULT 0 NOT NULL,
    is_statutory boolean DEFAULT false NOT NULL,
    active boolean DEFAULT true NOT NULL,
    description text,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT qualification_pk PRIMARY KEY (code),
    CONSTRAINT qualification_category_ck CHECK (category IN ('role_signoff'::text, 'survey_scope'::text, 'vessel_type'::text, 'audit_scheme'::text, 'plan_approval'::text, 'flag_authorization'::text)),
    CONSTRAINT qualification_min_practical_ck CHECK (min_practical_count >= 0),
    CONSTRAINT qualification_monitoring_months_ck CHECK (monitoring_interval_months IS NULL OR monitoring_interval_months > 0),
    CONSTRAINT qualification_validity_months_ck CHECK (validity_months IS NULL OR validity_months > 0)
);

CREATE INDEX IF NOT EXISTS qualification_category_ix ON qualification (category);

CREATE INDEX IF NOT EXISTS qualification_family_ix ON qualification (job_family);

ALTER TABLE qualification ENABLE ROW LEVEL SECURITY;

CREATE POLICY qualification_read ON qualification FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS activity_monitoring_record (
    id uuid DEFAULT uuidv7(),
    monitored_user_id uuid NOT NULL,
    monitor_user_id uuid NOT NULL,
    job_id uuid,
    qualification_code text,
    monitoring_date date NOT NULL,
    monitoring_kind text DEFAULT 'field_survey' NOT NULL,
    outcome text NOT NULL,
    next_monitoring_due date NOT NULL,
    findings_summary text NOT NULL,
    corrective_action text,
    report_document_id uuid,
    review_status text DEFAULT 'submitted' NOT NULL,
    reviewed_by uuid,
    reviewed_at timestamptz,
    review_notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT activity_monitoring_pk PRIMARY KEY (id),
    CONSTRAINT activity_monitoring_qual_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code),
    CONSTRAINT activity_monitoring_due_ck CHECK (next_monitoring_due >= monitoring_date),
    CONSTRAINT activity_monitoring_findings_ck CHECK (length(TRIM(BOTH FROM findings_summary)) >= 5),
    CONSTRAINT activity_monitoring_four_eyes_ck CHECK (monitor_user_id <> monitored_user_id),
    CONSTRAINT activity_monitoring_kind_ck CHECK (monitoring_kind IN ('field_survey'::text, 'audit_witness'::text, 'plan_approval_review'::text, 'office_review'::text)),
    CONSTRAINT activity_monitoring_outcome_ck CHECK (outcome IN ('satisfactory'::text, 'satisfactory_with_observations'::text, 'unsatisfactory'::text)),
    CONSTRAINT activity_monitoring_review_four_eyes_ck CHECK (reviewed_by IS NULL OR reviewed_by <> monitor_user_id AND reviewed_by <> monitored_user_id),
    CONSTRAINT activity_monitoring_review_status_ck CHECK (review_status IN ('submitted'::text, 'verified'::text, 'remedial_opened'::text))
);

CREATE INDEX IF NOT EXISTS activity_monitoring_due_ix ON activity_monitoring_record (next_monitoring_due);

CREATE INDEX IF NOT EXISTS activity_monitoring_job_ix ON activity_monitoring_record (job_id);

CREATE INDEX IF NOT EXISTS activity_monitoring_monitored_ix ON activity_monitoring_record (monitored_user_id, monitoring_date DESC);

ALTER TABLE activity_monitoring_record ENABLE ROW LEVEL SECURITY;

CREATE POLICY activity_monitoring_admin_read ON activity_monitoring_record FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY activity_monitoring_report_read ON activity_monitoring_record FOR SELECT TO int_manager USING (monitored_user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY activity_monitoring_self_read ON activity_monitoring_record FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING ((monitored_user_id = private.uid()) OR (monitor_user_id = private.uid()));

CREATE TABLE IF NOT EXISTS qualification_action (
    qualification_code text,
    action_code text,
    CONSTRAINT qualification_action_pk PRIMARY KEY (qualification_code, action_code),
    CONSTRAINT qualification_action_code_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS qualification_action_action_ix ON qualification_action (action_code);

ALTER TABLE qualification_action ENABLE ROW LEVEL SECURITY;

CREATE POLICY qualification_action_read ON qualification_action FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS remedial_case (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    source_type text NOT NULL,
    job_id uuid,
    affected_row_codes text[] DEFAULT '{}' NOT NULL,
    suspend_immediately boolean DEFAULT true NOT NULL,
    status text DEFAULT 'open' NOT NULL,
    opened_by uuid NOT NULL,
    opened_by_role text NOT NULL,
    reason text NOT NULL,
    probation_monitoring_months integer DEFAULT 6 NOT NULL,
    reinstatement_proposed_by uuid,
    reinstatement_proposed_at timestamptz,
    reinstatement_proposal_notes text,
    closed_by uuid,
    closed_at timestamptz,
    closure_notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT remedial_case_pk PRIMARY KEY (id),
    CONSTRAINT remedial_case_close_four_eyes_ck CHECK (closed_by IS NULL OR closed_by <> user_id),
    CONSTRAINT remedial_case_four_eyes_ck CHECK (opened_by <> user_id),
    CONSTRAINT remedial_case_probation_ck CHECK (probation_monitoring_months >= 1 AND probation_monitoring_months <= 24),
    CONSTRAINT remedial_case_reason_ck CHECK (length(TRIM(BOTH FROM reason)) >= 5),
    CONSTRAINT remedial_case_reinst_four_eyes_ck CHECK (closed_by IS NULL OR reinstatement_proposed_by IS NULL OR closed_by <> reinstatement_proposed_by),
    CONSTRAINT remedial_case_source_ck CHECK (source_type IN ('unqualified_survey'::text, 'psc_detention'::text, 'flag_complaint'::text, 'monitoring_unsatisfactory'::text, 'internal_audit'::text, 'monitoring_overdue'::text, 'refresher_overdue'::text)),
    CONSTRAINT remedial_case_status_ck CHECK (status IN ('open'::text, 'ready_for_reinstatement'::text, 'reinstatement_proposed'::text, 'closed'::text))
);

CREATE INDEX IF NOT EXISTS remedial_case_user_ix ON remedial_case (user_id, status);

ALTER TABLE remedial_case ENABLE ROW LEVEL SECURITY;

CREATE POLICY remedial_case_admin_read ON remedial_case FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY remedial_case_report_read ON remedial_case FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY remedial_case_self_read ON remedial_case FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS staff_competency_profile (
    user_id uuid,
    is_exclusive boolean DEFAULT true NOT NULL,
    academic_qualification text,
    prior_maritime_years numeric(4,1),
    prior_ro_name text,
    english_proficiency_verified boolean DEFAULT false NOT NULL,
    english_proficiency_note text,
    entry_verified_at timestamptz,
    entry_verified_by uuid,
    is_authorized_trainer boolean DEFAULT false NOT NULL,
    is_authorized_tutor boolean DEFAULT false NOT NULL,
    is_authorized_monitor boolean DEFAULT false NOT NULL,
    monitoring_interval_months integer DEFAULT 24 NOT NULL,
    grace_period_months integer DEFAULT 3 NOT NULL,
    notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_competency_profile_pk PRIMARY KEY (user_id),
    CONSTRAINT staff_competency_profile_four_eyes_ck CHECK (entry_verified_by IS NULL OR entry_verified_by <> user_id),
    CONSTRAINT staff_competency_profile_grace_ck CHECK (grace_period_months >= 0 AND grace_period_months <= 12),
    CONSTRAINT staff_competency_profile_mon_interval_ck CHECK (monitoring_interval_months >= 1 AND monitoring_interval_months <= 60)
);

ALTER TABLE staff_competency_profile ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_competency_profile_admin_read ON staff_competency_profile FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_competency_profile_report_read ON staff_competency_profile FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_competency_profile_self_read ON staff_competency_profile FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS staff_qualification (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    qualification_code text NOT NULL,
    status text DEFAULT 'active' NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    vessel_type_codes text[] DEFAULT '{}' NOT NULL,
    flag_codes text[] DEFAULT '{}' NOT NULL,
    granted_by uuid NOT NULL,
    grant_reason text NOT NULL,
    suspended_at timestamptz,
    suspended_by uuid,
    suspend_reason text,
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
    CONSTRAINT staff_qualification_status_ck CHECK (status IN ('active'::text, 'suspended'::text, 'revoked'::text)),
    CONSTRAINT staff_qualification_suspend_reason_ck CHECK (suspend_reason IS NULL OR length(TRIM(BOTH FROM suspend_reason)) >= 3),
    CONSTRAINT staff_qualification_suspended_by_ck CHECK (suspended_by IS NULL OR suspended_by <> user_id),
    CONSTRAINT staff_qualification_suspension_ck CHECK ((suspended_at IS NULL) = (suspended_by IS NULL) AND (suspended_at IS NULL) = (suspend_reason IS NULL)),
    CONSTRAINT staff_qualification_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT staff_qualification_ex EXCLUDE USING gist (user_id WITH =, qualification_code WITH =, valid WITH &&) WHERE (revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS staff_qualification_code_ix ON staff_qualification (qualification_code);

CREATE INDEX IF NOT EXISTS staff_qualification_status_ix ON staff_qualification (status);

CREATE INDEX IF NOT EXISTS staff_qualification_user_ix ON staff_qualification (user_id);

ALTER TABLE staff_qualification ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_qualification_admin_read ON staff_qualification FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_qualification_report_read ON staff_qualification FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_qualification_self_read ON staff_qualification FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS training_course (
    id uuid DEFAULT uuidv7(),
    code text NOT NULL,
    title text NOT NULL,
    training_kind text NOT NULL,
    delivery_mode text DEFAULT 'classroom' NOT NULL,
    duration_hours numeric(6,2) DEFAULT 0 NOT NULL,
    passing_score numeric(5,2),
    validity_months integer,
    description text,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_course_pk PRIMARY KEY (id),
    CONSTRAINT training_course_code_uk UNIQUE (code),
    CONSTRAINT training_course_delivery_ck CHECK (delivery_mode IN ('classroom'::text, 'elearning'::text, 'external'::text, 'blended'::text)),
    CONSTRAINT training_course_hours_ck CHECK (duration_hours >= 0::numeric),
    CONSTRAINT training_course_kind_ck CHECK (training_kind IN ('theoretical'::text, 'refresher'::text, 'flag_briefing'::text, 'regulatory_update'::text)),
    CONSTRAINT training_course_passing_score_ck CHECK (passing_score IS NULL OR passing_score >= 0::numeric AND passing_score <= 100::numeric),
    CONSTRAINT training_course_validity_months_ck CHECK (validity_months IS NULL OR validity_months > 0)
);

CREATE INDEX IF NOT EXISTS training_course_kind_ix ON training_course (training_kind);

ALTER TABLE training_course ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_course_read ON training_course FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS qualification_prerequisite (
    qualification_code text,
    course_id uuid,
    is_refresher boolean DEFAULT false NOT NULL,
    CONSTRAINT qualification_prerequisite_pk PRIMARY KEY (qualification_code, course_id),
    CONSTRAINT qualification_prerequisite_course_fk FOREIGN KEY (course_id) REFERENCES training_course (id) ON DELETE CASCADE,
    CONSTRAINT qualification_prerequisite_qual_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS qualification_prerequisite_course_ix ON qualification_prerequisite (course_id);

ALTER TABLE qualification_prerequisite ENABLE ROW LEVEL SECURITY;

CREATE POLICY qualification_prerequisite_read ON qualification_prerequisite FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS remedial_requirement (
    id uuid DEFAULT uuidv7(),
    case_id uuid NOT NULL,
    requirement_type text NOT NULL,
    course_code text,
    required_count integer DEFAULT 1 NOT NULL,
    description text NOT NULL,
    status text DEFAULT 'pending' NOT NULL,
    completed_at timestamptz,
    verified_by uuid,
    verification_notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT remedial_requirement_pk PRIMARY KEY (id),
    CONSTRAINT remedial_requirement_case_fk FOREIGN KEY (case_id) REFERENCES remedial_case (id) ON DELETE CASCADE,
    CONSTRAINT remedial_requirement_course_fk FOREIGN KEY (course_code) REFERENCES training_course (code),
    CONSTRAINT remedial_requirement_count_ck CHECK (required_count >= 1),
    CONSTRAINT remedial_requirement_status_ck CHECK (status IN ('pending'::text, 'completed'::text)),
    CONSTRAINT remedial_requirement_type_ck CHECK (requirement_type IN ('course'::text, 'supervised_survey'::text, 're_monitoring'::text))
);

CREATE INDEX IF NOT EXISTS remedial_requirement_case_ix ON remedial_requirement (case_id, status);

ALTER TABLE remedial_requirement ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS staff_training_record (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    course_id uuid NOT NULL,
    provider_name text NOT NULL,
    instructor_name text,
    completed_on date NOT NULL,
    valid_until date,
    duration_hours numeric(6,2) DEFAULT 0 NOT NULL,
    exam_score numeric(5,2),
    passed boolean DEFAULT true NOT NULL,
    certificate_ref text,
    notes text,
    status text DEFAULT 'submitted' NOT NULL,
    verified_by uuid,
    verified_at timestamptz,
    verify_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_training_record_pk PRIMARY KEY (id),
    CONSTRAINT staff_training_record_course_fk FOREIGN KEY (course_id) REFERENCES training_course (id),
    CONSTRAINT staff_training_record_dates_ck CHECK (valid_until IS NULL OR valid_until >= completed_on),
    CONSTRAINT staff_training_record_hours_ck CHECK (duration_hours >= 0::numeric),
    CONSTRAINT staff_training_record_provider_ck CHECK (length(TRIM(BOTH FROM provider_name)) >= 2),
    CONSTRAINT staff_training_record_score_ck CHECK (exam_score IS NULL OR exam_score >= 0::numeric AND exam_score <= 100::numeric),
    CONSTRAINT staff_training_record_status_ck CHECK (status IN ('submitted'::text, 'verified'::text, 'rejected'::text)),
    CONSTRAINT staff_training_record_verified_by_ck CHECK (verified_by IS NULL OR verified_by <> user_id),
    CONSTRAINT staff_training_record_verify_reason_ck CHECK (verify_reason IS NULL OR length(TRIM(BOTH FROM verify_reason)) >= 3),
    CONSTRAINT staff_training_record_verify_state_ck CHECK (status = 'submitted'::text AND verified_by IS NULL AND verified_at IS NULL AND verify_reason IS NULL OR (status IN ('verified'::text, 'rejected'::text)) AND verified_by IS NOT NULL AND verified_at IS NOT NULL AND verify_reason IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS staff_training_record_course_ix ON staff_training_record (course_id);

CREATE INDEX IF NOT EXISTS staff_training_record_status_ix ON staff_training_record (status);

CREATE INDEX IF NOT EXISTS staff_training_record_user_ix ON staff_training_record (user_id, completed_on DESC);

ALTER TABLE staff_training_record ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_training_record_admin_read ON staff_training_record FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_training_record_report_read ON staff_training_record FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_training_record_self_read ON staff_training_record FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS training_module (
    code text,
    module_type text NOT NULL,
    title text NOT NULL,
    description text,
    ro_code_ref text,
    evaluation_criteria text,
    is_general boolean DEFAULT false NOT NULL,
    min_exam_score numeric(5,2) DEFAULT 70.00 NOT NULL,
    min_practical_count integer DEFAULT 0 NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_module_pk PRIMARY KEY (code),
    CONSTRAINT training_module_practical_ck CHECK (min_practical_count >= 0),
    CONSTRAINT training_module_score_ck CHECK (min_exam_score >= 0::numeric AND min_exam_score <= 100::numeric),
    CONSTRAINT training_module_type_ck CHECK (module_type IN ('T'::text, 'P'::text))
);

ALTER TABLE training_module ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_module_read ON training_module FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS matrix_row_module_map (
    row_code text,
    col_code text DEFAULT '*',
    module_code text,
    min_target_level text DEFAULT 'Q' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT matrix_row_module_map_pk PRIMARY KEY (row_code, col_code, module_code),
    CONSTRAINT matrix_row_module_map_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE CASCADE,
    CONSTRAINT matrix_row_module_map_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code) ON DELETE CASCADE,
    CONSTRAINT matrix_row_module_map_level_ck CHECK (min_target_level IN ('T'::text, 'Q'::text, 'L'::text))
);

ALTER TABLE matrix_row_module_map ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_row_module_map_read ON matrix_row_module_map FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS module_course_map (
    module_code text,
    course_code text,
    is_mandatory boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT module_course_map_pk PRIMARY KEY (module_code, course_code),
    CONSTRAINT module_course_map_course_fk FOREIGN KEY (course_code) REFERENCES training_course (code) ON DELETE CASCADE,
    CONSTRAINT module_course_map_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE CASCADE
);

ALTER TABLE module_course_map ENABLE ROW LEVEL SECURITY;

CREATE POLICY module_course_map_read ON module_course_map FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS training_module_dependency (
    module_code text,
    prerequisite_module_code text,
    dependency_kind text DEFAULT 'strict' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT training_module_dependency_pk PRIMARY KEY (module_code, prerequisite_module_code),
    CONSTRAINT training_module_dependency_mod_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE CASCADE,
    CONSTRAINT training_module_dependency_pre_fk FOREIGN KEY (prerequisite_module_code) REFERENCES training_module (code) ON DELETE CASCADE,
    CONSTRAINT training_module_dependency_kind_ck CHECK (dependency_kind IN ('strict'::text, 'recommended'::text)),
    CONSTRAINT training_module_dependency_no_self_ck CHECK (module_code <> prerequisite_module_code)
);

CREATE INDEX IF NOT EXISTS training_module_dependency_pre_ix ON training_module_dependency (prerequisite_module_code);

ALTER TABLE training_module_dependency ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_module_dependency_read ON training_module_dependency FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS training_plan (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    title text NOT NULL,
    plan_kind text DEFAULT 'onboarding' NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    target_completion_date date,
    assigned_tutor_id uuid,
    prepared_by uuid NOT NULL,
    approved_by uuid,
    approved_at timestamptz,
    rejection_reason text,
    completed_at timestamptz,
    notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_plan_pk PRIMARY KEY (id),
    CONSTRAINT training_plan_approver_four_eyes_ck CHECK (approved_by IS NULL OR approved_by <> user_id AND approved_by <> prepared_by),
    CONSTRAINT training_plan_kind_ck CHECK (plan_kind IN ('onboarding'::text, 'scope_expansion'::text, 'remedial'::text, 'prior_ro_transfer'::text)),
    CONSTRAINT training_plan_status_ck CHECK (status IN ('draft'::text, 'pending_approval'::text, 'active'::text, 'completed'::text, 'cancelled'::text, 'rejected'::text)),
    CONSTRAINT training_plan_tutor_four_eyes_ck CHECK (assigned_tutor_id IS NULL OR assigned_tutor_id <> user_id)
);

CREATE INDEX IF NOT EXISTS training_plan_user_ix ON training_plan (user_id, created_at DESC);

ALTER TABLE training_plan ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_plan_admin_read ON training_plan FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY training_plan_report_read ON training_plan FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY training_plan_self_read ON training_plan FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING ((user_id = private.uid()) OR (assigned_tutor_id = private.uid()));

CREATE TABLE IF NOT EXISTS practical_training_log (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    survey_line_id uuid,
    qualification_code text NOT NULL,
    matrix_row_code text,
    matrix_col_code text,
    module_code text,
    plan_id uuid,
    trainee_user_id uuid NOT NULL,
    mentor_user_id uuid NOT NULL,
    activity_date date NOT NULL,
    vessel_type_code text,
    role_performed text DEFAULT 'assisted' NOT NULL,
    competency_rating text NOT NULL,
    remarks text,
    signed_off_at timestamptz,
    signed_off_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT practical_training_log_pk PRIMARY KEY (id),
    CONSTRAINT practical_training_log_matrix_row_fk FOREIGN KEY (matrix_row_code) REFERENCES matrix_row (code),
    CONSTRAINT practical_training_log_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE SET NULL,
    CONSTRAINT practical_training_log_plan_fk FOREIGN KEY (plan_id) REFERENCES training_plan (id) ON DELETE SET NULL,
    CONSTRAINT practical_training_log_qual_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code),
    CONSTRAINT practical_training_log_four_eyes_ck CHECK (mentor_user_id <> trainee_user_id),
    CONSTRAINT practical_training_log_rating_ck CHECK (competency_rating IN ('satisfactory'::text, 'needs_improvement'::text, 'unsatisfactory'::text)),
    CONSTRAINT practical_training_log_role_ck CHECK (role_performed IN ('observed'::text, 'assisted'::text, 'led_under_supervision'::text)),
    CONSTRAINT practical_training_log_signed_four_eyes_ck CHECK (signed_off_by IS NULL OR signed_off_by <> trainee_user_id),
    CONSTRAINT practical_training_log_signed_state_ck CHECK ((signed_off_at IS NULL) = (signed_off_by IS NULL))
);

CREATE INDEX IF NOT EXISTS practical_training_log_job_ix ON practical_training_log (job_id);

CREATE INDEX IF NOT EXISTS practical_training_log_qual_ix ON practical_training_log (qualification_code);

CREATE INDEX IF NOT EXISTS practical_training_log_trainee_ix ON practical_training_log (trainee_user_id, activity_date DESC);

ALTER TABLE practical_training_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY practical_training_log_admin_read ON practical_training_log FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY practical_training_log_report_read ON practical_training_log FOR SELECT TO int_manager USING (trainee_user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY practical_training_log_self_read ON practical_training_log FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING ((trainee_user_id = private.uid()) OR (mentor_user_id = private.uid()));

CREATE TABLE IF NOT EXISTS staff_course_enrollment (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    course_code text NOT NULL,
    plan_id uuid,
    module_code text,
    remedial_case_id uuid,
    enrollment_reason text DEFAULT 'training_plan' NOT NULL,
    affected_row_codes text[] DEFAULT '{}' NOT NULL,
    due_date date,
    grace_until date,
    status text DEFAULT 'enrolled' NOT NULL,
    completed_record_id uuid,
    completed_at timestamptz,
    enrolled_by uuid NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_course_enrollment_pk PRIMARY KEY (id),
    CONSTRAINT staff_course_enrollment_course_fk FOREIGN KEY (course_code) REFERENCES training_course (code),
    CONSTRAINT staff_course_enrollment_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_plan_fk FOREIGN KEY (plan_id) REFERENCES training_plan (id) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_record_fk FOREIGN KEY (completed_record_id) REFERENCES staff_training_record (id) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_remedial_fk FOREIGN KEY (remedial_case_id) REFERENCES remedial_case (id) ON DELETE SET NULL,
    CONSTRAINT staff_course_enrollment_reason_ck CHECK (enrollment_reason IN ('training_plan'::text, 'refresher'::text, 'regulatory_update'::text, 'remedial'::text)),
    CONSTRAINT staff_course_enrollment_status_ck CHECK (status IN ('enrolled'::text, 'completed'::text, 'overdue'::text, 'waived'::text))
);

CREATE INDEX IF NOT EXISTS staff_course_enrollment_due_ix ON staff_course_enrollment (grace_until) WHERE status IN ('enrolled'::text, 'overdue'::text);

CREATE INDEX IF NOT EXISTS staff_course_enrollment_user_ix ON staff_course_enrollment (user_id, status);

ALTER TABLE staff_course_enrollment ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_course_enrollment_admin_read ON staff_course_enrollment FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_course_enrollment_report_read ON staff_course_enrollment FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_course_enrollment_self_read ON staff_course_enrollment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS staff_matrix_entry (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    row_code text NOT NULL,
    col_code text NOT NULL,
    level text NOT NULL,
    status text DEFAULT 'active' NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    basis_type text DEFAULT 'training_and_practical' NOT NULL,
    evidence_note text,
    granted_by uuid NOT NULL,
    grant_reason text NOT NULL,
    revoked_at timestamptz,
    revoked_by uuid,
    revoke_reason text,
    suspension_reason_code text,
    suspended_at timestamptz,
    suspended_by uuid,
    training_plan_id uuid,
    remedial_case_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_matrix_entry_pk PRIMARY KEY (id),
    CONSTRAINT staff_matrix_entry_plan_fk FOREIGN KEY (training_plan_id) REFERENCES training_plan (id) ON DELETE SET NULL,
    CONSTRAINT staff_matrix_entry_remedial_fk FOREIGN KEY (remedial_case_id) REFERENCES remedial_case (id) ON DELETE SET NULL,
    CONSTRAINT staff_matrix_entry_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code),
    CONSTRAINT staff_matrix_entry_basis_ck CHECK (basis_type IN ('training_and_practical'::text, 'grandfathered'::text, 'prior_ro_transfer'::text, 'compliance_override'::text)),
    CONSTRAINT staff_matrix_entry_grant_reason_ck CHECK (length(TRIM(BOTH FROM grant_reason)) >= 3),
    CONSTRAINT staff_matrix_entry_granted_by_ck CHECK (granted_by <> user_id),
    CONSTRAINT staff_matrix_entry_level_ck CHECK (level IN ('T'::text, 'Q'::text, 'L'::text)),
    CONSTRAINT staff_matrix_entry_revocation_ck CHECK ((revoked_at IS NULL) = (revoked_by IS NULL) AND (revoked_at IS NULL) = (revoke_reason IS NULL)),
    CONSTRAINT staff_matrix_entry_revoke_reason_ck CHECK (revoke_reason IS NULL OR length(TRIM(BOTH FROM revoke_reason)) >= 3),
    CONSTRAINT staff_matrix_entry_revoked_by_ck CHECK (revoked_by IS NULL OR revoked_by <> user_id),
    CONSTRAINT staff_matrix_entry_status_ck CHECK (status IN ('active'::text, 'suspended'::text, 'revoked'::text)),
    CONSTRAINT staff_matrix_entry_susp_reason_ck CHECK (suspension_reason_code IS NULL OR (suspension_reason_code IN ('monitoring_overdue'::text, 'refresher_overdue'::text, 'corrective_action'::text, 'administrative'::text, 'inactivity_lapse'::text))),
    CONSTRAINT staff_matrix_entry_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT staff_matrix_entry_ex EXCLUDE USING gist (user_id WITH =, row_code WITH =, col_code WITH =, valid WITH &&) WHERE (revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS staff_matrix_entry_cell_ix ON staff_matrix_entry (row_code, col_code);

CREATE INDEX IF NOT EXISTS staff_matrix_entry_user_ix ON staff_matrix_entry (user_id, status);

ALTER TABLE staff_matrix_entry ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_matrix_entry_admin_read ON staff_matrix_entry FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_matrix_entry_report_read ON staff_matrix_entry FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_matrix_entry_self_read ON staff_matrix_entry FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS staff_module_enrollment (
    id uuid DEFAULT uuidv7(),
    plan_id uuid,
    user_id uuid NOT NULL,
    module_code text NOT NULL,
    status text DEFAULT 'enrolled' NOT NULL,
    exam_date date,
    exam_score numeric(5,2),
    exam_method text,
    examined_by uuid,
    examined_at timestamptz,
    exam_remarks text,
    tutor_confirmed_by uuid,
    tutor_confirmed_at timestamptz,
    tutor_remarks text,
    short_term_eval_notes text,
    exemption_reason text,
    exemption_requested_by uuid,
    exemption_requested_at timestamptz,
    exempted_by uuid,
    exempted_at timestamptz,
    evidence_document_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_module_enrollment_pk PRIMARY KEY (id),
    CONSTRAINT staff_module_enrollment_module_fk FOREIGN KEY (module_code) REFERENCES training_module (code),
    CONSTRAINT staff_module_enrollment_plan_fk FOREIGN KEY (plan_id) REFERENCES training_plan (id) ON DELETE SET NULL,
    CONSTRAINT staff_module_enrollment_exam_four_eyes_ck CHECK (examined_by IS NULL OR examined_by <> user_id),
    CONSTRAINT staff_module_enrollment_exam_method_ck CHECK (exam_method IS NULL OR (exam_method IN ('written'::text, 'oral'::text, 'case_study'::text, 'practical_demo'::text))),
    CONSTRAINT staff_module_enrollment_exempt_four_eyes_ck CHECK (exempted_by IS NULL OR exempted_by <> user_id),
    CONSTRAINT staff_module_enrollment_exempt_two_step_ck CHECK (exempted_by IS NULL OR exemption_requested_by IS NULL OR exempted_by <> exemption_requested_by),
    CONSTRAINT staff_module_enrollment_status_ck CHECK (status IN ('enrolled'::text, 'in_progress'::text, 'credit_requested'::text, 'examined_passed'::text, 'tutor_confirmed'::text, 'exempted_prior_ro'::text, 'failed'::text)),
    CONSTRAINT staff_module_enrollment_tutor_four_eyes_ck CHECK (tutor_confirmed_by IS NULL OR tutor_confirmed_by <> user_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS staff_module_enrollment_plan_uq ON staff_module_enrollment (plan_id, user_id, module_code) WHERE (plan_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS staff_module_enrollment_user_ix ON staff_module_enrollment (user_id, status);

ALTER TABLE staff_module_enrollment ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_module_enrollment_admin_read ON staff_module_enrollment FOR SELECT TO int_compliance, int_hr, int_sysadmin, int_training USING (true);

CREATE POLICY staff_module_enrollment_report_read ON staff_module_enrollment FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_module_enrollment_self_read ON staff_module_enrollment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING ((user_id = private.uid()) OR (examined_by = private.uid()) OR (tutor_confirmed_by = private.uid()));

CREATE TABLE IF NOT EXISTS training_plan_target (
    id uuid DEFAULT uuidv7(),
    plan_id uuid NOT NULL,
    row_code text NOT NULL,
    col_code text NOT NULL,
    target_level text DEFAULT 'Q' NOT NULL,
    status text DEFAULT 'in_progress' NOT NULL,
    recommended_by uuid,
    recommended_at timestamptz,
    recommendation_notes text,
    granted_at timestamptz,
    granted_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_plan_target_pk PRIMARY KEY (id),
    CONSTRAINT training_plan_target_uq UNIQUE (plan_id, row_code, col_code),
    CONSTRAINT training_plan_target_plan_fk FOREIGN KEY (plan_id) REFERENCES training_plan (id) ON DELETE CASCADE,
    CONSTRAINT training_plan_target_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code),
    CONSTRAINT training_plan_target_four_eyes_ck CHECK (granted_by IS NULL OR recommended_by IS NULL OR granted_by <> recommended_by),
    CONSTRAINT training_plan_target_level_ck CHECK (target_level IN ('T'::text, 'Q'::text, 'L'::text)),
    CONSTRAINT training_plan_target_status_ck CHECK (status IN ('in_progress'::text, 'ready_for_grant'::text, 'recommended'::text, 'granted'::text))
);

CREATE INDEX IF NOT EXISTS training_plan_target_plan_ix ON training_plan_target (plan_id);

ALTER TABLE training_plan_target ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION refresh_training_plan_targets(
    p_plan_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_plan_id is null then
    return;
  end if;

  update qual.training_plan_target t
     set status = 'ready_for_grant'
   where t.plan_id = p_plan_id
     and t.status = 'in_progress'
     and not exists (
       with recursive req_mods(code) as (
         select mm.module_code
           from qual.matrix_row_module_map mm
          where mm.row_code = t.row_code
            and mm.col_code in ('*', t.col_code)
         union
         select m.code
           from qual.training_module m
           join qual.training_plan tp on tp.id = t.plan_id
          where m.active and m.is_general and tp.plan_kind = 'onboarding'
         union
         select d.prerequisite_module_code
           from qual.training_module_dependency d
           join req_mods rm on rm.code = d.module_code
          where d.dependency_kind = 'strict'
       )
       select 1
         from qual.staff_module_enrollment e
        where e.plan_id = p_plan_id
          and e.module_code in (select code from req_mods)
          and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
     );
end;
$$;

CREATE OR REPLACE FUNCTION staff_matrix_entry_validate_cell()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_row_section text;
  v_is_applicable boolean;
begin
  select r.section into v_row_section
    from qual.matrix_row r
   where r.code = new.row_code;

  if not found then
    raise exception 'matrix_row_not_found: %', new.row_code using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from qual.matrix_column c
     where c.section = v_row_section and c.code = new.col_code
  ) then
    raise exception 'matrix_column_not_found: %:%', v_row_section, new.col_code using errcode = '22023';
  end if;

  select cr.is_applicable into v_is_applicable
    from qual.matrix_cell_rule cr
   where cr.row_code = new.row_code and cr.col_code = new.col_code;

  if found and not v_is_applicable then
    raise exception 'matrix_cell_not_applicable: %:%', new.row_code, new.col_code using errcode = '22023';
  end if;

  return new;
end;
$$;

CREATE OR REPLACE FUNCTION sync_plan_theoretical_modules(
    p_plan_id uuid,
    p_actor_id uuid DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_plan_status text;
  v_updated_total int := 0;
  v_pass_updated int := 0;
  v_mod record;
  v_exam_date date;
  v_exam_score numeric;
  v_examined_by uuid;
begin
  if p_plan_id is null then
    return 0;
  end if;

  select status into v_plan_status from qual.training_plan where id = p_plan_id;
  if v_plan_status is distinct from 'active' then
    return 0;
  end if;

  loop
    v_pass_updated := 0;

    for v_mod in
      select e.id as enrollment_id, e.user_id, e.module_code
        from qual.staff_module_enrollment e
        join qual.training_module m on m.code = e.module_code
       where e.plan_id = p_plan_id
         and m.module_type = 'T'
         and e.status in ('enrolled', 'in_progress', 'failed')
         and exists (
           select 1
             from qual.staff_course_enrollment sce
            where sce.plan_id = e.plan_id
              and sce.user_id = e.user_id
              and sce.module_code = e.module_code
         )
         and not exists (
           select 1
             from qual.staff_course_enrollment sce
             left join qual.staff_training_record str on str.id = sce.completed_record_id
            where sce.plan_id = e.plan_id
              and sce.user_id = e.user_id
              and sce.module_code = e.module_code
              and (
                sce.status not in ('completed', 'waived')
                or (
                  sce.status = 'completed'
                  and (
                    str.id is null
                    or str.status <> 'verified'
                    or str.passed is not true
                    or (str.exam_score is not null and str.exam_score < m.min_exam_score)
                  )
                )
              )
         )
         and not exists (
           select 1
             from qual.training_module_dependency d
            where d.module_code = e.module_code
              and d.dependency_kind = 'strict'
              and not exists (
                select 1
                  from qual.staff_module_enrollment pe
                 where pe.user_id = e.user_id
                   and pe.module_code = d.prerequisite_module_code
                   and pe.status in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
              )
         )
    loop
      select str.completed_on, str.exam_score, str.verified_by
        into v_exam_date, v_exam_score, v_examined_by
        from qual.staff_course_enrollment sce
        left join qual.staff_training_record str on str.id = sce.completed_record_id
       where sce.plan_id = p_plan_id
         and sce.user_id = v_mod.user_id
         and sce.module_code = v_mod.module_code
       order by str.completed_on desc nulls last, sce.completed_at desc nulls last
       limit 1;

      update qual.staff_module_enrollment
         set status = 'examined_passed',
             exam_date = coalesce(v_exam_date, current_date),
             exam_score = v_exam_score,
             exam_method = 'written',
             examined_by = coalesce(v_examined_by, p_actor_id),
             examined_at = now(),
             exam_remarks = 'Passed via verified course examination'
       where id = v_mod.enrollment_id;

      v_pass_updated := v_pass_updated + 1;
      v_updated_total := v_updated_total + 1;
    end loop;

    exit when v_pass_updated = 0;
  end loop;

  perform qual.refresh_training_plan_targets(p_plan_id);
  return v_updated_total;
end;
$$;

CREATE OR REPLACE FUNCTION trg_training_module_dependency_no_cycle()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_has_cycle boolean;
begin
  with recursive chain(code) as (
    select new.prerequisite_module_code
    union
    select d.prerequisite_module_code
      from qual.training_module_dependency d
      join chain c on c.code = d.module_code
  )
  select exists (select 1 from chain where code = new.module_code)
    into v_has_cycle;

  if v_has_cycle then
    raise exception 'cyclic_module_dependency' using errcode = '22023';
  end if;
  return new;
end;
$$;

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_doc_fk FOREIGN KEY (report_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE SET NULL;

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_monitor_fk FOREIGN KEY (monitor_user_id) REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_monitored_fk FOREIGN KEY (monitored_user_id) REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_reviewed_by_fk FOREIGN KEY (reviewed_by) REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE matrix_row
ADD CONSTRAINT matrix_row_cert_fk FOREIGN KEY (certificate_type_code) REFERENCES core.certificate_type (code);

ALTER TABLE matrix_row
ADD CONSTRAINT matrix_row_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE matrix_row
ADD CONSTRAINT matrix_row_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE matrix_row_module_map
ADD CONSTRAINT matrix_row_module_map_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE module_course_map
ADD CONSTRAINT module_course_map_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE CASCADE;

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_mentor_fk FOREIGN KEY (mentor_user_id) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_signed_by_fk FOREIGN KEY (signed_off_by) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_survey_line_fk FOREIGN KEY (survey_line_id) REFERENCES survey.survey_line (id) ON DELETE SET NULL;

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_trainee_fk FOREIGN KEY (trainee_user_id) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE qualification
ADD CONSTRAINT qualification_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE qualification
ADD CONSTRAINT qualification_job_family_fk FOREIGN KEY (job_family) REFERENCES iam.job_family (code);

ALTER TABLE qualification
ADD CONSTRAINT qualification_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_closed_by_fk FOREIGN KEY (closed_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE SET NULL;

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_opened_by_fk FOREIGN KEY (opened_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_reinst_proposed_by_fk FOREIGN KEY (reinstatement_proposed_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_case
ADD CONSTRAINT remedial_case_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE remedial_requirement
ADD CONSTRAINT remedial_requirement_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_requirement
ADD CONSTRAINT remedial_requirement_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE remedial_requirement
ADD CONSTRAINT remedial_requirement_verified_by_fk FOREIGN KEY (verified_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id) ON DELETE CASCADE;

ALTER TABLE staff_competency_profile
ADD CONSTRAINT staff_competency_profile_verified_by_fk FOREIGN KEY (entry_verified_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_enrolled_by_fk FOREIGN KEY (enrolled_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_course_enrollment
ADD CONSTRAINT staff_course_enrollment_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_susp_by_fk FOREIGN KEY (suspended_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_evidence_doc_fk FOREIGN KEY (evidence_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_exam_by_fk FOREIGN KEY (examined_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_exempt_by_fk FOREIGN KEY (exempted_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_exempt_req_fk FOREIGN KEY (exemption_requested_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_tutor_by_fk FOREIGN KEY (tutor_confirmed_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_module_enrollment
ADD CONSTRAINT staff_module_enrollment_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_suspended_by_fk FOREIGN KEY (suspended_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD CONSTRAINT staff_qualification_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_verified_by_fk FOREIGN KEY (verified_by) REFERENCES iam.app_user (id);

ALTER TABLE training_course
ADD CONSTRAINT training_course_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_course
ADD CONSTRAINT training_course_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE training_module
ADD CONSTRAINT training_module_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_module
ADD CONSTRAINT training_module_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE training_module_dependency
ADD CONSTRAINT training_module_dependency_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_approved_by_fk FOREIGN KEY (approved_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_prepared_by_fk FOREIGN KEY (prepared_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_tutor_fk FOREIGN KEY (assigned_tutor_id) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan
ADD CONSTRAINT training_plan_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target
ADD CONSTRAINT training_plan_target_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target
ADD CONSTRAINT training_plan_target_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target
ADD CONSTRAINT training_plan_target_recommended_by_fk FOREIGN KEY (recommended_by) REFERENCES iam.app_user (id);

ALTER TABLE training_plan_target
ADD CONSTRAINT training_plan_target_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

CREATE POLICY remedial_requirement_read ON remedial_requirement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM remedial_case rc WHERE (rc.id = remedial_requirement.case_id)));

CREATE POLICY training_plan_target_read ON training_plan_target FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (EXISTS ( SELECT 1 FROM training_plan tp WHERE (tp.id = training_plan_target.plan_id)));

CREATE OR REPLACE TRIGGER activity_monitoring_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON activity_monitoring_record
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER activity_monitoring_stamp
    BEFORE INSERT OR UPDATE ON activity_monitoring_record
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER flag_authorization_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_authorization_stamp
    BEFORE INSERT OR UPDATE ON flag_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER matrix_row_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON matrix_row
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER matrix_row_stamp
    BEFORE INSERT OR UPDATE ON matrix_row
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER practical_training_log_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON practical_training_log
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER practical_training_log_stamp
    BEFORE INSERT OR UPDATE ON practical_training_log
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER qualification_action_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification_action
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER qualification_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER qualification_prerequisite_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification_prerequisite
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER qualification_stamp
    BEFORE INSERT OR UPDATE ON qualification
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER remedial_case_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON remedial_case
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER remedial_case_stamp
    BEFORE INSERT OR UPDATE ON remedial_case
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER remedial_requirement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON remedial_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER remedial_requirement_stamp
    BEFORE INSERT OR UPDATE ON remedial_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_competency_profile_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_competency_profile
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_competency_profile_stamp
    BEFORE INSERT OR UPDATE ON staff_competency_profile
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_course_enrollment_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_course_enrollment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_course_enrollment_stamp
    BEFORE INSERT OR UPDATE ON staff_course_enrollment
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_matrix_entry_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_matrix_entry
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_matrix_entry_stamp
    BEFORE INSERT OR UPDATE ON staff_matrix_entry
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_matrix_entry_validate_cell_tg
    BEFORE INSERT OR UPDATE OF row_code, col_code ON staff_matrix_entry
    FOR EACH ROW
    EXECUTE FUNCTION staff_matrix_entry_validate_cell();

CREATE OR REPLACE TRIGGER staff_module_enrollment_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_module_enrollment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_module_enrollment_stamp
    BEFORE INSERT OR UPDATE ON staff_module_enrollment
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

CREATE OR REPLACE TRIGGER staff_training_record_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_training_record
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_training_record_stamp
    BEFORE INSERT OR UPDATE ON staff_training_record
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_course_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_course
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_course_stamp
    BEFORE INSERT OR UPDATE ON training_course
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_module_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_module
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_module_dependency_no_cycle
    BEFORE INSERT OR UPDATE ON training_module_dependency
    FOR EACH ROW
    EXECUTE FUNCTION trg_training_module_dependency_no_cycle();

CREATE OR REPLACE TRIGGER training_module_stamp
    BEFORE INSERT OR UPDATE ON training_module
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_plan_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_plan
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_plan_stamp
    BEFORE INSERT OR UPDATE ON training_plan
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_plan_target_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_plan_target
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_plan_target_stamp
    BEFORE INSERT OR UPDATE ON training_plan_target
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

REVOKE EXECUTE ON FUNCTION refresh_training_plan_targets(p_plan_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_matrix_entry_validate_cell() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION sync_plan_theoretical_modules(p_plan_id uuid, p_actor_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION trg_training_module_dependency_no_cycle() FROM PUBLIC;

GRANT SELECT ON TABLE activity_monitoring_record TO int_auditor;

GRANT SELECT ON TABLE activity_monitoring_record TO int_compliance;

GRANT SELECT ON TABLE activity_monitoring_record TO int_coordinator;

GRANT SELECT ON TABLE activity_monitoring_record TO int_finance;

GRANT SELECT ON TABLE activity_monitoring_record TO int_hr;

GRANT SELECT ON TABLE activity_monitoring_record TO int_manager;

GRANT SELECT ON TABLE activity_monitoring_record TO int_surveyor;

GRANT SELECT ON TABLE activity_monitoring_record TO int_sysadmin;

GRANT SELECT ON TABLE activity_monitoring_record TO int_training;

GRANT SELECT ON TABLE activity_monitoring_record TO int_viewer;

GRANT SELECT ON TABLE flag_authorization TO int_auditor;

GRANT SELECT ON TABLE flag_authorization TO int_compliance;

GRANT SELECT ON TABLE flag_authorization TO int_coordinator;

GRANT SELECT ON TABLE flag_authorization TO int_finance;

GRANT SELECT ON TABLE flag_authorization TO int_hr;

GRANT SELECT ON TABLE flag_authorization TO int_manager;

GRANT SELECT ON TABLE flag_authorization TO int_surveyor;

GRANT SELECT ON TABLE flag_authorization TO int_sysadmin;

GRANT SELECT ON TABLE flag_authorization TO int_training;

GRANT SELECT ON TABLE flag_authorization TO int_viewer;

GRANT SELECT ON TABLE matrix_cell_rule TO int_auditor;

GRANT SELECT ON TABLE matrix_cell_rule TO int_compliance;

GRANT SELECT ON TABLE matrix_cell_rule TO int_coordinator;

GRANT SELECT ON TABLE matrix_cell_rule TO int_finance;

GRANT SELECT ON TABLE matrix_cell_rule TO int_hr;

GRANT SELECT ON TABLE matrix_cell_rule TO int_manager;

GRANT SELECT ON TABLE matrix_cell_rule TO int_surveyor;

GRANT SELECT ON TABLE matrix_cell_rule TO int_sysadmin;

GRANT SELECT ON TABLE matrix_cell_rule TO int_training;

GRANT SELECT ON TABLE matrix_cell_rule TO int_viewer;

GRANT SELECT ON TABLE matrix_column TO int_auditor;

GRANT SELECT ON TABLE matrix_column TO int_compliance;

GRANT SELECT ON TABLE matrix_column TO int_coordinator;

GRANT SELECT ON TABLE matrix_column TO int_finance;

GRANT SELECT ON TABLE matrix_column TO int_hr;

GRANT SELECT ON TABLE matrix_column TO int_manager;

GRANT SELECT ON TABLE matrix_column TO int_surveyor;

GRANT SELECT ON TABLE matrix_column TO int_sysadmin;

GRANT SELECT ON TABLE matrix_column TO int_training;

GRANT SELECT ON TABLE matrix_column TO int_viewer;

GRANT SELECT ON TABLE matrix_row TO int_auditor;

GRANT SELECT ON TABLE matrix_row TO int_compliance;

GRANT SELECT ON TABLE matrix_row TO int_coordinator;

GRANT SELECT ON TABLE matrix_row TO int_finance;

GRANT SELECT ON TABLE matrix_row TO int_hr;

GRANT SELECT ON TABLE matrix_row TO int_manager;

GRANT SELECT ON TABLE matrix_row TO int_surveyor;

GRANT SELECT ON TABLE matrix_row TO int_sysadmin;

GRANT SELECT ON TABLE matrix_row TO int_training;

GRANT SELECT ON TABLE matrix_row TO int_viewer;

GRANT SELECT ON TABLE matrix_row_module_map TO int_auditor;

GRANT SELECT ON TABLE matrix_row_module_map TO int_compliance;

GRANT SELECT ON TABLE matrix_row_module_map TO int_coordinator;

GRANT SELECT ON TABLE matrix_row_module_map TO int_finance;

GRANT SELECT ON TABLE matrix_row_module_map TO int_hr;

GRANT SELECT ON TABLE matrix_row_module_map TO int_manager;

GRANT SELECT ON TABLE matrix_row_module_map TO int_surveyor;

GRANT SELECT ON TABLE matrix_row_module_map TO int_sysadmin;

GRANT SELECT ON TABLE matrix_row_module_map TO int_training;

GRANT SELECT ON TABLE matrix_row_module_map TO int_viewer;

GRANT SELECT ON TABLE module_course_map TO int_auditor;

GRANT SELECT ON TABLE module_course_map TO int_compliance;

GRANT SELECT ON TABLE module_course_map TO int_coordinator;

GRANT SELECT ON TABLE module_course_map TO int_finance;

GRANT SELECT ON TABLE module_course_map TO int_hr;

GRANT SELECT ON TABLE module_course_map TO int_manager;

GRANT SELECT ON TABLE module_course_map TO int_surveyor;

GRANT SELECT ON TABLE module_course_map TO int_sysadmin;

GRANT SELECT ON TABLE module_course_map TO int_training;

GRANT SELECT ON TABLE module_course_map TO int_viewer;

GRANT SELECT ON TABLE practical_training_log TO int_auditor;

GRANT SELECT ON TABLE practical_training_log TO int_compliance;

GRANT SELECT ON TABLE practical_training_log TO int_coordinator;

GRANT SELECT ON TABLE practical_training_log TO int_finance;

GRANT SELECT ON TABLE practical_training_log TO int_hr;

GRANT SELECT ON TABLE practical_training_log TO int_manager;

GRANT SELECT ON TABLE practical_training_log TO int_surveyor;

GRANT SELECT ON TABLE practical_training_log TO int_sysadmin;

GRANT SELECT ON TABLE practical_training_log TO int_training;

GRANT SELECT ON TABLE practical_training_log TO int_viewer;

GRANT SELECT ON TABLE qualification TO int_auditor;

GRANT SELECT ON TABLE qualification TO int_compliance;

GRANT SELECT ON TABLE qualification TO int_coordinator;

GRANT SELECT ON TABLE qualification TO int_finance;

GRANT SELECT ON TABLE qualification TO int_hr;

GRANT SELECT ON TABLE qualification TO int_manager;

GRANT SELECT ON TABLE qualification TO int_surveyor;

GRANT SELECT ON TABLE qualification TO int_sysadmin;

GRANT SELECT ON TABLE qualification TO int_training;

GRANT SELECT ON TABLE qualification TO int_viewer;

GRANT SELECT ON TABLE qualification_action TO int_auditor;

GRANT SELECT ON TABLE qualification_action TO int_compliance;

GRANT SELECT ON TABLE qualification_action TO int_coordinator;

GRANT SELECT ON TABLE qualification_action TO int_finance;

GRANT SELECT ON TABLE qualification_action TO int_hr;

GRANT SELECT ON TABLE qualification_action TO int_manager;

GRANT SELECT ON TABLE qualification_action TO int_surveyor;

GRANT SELECT ON TABLE qualification_action TO int_sysadmin;

GRANT SELECT ON TABLE qualification_action TO int_training;

GRANT SELECT ON TABLE qualification_action TO int_viewer;

GRANT SELECT ON TABLE qualification_prerequisite TO int_auditor;

GRANT SELECT ON TABLE qualification_prerequisite TO int_compliance;

GRANT SELECT ON TABLE qualification_prerequisite TO int_coordinator;

GRANT SELECT ON TABLE qualification_prerequisite TO int_finance;

GRANT SELECT ON TABLE qualification_prerequisite TO int_hr;

GRANT SELECT ON TABLE qualification_prerequisite TO int_manager;

GRANT SELECT ON TABLE qualification_prerequisite TO int_surveyor;

GRANT SELECT ON TABLE qualification_prerequisite TO int_sysadmin;

GRANT SELECT ON TABLE qualification_prerequisite TO int_training;

GRANT SELECT ON TABLE qualification_prerequisite TO int_viewer;

GRANT SELECT ON TABLE remedial_case TO int_auditor;

GRANT SELECT ON TABLE remedial_case TO int_compliance;

GRANT SELECT ON TABLE remedial_case TO int_coordinator;

GRANT SELECT ON TABLE remedial_case TO int_finance;

GRANT SELECT ON TABLE remedial_case TO int_hr;

GRANT SELECT ON TABLE remedial_case TO int_manager;

GRANT SELECT ON TABLE remedial_case TO int_surveyor;

GRANT SELECT ON TABLE remedial_case TO int_sysadmin;

GRANT SELECT ON TABLE remedial_case TO int_training;

GRANT SELECT ON TABLE remedial_case TO int_viewer;

GRANT SELECT ON TABLE remedial_requirement TO int_auditor;

GRANT SELECT ON TABLE remedial_requirement TO int_compliance;

GRANT SELECT ON TABLE remedial_requirement TO int_coordinator;

GRANT SELECT ON TABLE remedial_requirement TO int_finance;

GRANT SELECT ON TABLE remedial_requirement TO int_hr;

GRANT SELECT ON TABLE remedial_requirement TO int_manager;

GRANT SELECT ON TABLE remedial_requirement TO int_surveyor;

GRANT SELECT ON TABLE remedial_requirement TO int_sysadmin;

GRANT SELECT ON TABLE remedial_requirement TO int_training;

GRANT SELECT ON TABLE remedial_requirement TO int_viewer;

GRANT SELECT ON TABLE staff_competency_profile TO int_auditor;

GRANT SELECT ON TABLE staff_competency_profile TO int_compliance;

GRANT SELECT ON TABLE staff_competency_profile TO int_coordinator;

GRANT SELECT ON TABLE staff_competency_profile TO int_finance;

GRANT SELECT ON TABLE staff_competency_profile TO int_hr;

GRANT SELECT ON TABLE staff_competency_profile TO int_manager;

GRANT SELECT ON TABLE staff_competency_profile TO int_surveyor;

GRANT SELECT ON TABLE staff_competency_profile TO int_sysadmin;

GRANT SELECT ON TABLE staff_competency_profile TO int_training;

GRANT SELECT ON TABLE staff_competency_profile TO int_viewer;

GRANT SELECT ON TABLE staff_course_enrollment TO int_auditor;

GRANT SELECT ON TABLE staff_course_enrollment TO int_compliance;

GRANT SELECT ON TABLE staff_course_enrollment TO int_coordinator;

GRANT SELECT ON TABLE staff_course_enrollment TO int_finance;

GRANT SELECT ON TABLE staff_course_enrollment TO int_hr;

GRANT SELECT ON TABLE staff_course_enrollment TO int_manager;

GRANT SELECT ON TABLE staff_course_enrollment TO int_surveyor;

GRANT SELECT ON TABLE staff_course_enrollment TO int_sysadmin;

GRANT SELECT ON TABLE staff_course_enrollment TO int_training;

GRANT SELECT ON TABLE staff_course_enrollment TO int_viewer;

GRANT SELECT ON TABLE staff_matrix_entry TO int_auditor;

GRANT SELECT ON TABLE staff_matrix_entry TO int_compliance;

GRANT SELECT ON TABLE staff_matrix_entry TO int_coordinator;

GRANT SELECT ON TABLE staff_matrix_entry TO int_finance;

GRANT SELECT ON TABLE staff_matrix_entry TO int_hr;

GRANT SELECT ON TABLE staff_matrix_entry TO int_manager;

GRANT SELECT ON TABLE staff_matrix_entry TO int_surveyor;

GRANT SELECT ON TABLE staff_matrix_entry TO int_sysadmin;

GRANT SELECT ON TABLE staff_matrix_entry TO int_training;

GRANT SELECT ON TABLE staff_matrix_entry TO int_viewer;

GRANT SELECT ON TABLE staff_module_enrollment TO int_auditor;

GRANT SELECT ON TABLE staff_module_enrollment TO int_compliance;

GRANT SELECT ON TABLE staff_module_enrollment TO int_coordinator;

GRANT SELECT ON TABLE staff_module_enrollment TO int_finance;

GRANT SELECT ON TABLE staff_module_enrollment TO int_hr;

GRANT SELECT ON TABLE staff_module_enrollment TO int_manager;

GRANT SELECT ON TABLE staff_module_enrollment TO int_surveyor;

GRANT SELECT ON TABLE staff_module_enrollment TO int_sysadmin;

GRANT SELECT ON TABLE staff_module_enrollment TO int_training;

GRANT SELECT ON TABLE staff_module_enrollment TO int_viewer;

GRANT SELECT ON TABLE staff_qualification TO int_auditor;

GRANT SELECT ON TABLE staff_qualification TO int_compliance;

GRANT SELECT ON TABLE staff_qualification TO int_coordinator;

GRANT SELECT ON TABLE staff_qualification TO int_finance;

GRANT SELECT ON TABLE staff_qualification TO int_hr;

GRANT SELECT ON TABLE staff_qualification TO int_manager;

GRANT SELECT ON TABLE staff_qualification TO int_surveyor;

GRANT SELECT ON TABLE staff_qualification TO int_sysadmin;

GRANT SELECT ON TABLE staff_qualification TO int_training;

GRANT SELECT ON TABLE staff_qualification TO int_viewer;

GRANT SELECT ON TABLE staff_training_record TO int_auditor;

GRANT SELECT ON TABLE staff_training_record TO int_compliance;

GRANT SELECT ON TABLE staff_training_record TO int_coordinator;

GRANT SELECT ON TABLE staff_training_record TO int_finance;

GRANT SELECT ON TABLE staff_training_record TO int_hr;

GRANT SELECT ON TABLE staff_training_record TO int_manager;

GRANT SELECT ON TABLE staff_training_record TO int_surveyor;

GRANT SELECT ON TABLE staff_training_record TO int_sysadmin;

GRANT SELECT ON TABLE staff_training_record TO int_training;

GRANT SELECT ON TABLE staff_training_record TO int_viewer;

GRANT SELECT ON TABLE training_course TO int_auditor;

GRANT SELECT ON TABLE training_course TO int_compliance;

GRANT SELECT ON TABLE training_course TO int_coordinator;

GRANT SELECT ON TABLE training_course TO int_finance;

GRANT SELECT ON TABLE training_course TO int_hr;

GRANT SELECT ON TABLE training_course TO int_manager;

GRANT SELECT ON TABLE training_course TO int_surveyor;

GRANT SELECT ON TABLE training_course TO int_sysadmin;

GRANT SELECT ON TABLE training_course TO int_training;

GRANT SELECT ON TABLE training_course TO int_viewer;

GRANT SELECT ON TABLE training_module TO int_auditor;

GRANT SELECT ON TABLE training_module TO int_compliance;

GRANT SELECT ON TABLE training_module TO int_coordinator;

GRANT SELECT ON TABLE training_module TO int_finance;

GRANT SELECT ON TABLE training_module TO int_hr;

GRANT SELECT ON TABLE training_module TO int_manager;

GRANT SELECT ON TABLE training_module TO int_surveyor;

GRANT SELECT ON TABLE training_module TO int_sysadmin;

GRANT SELECT ON TABLE training_module TO int_training;

GRANT SELECT ON TABLE training_module TO int_viewer;

GRANT SELECT ON TABLE training_module_dependency TO int_auditor;

GRANT SELECT ON TABLE training_module_dependency TO int_compliance;

GRANT SELECT ON TABLE training_module_dependency TO int_coordinator;

GRANT SELECT ON TABLE training_module_dependency TO int_finance;

GRANT SELECT ON TABLE training_module_dependency TO int_hr;

GRANT SELECT ON TABLE training_module_dependency TO int_manager;

GRANT SELECT ON TABLE training_module_dependency TO int_surveyor;

GRANT SELECT ON TABLE training_module_dependency TO int_sysadmin;

GRANT SELECT ON TABLE training_module_dependency TO int_training;

GRANT SELECT ON TABLE training_module_dependency TO int_viewer;

GRANT SELECT ON TABLE training_plan TO int_auditor;

GRANT SELECT ON TABLE training_plan TO int_compliance;

GRANT SELECT ON TABLE training_plan TO int_coordinator;

GRANT SELECT ON TABLE training_plan TO int_finance;

GRANT SELECT ON TABLE training_plan TO int_hr;

GRANT SELECT ON TABLE training_plan TO int_manager;

GRANT SELECT ON TABLE training_plan TO int_surveyor;

GRANT SELECT ON TABLE training_plan TO int_sysadmin;

GRANT SELECT ON TABLE training_plan TO int_training;

GRANT SELECT ON TABLE training_plan TO int_viewer;

GRANT SELECT ON TABLE training_plan_target TO int_auditor;

GRANT SELECT ON TABLE training_plan_target TO int_compliance;

GRANT SELECT ON TABLE training_plan_target TO int_coordinator;

GRANT SELECT ON TABLE training_plan_target TO int_finance;

GRANT SELECT ON TABLE training_plan_target TO int_hr;

GRANT SELECT ON TABLE training_plan_target TO int_manager;

GRANT SELECT ON TABLE training_plan_target TO int_surveyor;

GRANT SELECT ON TABLE training_plan_target TO int_sysadmin;

GRANT SELECT ON TABLE training_plan_target TO int_training;

GRANT SELECT ON TABLE training_plan_target TO int_viewer;

-- survey: survey requests and inspection lifecycle.

create sequence survey.request_no_seq
  as bigint
  start with 1000
  increment by 1;

revoke all on sequence survey.request_no_seq from public;

grant usage on sequence survey.request_no_seq to
  ext_user, int_coordinator, int_manager, int_sysadmin;

create table survey.survey_request (
  id uuid not null default uuidv7(),
  request_no text not null,
  request_kind text not null default 'ship',
  ship_id uuid,
  org_id uuid not null,
  office_unit_id uuid not null,
  status text not null default 'draft',
  survey_types text[] not null default '{}',
  port_name text not null,
  port_country text not null default 'CN',
  port_code text,
  estimated_arrival timestamptz not null default now(),
  estimated_departure timestamptz not null default (now() + interval '3 days'),
  agent_contact jsonb not null default '{}'::jsonb,
  additional_emails text[] not null default '{}',
  scope_description text,
  triage_notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint survey_request_pk primary key (id),
  constraint survey_request_request_no_uk unique (request_no),
  constraint survey_request_ship_fk foreign key (ship_id) references fleet.ship (id),
  constraint survey_request_org_fk foreign key (org_id) references party.organization (id),
  constraint survey_request_office_fk foreign key (office_unit_id) references core.org_unit (id),
  constraint survey_request_status_ck check (status in ('draft', 'submitted', 'accepted', 'clarification_requested', 'rejected', 'cancelled')),
  constraint survey_request_kind_ck check (request_kind in ('ship', 'doc')),
  constraint survey_request_target_ck check (
    (request_kind = 'ship' and ship_id is not null)
    or (request_kind = 'doc' and ship_id is null)
  ),
  constraint survey_request_dates_ck check (estimated_departure >= estimated_arrival),
  constraint survey_request_additional_emails_ck check (cardinality(additional_emails) <= 20)
);
create index survey_request_ship_ix on survey.survey_request (ship_id);
create index survey_request_org_ix on survey.survey_request (org_id);
create index survey_request_office_ix on survey.survey_request (office_unit_id);
create index survey_request_status_ix on survey.survey_request (status);

create trigger survey_request_stamp
  before insert or update on survey.survey_request
  for each row execute function private.stamp();

create trigger survey_request_office_check
  before insert or update of office_unit_id on survey.survey_request
  for each row execute function private.survey_request_office_check();

create trigger survey_request_audit_capture
  after insert or update or delete on survey.survey_request
  for each row execute function private.audit_capture();

alter table survey.survey_request enable row level security;

create policy survey_request_staff_read on survey.survey_request
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (office_unit_id = any (private.my_handling_offices()));

create policy survey_request_ext_read on survey.survey_request
  for select to ext_user
  using (
    (ship_id is not null and private.ext_can_read_ship(ship_id))
    or (ship_id is null and org_id = any ((select private.my_org_ids())::uuid[]))
  );

grant select on survey.survey_request to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- Survey request scope bundling (adapted from iclass survey_request_cart)
-- ---------------------------------------------------------------------------

create table survey.survey_request_item (
  id uuid not null default uuidv7(),
  survey_request_id uuid not null,
  survey_audit_id uuid,
  finding_comment_id uuid,
  survey_catalog_id integer,
  ship_breakdown_survey_item_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint survey_request_item_pk primary key (id),
  constraint survey_request_item_req_fk foreign key (survey_request_id) references survey.survey_request (id) on delete cascade,
  constraint survey_request_item_sa_fk foreign key (survey_audit_id) references fleet.survey_audit (id) on delete restrict,
  constraint survey_request_item_fc_fk foreign key (finding_comment_id) references fleet.finding_comment (id) on delete restrict,
  constraint survey_request_item_catalog_fk foreign key (survey_catalog_id) references core.survey_audit_catalog (id) on delete restrict,
  constraint survey_request_item_sbsi_fk foreign key (ship_breakdown_survey_item_id) references fleet.ship_breakdown_survey_item (id) on delete restrict,
  constraint survey_request_item_target_ck check (num_nonnulls(survey_audit_id, finding_comment_id, survey_catalog_id, ship_breakdown_survey_item_id) = 1)
);
create index survey_request_item_req_ix on survey.survey_request_item (survey_request_id);
create index survey_request_item_sa_ix on survey.survey_request_item (survey_audit_id);
create index survey_request_item_fc_ix on survey.survey_request_item (finding_comment_id);
create index survey_request_item_cat_ix on survey.survey_request_item (survey_catalog_id);
create unique index survey_request_item_req_sa_uk
  on survey.survey_request_item (survey_request_id, survey_audit_id)
  where (survey_audit_id is not null);
create unique index survey_request_item_req_fc_uk
  on survey.survey_request_item (survey_request_id, finding_comment_id)
  where (finding_comment_id is not null);
create unique index survey_request_item_req_cat_uk
  on survey.survey_request_item (survey_request_id, survey_catalog_id)
  where (survey_catalog_id is not null);
create index survey_request_item_sbsi_ix on survey.survey_request_item (ship_breakdown_survey_item_id);
create unique index survey_request_item_req_sbsi_uk
  on survey.survey_request_item (survey_request_id, ship_breakdown_survey_item_id)
  where (ship_breakdown_survey_item_id is not null);

-- ---------------------------------------------------------------------------
-- Unified job execution, checklists, certificate lines, and comment lines
-- ---------------------------------------------------------------------------

create table survey.job (
  id uuid not null default uuidv7(),
  job_type text not null default 'survey',
  report_workflow_type_code varchar(30),
  parent_job_id uuid,
  survey_request_id uuid,
  ship_id uuid,
  org_id uuid,
  office_unit_id uuid not null,
  handling_unit_id uuid,
  lead_user_id uuid,
  reviewer_user_id uuid,
  job_status core.task_status_enum not null default 'draft',
  review_status text,
  reviewed_by uuid,
  reviewed_at timestamptz,
  review_notes text,
  staged_payload jsonb,
  description varchar(200),
  location varchar(100),
  commenced_date date,
  completed_date date,
  fee decimal(9, 2),
  comments text,
  additional text,
  report_document_id uuid,
  draft_document_id uuid,
  initialized boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint job_pk primary key (id),
  constraint job_type_ck check (job_type in ('survey', 'audit', 'mc_testing', 'newbuilding', 'pac', 'manual_support')),
  constraint job_review_status_ck check (review_status is null or review_status in ('pending', 'approved', 'revision_requested')),
  constraint job_target_ck check (ship_id is not null or org_id is not null),
  constraint job_no_self_parent_ck check (parent_job_id is null or parent_job_id <> id),
  constraint job_sod_ck check (lead_user_id is null or reviewer_user_id is null or lead_user_id <> reviewer_user_id),
  constraint job_dates_ck check (commenced_date is null or completed_date is null or completed_date >= commenced_date),
  constraint job_parent_fk foreign key (parent_job_id) references survey.job (id) on delete restrict,
  constraint job_workflow_type_fk foreign key (report_workflow_type_code) references core.report_workflow_type (code) on delete restrict,
  constraint job_request_fk foreign key (survey_request_id) references survey.survey_request (id) on delete set null,
  constraint job_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint job_org_fk foreign key (org_id) references party.organization (id) on delete restrict,
  constraint job_office_fk foreign key (office_unit_id) references core.org_unit (id),
  constraint job_handling_unit_fk foreign key (handling_unit_id) references core.org_unit (id),
  constraint job_lead_fk foreign key (lead_user_id) references iam.app_user (id),
  constraint job_reviewer_fk foreign key (reviewer_user_id) references iam.app_user (id),
  constraint job_reviewed_by_fk foreign key (reviewed_by) references iam.app_user (id),
  constraint job_report_doc_fk foreign key (report_document_id) references core.document (id) on delete set null,
  constraint job_draft_doc_fk foreign key (draft_document_id) references core.document (id) on delete set null
);
create index job_parent_ix on survey.job (parent_job_id);
create index job_request_ix on survey.job (survey_request_id);
create index job_ship_ix on survey.job (ship_id);
create index job_org_ix on survey.job (org_id);
create index job_office_ix on survey.job (office_unit_id);
create index job_handling_unit_ix on survey.job (handling_unit_id);
create index job_status_ix on survey.job (job_status);
create index job_workflow_type_ix on survey.job (report_workflow_type_code);

create table survey.job_participant (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  user_id uuid not null,
  is_monitor boolean not null default false,
  is_trainee boolean not null default false,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint job_participant_pk primary key (id),
  constraint job_participant_uk unique (job_id, user_id),
  constraint job_participant_job_fk foreign key (job_id) references survey.job (id) on delete cascade,
  constraint job_participant_user_fk foreign key (user_id) references iam.app_user (id) on delete cascade
);
create index job_participant_job_ix on survey.job_participant (job_id);
create index job_participant_user_ix on survey.job_participant (user_id);

create table survey.certificate_line (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  certificate_no bigint not null default private.next_certificate_no(),
  ref_certificate_id uuid,
  action_code varchar(3) not null,
  certificate_template_code varchar(32),
  cert_code varchar(10) not null,
  validity_type varchar(2) not null,
  category varchar(3) not null,
  internal_category varchar(3) not null,
  issued_by_user_id uuid,
  issued_onboard_at timestamptz,
  onboard_locked_at timestamptz,
  line_status text not null default 'active',
  supersedes_line_id uuid,
  superseded_reason text,
  description varchar(120),
  issue_date date,
  expiry_date date,
  extended_date date,
  endorsement_kind text,
  anniversary_index smallint,
  survey_audit_id uuid,
  mlc_declaration_date date,
  mlc_declaration_place varchar(50),
  doc_administration varchar(3),
  version integer not null default 1,
  draft_document_id uuid,
  cert_document_id uuid,
  document_outcome_code text,
  delegation_evaluation_id uuid,
  issuing_society_code varchar(20),
  flag_code_at_issuance varchar(3),
  posted_report_id uuid,
  utn text,
  place_of_issue varchar(100),
  form_data jsonb not null default '{}'::jsonb,
  data_snapshot jsonb,
  pdf_sha256 text,
  signed_at timestamptz,
  signer_subject text,
  signature_level text,
  issued_pdf_storage_key text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint certificate_line_pk primary key (id),
  constraint certificate_line_version_ck check (version >= 1),
  constraint certificate_line_status_ck check (line_status in ('active', 'superseded', 'withdrawn')),
  constraint certificate_line_supersedes_fk foreign key (supersedes_line_id) references survey.certificate_line (id) on delete set null,
  constraint certificate_line_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint certificate_line_ref_cert_fk foreign key (ref_certificate_id) references fleet.certificate (id) on delete set null,
  constraint certificate_line_action_fk foreign key (action_code) references core.certificate_action (code),
  constraint certificate_line_template_fk foreign key (certificate_template_code) references core.certificate_template (code) on delete set null,
  constraint certificate_line_cert_code_fk foreign key (cert_code) references core.certificate_type (code),
  constraint certificate_line_validity_fk foreign key (validity_type) references core.certificate_validity_type (code),
  constraint certificate_line_category_fk foreign key (category) references core.certificate_category (code),
  constraint certificate_line_int_cat_fk foreign key (internal_category) references core.certificate_internal_category (code),
  constraint certificate_line_issued_by_fk foreign key (issued_by_user_id) references iam.app_user (id),
  constraint certificate_line_draft_doc_fk foreign key (draft_document_id) references core.document (id) on delete set null,
  constraint certificate_line_cert_doc_fk foreign key (cert_document_id) references core.document (id) on delete set null,
  constraint certificate_line_doc_admin_fk foreign key (doc_administration) references core.flag (code),
  constraint certificate_line_doc_outcome_fk foreign key (document_outcome_code) references core.certificate_document_outcome (code),
  constraint certificate_line_delegation_eval_fk foreign key (delegation_evaluation_id) references fleet.flag_authorization_evaluation (id) on delete set null,
  constraint certificate_line_issuing_society_fk foreign key (issuing_society_code) references core.classification_society (code),
  constraint certificate_line_flag_at_issuance_fk foreign key (flag_code_at_issuance) references core.flag (code),
  constraint certificate_line_sa_fk foreign key (survey_audit_id) references fleet.survey_audit (id) on delete set null,
  constraint certificate_line_endorsement_kind_ck check (
    endorsement_kind is null
    or endorsement_kind in ('annual', 'intermediate', 'periodical', 'bottom', 'extension', 'statement')
  ),
  constraint certificate_line_anniv_ck check (
    anniversary_index is null or anniversary_index between 1 and 4
  )
);
create index certificate_line_job_ix on survey.certificate_line (job_id);
create index certificate_line_ref_cert_ix on survey.certificate_line (ref_certificate_id);
create index certificate_line_doc_admin_ix on survey.certificate_line (doc_administration);

create table survey.survey_line (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  survey_audit_id uuid,
  survey_catalog_id integer,
  description varchar(120),
  due_date date,
  postponement_date date,
  execution_status core.survey_execution_status_enum,
  window_from date,
  window_to date,
  completed_date date,
  initialized boolean not null default false,
  credit_periodical boolean not null default true,
  is_advance_survey boolean not null default false,
  advance_mode text,
  amended_anniversary_date date,
  advance_reason varchar(255),
  dispensation_i_14_g boolean not null default false,
  onboard_locked_at timestamptz,
  posted_report_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint survey_line_pk primary key (id),
  constraint survey_line_job_id_id_uk unique (job_id, id),
  constraint survey_line_range_ck check (window_from is null or window_to is null or window_to >= window_from),
  constraint survey_line_advance_mode_ck check (advance_mode is null or advance_mode in ('keep_expiry_add_surveys', 'amend_expiry')),
  constraint survey_line_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint survey_line_sa_fk foreign key (survey_audit_id) references fleet.survey_audit (id) on delete set null,
  constraint survey_line_catalog_fk foreign key (survey_catalog_id) references core.survey_audit_catalog (id) on delete set null
);
create index survey_line_job_ix on survey.survey_line (job_id);
create index survey_line_sa_ix on survey.survey_line (survey_audit_id);
create index survey_line_catalog_ix on survey.survey_line (survey_catalog_id);

-- ADR-0040: Instantiated checklist header per survey line (tracks template version & ship applicability snapshot).
create table survey.job_checklist (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  survey_line_id uuid not null,
  template_version_id uuid,
  template_code varchar(10),
  template_version_number integer,
  target_flag_code varchar(3),
  applicability_snapshot jsonb not null default '{}'::jsonb,
  generated_by uuid,
  generated_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint job_checklist_pk primary key (id),
  constraint job_checklist_line_uk unique (job_id, survey_line_id),
  constraint job_checklist_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint job_checklist_line_fk foreign key (job_id, survey_line_id) references survey.survey_line (job_id, id) on delete cascade,
  constraint job_checklist_tpl_ver_fk foreign key (template_version_id) references core.checklist_template_version (id) on delete restrict,
  constraint job_checklist_target_flag_fk foreign key (target_flag_code) references core.flag (code),
  constraint job_checklist_generated_by_fk foreign key (generated_by) references iam.app_user (id),
  constraint job_checklist_updated_by_fk foreign key (updated_by) references iam.app_user (id)
);
create index job_checklist_job_ix on survey.job_checklist (job_id);
create index job_checklist_tpl_ver_ix on survey.job_checklist (template_version_id);

create table survey.checklist_entry (
  id bigint generated always as identity primary key,
  job_id uuid not null,
  survey_line_id uuid not null,
  job_checklist_id uuid,
  survey_audit_id uuid,
  item_id integer,
  ship_breakdown_node_id uuid,
  is_ad_hoc boolean not null default false,
  section_code varchar(50),
  section_number varchar(20),
  section_title text,
  item_code varchar(100),
  item_content text,
  reg_reference text,
  is_mandatory boolean not null default true,
  completion_stage varchar(20) not null default 'after_approval',
  sort_order integer not null default 0,
  is_applicable boolean not null default true,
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
  scope_origin varchar(20) not null default 'primary',
  metadata jsonb not null default '{}'::jsonb,
  recorded_by uuid,
  recorded_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint checklist_entry_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint checklist_entry_line_fk foreign key (job_id, survey_line_id) references survey.survey_line (job_id, id) on delete cascade,
  constraint checklist_entry_jc_fk foreign key (job_checklist_id) references survey.job_checklist (id) on delete restrict,
  constraint checklist_entry_sa_fk foreign key (survey_audit_id) references fleet.survey_audit (id) on delete set null,
  constraint checklist_entry_item_fk foreign key (item_id) references core.checklist_item (id) on delete set null,
  constraint checklist_entry_node_fk foreign key (ship_breakdown_node_id) references fleet.ship_breakdown_node (id) on delete restrict,
  constraint checklist_entry_result_fk foreign key (result) references core.checklist_result (code),
  constraint checklist_entry_recorded_by_fk foreign key (recorded_by) references iam.app_user (id),
  constraint checklist_entry_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint checklist_entry_completed_by_fk foreign key (completed_by) references iam.app_user (id),
  constraint checklist_entry_carried_job_fk foreign key (carried_from_job_id) references survey.job (id) on delete set null,
  constraint checklist_entry_completion_stage_ck check (completion_stage in ('before_approval', 'after_approval')),
  constraint checklist_entry_scope_origin_ck check (scope_origin in ('primary', 'inherited')),
  constraint checklist_entry_result_outcome_ck check (
    result_outcome is null or result_outcome in ('satisfactory', 'deficient', 'not_applicable', 'not_examined')
  ),
  constraint checklist_entry_ad_hoc_ck check (
    (is_ad_hoc is false)
    or (is_ad_hoc is true and item_id is null and nullif(btrim(coalesce(item_content, '')), '') is not null)
  )
);
create index checklist_entry_job_ix on survey.checklist_entry (job_id);
create index checklist_entry_line_ix on survey.checklist_entry (survey_line_id);
create index checklist_entry_jc_ix on survey.checklist_entry (job_checklist_id);
create index checklist_entry_node_ix on survey.checklist_entry (ship_breakdown_node_id);
create index checklist_entry_finding_ix on survey.checklist_entry (finding_line_id);
create index checklist_entry_carried_job_ix on survey.checklist_entry (carried_from_job_id) where carried_from_job_id is not null;
create unique index checklist_entry_line_item_node_uk
  on survey.checklist_entry (
    survey_line_id,
    item_id,
    coalesce(ship_breakdown_node_id, '00000000-0000-0000-0000-000000000000'::uuid)
  )
  where item_id is not null;

create table survey.checklist_entry_particular (
  id bigint generated always as identity primary key,
  checklist_entry_id bigint not null,
  source_particular_id integer,
  ship_breakdown_node_id uuid,
  attr_key varchar(100) not null,
  attr_title varchar(300) not null,
  data_type core.data_type_enum not null default 'text',
  unit varchar(50),
  selection_options jsonb,
  min_value numeric,
  max_value numeric,
  is_required boolean not null default false,
  sort_order integer not null default 0,
  attr_result text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint checklist_entry_particular_entry_fk foreign key (checklist_entry_id) references survey.checklist_entry (id) on delete cascade,
  constraint checklist_entry_particular_src_fk foreign key (source_particular_id) references core.checklist_item_particular (id) on delete set null,
  constraint checklist_entry_particular_node_fk foreign key (ship_breakdown_node_id) references fleet.ship_breakdown_node (id) on delete restrict,
  constraint checklist_entry_particular_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint checklist_entry_particular_uk unique nulls not distinct (checklist_entry_id, attr_key, ship_breakdown_node_id)
);
create index checklist_entry_particular_entry_ix on survey.checklist_entry_particular (checklist_entry_id);
create index checklist_entry_particular_node_ix on survey.checklist_entry_particular (ship_breakdown_node_id);

-- ADR-0040 Phase 3: Multi-attachment evidence linking checklist entries to clean survey_job documents.
create table survey.checklist_entry_evidence (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  checklist_entry_id bigint not null,
  document_id uuid not null,
  caption text,
  sort_order integer not null default 0,
  uploaded_by uuid not null,
  uploaded_at timestamptz not null default now(),
  constraint checklist_entry_evidence_pk primary key (id),
  constraint checklist_entry_evidence_entry_doc_uk unique (checklist_entry_id, document_id),
  constraint checklist_entry_evidence_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint checklist_entry_evidence_entry_fk foreign key (checklist_entry_id) references survey.checklist_entry (id) on delete restrict,
  constraint checklist_entry_evidence_doc_fk foreign key (document_id) references core.document (id) on delete restrict,
  constraint checklist_entry_evidence_user_fk foreign key (uploaded_by) references iam.app_user (id)
);
create index checklist_entry_evidence_job_ix on survey.checklist_entry_evidence (job_id);
create index checklist_entry_evidence_entry_ix on survey.checklist_entry_evidence (checklist_entry_id);
create index checklist_entry_evidence_doc_ix on survey.checklist_entry_evidence (document_id);

create table survey.finding_line (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  finding_comment_id uuid,
  finding_type varchar(2),
  is_private boolean not null default false,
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
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint finding_line_pk primary key (id),
  constraint finding_line_job_id_id_uk unique (job_id, id),
  constraint finding_line_severity_ck check (
    severity is null or severity in (
      'detainable', 'major_non_conformity', 'action_required_prior_to_departure',
      'rectify_within_14_days', 'rectify_within_30_days', 'next_scheduled_survey'
    )
  ),
  constraint finding_line_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint finding_line_fc_fk foreign key (finding_comment_id) references fleet.finding_comment (id) on delete set null,
  constraint finding_line_type_fk foreign key (finding_type) references core.finding_type (code),
  constraint finding_line_status_fk foreign key (status) references core.finding_status (code),
  constraint finding_line_raised_by_fk foreign key (raised_by) references iam.app_user (id),
  constraint finding_line_closed_by_fk foreign key (closed_by) references iam.app_user (id),
  constraint finding_line_flag_doc_fk foreign key (flag_concurrence_doc_id) references core.document (id) on delete set null,
  constraint finding_line_breakdown_node_fk foreign key (ship_breakdown_node_id) references fleet.ship_breakdown_node (id) on delete restrict
);

-- ADR-0039: Revisioned survey job report aggregate & immutable event log.
create table survey.job_report (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  revision_no integer not null,
  workflow_type_code varchar(30) not null,
  status text not null default 'draft',
  supersedes_report_id uuid,
  amendment_reason_code varchar(30),
  amendment_reason_text text,
  prepared_by uuid not null,
  onboard_approved_by uuid,
  onboard_approved_at timestamptz,
  onboard_content_hash text,
  onboard_snapshot jsonb,
  submitted_at timestamptz,
  countersign_required boolean not null default false,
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
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint job_report_pk primary key (id),
  constraint job_report_job_rev_uk unique (job_id, revision_no),
  constraint job_report_rev_ck check (revision_no >= 1),
  constraint job_report_status_ck check (status in (
    'draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved', 'released', 'superseded'
  )),
  constraint job_report_amend_ck check (
    revision_no = 1 or (supersedes_report_id is not null and amendment_reason_code is not null)
  ),
  constraint job_report_released_ck check (
    (status in ('released', 'superseded')) = (released_at is not null)
  ),
  constraint job_report_sod_review_ck check (reviewed_by is null or reviewed_by <> prepared_by),
  constraint job_report_sod_release_ck check (released_by is null or released_by <> prepared_by),
  constraint job_report_sod_countersign_ck check (countersigned_by is null or countersigned_by <> prepared_by),
  constraint job_report_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint job_report_wf_fk foreign key (workflow_type_code) references core.report_workflow_type (code) on delete restrict,
  constraint job_report_supersedes_fk foreign key (supersedes_report_id) references survey.job_report (id) on delete restrict,
  constraint job_report_amend_reason_fk foreign key (amendment_reason_code) references core.report_amendment_reason (code) on delete restrict,
  constraint job_report_prepared_by_fk foreign key (prepared_by) references iam.app_user (id),
  constraint job_report_onboard_approved_by_fk foreign key (onboard_approved_by) references iam.app_user (id),
  constraint job_report_countersigned_by_fk foreign key (countersigned_by) references iam.app_user (id),
  constraint job_report_reviewed_by_fk foreign key (reviewed_by) references iam.app_user (id),
  constraint job_report_released_by_fk foreign key (released_by) references iam.app_user (id),
  constraint job_report_doc_fk foreign key (report_document_id) references core.document (id) on delete restrict,
  constraint job_report_draft_doc_fk foreign key (draft_document_id) references core.document (id) on delete set null
);
create unique index job_report_open_uk on survey.job_report (job_id)
  where (status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved'));
create unique index job_report_released_uk on survey.job_report (job_id)
  where (status = 'released');
create index job_report_job_ix on survey.job_report (job_id);
create index job_report_status_ix on survey.job_report (status);
create index job_report_wf_ix on survey.job_report (workflow_type_code);
create index job_report_supersedes_ix on survey.job_report (supersedes_report_id);
create index job_report_amend_reason_ix on survey.job_report (amendment_reason_code);
create index job_report_prepared_by_ix on survey.job_report (prepared_by);
create index job_report_onboard_approved_by_ix on survey.job_report (onboard_approved_by);
create index job_report_countersigned_by_ix on survey.job_report (countersigned_by);
create index job_report_reviewed_by_ix on survey.job_report (reviewed_by);
create index job_report_released_by_ix on survey.job_report (released_by);
create index job_report_doc_ix on survey.job_report (report_document_id);
create index job_report_draft_doc_ix on survey.job_report (draft_document_id);

alter table survey.certificate_line
  add constraint certificate_line_posted_report_fk foreign key (posted_report_id) references survey.job_report (id) on delete restrict;
create index certificate_line_posted_report_ix on survey.certificate_line (posted_report_id);

alter table survey.survey_line
  add constraint survey_line_posted_report_fk foreign key (posted_report_id) references survey.job_report (id) on delete restrict;
create index survey_line_posted_report_ix on survey.survey_line (posted_report_id);

alter table survey.finding_line
  add constraint finding_line_posted_report_fk foreign key (posted_report_id) references survey.job_report (id) on delete restrict;
create index finding_line_posted_report_ix on survey.finding_line (posted_report_id);

create table survey.job_report_event (
  id uuid not null default uuidv7(),
  job_report_id uuid not null,
  event_type text not null,
  from_status text,
  to_status text not null,
  reason text,
  notes text,
  actor_id uuid not null,
  occurred_at timestamptz not null default now(),
  constraint job_report_event_pk primary key (id),
  constraint job_report_event_type_ck check (event_type in (
    'created', 'onboard_approved', 'statement_acknowledged', 'statement_revised',
    'certificate_superseded', 'submitted', 'countersigned',
    'countersign_returned', 'review_approved', 'revision_requested', 'rejected', 'released',
    'amendment_opened', 'superseded'
  )),
  constraint job_report_event_report_fk foreign key (job_report_id) references survey.job_report (id) on delete restrict,
  constraint job_report_event_actor_fk foreign key (actor_id) references iam.app_user (id)
);
create index job_report_event_report_ix on survey.job_report_event (job_report_id, occurred_at);
create index job_report_event_actor_ix on survey.job_report_event (actor_id);

-- ADR-0044: First-class Onboard Survey Statement issued at Stage 1 Onboard Approval
-- (and revised if an onboard-locked certificate is withdrawn & replaced before HO release).
create table survey.survey_statement (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  job_report_id uuid not null,
  statement_no varchar(40) not null,
  sequence_no integer not null,
  statement_kind text not null default 'final_onboard',
  status text not null default 'issued',
  class_status text not null default 'maintained',
  issued_place text,
  issued_at timestamptz not null default now(),
  issued_by uuid not null,
  reason text not null,
  remarks text,
  master_name text,
  master_rank text,
  master_acknowledged_at timestamptz,
  master_acknowledged_by uuid,
  signed_document_id uuid,
  supersedes_statement_id uuid,
  superseded_at timestamptz,
  superseded_reason text,
  content_hash text not null,
  content_snapshot jsonb not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint survey_statement_pk primary key (id),
  constraint survey_statement_no_uk unique (statement_no),
  constraint survey_statement_job_seq_uk unique (job_id, sequence_no),
  constraint survey_statement_seq_ck check (sequence_no >= 1),
  constraint survey_statement_kind_ck check (statement_kind in ('final_onboard', 'revised')),
  constraint survey_statement_status_ck check (status in ('issued', 'acknowledged', 'superseded')),
  constraint survey_statement_class_status_ck check (class_status in (
    'maintained', 'maintained_with_conditions', 'suspended', 'withdrawn', 'not_applicable'
  )),
  constraint survey_statement_superseded_ck check (
    (status = 'superseded') = (superseded_at is not null)
  ),
  constraint survey_statement_ack_ck check (
    (status = 'acknowledged') <= (master_acknowledged_at is not null)
  ),
  constraint survey_statement_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint survey_statement_report_fk foreign key (job_report_id) references survey.job_report (id) on delete restrict,
  constraint survey_statement_issued_by_fk foreign key (issued_by) references iam.app_user (id),
  constraint survey_statement_ack_by_fk foreign key (master_acknowledged_by) references iam.app_user (id),
  constraint survey_statement_signed_doc_fk foreign key (signed_document_id) references core.document (id) on delete set null,
  constraint survey_statement_supersedes_fk foreign key (supersedes_statement_id) references survey.survey_statement (id) on delete restrict
);
create unique index survey_statement_active_uk on survey.survey_statement (job_report_id)
  where (status in ('issued', 'acknowledged'));
create index survey_statement_job_ix on survey.survey_statement (job_id, sequence_no desc);
create index survey_statement_report_ix on survey.survey_statement (job_report_id, sequence_no desc);
create index survey_statement_issued_by_ix on survey.survey_statement (issued_by);
create index survey_statement_ack_by_ix on survey.survey_statement (master_acknowledged_by);
create index survey_statement_signed_doc_ix on survey.survey_statement (signed_document_id);
create index survey_statement_supersedes_ix on survey.survey_statement (supersedes_statement_id);

-- Append-only technical review round log (ADR-0029 §3.5, ADR-0039)
create table survey.job_review (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  job_report_id uuid,
  round_no integer not null,
  reviewer_user_id uuid not null,
  decision text not null,
  reason text not null,
  notes text,
  reviewed_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint job_review_pk primary key (id),
  constraint job_review_round_uk unique (job_id, round_no),
  constraint job_review_round_ck check (round_no >= 1),
  constraint job_review_decision_ck check (decision in ('approve', 'request_revision', 'reject')),
  constraint job_review_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint job_review_report_fk foreign key (job_report_id) references survey.job_report (id) on delete restrict,
  constraint job_review_reviewer_fk foreign key (reviewer_user_id) references iam.app_user (id)
);
create index job_review_job_ix on survey.job_review (job_id);
create index job_review_report_ix on survey.job_review (job_report_id);
create index job_review_reviewer_ix on survey.job_review (reviewer_user_id);

-- Physical and remote attendance log for field streams (ADR-0029 §4.1)
create table survey.attendance_record (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  user_id uuid not null,
  attended_from timestamptz not null,
  attended_to timestamptz not null,
  attended_local_date date,
  attendance_mode text not null,
  port_code text,
  location_detail text,
  boarding_evidence_doc_id uuid,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint attendance_record_pk primary key (id),
  constraint attendance_record_dates_ck check (attended_to >= attended_from),
  constraint attendance_record_mode_ck check (
    attendance_mode in ('onboard_afloat', 'drydock', 'in_water', 'yard_site', 'factory', 'remote')
  ),
  constraint attendance_record_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint attendance_record_user_fk foreign key (user_id) references iam.app_user (id),
  constraint attendance_record_doc_fk foreign key (boarding_evidence_doc_id) references core.document (id) on delete set null
);
create index attendance_record_job_ix on survey.attendance_record (job_id);
create index attendance_record_user_ix on survey.attendance_record (user_id);

-- Decoupled fee / milestone billing ledger (ADR-0029 §4.3)
create table survey.billing_milestone (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  fee_type text not null,
  description text,
  amount numeric(12, 2) not null,
  currency char(3) not null default 'USD',
  billed_status text not null default 'unbilled',
  invoiced_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint billing_milestone_pk primary key (id),
  constraint billing_milestone_amount_ck check (amount >= 0),
  constraint billing_milestone_fee_type_ck check (
    fee_type in (
      'intake_fee', 'attendance_hourly', 'statutory_certificate_fee',
      'plan_appraisal_fee', 'manual_support_fee', 'travel_disbursement'
    )
  ),
  constraint billing_milestone_status_ck check (billed_status in ('unbilled', 'invoiced', 'paid', 'waived')),
  constraint billing_milestone_job_fk foreign key (job_id) references survey.job (id) on delete restrict
);
create index billing_milestone_job_ix on survey.billing_milestone (job_id);
create index finding_line_job_ix on survey.finding_line (job_id);
create index finding_line_fc_ix on survey.finding_line (finding_comment_id);

alter table survey.checklist_entry
  add constraint checklist_entry_finding_fk
  foreign key (job_id, finding_line_id) references survey.finding_line (job_id, id) on delete set null (finding_line_id);
create index finding_line_breakdown_node_ix on survey.finding_line (ship_breakdown_node_id);

create trigger survey_request_item_stamp
  before insert or update on survey.survey_request_item
  for each row execute function private.stamp();

create trigger survey_request_item_audit_capture
  after insert or update or delete on survey.survey_request_item
  for each row execute function private.audit_capture();

create trigger job_stamp
  before insert or update on survey.job
  for each row execute function private.stamp();

create trigger job_reviewer_sod_check
  before insert or update of reviewer_user_id on survey.job
  for each row execute function private.job_reviewer_sod_check();

create trigger job_audit_capture
  after insert or update or delete on survey.job
  for each row execute function private.audit_capture();

create trigger job_participant_stamp
  before insert or update on survey.job_participant
  for each row execute function private.stamp();

create trigger job_participant_sod_check
  before insert or update of user_id on survey.job_participant
  for each row execute function private.job_participant_sod_check();

create trigger job_participant_audit_capture
  after insert or update or delete on survey.job_participant
  for each row execute function private.audit_capture();

create trigger certificate_line_stamp
  before insert or update on survey.certificate_line
  for each row execute function private.stamp();

create trigger certificate_line_issuance_immutability
  before update on survey.certificate_line
  for each row execute function private.guard_certificate_issuance_immutability();

create trigger certificate_line_audit_capture
  after insert or update or delete on survey.certificate_line
  for each row execute function private.audit_capture();

create trigger survey_line_stamp
  before insert or update on survey.survey_line
  for each row execute function private.stamp();

create trigger survey_line_audit_capture
  after insert or update or delete on survey.survey_line
  for each row execute function private.audit_capture();

create trigger checklist_entry_audit_capture
  after insert or update or delete on survey.checklist_entry
  for each row execute function private.audit_capture();

create trigger job_checklist_audit_capture
  after insert or update or delete on survey.job_checklist
  for each row execute function private.audit_capture();

create trigger checklist_entry_particular_audit_capture
  after insert or update or delete on survey.checklist_entry_particular
  for each row execute function private.audit_capture();

create trigger checklist_entry_evidence_audit_capture
  after insert or update or delete on survey.checklist_entry_evidence
  for each row execute function private.audit_capture();

create trigger finding_line_stamp
  before insert or update on survey.finding_line
  for each row execute function private.stamp();

create trigger finding_line_audit_capture
  after insert or update or delete on survey.finding_line
  for each row execute function private.audit_capture();

alter table survey.survey_request_item enable row level security;
alter table survey.job enable row level security;
alter table survey.job_participant enable row level security;
alter table survey.certificate_line enable row level security;
alter table survey.survey_line enable row level security;
alter table survey.checklist_entry enable row level security;
alter table survey.job_checklist enable row level security;
alter table survey.checklist_entry_particular enable row level security;
alter table survey.checklist_entry_evidence enable row level security;
create trigger job_report_stamp
  before insert or update on survey.job_report
  for each row execute function private.stamp();

create trigger job_report_audit_capture
  after insert or update or delete on survey.job_report
  for each row execute function private.audit_capture();

create trigger job_report_event_append_only
  before update or delete on survey.job_report_event
  for each row execute function private.job_report_event_append_only();

create trigger survey_statement_stamp
  before insert or update on survey.survey_statement
  for each row execute function private.stamp();

create trigger survey_statement_audit_capture
  after insert or update or delete on survey.survey_statement
  for each row execute function private.audit_capture();

create trigger job_review_stamp
  before insert or update on survey.job_review
  for each row execute function private.stamp();

create trigger job_review_append_only
  before update or delete on survey.job_review
  for each row execute function private.job_review_append_only();

create trigger job_review_audit_capture
  after insert or update or delete on survey.job_review
  for each row execute function private.audit_capture();

create trigger attendance_record_stamp
  before insert or update on survey.attendance_record
  for each row execute function private.stamp();

create trigger attendance_record_audit_capture
  after insert or update or delete on survey.attendance_record
  for each row execute function private.audit_capture();

create trigger billing_milestone_stamp
  before insert or update on survey.billing_milestone
  for each row execute function private.stamp();

create trigger billing_milestone_audit_capture
  after insert or update or delete on survey.billing_milestone
  for each row execute function private.audit_capture();

alter table survey.finding_line enable row level security;
alter table survey.job_report enable row level security;
alter table survey.job_report_event enable row level security;
alter table survey.survey_statement enable row level security;
alter table survey.job_review enable row level security;
alter table survey.attendance_record enable row level security;
alter table survey.billing_milestone enable row level security;

create policy survey_request_item_staff_read on survey.survey_request_item
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (exists (
    select 1 from survey.survey_request sr
    where sr.id = survey.survey_request_item.survey_request_id
      and sr.office_unit_id = any (private.my_handling_offices())
  ));

create policy survey_request_item_ext_read on survey.survey_request_item
  for select to ext_user
  using (exists (
    select 1 from survey.survey_request sr
    where sr.id = survey.survey_request_item.survey_request_id
      and (
        (sr.ship_id is not null and private.ext_can_read_ship(sr.ship_id))
        or (sr.ship_id is null and sr.org_id = any ((select private.my_org_ids())::uuid[]))
      )
  ));

create policy job_staff_read on survey.job
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (
    office_unit_id = any (private.my_handling_offices())
    or (handling_unit_id is not null and handling_unit_id = any (private.my_handling_offices()))
    or (job_type = 'pac' and handling_unit_id is not null and handling_unit_id = any (private.my_units()))
  );

create policy job_ext_read on survey.job
  for select to ext_user
  using (
    (ship_id is not null and private.ext_can_read_ship(ship_id))
    or (ship_id is null and org_id = any (private.my_org_ids()))
  );

create policy job_participant_staff_read on survey.job_participant
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy certificate_line_staff_read on survey.certificate_line
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy survey_line_staff_read on survey.survey_line
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy job_checklist_staff_read on survey.job_checklist
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy checklist_entry_staff_read on survey.checklist_entry
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy checklist_entry_evidence_staff_read on survey.checklist_entry_evidence
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy checklist_entry_particular_staff_read on survey.checklist_entry_particular
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (exists (
    select 1
    from survey.checklist_entry ce
    where ce.id = survey.checklist_entry_particular.checklist_entry_id
      and private.can_read_job(ce.job_id)
  ));

create policy finding_line_staff_read on survey.finding_line
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

-- ADR-0039 (R8): ext_user has no direct access to draft finding_line rows;
-- clients read non-private released findings exclusively via api.client_job_reports.

create policy job_report_staff_read on survey.job_report
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy job_report_event_staff_read on survey.job_report_event
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (exists (
    select 1 from survey.job_report jr
    where jr.id = survey.job_report_event.job_report_id
      and private.can_read_job(jr.job_id)
  ));

create policy survey_statement_staff_read on survey.survey_statement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

grant select on survey.survey_request_item to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.job to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.job_participant to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.certificate_line to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.survey_line to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.checklist_entry to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.job_checklist to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.checklist_entry_particular to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.checklist_entry_evidence to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.finding_line to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.job_report to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.job_report_event to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.survey_statement to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create policy job_review_staff_read on survey.job_review
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy attendance_record_staff_read on survey.attendance_record
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

create policy billing_milestone_staff_read on survey.billing_milestone
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

grant select on survey.job_review to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.attendance_record to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on survey.billing_milestone to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


-- J-01: Audited, time-bounded, four-eyes manual competence bypasses for specific jobs.
create table survey.job_competence_bypass (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  user_id uuid not null,
  assignment_role text not null,
  missing_cells text[] not null,
  reason text not null,
  requested_by uuid not null,
  approved_by uuid not null,
  valid_until timestamptz not null,
  privileged_change_id uuid,
  revoked_at timestamptz,
  revoked_by uuid,
  revoke_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint job_competence_bypass_pk primary key (id),
  constraint job_competence_bypass_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint job_competence_bypass_user_fk foreign key (user_id) references iam.app_user (id),
  constraint job_competence_bypass_requested_by_fk foreign key (requested_by) references iam.app_user (id),
  constraint job_competence_bypass_approved_by_fk foreign key (approved_by) references iam.app_user (id),
  constraint job_competence_bypass_revoked_by_fk foreign key (revoked_by) references iam.app_user (id),
  constraint job_competence_bypass_pc_fk foreign key (privileged_change_id) references iam.privileged_change (id) on delete set null,
  constraint job_competence_bypass_role_ck check (assignment_role in ('lead', 'reviewer')),
  constraint job_competence_bypass_cells_ck check (cardinality(missing_cells) > 0),
  constraint job_competence_bypass_reason_ck check (btrim(reason) <> ''),
  constraint job_competence_bypass_sod_ck check (
    approved_by <> requested_by
    and approved_by <> user_id
    and requested_by <> user_id
  )
);

create index job_competence_bypass_lookup_ix
  on survey.job_competence_bypass (job_id, user_id, assignment_role)
  where revoked_at is null;

alter table survey.job_competence_bypass enable row level security;

create policy job_competence_bypass_staff_read on survey.job_competence_bypass
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

grant select on survey.job_competence_bypass to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create trigger job_competence_bypass_stamp
before insert or update on survey.job_competence_bypass
for each row execute function private.stamp();

create trigger job_competence_bypass_audit_capture
after insert or update or delete on survey.job_competence_bypass
for each row execute function private.audit_capture();
-- ADR-0042: Report-scoped staging table for Continuous Survey Items (CSM / CSH / Periodic).
create table survey.job_continuous_survey_item (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  ship_breakdown_survey_item_id uuid not null,
  action varchar(30) not null default 'credit',
  credit_method varchar(30),
  examination_date date,
  ce_overhaul_date date,
  postpone_to date,
  postponement_reason text,
  linked_finding_line_id uuid,
  evidence_document_id uuid,
  remarks text,
  posted_report_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint job_continuous_survey_item_pk primary key (id),
  constraint job_continuous_survey_item_job_item_uk unique (job_id, ship_breakdown_survey_item_id),
  constraint job_continuous_survey_item_job_fk foreign key (job_id) references survey.job (id) on delete restrict,
  constraint job_continuous_survey_item_sbsi_fk foreign key (ship_breakdown_survey_item_id) references fleet.ship_breakdown_survey_item (id) on delete restrict,
  constraint job_continuous_survey_item_finding_fk foreign key (linked_finding_line_id) references survey.finding_line (id) on delete set null,
  constraint job_continuous_survey_item_doc_fk foreign key (evidence_document_id) references core.document (id) on delete set null,
  constraint job_continuous_survey_item_report_fk foreign key (posted_report_id) references survey.job_report (id) on delete set null,
  constraint job_continuous_survey_item_action_ck check (
    action in ('credit', 'postpone', 'defer_with_coc', 'not_examined')
  ),
  constraint job_continuous_survey_item_method_ck check (
    credit_method is null
    or credit_method in ('surveyor_open_up', 'surveyor_external_running', 'ce_confirmatory', 'pms_audit')
  ),
  constraint job_continuous_survey_item_credit_req_ck check (
    action <> 'credit' or credit_method is not null
  ),
  constraint job_continuous_survey_item_ce_date_ck check (
    credit_method <> 'ce_confirmatory' or ce_overhaul_date is not null
  ),
  constraint job_continuous_survey_item_postpone_req_ck check (
    action <> 'postpone'
    or (postpone_to is not null and postponement_reason is not null and btrim(postponement_reason) <> '')
  )
);

create index job_continuous_survey_item_job_ix on survey.job_continuous_survey_item (job_id);
create index job_continuous_survey_item_sbsi_ix on survey.job_continuous_survey_item (ship_breakdown_survey_item_id);
create index job_continuous_survey_item_finding_ix on survey.job_continuous_survey_item (linked_finding_line_id);
create index job_continuous_survey_item_doc_ix on survey.job_continuous_survey_item (evidence_document_id);
create index job_continuous_survey_item_report_ix on survey.job_continuous_survey_item (posted_report_id);

alter table survey.job_continuous_survey_item enable row level security;

create policy job_continuous_survey_item_staff_read on survey.job_continuous_survey_item
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_job(job_id));

grant select on survey.job_continuous_survey_item to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create trigger job_continuous_survey_item_stamp
  before insert or update on survey.job_continuous_survey_item
  for each row execute function private.stamp();

create trigger job_continuous_survey_item_audit_capture
  after insert or update or delete on survey.job_continuous_survey_item
  for each row execute function private.audit_capture();

-- ---------------------------------------------------------------------------
-- ADR-0046: Class Admission / TOCA & Statutory Transfer (PR1A, PR1D, PR12, PR28)
-- ---------------------------------------------------------------------------
create table survey.class_admission_assessment (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  survey_request_id uuid,
  final_entry_job_id uuid,
  assessment_revision integer not null default 1,
  entry_route text not null,
  statutory_route text not null default 'none',
  status text not null default 'draft',
  request_received_date date not null,
  delivery_date date,
  vessel_age_years numeric(6, 2),
  previous_society varchar(20) references core.classification_society (code),
  previous_society_qscs boolean,
  previous_class_status text,
  previous_class_withdrawn_date date,
  losing_society_compliant_report boolean,
  previous_flag_code varchar(3) references core.flag (code),
  proposed_flag_code varchar(3) references core.flag (code),
  altered_since_withdrawal boolean not null default false,
  credit_as_periodical boolean not null default false,
  direct_voyage_only boolean not null default false,
  losing_society_notified_at timestamptz,
  status_received_at timestamptz,
  status_source text,
  flag_notified_at timestamptz,
  input_snapshot jsonb not null default '{}'::jsonb,
  procedure_manifest jsonb not null default '[]'::jsonb,
  scope_digest text not null,
  submitted_by uuid,
  submitted_at timestamptz,
  approved_by uuid,
  approved_at timestamptz,
  interim_issued_at timestamptz,
  final_entry_at timestamptz,
  supersedes_id uuid,
  request_idempotency_key text,
  remarks text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint class_adm_pk primary key (id),
  constraint class_adm_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint class_adm_request_fk foreign key (survey_request_id) references survey.survey_request (id) on delete set null,
  constraint class_adm_final_job_fk foreign key (final_entry_job_id) references survey.job (id) on delete set null,
  constraint class_adm_supersedes_fk foreign key (supersedes_id) references survey.class_admission_assessment (id) on delete set null,
  constraint class_adm_ship_rev_uk unique (ship_id, assessment_revision),
  constraint class_adm_entry_route_ck check (
    entry_route in ('pr1a', 'pr1a_delivery', 'pr1d', 'readmission', 'flag_change_only', 'ho_review')
  ),
  constraint class_adm_stat_route_ck check (
    statutory_route in ('pr12', 'pr28', 'none')
  ),
  constraint class_adm_status_ck check (
    status in ('draft', 'submitted', 'scope_approved', 'interim_issued', 'final_entered', 'rejected', 'withdrawn', 'superseded')
  ),
  constraint class_adm_status_source_ck check (
    status_source is null or status_source in ('losing_society', 'owner')
  ),
  constraint class_adm_sod_ck check (
    submitted_by is null or approved_by is null or submitted_by <> approved_by
  )
);
create index class_adm_ship_ix on survey.class_admission_assessment (ship_id, created_at desc);
create unique index class_adm_request_uk on survey.class_admission_assessment (survey_request_id)
  where survey_request_id is not null;
create unique index class_adm_final_job_uk on survey.class_admission_assessment (final_entry_job_id)
  where final_entry_job_id is not null;

create table survey.class_admission_requirement (
  id uuid not null default uuidv7(),
  assessment_id uuid not null,
  requirement_code text not null,
  source text not null default 'baseline',
  standing_rule_id uuid references core.class_admission_standing_rule (id) on delete set null,
  procedure_code varchar(20) not null,
  procedure_revision varchar(20) not null,
  clause_reference varchar(60) not null,
  kind text not null,
  survey_catalog_id integer references core.survey_audit_catalog (id) on delete set null,
  cert_code varchar(10) references core.certificate_type (code) on delete set null,
  description text not null,
  mandatory boolean not null default true,
  status text not null default 'open',
  blocks_stage text not null default 'interim',
  owner_department_type text not null default 'local_office',
  responsible_society text not null default 'gaining',
  credit_periodical boolean not null default false,
  existing_cert_state text,
  existing_cert_expiry date,
  due_date date,
  evidence_required text,
  evidence_document_id uuid references core.document (id) on delete set null,
  linked_request_item_id uuid references survey.survey_request_item (id) on delete set null,
  linked_survey_line_id uuid references survey.survey_line (id) on delete set null,
  resolution_remarks text,
  resolved_by uuid,
  waived_by uuid,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint class_adm_req_pk primary key (id),
  constraint class_adm_req_assess_fk foreign key (assessment_id) references survey.class_admission_assessment (id) on delete cascade,
  constraint class_adm_req_uk unique (assessment_id, requirement_code),
  constraint class_adm_req_kind_ck check (
    kind in ('class_survey', 'statutory_survey', 'plan_appraisal', 'document_review', 'overdue_clearance', 'condition_carryover', 'flag_notification', 'record_review')
  ),
  constraint class_adm_req_status_ck check (
    status in ('open', 'in_progress', 'satisfied', 'waived', 'carried_over')
  ),
  constraint class_adm_req_dept_ck check (
    owner_department_type in ('ho_toca', 'plan_approval_centre', 'local_office')
  ),
  constraint class_adm_req_blocks_ck check (
    blocks_stage in ('interim', 'full_term', 'statutory_certificate', 'none')
  ),
  constraint class_adm_req_resp_ck check (
    responsible_society in ('gaining', 'losing', 'flag', 'owner')
  ),
  constraint class_adm_req_source_ck check (
    source in ('baseline', 'standing_rule', 'custom')
  )
);
create index class_adm_req_assess_ix on survey.class_admission_requirement (assessment_id, blocks_stage, status);

create table survey.class_admission_decision (
  id uuid not null default uuidv7(),
  assessment_id uuid not null,
  decision text not null,
  effective_date date not null default current_date,
  decision_basis text not null,
  decided_by_basis text not null default 'manual',
  decision_document_id uuid references core.document (id) on delete set null,
  approved_by uuid not null,
  approved_at timestamptz not null default now(),
  prior_decision_id uuid references survey.class_admission_decision (id) on delete restrict,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint class_adm_dec_pk primary key (id),
  constraint class_adm_dec_assess_fk foreign key (assessment_id) references survey.class_admission_assessment (id) on delete restrict,
  constraint class_adm_dec_type_ck check (
    decision in ('issue_interim', 'withdraw_interim', 'final_entry', 'reject', 'defer')
  ),
  constraint class_adm_dec_basis_ck check (
    decided_by_basis in ('manual', 'report_release_auto', 'ms_job_approval')
  )
);
create index class_adm_dec_assess_ix on survey.class_admission_decision (assessment_id, approved_at desc);

create trigger class_adm_stamp
  before insert or update on survey.class_admission_assessment
  for each row execute function private.stamp();

create trigger class_adm_audit_capture
  after insert or update or delete on survey.class_admission_assessment
  for each row execute function private.audit_capture();

create trigger class_adm_req_stamp
  before insert or update on survey.class_admission_requirement
  for each row execute function private.stamp();

create trigger class_adm_req_audit_capture
  after insert or update or delete on survey.class_admission_requirement
  for each row execute function private.audit_capture();

create trigger class_adm_dec_audit_capture
  after insert or update or delete on survey.class_admission_decision
  for each row execute function private.audit_capture();

alter table survey.class_admission_assessment enable row level security;
alter table survey.class_admission_requirement enable row level security;
alter table survey.class_admission_decision enable row level security;

create policy class_adm_staff_read on survey.class_admission_assessment
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy class_adm_req_staff_read on survey.class_admission_requirement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy class_adm_dec_staff_read on survey.class_admission_decision
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on survey.class_admission_assessment,
                survey.class_admission_requirement,
                survey.class_admission_decision to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- Transfer prior survey dates (Form G / Form L) captured by surveyor on TOCA / COF job reports
create table survey.job_report_prior_survey (
  id uuid not null default uuidv7(),
  report_id uuid not null references survey.job_report (id) on delete cascade,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete restrict,
  last_held_date date not null,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint job_report_prior_survey_pk primary key (id),
  constraint job_report_prior_survey_uk unique (report_id, survey_catalog_id)
);
create index job_report_prior_survey_report_ix on survey.job_report_prior_survey (report_id);

create trigger job_report_prior_survey_stamp
  before insert or update on survey.job_report_prior_survey
  for each row execute function private.stamp();

create trigger job_report_prior_survey_audit_capture
  after insert or update or delete on survey.job_report_prior_survey
  for each row execute function private.audit_capture();

alter table survey.job_report_prior_survey enable row level security;

create policy job_report_prior_survey_staff_read on survey.job_report_prior_survey
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on survey.job_report_prior_survey to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

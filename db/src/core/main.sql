-- Organisation model. See plan §12.1 and O-01.

create table core.region (
  code text,
  name text not null,
  constraint region_pk primary key (code)
);

create table core.org_unit_type (
  code text,
  scoping text not null,
  default_family text,
  constraint org_unit_type_pk primary key (code),
  constraint org_unit_type_scoping_ck check (scoping in ('location', 'routed', 'global'))
);

create table core.org_unit (
  id uuid not null default uuidv7(),
  code text not null,
  name text not null,
  unit_type text not null,
  parent_id uuid,
  region_code text,
  function_code text,
  level int not null default 0,
  path extensions.ltree,
  active boolean not null default true,
  valid tstzrange not null default tstzrange(now(), null),
  row_version int not null default 1,
  constraint org_unit_pk primary key (id),
  constraint org_unit_code_uk unique (code),
  constraint org_unit_type_fk foreign key (unit_type) references core.org_unit_type (code),
  constraint org_unit_parent_fk foreign key (parent_id) references core.org_unit (id),
  constraint org_unit_region_fk foreign key (region_code) references core.region (code),
  constraint org_unit_parent_ck check (parent_id is distinct from id),
  constraint org_unit_level_ck check (level >= 0),
  constraint org_unit_function_ck check ((unit_type = 'ho_department') = (function_code is not null)),
  constraint org_unit_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  )
);
create index org_unit_parent_ix on core.org_unit (parent_id);
create index org_unit_region_ix on core.org_unit (region_code);
create index org_unit_path_ix on core.org_unit using gist (path);
create index org_unit_active_parent_ix on core.org_unit (parent_id, unit_type, name) where active;
create index org_unit_search_tsv_ix on core.org_unit
  using gin (to_tsvector('simple', coalesce(code, '') || ' ' || coalesce(name, '') || ' ' || coalesce(region_code, '')))
  where active;

create table core.org_unit_alias (
  id uuid not null default uuidv7(),
  unit_id uuid not null,
  source text not null,
  external_key text not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint org_unit_alias_pk primary key (id),
  constraint org_unit_alias_unit_fk foreign key (unit_id) references core.org_unit (id) on delete cascade,
  constraint org_unit_alias_source_ck check (
    source in ('entra_office', 'entra_department', 'entra_extension', 'hris_code')
  ),
  constraint org_unit_alias_key_ck check (btrim(external_key) <> '')
);
create unique index org_unit_alias_source_key_uk
  on core.org_unit_alias (source, lower(external_key))
  where active;
create index org_unit_alias_unit_ix on core.org_unit_alias (unit_id);

create table core.org_unit_coverage (
  id uuid not null default uuidv7(),
  unit_id uuid not null,
  covered_unit_id uuid not null,
  valid tstzrange not null default tstzrange(now(), null),
  set_by uuid not null,
  reason text not null,
  constraint org_unit_coverage_pk primary key (id),
  constraint org_unit_coverage_unit_fk foreign key (unit_id) references core.org_unit (id),
  constraint org_unit_coverage_covered_fk foreign key (covered_unit_id) references core.org_unit (id),
  constraint org_unit_coverage_self_ck check (unit_id <> covered_unit_id),
  -- R2.5: explicit [) range convention (empty ranges allowed).
  constraint org_unit_coverage_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint org_unit_coverage_ex exclude using gist (unit_id with =, covered_unit_id with =, valid with &&)
);
create index org_unit_coverage_covered_ix on core.org_unit_coverage (covered_unit_id);

create table core.routing_rule (
  id uuid not null default uuidv7(),
  work_type text not null,
  region_code text,
  handling_unit_id uuid not null,
  valid tstzrange not null default tstzrange(now(), null),
  constraint routing_rule_pk primary key (id),
  constraint routing_rule_region_fk foreign key (region_code) references core.region (code),
  constraint routing_rule_handling_fk foreign key (handling_unit_id) references core.org_unit (id),
  constraint routing_rule_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint routing_rule_ex exclude using gist (work_type with =, (coalesce(region_code, '*')) with =, valid with &&)
);
create index routing_rule_handling_ix on core.routing_rule (handling_unit_id);

create function core.org_unit_descendants(p_roots uuid[])
returns table (id uuid)
language sql
stable
as $$
  with recursive d(id) as (
    select unnest(p_roots)
    union
    select u.id
      from core.org_unit u
      join d on u.parent_id = d.id
  )
  select id from d;
$$;

create trigger org_unit_tree_check
  before insert or update on core.org_unit
  for each row execute function private.org_unit_tree_check();

create trigger org_unit_path_cascade
  after update of code, parent_id on core.org_unit
  for each row execute function private.org_unit_path_cascade();

alter table core.region enable row level security;
alter table core.org_unit_type enable row level security;
alter table core.org_unit enable row level security;
alter table core.org_unit_alias enable row level security;
alter table core.org_unit_coverage enable row level security;
alter table core.routing_rule enable row level security;

create policy region_read on core.region
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy org_unit_type_read on core.org_unit_type
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy org_unit_read on core.org_unit
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy org_unit_ext_read on core.org_unit
  for select to ext_user
  using (unit_type in ('station', 'regional_office') and active);

create policy org_unit_alias_read on core.org_unit_alias
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (true);

create policy org_unit_coverage_read on core.org_unit_coverage
  for select to int_coordinator, int_manager, int_compliance, int_sysadmin
  using (true);

create policy routing_rule_read on core.routing_rule
  for select to int_coordinator, int_manager, int_compliance, int_sysadmin
  using (true);

grant select on core.region, core.org_unit_type,
  core.org_unit_coverage, core.routing_rule to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on core.org_unit_alias to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

grant select on core.org_unit to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

revoke all on function core.org_unit_descendants(uuid[]) from public;
grant execute on function core.org_unit_descendants(uuid[]) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create table core.outbox (
  id uuid primary key default uuidv7(),
  kind text not null,
  payload jsonb not null default '{}',
  status text not null default 'pending',
  attempts int not null default 0,
  max_attempts int not null default 5,
  next_at timestamptz not null default now(),
  lease_expires_at timestamptz,
  leased_by text,
  last_error_class text,
  enqueued_by uuid,
  created_at timestamptz not null default now(),
  constraint outbox_status_ck check (status in ('pending', 'processing', 'done', 'failed', 'dead_letter')),
  constraint outbox_attempts_ck check (attempts >= 0),
  constraint outbox_max_attempts_ck check (max_attempts >= 1)
);
create index outbox_pending_ix on core.outbox (next_at) where status = 'pending';
create index outbox_lease_expired_ix on core.outbox (lease_expires_at) where status = 'processing';

create trigger outbox_audit_capture
  after insert or update or delete on core.outbox
  for each row execute function private.audit_capture();

alter table core.outbox enable row level security;

create policy outbox_worker_admin_all on core.outbox
  for all to worker, int_sysadmin
  using (true)
  with check (true);

create trigger org_unit_audit_capture
  after insert or update or delete on core.org_unit
  for each row execute function private.audit_capture();

create trigger org_unit_coverage_audit_capture
  after insert or update or delete on core.org_unit_coverage
  for each row execute function private.audit_capture();

create trigger routing_rule_audit_capture
  after insert or update or delete on core.routing_rule
  for each row execute function private.audit_capture();

create table core.document (
  id uuid not null default uuidv7(),
  entity_type text not null,
  entity_id uuid not null,
  doc_type text not null,
  title text not null,
  status text not null default 'active',
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint document_pk primary key (id),
  -- R2.1: one logical document per (entity_type, entity_id, doc_type). The
  -- title belongs to the logical document; filenames/MIME data belong to
  -- versions. This constraint also gives document_create_version an atomic
  -- ON CONFLICT target instead of a race-prone select-then-insert.
  constraint document_logical_uk unique (entity_type, entity_id, doc_type),
  constraint document_status_ck check (status in ('active', 'archived', 'superseded'))
);
create index document_entity_ix on core.document (entity_type, entity_id);

create trigger document_stamp
  before insert or update on core.document
  for each row execute function private.stamp();

create trigger document_audit_capture
  after insert or update or delete on core.document
  for each row execute function private.audit_capture();

alter table core.document enable row level security;

create policy document_staff_read on core.document
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_document(id));

create policy document_ext_read on core.document
  for select to ext_user
  using (private.can_read_document(id));

grant select on core.document to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create table core.document_version (
  id uuid not null default uuidv7(),
  document_id uuid not null,
  revision_no int not null default 1,
  storage_path text not null,
  file_name text not null,
  mime_type text not null,
  byte_size bigint not null,
  sha256 bytea not null,
  scan_status text not null default 'pending',
  -- Claim/lease state for the scan worker (ADR-0023 §8). 'scanning' means a
  -- worker has taken the row; `scan_lease_expires_at` bounds how long the claim
  -- lasts so a crashed worker cannot strand the version forever.
  scan_lease_expires_at timestamptz,
  scan_attempts int not null default 0,
  scanned_at timestamptz,
  threat_name text,
  scanner_engine text,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint document_version_pk primary key (id),
  constraint document_version_document_fk foreign key (document_id) references core.document (id),
  constraint document_version_revision_uk unique (document_id, revision_no),
  constraint document_version_revision_ck check (revision_no >= 1),
  constraint document_version_byte_size_ck check (byte_size >= 0),
  constraint document_version_sha256_ck check (octet_length(sha256) = 32),
  constraint document_version_scan_status_ck check (scan_status in ('pending', 'scanning', 'clean', 'infected', 'error'))
);
create index document_version_document_ix on core.document_version (document_id);

create trigger document_version_audit_capture
  after insert or update or delete on core.document_version
  for each row execute function private.audit_capture();

alter table core.document_version enable row level security;

create policy document_version_staff_read on core.document_version
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (private.can_read_document(document_id));

create policy document_version_ext_read on core.document_version
  for select to ext_user
  using (private.can_read_document(document_id));

grant select on core.document_version to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ADR-0023: the upload lifecycle is its own record. A logical document does not
-- exist until an upload reaches `clean`, so an infected or failed upload has a
-- tombstone here (and audit rows) but no core.document and no
-- core.document_version: it can never be attached, downloaded or counted.
--
-- States: prepared -> uploaded -> pending_scan -> clean | infected | error,
-- and prepared/uploaded -> abandoned when the sweep expires them.
create table core.upload (
  id uuid not null default uuidv7(),
  entity_type text not null,
  entity_id uuid not null,
  doc_type text not null,
  file_name text not null,
  mime_type text,
  byte_size bigint,
  -- Written by the server from the bytes it read; the caller never supplies it.
  sha256 bytea,
  quarantine_path text not null,
  upload_state text not null default 'prepared',
  scanner_engine text,
  threat_name text,
  scanned_at timestamptz,
  -- Set when the upload becomes a document, so finalize is replayable.
  document_version_id uuid,
  expires_at timestamptz not null,
  finalize_lease_expires_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint upload_pk primary key (id),
  constraint upload_document_version_fk foreign key (document_version_id)
    references core.document_version (id),
  constraint upload_entity_type_ck check (entity_type in ('survey_request', 'survey_job')),
  constraint upload_state_ck check (
    upload_state in ('prepared', 'uploaded', 'finalizing', 'pending_scan', 'clean', 'infected', 'error', 'abandoned')
  ),
  constraint upload_expiry_ck check (expires_at > created_at),
  constraint upload_byte_size_ck check (byte_size is null or byte_size >= 0),
  constraint upload_sha256_ck check (sha256 is null or octet_length(sha256) = 32),
  -- A clean upload must name the version it produced; a non-clean upload must not.
  constraint upload_clean_version_ck check (
    (upload_state = 'clean' and document_version_id is not null)
    or (upload_state <> 'clean' and document_version_id is null)
  ),
  -- Only an approved scanner may settle a verdict; production status is enforced
  -- on new verdicts by upload_approved_scanner_tr so pg_restore and scanner
  -- retirement never break historical rows.
  constraint upload_scanner_fk foreign key (scanner_engine)
    references private.approved_scanner_engine (engine),
  constraint upload_verdict_ck check (
    upload_state not in ('clean', 'infected')
    or (scanner_engine is not null and scanned_at is not null)
  )
);
create index upload_state_ix on core.upload (upload_state, expires_at);
create index upload_created_by_state_ix on core.upload (created_by, upload_state);
create unique index upload_path_uk on core.upload (quarantine_path);
create index upload_entity_ix on core.upload (entity_type, entity_id);

create trigger upload_stamp
  before insert or update on core.upload
  for each row execute function private.stamp();

create trigger upload_approved_scanner_tr
  before insert or update on core.upload
  for each row execute function private.enforce_upload_approved_scanner();

create trigger upload_audit_capture
  after insert or update or delete on core.upload
  for each row execute function private.audit_capture();

alter table core.upload enable row level security;




-- ---------------------------------------------------------------------------
-- Maritime classification and survey reference catalogue
-- ---------------------------------------------------------------------------

create type core.certificate_applicability_enum as enum (
  'Vessel',
  'Company'
);

create type core.task_status_enum as enum (
  'draft',
  'submitted',
  'accepted',
  'assigned',
  'scheduled',
  'planning',
  'executing',
  'pending_review',
  'approved',
  'completed',
  'cancelled',
  'rejected'
);

create type core.survey_execution_status_enum as enum (
  'partial',
  'scheduled',
  'executing',
  'completed',
  'postponed'
);

create type core.data_type_enum as enum (
  'text',
  'integer',
  'decimal',
  'boolean',
  'date',
  'datetime',
  'selection',
  'multi_select'
);

create type core.compatibility_type_enum as enum (
  'requires',
  'incompatible',
  'recommended'
);

create table core.administration_type (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.class_status (
  code varchar(2) primary key,
  name varchar(100) not null,
  suspends_notations boolean not null default false
);

create table core.ship_status (
  code varchar(20) primary key,
  name varchar(100) not null
);

create table core.certificate_status (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.certificate_validity_type (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.certificate_category (
  code varchar(3) primary key,
  name varchar(100) not null
);

create table core.certificate_internal_category (
  code varchar(3) primary key,
  name varchar(100) not null,
  description text
);

create table core.certificate_action (
  code varchar(3) primary key,
  name varchar(100) not null
);

create table core.survey_audit_status (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.finding_type (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.finding_status (
  code varchar(1) primary key,
  name varchar(30) not null
);

create table core.classification_society (
  code varchar(20) primary key,
  name varchar(100) not null,
  is_iacs_member boolean not null default false,
  is_qscs_compliant boolean not null default false,
  is_own_society boolean not null default false
);
create unique index classification_society_own_uk
  on core.classification_society (is_own_society)
  where is_own_society is true;

create table core.vessel_type_iacs (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.vessel_type_mms (
  code varchar(2) primary key,
  name varchar(100) not null
);

create table core.maritime_convention (
  code text primary key,
  name text not null,
  short_name text not null,
  imo_instrument text,
  is_active boolean not null default true
);

create table core.flag (
  code varchar(3) primary key,
  name varchar(20) not null,
  fullname varchar(100) not null,
  is_hssc boolean not null default false,
  amend_expiry_on_advance boolean not null default false,
  is_active boolean default true
);

create table core.certificate_type (
  code varchar(10) primary key,
  description varchar(100) not null,
  convention_code text references core.maritime_convention (code) on delete restrict,
  flag_code varchar(3) references core.flag (code) on delete restrict,
  is_statutory boolean not null default true,
  endorsement_profile text not null default 'none',
  constraint certificate_type_endorsement_profile_ck check (
    endorsement_profile in (
      'annual_3_intermediate_1',
      'annual_3_periodical_1',
      'annual_4',
      'periodical_4',
      'intermediate_1',
      'none'
    )
  )
);
create index certificate_type_convention_ix on core.certificate_type (convention_code) where convention_code is not null;
create index certificate_type_flag_ix on core.certificate_type (flag_code) where flag_code is not null;

create table core.survey_audit_type (
  code varchar(2) primary key,
  name varchar(100) not null,
  is_scheduled boolean not null
);

create table core.certificate_template (
  code varchar(32) primary key,
  name varchar(100) not null,
  version varchar(20) not null,
  cert_code varchar(10) references core.certificate_type (code),
  flag_code varchar(3) references core.flag (code),
  validity_type varchar(2) references core.certificate_validity_type (code),
  document_outcome_code text,
  category varchar(3) references core.certificate_category (code),
  internal_category varchar(3) references core.certificate_internal_category (code),
  status text not null default 'draft',
  rml_content text,
  rml_sha256 text,
  content_author_ids uuid[] not null default '{}',
  field_schema jsonb not null default '[]'::jsonb,
  parent_template_code varchar(32) references core.certificate_template (code) on delete set null,
  description text,
  applicability core.certificate_applicability_enum,
  published_at timestamptz,
  published_by uuid,
  retired_at timestamptz,
  retired_by uuid,
  created_at timestamptz default current_timestamp,
  created_by uuid,
  updated_at timestamptz default current_timestamp,
  updated_by uuid,
  row_version int not null default 1,
  is_active boolean default true,
  constraint certificate_template_status_ck check (status in ('draft', 'published', 'retired')),
  constraint certificate_template_field_schema_ck check (jsonb_typeof(field_schema) = 'array')
);
create index certificate_template_cert_status_ix
  on core.certificate_template (cert_code, status);
create index certificate_template_resolve_ix
  on core.certificate_template (cert_code, flag_code, validity_type, document_outcome_code)
  where status = 'published' and is_active = true;

create table core.survey_audit_catalog (
  id integer generated always as identity primary key,
  code varchar(20) not null unique,
  name varchar(120) not null,
  description text,
  item_kind text not null default 'survey' check (item_kind in ('survey', 'audit', 'doc')),
  certificate_type_code varchar(10) references core.certificate_type (code) on delete set null,
  survey_audit_type_code varchar(2) references core.survey_audit_type (code),
  fee decimal(9, 2),
  period interval,
  window_before interval,
  window_after interval,
  is_statutory boolean not null default false,
  is_mandatory boolean not null default false,
  is_periodical boolean not null default true,
  hssc_resolution varchar(30),
  obligation_kind text check (
    obligation_kind is null
    or obligation_kind in (
      'annual', 'intermediate', 'periodical', 'renewal', 'bottom',
      'continuous_item', 'audit_initial', 'audit_intermediate', 'audit_renewal',
      'tailshaft', 'boiler', 'other'
    )
  ),
  window_rule text check (
    window_rule is null
    or window_rule in (
      'each_anniversary', 'second_or_third_anniversary', 'renewal_3m',
      'bottom_36m', 'bottom_pax_annual', 'bottom_esp', 'audit_2nd_3rd', 'interval_from_last'
    )
  ),
  flag_code varchar(3) references core.flag (code) on delete restrict,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean not null default true,
  constraint survey_audit_catalog_cert_type_kind_uk unique (certificate_type_code, survey_audit_type_code)
);
create index survey_audit_catalog_flag_ix on core.survey_audit_catalog (flag_code) where flag_code is not null;

-- ADR-0039: Data-driven survey report workflow types, document requirements, and amendment reasons.
create table core.report_workflow_type (
  code varchar(30) primary key,
  name varchar(200) not null,
  job_type text not null,
  countersign_policy text not null,
  review_policy text not null,
  release_action_code text not null,
  countersign_action_code text,
  submit_deadline_days integer,
  requires_attendance boolean not null default true,
  requires_onboard_approval boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint report_workflow_type_job_type_ck check (
    job_type in ('survey', 'audit', 'mc_testing', 'newbuilding', 'pac')
  ),
  constraint report_workflow_type_countersign_ck check (
    countersign_policy in ('never', 'if_lead_lacks_release', 'always')
  ),
  constraint report_workflow_type_review_ck check (
    review_policy in ('mandatory', 'optional')
  ),
  constraint report_workflow_type_countersign_code_ck check (
    countersign_policy = 'never' or countersign_action_code is not null
  ),
  constraint report_workflow_type_deadline_ck check (
    submit_deadline_days is null or submit_deadline_days > 0
  )
);

create table core.report_document_requirement (
  id integer generated always as identity primary key,
  workflow_type_code varchar(30) not null references core.report_workflow_type (code) on delete cascade,
  doc_type text not null,
  vessel_type_mms varchar(2) references core.vessel_type_mms (code),
  survey_audit_type_code varchar(2) references core.survey_audit_type (code),
  description text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp
);

create table core.report_amendment_reason (
  code varchar(30) primary key,
  name varchar(200) not null,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp
);

create table core.checklist_template (
  code varchar(10) primary key,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete cascade,
  workflow_type_code varchar(30) references core.report_workflow_type (code) on delete restrict,
  name varchar(100) not null,
  version varchar(20) not null,
  status varchar(20) not null default 'published',
  description text,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true,
  row_version integer not null default 1,
  constraint checklist_template_status_ck check (status in ('draft', 'published', 'retired'))
);

create table core.checklist_result (
  code varchar(2) primary key,
  description varchar(200) not null,
  outcome varchar(20) not null default 'not_examined',
  requires_remark boolean not null default false,
  requires_finding boolean not null default false,
  credits_breakdown_item boolean not null default false,
  sort_order integer not null default 0,
  constraint checklist_result_outcome_ck check (
    outcome in ('satisfactory', 'deficient', 'not_applicable', 'not_examined')
  )
);

-- ADR-0040: Immutable versioned snapshots for checklist templates.
create table core.checklist_template_version (
  id uuid not null default uuidv7() primary key,
  checklist_template_code varchar(10) not null references core.checklist_template (code) on delete cascade,
  version_number integer not null,
  status varchar(20) not null default 'draft',
  effective_from date,
  change_summary text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  published_by uuid,
  published_at timestamptz,
  retired_by uuid,
  retired_at timestamptz,
  row_version integer not null default 1,
  constraint checklist_template_version_no_ck check (version_number >= 1),
  constraint checklist_template_version_status_ck check (status in ('draft', 'published', 'retired')),
  constraint checklist_template_version_tpl_no_uk unique (checklist_template_code, version_number)
);
create unique index checklist_template_version_one_draft_uk
  on core.checklist_template_version (checklist_template_code)
  where status = 'draft';
create unique index checklist_template_version_published_eff_uk
  on core.checklist_template_version (checklist_template_code, effective_from) nulls not distinct
  where status = 'published';
create index checklist_template_version_tpl_ix
  on core.checklist_template_version (checklist_template_code, version_number desc);

create table core.breakdown_node_kind (
  code varchar(30) primary key,
  label varchar(100) not null,
  description text,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.space_type (
  code varchar(30) primary key,
  label varchar(100) not null,
  is_ballast boolean not null default false,
  esp_relevant boolean not null default false,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.equipment_type (
  code varchar(30) primary key,
  label varchar(100) not null,
  category varchar(30) not null default 'machinery',
  cms_eligible boolean not null default false,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.breakdown_change_reason (
  code varchar(40) primary key,
  label varchar(120) not null,
  description text,
  requires_reference boolean not null default false,
  sort_order integer not null default 0,
  is_active boolean not null default true
);

create table core.breakdown_template (
  id integer generated always as identity primary key,
  code varchar(50) not null,
  name varchar(200) not null,
  description text,
  version varchar(20) not null default '1.0',
  status varchar(20) not null default 'draft',
  is_active boolean not null default true,
  parent_template_id integer references core.breakdown_template (id) on delete set null,
  published_at timestamptz,
  published_by uuid,
  created_by uuid,
  updated_by uuid,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  row_version integer not null default 1,
  constraint uq_template_code_version unique (code, version),
  constraint breakdown_template_status_ck check (status in ('draft', 'published', 'retired'))
);

create table core.breakdown_template_ship_type (
  template_id integer not null references core.breakdown_template (id) on delete cascade,
  vessel_type_mms varchar(2) not null references core.vessel_type_mms (code),
  constraint breakdown_template_ship_type_pk primary key (template_id, vessel_type_mms)
);

create table core.breakdown_template_node (
  id integer generated always as identity primary key,
  template_id integer not null references core.breakdown_template (id) on delete cascade,
  parent_node_id integer,
  code varchar(50) not null,
  name varchar(200) not null,
  description text,
  category varchar(100),
  node_kind varchar(30) not null default 'system' references core.breakdown_node_kind (code),
  space_type varchar(30) references core.space_type (code),
  equipment_type varchar(30) references core.equipment_type (code),
  instance_code_pattern varchar(50),
  class_notation_id integer,
  level integer not null default 0,
  sort_order integer not null default 0,
  is_instantiable boolean not null default false,
  default_quantity integer not null default 1,
  is_active boolean not null default true,
  metadata jsonb default '{}'::jsonb,
  is_mandatory boolean not null default true,
  is_leaf boolean not null default false,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint uq_template_node_code unique (template_id, code),
  constraint uq_template_node_template_id_id unique (template_id, id),
  constraint fk_template_node_parent_same_template
    foreign key (template_id, parent_node_id)
    references core.breakdown_template_node (template_id, id) on delete cascade,
  constraint chk_no_self_parent check (id != parent_node_id),
  constraint chk_template_node_default_qty check (default_quantity between 1 and 50)
);

create table core.breakdown_template_node_particular (
  id integer generated always as identity primary key,
  template_node_id integer not null references core.breakdown_template_node (id) on delete cascade,
  attr_key varchar(100) not null,
  attr_title varchar(200) not null,
  data_type core.data_type_enum not null,
  default_value text,
  selection_options jsonb,
  unit varchar(20),
  is_required boolean not null default false,
  is_internal boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint uq_tnode_attr unique (template_node_id, attr_key)
);

create table core.breakdown_template_node_survey_item (
  id integer generated always as identity primary key,
  template_node_id integer not null references core.breakdown_template_node (id) on delete cascade,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete restrict,
  scheme varchar(20) not null default 'CMS',
  interval_months integer not null default 60,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  constraint uq_tnode_survey_item unique (template_node_id, survey_catalog_id, scheme),
  constraint chk_tnode_survey_scheme check (scheme in ('CMS', 'CHS', 'PERIODIC')),
  constraint chk_tnode_survey_interval check (interval_months between 1 and 120)
);

create table core.checklist_section (
  id integer generated always as identity primary key,
  template_version_id uuid not null references core.checklist_template_version (id) on delete cascade,
  code varchar(50) not null,
  section_number varchar(20) not null,
  title text not null,
  description text,
  default_completion_stage varchar(20) not null default 'after_approval',
  sort_order integer not null default 0,
  is_active boolean not null default true,
  row_version int not null default 1,
  constraint checklist_section_ver_code_uk unique (template_version_id, code),
  constraint checklist_section_ver_num_uk unique (template_version_id, section_number),
  constraint checklist_section_default_stage_ck check (default_completion_stage in ('before_approval', 'after_approval'))
);
create index checklist_section_ver_ix on core.checklist_section (template_version_id);

-- ADR-0040: Section-level ship-particular applicability conditions (inherited by all items in section).
-- Rows sharing condition_group are ANDed; distinct groups are ORed.
create table core.checklist_section_condition (
  id integer generated always as identity primary key,
  section_id integer not null references core.checklist_section (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  constraint checklist_section_condition_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint checklist_section_condition_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint checklist_section_condition_group_ck check (condition_group >= 1)
);
create index checklist_section_condition_sec_ix on core.checklist_section_condition (section_id);

-- ADR-0041: Declarative section-level additive checklist composition (e.g. Intermediate includes Annual, Renewal includes Intermediate).
create table core.checklist_section_include (
  id integer generated always as identity primary key,
  section_id integer not null references core.checklist_section (id) on delete cascade,
  include_template_code varchar(10) not null references core.checklist_template (code) on delete restrict,
  include_section_code varchar(50) not null,
  exclude_item_codes text[] not null default '{}'::text[],
  sort_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  constraint checklist_section_include_uk unique (section_id, include_template_code, include_section_code)
);
create index checklist_section_include_sec_ix on core.checklist_section_include (section_id);
create index checklist_section_include_tpl_ix on core.checklist_section_include (include_template_code);

create table core.checklist_item (
  id integer generated always as identity primary key,
  code varchar(100),
  item_number integer not null,
  section_id integer not null references core.checklist_section (id) on delete cascade,
  content varchar(1000) not null,
  description text,
  target_space_type varchar(30) references core.space_type (code) on delete set null,
  target_equipment_type varchar(30) references core.equipment_type (code) on delete set null,
  required_notation_id integer,
  reg_reference text,
  referenced_item_id integer references core.checklist_item (id) on delete set null,
  is_mandatory boolean not null default true,
  completion_stage varchar(20) not null default 'after_approval',
  sort_order integer not null default 0,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  is_active boolean not null default true,
  row_version int not null default 1,
  constraint checklist_item_completion_stage_ck check (completion_stage in ('before_approval', 'after_approval'))
);
create unique index checklist_item_section_code_uk
  on core.checklist_item (section_id, code)
  where code is not null;

create table core.checklist_item_particular (
  id integer generated always as identity primary key,
  checklist_item_id integer not null references core.checklist_item (id) on delete cascade,
  attr_key varchar(100) not null,
  attr_title varchar(300) not null,
  data_type core.data_type_enum not null default 'text',
  unit varchar(50),
  default_value text,
  selection_options jsonb,
  min_value numeric,
  max_value numeric,
  is_required boolean not null default true,
  sort_order integer not null default 0,
  description text,
  created_at timestamptz not null default current_timestamp,
  updated_at timestamptz not null default current_timestamp,
  unique (checklist_item_id, attr_key)
);

-- ADR-0040: Structured ship-particular applicability conditions per checklist item.
-- Rows sharing condition_group are ANDed; distinct groups are ORed.
create table core.checklist_item_condition (
  id integer generated always as identity primary key,
  checklist_item_id integer not null references core.checklist_item (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  constraint checklist_item_condition_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint checklist_item_condition_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint checklist_item_condition_group_ck check (condition_group >= 1)
);
create index checklist_item_condition_item_ix on core.checklist_item_condition (checklist_item_id);

create table core.survey_preparation_section (
  id integer generated always as identity primary key,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete cascade,
  code varchar(100),
  category varchar(20),
  content varchar(1000),
  description text,
  guidance text,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true
);

create table core.survey_preparation (
  id integer generated always as identity primary key,
  section_id integer not null references core.survey_preparation_section (id) on delete cascade,
  code varchar(100),
  category varchar(2),
  description text,
  guidance text,
  remarks text,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true
);

create table core.survey_documentation (
  id integer generated always as identity primary key,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete cascade,
  code varchar(100),
  description text,
  guidance text,
  remarks text,
  file_path varchar(255),
  is_mandatory boolean default true,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  is_active boolean default true
);

create table core.notation_group (
  id integer generated always as identity primary key,
  group_code varchar(50) not null unique,
  group_name varchar(200) not null,
  description text,
  display_order int not null default 1,
  separator_before varchar(3) default '.',
  separator_within varchar(3) default ',',
  min_notations int not null default 0,
  max_notations int,
  is_mandatory boolean generated always as (min_notations >= 1) stored,
  allows_multiple boolean generated always as (max_notations is null or max_notations > 1) stored,
  is_prefix boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz default current_timestamp
);

create table core.notation_group_rendering (
  id integer generated always as identity primary key,
  group_id int not null references core.notation_group (id),
  separator_before varchar(20),
  separator_within varchar(10),
  prefix varchar(20),
  suffix varchar(20),
  display_order int not null,
  is_active boolean not null default true,
  constraint uq_notation_group_render unique (group_id)
);

create table core.class_notation (
  id integer generated always as identity primary key,
  group_id integer not null references core.notation_group (id),
  notation_code varchar(100) not null,
  notation_symbol varchar(200),
  notation_name varchar(300) not null,
  description text,
  is_parameterized boolean not null default false,
  parameter_template varchar(200),
  applicable_rules varchar(500),
  rule_reference varchar(200),
  rule_edition date,
  requires_design_review boolean not null default false,
  requires_assignment_survey boolean not null default true,
  supports_construction_mark boolean not null default false,
  effective_from date,
  superseded_date date,
  superseded_by integer references core.class_notation (id),
  is_active boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint uq_class_notation_code unique (notation_code)
);

create table core.class_notation_parameter (
  id integer generated always as identity primary key,
  notation_id integer not null references core.class_notation (id) on delete cascade,
  param_key varchar(60) not null,
  label varchar(120) not null,
  data_type core.data_type_enum not null default 'text',
  unit varchar(30),
  allowed_values text[],
  min_value numeric,
  max_value numeric,
  regex_pattern varchar(200),
  is_required boolean not null default true,
  default_value text,
  display_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint uq_class_notation_param unique (notation_id, param_key),
  constraint chk_class_notation_param_range check (min_value is null or max_value is null or max_value >= min_value)
);

create table core.class_notation_ship_type (
  notation_id integer not null references core.class_notation (id) on delete cascade,
  vessel_type_code varchar(2) not null references core.vessel_type_mms (code),
  constraint class_notation_ship_type_pk primary key (notation_id, vessel_type_code)
);

create table core.class_notation_survey_requirement (
  id integer generated always as identity primary key,
  notation_id integer not null references core.class_notation (id) on delete cascade,
  survey_catalog_id integer not null references core.survey_audit_catalog (id),
  is_prerequisite_for_assignment boolean not null default false,
  period_months int,
  remarks text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint uq_class_notation_survey_req unique (notation_id, survey_catalog_id),
  constraint chk_class_notation_survey_period check (period_months is null or period_months > 0)
);

create table core.notation_status_reason (
  code varchar(40) primary key,
  applies_to text not null,
  label varchar(160) not null,
  description text,
  is_active boolean not null default true,
  display_order int not null default 0,
  constraint chk_notation_status_reason_applies check (
    applies_to in ('suspend', 'withdraw', 'reinstate', 'cancel', 'amend', 'supersede')
  )
);

create table core.notation_compatibility (
  id integer generated always as identity primary key,
  notation_id integer not null references core.class_notation (id),
  related_notation_id integer not null references core.class_notation (id),
  compatibility_type core.compatibility_type_enum not null,
  description text,
  is_active boolean not null default true,
  created_at timestamptz default current_timestamp,
  updated_at timestamptz default current_timestamp,
  constraint uq_notation_compat unique (notation_id, related_notation_id, compatibility_type),
  constraint chk_no_self_prereq check (notation_id != related_notation_id)
);


-- Wave 2: Foreign-key B-tree indexes for core catalogue tables
create index certificate_template_cert_code_ix on core.certificate_template (cert_code);
create index certificate_template_validity_type_ix on core.certificate_template (validity_type);
create index certificate_template_category_ix on core.certificate_template (category);
create index certificate_template_internal_cat_ix on core.certificate_template (internal_category);
create index survey_audit_catalog_cert_type_ix on core.survey_audit_catalog (certificate_type_code);
create index survey_audit_catalog_type_ix on core.survey_audit_catalog (survey_audit_type_code);
alter table core.checklist_item
  add constraint checklist_item_notation_fk
  foreign key (required_notation_id) references core.class_notation (id) on delete set null;

create index checklist_template_catalog_id_ix on core.checklist_template (survey_catalog_id);
create index checklist_template_workflow_type_ix on core.checklist_template (workflow_type_code);
create index report_doc_req_workflow_ix on core.report_document_requirement (workflow_type_code);
create index report_doc_req_vessel_type_ix on core.report_document_requirement (vessel_type_mms);
create index report_doc_req_survey_type_ix on core.report_document_requirement (survey_audit_type_code);
create index checklist_item_notation_ix on core.checklist_item (required_notation_id);
alter table core.breakdown_template_node
  add constraint breakdown_template_node_notation_fk
  foreign key (class_notation_id) references core.class_notation (id) on delete set null;

create index breakdown_template_parent_ix on core.breakdown_template (parent_template_id);
create index breakdown_template_ship_type_vt_ix on core.breakdown_template_ship_type (vessel_type_mms);
create index breakdown_template_node_notation_ix on core.breakdown_template_node (class_notation_id);
create index breakdown_template_node_si_node_ix on core.breakdown_template_node_survey_item (template_node_id);
create index breakdown_template_node_si_cat_ix on core.breakdown_template_node_survey_item (survey_catalog_id);
create index breakdown_template_node_template_ix on core.breakdown_template_node (template_id);
create index breakdown_template_node_parent_ix on core.breakdown_template_node (template_id, parent_node_id);
create index breakdown_template_node_part_node_ix on core.breakdown_template_node_particular (template_node_id);
create index checklist_item_section_id_ix on core.checklist_item (section_id);
create index checklist_item_space_type_ix on core.checklist_item (target_space_type) where target_space_type is not null;
create index checklist_item_equipment_type_ix on core.checklist_item (target_equipment_type) where target_equipment_type is not null;
create index checklist_item_ref_item_id_ix on core.checklist_item (referenced_item_id);
create index checklist_item_part_item_id_ix on core.checklist_item_particular (checklist_item_id);
create index survey_prep_section_catalog_id_ix on core.survey_preparation_section (survey_catalog_id);
create index survey_prep_section_id_ix on core.survey_preparation (section_id);
create index survey_doc_catalog_id_ix on core.survey_documentation (survey_catalog_id);
create index notation_group_rendering_group_ix on core.notation_group_rendering (group_id);
create index class_notation_group_ix on core.class_notation (group_id);
create index class_notation_superseded_ix on core.class_notation (superseded_by);
create index notation_compat_notation_ix on core.notation_compatibility (notation_id);
create index notation_compat_related_ix on core.notation_compatibility (related_notation_id);
create index class_notation_param_notation_ix on core.class_notation_parameter (notation_id);
create index class_notation_ship_type_vt_ix on core.class_notation_ship_type (vessel_type_code);
create index class_notation_survey_req_notation_ix on core.class_notation_survey_requirement (notation_id);
create index class_notation_survey_req_catalog_ix on core.class_notation_survey_requirement (survey_catalog_id);

-- Wave 2 (H-13): Tier-1 audit capture on regulated core catalogue tables
create trigger flag_audit_capture
  after insert or update or delete on core.flag
  for each row execute function private.audit_capture();
create trigger survey_audit_catalog_audit_capture
  after insert or update or delete on core.survey_audit_catalog
  for each row execute function private.audit_capture();
create trigger class_notation_stamp
  before insert or update on core.class_notation
  for each row execute function private.stamp();
create trigger class_notation_audit_capture
  after insert or update or delete on core.class_notation
  for each row execute function private.audit_capture();
create trigger class_notation_param_audit_capture
  after insert or update or delete on core.class_notation_parameter
  for each row execute function private.audit_capture();
create trigger class_notation_ship_type_audit_capture
  after insert or update or delete on core.class_notation_ship_type
  for each row execute function private.audit_capture();
create trigger class_notation_survey_req_audit_capture
  after insert or update or delete on core.class_notation_survey_requirement
  for each row execute function private.audit_capture();
create trigger notation_compat_audit_capture
  after insert or update or delete on core.notation_compatibility
  for each row execute function private.audit_capture();
create trigger notation_group_rendering_audit_capture
  after insert or update or delete on core.notation_group_rendering
  for each row execute function private.audit_capture();
create trigger notation_group_audit_capture
  after insert or update or delete on core.notation_group
  for each row execute function private.audit_capture();
create trigger notation_status_reason_audit_capture
  after insert or update or delete on core.notation_status_reason
  for each row execute function private.audit_capture();
create trigger breakdown_template_stamp
  before insert or update on core.breakdown_template
  for each row execute function private.stamp();
create trigger breakdown_template_immutable
  before update or delete on core.breakdown_template
  for each row execute function private.breakdown_template_immutable();
create trigger breakdown_template_audit_capture
  after insert or update or delete on core.breakdown_template
  for each row execute function private.audit_capture();
create trigger breakdown_template_ship_type_audit_capture
  after insert or update or delete on core.breakdown_template_ship_type
  for each row execute function private.audit_capture();
create trigger breakdown_template_node_tree_check
  before insert or update on core.breakdown_template_node
  for each row execute function private.breakdown_template_node_tree_check();
create trigger breakdown_template_node_audit_capture
  after insert or update or delete on core.breakdown_template_node
  for each row execute function private.audit_capture();
create trigger breakdown_template_node_part_audit_capture
  after insert or update or delete on core.breakdown_template_node_particular
  for each row execute function private.audit_capture();
create trigger breakdown_template_node_si_audit_capture
  after insert or update or delete on core.breakdown_template_node_survey_item
  for each row execute function private.audit_capture();

-- Wave 2 (H-12): Enable RLS and read policies on all 37 core catalogue tables
alter table core.administration_type enable row level security;
alter table core.class_status enable row level security;
alter table core.ship_status enable row level security;
alter table core.certificate_status enable row level security;
alter table core.certificate_validity_type enable row level security;
alter table core.certificate_category enable row level security;
alter table core.certificate_internal_category enable row level security;
alter table core.certificate_action enable row level security;
alter table core.survey_audit_status enable row level security;
alter table core.finding_type enable row level security;
alter table core.finding_status enable row level security;
alter table core.classification_society enable row level security;
alter table core.vessel_type_iacs enable row level security;
alter table core.vessel_type_mms enable row level security;
alter table core.certificate_type enable row level security;
alter table core.survey_audit_type enable row level security;
alter table core.flag enable row level security;
alter table core.certificate_template enable row level security;
alter table core.survey_audit_catalog enable row level security;
alter table core.checklist_template enable row level security;
alter table core.checklist_result enable row level security;
alter table core.breakdown_node_kind enable row level security;
alter table core.space_type enable row level security;
alter table core.equipment_type enable row level security;
alter table core.breakdown_change_reason enable row level security;
alter table core.breakdown_template enable row level security;
alter table core.breakdown_template_ship_type enable row level security;
alter table core.breakdown_template_node_survey_item enable row level security;
alter table core.breakdown_template_node enable row level security;
alter table core.breakdown_template_node_particular enable row level security;
alter table core.checklist_section enable row level security;
alter table core.checklist_item enable row level security;
alter table core.checklist_template_version enable row level security;
alter table core.checklist_item_particular enable row level security;
alter table core.checklist_section_condition enable row level security;
alter table core.checklist_section_include enable row level security;
alter table core.checklist_item_condition enable row level security;
alter table core.survey_preparation_section enable row level security;
alter table core.survey_preparation enable row level security;
alter table core.survey_documentation enable row level security;
alter table core.notation_group enable row level security;
alter table core.notation_group_rendering enable row level security;
alter table core.class_notation enable row level security;
alter table core.notation_compatibility enable row level security;
alter table core.class_notation_parameter enable row level security;
alter table core.class_notation_ship_type enable row level security;
alter table core.class_notation_survey_requirement enable row level security;
alter table core.notation_status_reason enable row level security;
alter table core.report_workflow_type enable row level security;
alter table core.report_document_requirement enable row level security;
alter table core.report_amendment_reason enable row level security;

create policy administration_type_read on core.administration_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_status_read on core.class_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy ship_status_read on core.ship_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_status_read on core.certificate_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_validity_type_read on core.certificate_validity_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_category_read on core.certificate_category
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_internal_category_read on core.certificate_internal_category
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_action_read on core.certificate_action
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_audit_status_read on core.survey_audit_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy finding_type_read on core.finding_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy finding_status_read on core.finding_status
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy classification_society_read on core.classification_society
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy vessel_type_iacs_read on core.vessel_type_iacs
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy vessel_type_mms_read on core.vessel_type_mms
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_type_read on core.certificate_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_audit_type_read on core.survey_audit_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_read on core.flag
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy certificate_template_read on core.certificate_template
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_audit_catalog_read on core.survey_audit_catalog
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_template_read on core.checklist_template
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_result_read on core.checklist_result
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_node_kind_read on core.breakdown_node_kind
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy space_type_read on core.space_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy equipment_type_read on core.equipment_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_change_reason_read on core.breakdown_change_reason
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_read on core.breakdown_template
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_ship_type_read on core.breakdown_template_ship_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_node_survey_item_read on core.breakdown_template_node_survey_item
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_node_read on core.breakdown_template_node
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy breakdown_template_node_particular_read on core.breakdown_template_node_particular
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_section_read on core.checklist_section
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_item_read on core.checklist_item
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_item_particular_read on core.checklist_item_particular
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_template_version_read on core.checklist_template_version
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_section_condition_read on core.checklist_section_condition
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_section_include_read on core.checklist_section_include
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy checklist_item_condition_read on core.checklist_item_condition
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_preparation_section_read on core.survey_preparation_section
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_preparation_read on core.survey_preparation
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy survey_documentation_read on core.survey_documentation
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_group_read on core.notation_group
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_group_rendering_read on core.notation_group_rendering
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_read on core.class_notation
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_compatibility_read on core.notation_compatibility
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_parameter_read on core.class_notation_parameter
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_ship_type_read on core.class_notation_ship_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy class_notation_survey_requirement_read on core.class_notation_survey_requirement
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy notation_status_reason_read on core.notation_status_reason
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on
  core.administration_type,
  core.class_status,
  core.ship_status,
  core.certificate_status,
  core.certificate_validity_type,
  core.certificate_category,
  core.certificate_internal_category,
  core.certificate_action,
  core.survey_audit_status,
  core.finding_type,
  core.finding_status,
  core.classification_society,
  core.vessel_type_iacs,
  core.vessel_type_mms,
  core.certificate_type,
  core.survey_audit_type,
  core.flag,
  core.certificate_template,
  core.survey_audit_catalog,
  core.checklist_template,
  core.checklist_result,
  core.breakdown_node_kind,
  core.space_type,
  core.equipment_type,
  core.breakdown_change_reason,
  core.breakdown_template,
  core.breakdown_template_ship_type,
  core.breakdown_template_node_survey_item,
  core.breakdown_template_node,
  core.breakdown_template_node_particular,
  core.checklist_section,
  core.checklist_item,
  core.checklist_template_version,
  core.checklist_item_particular,
  core.checklist_section_condition,
  core.checklist_section_include,
  core.checklist_item_condition,
  core.survey_preparation_section,
  core.survey_preparation,
  core.survey_documentation,
  core.notation_group,
  core.notation_group_rendering,
  core.class_notation,
  core.class_notation_parameter,
  core.class_notation_ship_type,
  core.class_notation_survey_requirement,
  core.notation_compatibility,
  core.notation_status_reason
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create policy report_workflow_type_read on core.report_workflow_type
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy report_document_requirement_read on core.report_document_requirement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy report_amendment_reason_read on core.report_amendment_reason
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create trigger report_workflow_type_audit_capture
  after insert or update or delete on core.report_workflow_type
  for each row execute function private.audit_capture();

create trigger report_document_requirement_audit_capture
  after insert or update or delete on core.report_document_requirement
  for each row execute function private.audit_capture();

create trigger report_amendment_reason_audit_capture
  after insert or update or delete on core.report_amendment_reason
  for each row execute function private.audit_capture();

create trigger checklist_template_audit_capture
  after insert or update or delete on core.checklist_template
  for each row execute function private.audit_capture();

create trigger checklist_result_audit_capture
  after insert or update or delete on core.checklist_result
  for each row execute function private.audit_capture();

create trigger checklist_template_version_audit_capture
  after insert or update or delete on core.checklist_template_version
  for each row execute function private.audit_capture();

create trigger checklist_section_audit_capture
  after insert or update or delete on core.checklist_section
  for each row execute function private.audit_capture();

create trigger checklist_item_audit_capture
  after insert or update or delete on core.checklist_item
  for each row execute function private.audit_capture();

create trigger checklist_item_particular_audit_capture
  after insert or update or delete on core.checklist_item_particular
  for each row execute function private.audit_capture();

create trigger checklist_section_condition_audit_capture
  after insert or update or delete on core.checklist_section_condition
  for each row execute function private.audit_capture();

create trigger checklist_section_include_audit_capture
  after insert or update or delete on core.checklist_section_include
  for each row execute function private.audit_capture();

create trigger checklist_item_condition_audit_capture
  after insert or update or delete on core.checklist_item_condition
  for each row execute function private.audit_capture();

create trigger checklist_section_immutable_tr
  before insert or update or delete on core.checklist_section
  for each row execute function private.assert_template_version_draft();

create trigger checklist_item_immutable_tr
  before insert or update or delete on core.checklist_item
  for each row execute function private.assert_template_version_draft();

create trigger checklist_item_particular_immutable_tr
  before insert or update or delete on core.checklist_item_particular
  for each row execute function private.assert_template_version_draft();

create trigger checklist_section_condition_immutable_tr
  before insert or update or delete on core.checklist_section_condition
  for each row execute function private.assert_template_version_draft();

create trigger checklist_section_include_immutable_tr
  before insert or update or delete on core.checklist_section_include
  for each row execute function private.assert_template_version_draft();

create trigger checklist_item_condition_immutable_tr
  before insert or update or delete on core.checklist_item_condition
  for each row execute function private.assert_template_version_draft();

grant select on
  core.report_workflow_type,
  core.report_document_requirement,
  core.report_amendment_reason
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- ADR-0041: Flag Delegation 3-Grid Authorization Matrix
-- =============================================================================
-- Clean native schema:
--   - Reference catalogs: core.certificate_document_outcome, core.maritime_convention,
--     core.plan_approval_type (linked to core.certificate_type)
--   - Background IMO ratification guardrails: core.flag_convention_applicability
--   - Flag Agreement header (single four-eyes approval per revision):
--     core.ro_delegation_instrument
--   - 3 Authorization Matrices per Flag Agreement:
--       1. core.flag_cert_matrix   (-> core.certificate_type)
--       2. core.flag_survey_matrix (-> core.survey_audit_catalog)
--       3. core.flag_plan_matrix   (-> core.plan_approval_type)
-- Individual personnel delegation remains strictly in qual.flag_authorization.

create table core.certificate_document_outcome (
  code text primary key,
  name text not null,
  description text not null,
  is_statutory_certificate boolean not null default false,
  creates_vessel_certificate boolean not null default false,
  is_active boolean not null default true
);

create table core.plan_approval_type (
  code text primary key,
  name text not null,
  category text not null check (category in ('stability', 'fire_safety', 'lsa', 'pollution', 'security', 'cargo', 'structural', 'energy_efficiency', 'cyber_resilience', 'other')),
  certificate_type_code varchar(10) references core.certificate_type (code) on delete restrict,
  convention_code text references core.maritime_convention (code) on delete restrict,
  flag_code varchar(3) references core.flag (code) on delete restrict,
  description text,
  is_active boolean not null default true
);
create index plan_approval_type_cert_ix on core.plan_approval_type (certificate_type_code);
create index plan_approval_type_flag_ix on core.plan_approval_type (flag_code) where flag_code is not null;

create table core.flag_convention_applicability (
  id uuid not null default uuidv7() primary key,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  convention_code text not null references core.maritime_convention (code) on delete restrict,
  party_status text not null check (party_status in ('party', 'non_party', 'territorial_extension', 'denounced', 'unknown')),
  entry_into_force_date date,
  effective_period tstzrange not null,
  domestic_legislation_ref text,
  notes text,
  source_document_id uuid references core.document (id) on delete set null,
  status text not null default 'draft' check (status in ('draft', 'pending_review', 'active', 'suspended', 'superseded')),
  version_no integer not null default 1 check (version_no >= 1),
  supersedes_id uuid references core.flag_convention_applicability (id) on delete set null,
  created_by uuid,
  created_at timestamptz not null default now(),
  submitted_by uuid,
  submitted_at timestamptz,
  approved_by uuid,
  approved_at timestamptz,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_conv_app_period_ck check (not isempty(effective_period)),
  constraint flag_conv_app_four_eyes_ck check (
    status <> 'active'
    or (
      approved_by is not null
      and approved_at is not null
      and (submitted_by is null or approved_by <> submitted_by)
      and (created_by is null or approved_by <> created_by)
    )
  )
);
create index flag_conv_app_flag_conv_ix on core.flag_convention_applicability (flag_code, convention_code, status);
create index flag_conv_app_period_gist on core.flag_convention_applicability using gist (effective_period);

create table core.ro_delegation_instrument (
  id uuid not null default uuidv7() primary key,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  instrument_type text not null check (instrument_type in ('ro_agreement', 'addendum', 'circular', 'authorization_letter', 'suspension_notice')),
  reference_no text not null,
  title text not null,
  signed_date date,
  effective_period tstzrange not null,
  contact_name text,
  contact_email text,
  contact_phone text,
  source_document_id uuid references core.document (id) on delete set null,
  status text not null default 'draft' check (status in ('draft', 'pending_review', 'active', 'suspended', 'superseded')),
  suspension_reason text,
  suspended_at timestamptz,
  suspended_by uuid,
  version_no integer not null default 1 check (version_no >= 1),
  supersedes_id uuid references core.ro_delegation_instrument (id) on delete set null,
  created_by uuid,
  created_at timestamptz not null default now(),
  submitted_by uuid,
  submitted_at timestamptz,
  approved_by uuid,
  approved_at timestamptz,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint ro_delegation_instrument_period_ck check (not isempty(effective_period)),
  constraint ro_delegation_instrument_four_eyes_ck check (
    status <> 'active'
    or (
      approved_by is not null
      and approved_at is not null
      and (submitted_by is null or approved_by <> submitted_by)
      and (created_by is null or approved_by <> created_by)
    )
  )
);
create index ro_delegation_instrument_flag_status_ix on core.ro_delegation_instrument (flag_code, status);
create index ro_delegation_instrument_period_gist on core.ro_delegation_instrument using gist (effective_period);

create table core.flag_cert_matrix (
  id uuid not null default uuidv7() primary key,
  instrument_id uuid not null references core.ro_delegation_instrument (id) on delete cascade,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  cert_code varchar(10) not null references core.certificate_type (code) on delete restrict,
  convention_code text references core.maritime_convention (code) on delete restrict,
  document_outcome_code text not null default 'CONVENTION_CERT' references core.certificate_document_outcome (code) on delete restrict,
  full_term_auth text not null default 'none' check (full_term_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  short_term_auth text not null default 'none' check (short_term_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  conditional_auth text not null default 'none' check (conditional_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  endorse_auth text not null default 'none' check (endorse_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  extend_auth text not null default 'none' check (extend_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  exemption_auth text not null default 'none' check (exemption_auth in ('full', 'case_by_case', 'admin_only', 'none')),
  template_code varchar(10) references core.certificate_template (code) on delete set null,
  max_validity_months integer check (max_validity_months is null or max_validity_months > 0),
  ship_type_iacs varchar(2) references core.vessel_type_iacs (code) on delete restrict,
  min_gt numeric(12, 2),
  max_gt numeric(12, 2),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_cert_matrix_uk unique (instrument_id, cert_code),
  constraint flag_cert_matrix_gt_ck check (min_gt is null or max_gt is null or min_gt <= max_gt)
);
create index flag_cert_matrix_flag_cert_ix on core.flag_cert_matrix (flag_code, cert_code);

create table core.flag_survey_matrix (
  id uuid not null default uuidv7() primary key,
  instrument_id uuid not null references core.ro_delegation_instrument (id) on delete cascade,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete restrict,
  auth_level text not null default 'none' check (auth_level in ('full', 'case_by_case', 'none')),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_survey_matrix_uk unique (instrument_id, survey_catalog_id)
);
create index flag_survey_matrix_flag_cat_ix on core.flag_survey_matrix (flag_code, survey_catalog_id);

create table core.flag_plan_matrix (
  id uuid not null default uuidv7() primary key,
  instrument_id uuid not null references core.ro_delegation_instrument (id) on delete cascade,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  plan_type_code text not null references core.plan_approval_type (code) on delete restrict,
  auth_level text not null default 'none' check (auth_level in ('full_approval', 'review_and_recommend', 'case_by_case', 'none')),
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  constraint flag_plan_matrix_uk unique (instrument_id, plan_type_code)
);
create index flag_plan_matrix_flag_plan_ix on core.flag_plan_matrix (flag_code, plan_type_code);

create trigger flag_conv_app_audit_capture
  after insert or update or delete on core.flag_convention_applicability
  for each row execute function private.audit_capture();
create trigger ro_delegation_instrument_audit_capture
  after insert or update or delete on core.ro_delegation_instrument
  for each row execute function private.audit_capture();
create trigger flag_cert_matrix_audit_capture
  after insert or update or delete on core.flag_cert_matrix
  for each row execute function private.audit_capture();
create trigger flag_survey_matrix_audit_capture
  after insert or update or delete on core.flag_survey_matrix
  for each row execute function private.audit_capture();
create trigger flag_plan_matrix_audit_capture
  after insert or update or delete on core.flag_plan_matrix
  for each row execute function private.audit_capture();

alter table core.certificate_document_outcome enable row level security;
alter table core.maritime_convention enable row level security;
alter table core.plan_approval_type enable row level security;
alter table core.flag_convention_applicability enable row level security;
alter table core.ro_delegation_instrument enable row level security;
alter table core.flag_cert_matrix enable row level security;
alter table core.flag_survey_matrix enable row level security;
alter table core.flag_plan_matrix enable row level security;

create policy certificate_document_outcome_read on core.certificate_document_outcome
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy maritime_convention_read on core.maritime_convention
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy plan_approval_type_read on core.plan_approval_type
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_conv_app_read on core.flag_convention_applicability
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy ro_delegation_instrument_read on core.ro_delegation_instrument
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_cert_matrix_read on core.flag_cert_matrix
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_survey_matrix_read on core.flag_survey_matrix
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);
create policy flag_plan_matrix_read on core.flag_plan_matrix
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on
  core.certificate_document_outcome,
  core.maritime_convention,
  core.plan_approval_type
to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on
  core.flag_convention_applicability,
  core.ro_delegation_instrument,
  core.flag_cert_matrix,
  core.flag_survey_matrix,
  core.flag_plan_matrix
to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- ADR-0043: Retroactive Requirements Catalog
-- Central rule catalog, DNF applicability conditions, and affected certificates.
-- =============================================================================

create table core.retroactive_requirement (
  id uuid not null default uuidv7(),
  code varchar(60) not null,
  title varchar(250) not null,
  description text not null,
  verification_guidance text,
  source_authority text not null,
  requirement_category text not null,
  convention_code text references core.maritime_convention (code) on delete restrict,
  flag_code varchar(3) references core.flag (code) on delete restrict,
  regulatory_reference text not null,
  effective_date date not null,
  due_rule_type text not null,
  due_survey_catalog_id integer references core.survey_audit_catalog (id) on delete restrict,
  fixed_due_date date,
  not_later_than_date date,
  requires_plan_approval boolean not null default false,
  plan_approval_type_code text references core.plan_approval_type (code) on delete restrict,
  status text not null default 'draft',
  supersedes_id uuid references core.retroactive_requirement (id) on delete set null,
  approved_by uuid,
  approved_at timestamptz,
  approval_reason text,
  published_at timestamptz,
  withdrawn_by uuid,
  withdrawn_at timestamptz,
  withdrawal_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint retroactive_requirement_pk primary key (id),
  constraint retroactive_requirement_code_uk unique (code),
  constraint retroactive_requirement_source_ck check (
    source_authority in ('imo', 'iacs', 'flag', 'class_rule')
  ),
  constraint retroactive_requirement_category_ck check (
    requirement_category in ('statutory', 'class')
  ),
  constraint retroactive_requirement_due_rule_ck check (
    due_rule_type in (
      'fixed_date',
      'first_survey_on_or_after',
      'first_survey_any_on_or_after',
      'first_intermediate_or_renewal_on_or_after',
      'next_drydock_on_or_after',
      'immediate'
    )
  ),
  constraint retroactive_requirement_due_rule_fields_ck check (
    (due_rule_type = 'fixed_date' and fixed_due_date is not null)
    or (due_rule_type = 'first_survey_on_or_after' and due_survey_catalog_id is not null)
    or due_rule_type in (
      'first_survey_any_on_or_after',
      'first_intermediate_or_renewal_on_or_after',
      'next_drydock_on_or_after',
      'immediate'
    )
  ),
  constraint retroactive_requirement_status_ck check (
    status in ('draft', 'published', 'superseded', 'withdrawn')
  ),
  constraint retroactive_requirement_four_eyes_ck check (
    approved_by is null or created_by is null or approved_by <> created_by
  )
);
create index retroactive_requirement_status_ix on core.retroactive_requirement (status);
create index retroactive_requirement_effective_ix on core.retroactive_requirement (effective_date);
create index retroactive_requirement_flag_ix on core.retroactive_requirement (flag_code) where (flag_code is not null);

create table core.retroactive_requirement_condition (
  id integer generated always as identity primary key,
  retroactive_requirement_id uuid not null references core.retroactive_requirement (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  constraint retroactive_req_cond_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint retroactive_req_cond_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint retroactive_req_cond_group_ck check (condition_group >= 1)
);
create index retroactive_req_cond_req_ix on core.retroactive_requirement_condition (retroactive_requirement_id);

create table core.retroactive_requirement_certificate (
  retroactive_requirement_id uuid not null references core.retroactive_requirement (id) on delete cascade,
  certificate_type_code varchar(10) not null references core.certificate_type (code) on delete restrict,
  created_at timestamptz not null default now(),
  constraint retroactive_req_cert_pk primary key (retroactive_requirement_id, certificate_type_code)
);

alter table core.retroactive_requirement enable row level security;
alter table core.retroactive_requirement_condition enable row level security;
alter table core.retroactive_requirement_certificate enable row level security;

create policy retroactive_req_staff_read on core.retroactive_requirement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy retroactive_req_ext_read on core.retroactive_requirement
  for select to ext_user
  using (status in ('published', 'superseded'));

create policy retroactive_req_cond_staff_read on core.retroactive_requirement_condition
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy retroactive_req_cert_read on core.retroactive_requirement_certificate
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on core.retroactive_requirement, core.retroactive_requirement_certificate to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on core.retroactive_requirement_condition to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

alter table core.certificate_template
  add constraint certificate_template_doc_outcome_fk
  foreign key (document_outcome_code) references core.certificate_document_outcome (code);

create trigger certificate_template_stamp
  before insert or update on core.certificate_template
  for each row execute function private.stamp();

create trigger certificate_template_audit_capture
  after insert or update or delete on core.certificate_template
  for each row execute function private.audit_capture();

alter table core.certificate_template enable row level security;

create policy certificate_template_staff_read on core.certificate_template
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

-- ---------------------------------------------------------------------------
-- ADR-0046: Declarative certificate applicability conditions (DNF groups)
-- Mirrors core.retroactive_requirement_condition (ADR-0043).
-- ---------------------------------------------------------------------------
create table core.certificate_type_applicability_condition (
  id integer generated always as identity primary key,
  certificate_type_code varchar(10) not null references core.certificate_type (code) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  clause_reference varchar(120),
  created_at timestamptz not null default current_timestamp,
  constraint cert_type_app_cond_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint cert_type_app_cond_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint cert_type_app_cond_group_ck check (condition_group >= 1)
);
create index cert_type_app_cond_cert_ix
  on core.certificate_type_applicability_condition (certificate_type_code, condition_group);

alter table core.certificate_type_applicability_condition enable row level security;

create policy cert_type_app_cond_read on core.certificate_type_applicability_condition
  for select to ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on core.certificate_type_applicability_condition to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- Additive Standing Rules for Class Admission, Transfer & Readmission (Layer 3)
-- Strictly additive overlay evaluated on top of mandatory IACS PR1A/PR1C/PR1D/PR12/PR28 baseline.
-- =============================================================================
create table core.class_admission_standing_rule (
  id uuid not null default uuidv7(),
  rule_code varchar(60) not null,
  entry_route text not null default 'any',
  statutory_route text not null default 'any',
  procedure_code varchar(20) not null,
  procedure_revision varchar(20) not null default 'Society Policy',
  clause_reference varchar(60) not null,
  kind text not null,
  blocks_stage text not null default 'interim',
  owner_department_type text not null default 'ho_toca',
  responsible_society text not null default 'gaining',
  mandatory boolean not null default true,
  survey_catalog_id integer references core.survey_audit_catalog (id) on delete set null,
  cert_code varchar(10) references core.certificate_type (code) on delete set null,
  description text not null,
  evidence_required text,
  effective_from date not null default current_date,
  effective_to date,
  is_active boolean not null default true,
  created_at timestamptz not null default current_timestamp,
  created_by uuid,
  updated_at timestamptz not null default current_timestamp,
  updated_by uuid,
  row_version int not null default 1,
  constraint class_adm_sr_pk primary key (id),
  constraint class_adm_sr_code_uk unique (rule_code),
  constraint class_adm_sr_entry_ck check (
    entry_route in ('any', 'pr1a', 'pr1a_delivery', 'pr1d', 'readmission', 'flag_change_only', 'ho_review')
  ),
  constraint class_adm_sr_stat_ck check (
    statutory_route in ('any', 'pr12', 'pr28', 'none')
  ),
  constraint class_adm_sr_kind_ck check (
    kind in ('class_survey', 'statutory_survey', 'plan_appraisal', 'document_review', 'overdue_clearance', 'condition_carryover', 'flag_notification', 'record_review')
  ),
  constraint class_adm_sr_blocks_ck check (
    blocks_stage in ('interim', 'full_term', 'statutory_certificate', 'none')
  ),
  constraint class_adm_sr_dept_ck check (
    owner_department_type in ('ho_toca', 'plan_approval_centre', 'local_office')
  ),
  constraint class_adm_sr_resp_ck check (
    responsible_society in ('gaining', 'losing', 'flag', 'owner')
  ),
  constraint class_adm_sr_eff_ck check (
    effective_to is null or effective_from <= effective_to
  )
);
create index class_adm_sr_active_ix
  on core.class_admission_standing_rule (is_active, entry_route, statutory_route);

alter table core.class_admission_standing_rule enable row level security;

create policy class_adm_sr_read on core.class_admission_standing_rule
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_sysadmin
  using (true);

grant select on core.class_admission_standing_rule to
  int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_sysadmin;

-- Ship-level applicability conditions for Layer 3 standing rules
-- (5th consumer of the unified 31-type condition engine: OR across condition_group, AND within group).
create table core.class_admission_standing_rule_condition (
  id integer generated always as identity primary key,
  standing_rule_id uuid not null references core.class_admission_standing_rule (id) on delete cascade,
  condition_type varchar(40) not null,
  condition_operator varchar(10) not null default 'eq',
  condition_value text not null,
  condition_group integer not null default 1,
  created_at timestamptz not null default current_timestamp,
  created_by uuid,
  constraint class_adm_sr_cond_type_ck check (
    condition_type in (
      'vessel_type_iacs',
      'vessel_type_mms',
      'flag_code',
      'gt_gte',
      'gt_lt',
      'dwt_gte',
      'dwt_lt',
      'length_gte',
      'length_lt',
      'length_oa_gte',
      'length_oa_lt',
      'keel_laid_on_or_after',
      'keel_laid_before',
      'contract_date_on_or_after',
      'contract_date_before',
      'build_date_on_or_after',
      'build_date_before',
      'ship_age_gte',
      'ship_age_lt',
      'certificate_code',
      'notation_code',
      'space_type',
      'equipment_type',
      'is_international_voyage',
      'is_commercial',
      'is_inland_waterway',
      'max_passengers_gt',
      'max_passengers_lte',
      'certified_persons_gt',
      'has_ballast_water_tanks',
      'is_self_propelled',
      'propulsion_power_kw_gt'
    )
  ),
  constraint class_adm_sr_cond_op_ck check (
    condition_operator in ('eq', 'neq', 'in', 'not_in')
  ),
  constraint class_adm_sr_cond_grp_ck check (condition_group > 0)
);
create index class_adm_sr_cond_rule_grp_ix
  on core.class_admission_standing_rule_condition (standing_rule_id, condition_group);

alter table core.class_admission_standing_rule_condition enable row level security;

create policy class_adm_sr_cond_read on core.class_admission_standing_rule_condition
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator,
                int_manager, int_compliance, int_sysadmin
  using (true);

grant select on core.class_admission_standing_rule_condition to
  int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_sysadmin;

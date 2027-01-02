-- ===== schema: pa =====

set local search_path = '';

-- ----- source: db/src/pa/main.sql -----

-- Schema `pa`: Plan Approval Management (ADR-0046)
-- PA-3: pa.ship_scope_map, pa.project_no_seq, pa.project, pa.project_party,
--       pa.construction_contract, pa.project_vessel

create sequence pa.project_no_seq;

create table pa.ship_scope_map (
  type_mms varchar(2) primary key,
  section text not null default 'plan_approval',
  col_code text not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_scope_map_section_ck check (section = 'plan_approval'),
  constraint ship_scope_map_col_fk foreign key (section, col_code)
    references qual.matrix_column (section, code)
);

create trigger ship_scope_map_stamp
  before insert or update on pa.ship_scope_map
  for each row execute function private.stamp();

create trigger ship_scope_map_audit
  after insert or update or delete on pa.ship_scope_map
  for each row execute function private.audit_capture();

alter table pa.ship_scope_map enable row level security;

create policy ship_scope_map_select on pa.ship_scope_map
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (true);

grant select on pa.ship_scope_map to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ---------------------------------------------------------------------------
-- pa.project
-- ---------------------------------------------------------------------------
create table pa.project (
  id uuid primary key default uuidv7(),
  project_no text not null,
  project_kind text not null,
  title varchar(200) not null,
  office_unit_id uuid not null,
  handling_unit_id uuid not null,
  class_admission_requirement_id uuid,
  status text not null default 'open',
  closed_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint project_no_uk unique (project_no),
  constraint project_kind_ck check (project_kind in ('newbuilding', 'alteration', 'class_admission')),
  constraint project_status_ck check (status in ('open', 'on_hold', 'closed', 'cancelled')),
  constraint project_admission_ck check ((project_kind = 'class_admission') = (class_admission_requirement_id is not null)),
  constraint project_admission_uk unique (class_admission_requirement_id),
  constraint project_closed_reason_ck check (
    status not in ('closed', 'cancelled')
    or length(btrim(coalesce(closed_reason, ''))) >= 3
  ),
  constraint project_office_unit_fk foreign key (office_unit_id) references core.org_unit (id),
  constraint project_handling_unit_fk foreign key (handling_unit_id) references core.org_unit (id),
  constraint project_admission_req_fk foreign key (class_admission_requirement_id)
    references survey.class_admission_requirement (id)
);

create index project_handling_status_ix on pa.project (handling_unit_id, status);
create index project_office_status_ix on pa.project (office_unit_id, status);

create trigger project_stamp
  before insert or update on pa.project
  for each row execute function private.stamp();

create trigger project_audit
  after insert or update or delete on pa.project
  for each row execute function private.audit_capture();

alter table pa.project enable row level security;

create policy project_select on pa.project
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(id));

grant select on pa.project to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ---------------------------------------------------------------------------
-- pa.project_party
-- ---------------------------------------------------------------------------
create table pa.project_party (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  org_id uuid not null,
  party_role text not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint project_party_role_ck check (party_role in ('applicant', 'builder', 'designer', 'owner')),
  constraint project_party_uk unique (project_id, org_id, party_role),
  constraint project_party_project_fk foreign key (project_id) references pa.project (id),
  constraint project_party_org_fk foreign key (org_id) references party.organization (id)
);

create index project_party_org_ix on pa.project_party (org_id, project_id);

create trigger project_party_stamp
  before insert or update on pa.project_party
  for each row execute function private.stamp();

create trigger project_party_audit
  after insert or update or delete on pa.project_party
  for each row execute function private.audit_capture();

alter table pa.project_party enable row level security;

create policy project_party_select on pa.project_party
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.project_party to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ---------------------------------------------------------------------------
-- pa.construction_contract (IACS PR 29)
-- ---------------------------------------------------------------------------
create table pa.construction_contract (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  contract_kind text not null,
  contract_ref text not null,
  signed_date date not null,
  parent_contract_id uuid,
  class_rules_edition text not null,
  evidence_document_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint contract_kind_ck check (contract_kind in ('original', 'amendment_additional_vessels', 'type_change')),
  constraint contract_parent_ck check ((contract_kind = 'original') = (parent_contract_id is null)),
  constraint contract_ref_uk unique (project_id, contract_ref),
  constraint contract_project_fk foreign key (project_id) references pa.project (id),
  constraint contract_parent_fk foreign key (parent_contract_id) references pa.construction_contract (id),
  constraint contract_evidence_doc_fk foreign key (evidence_document_id) references core.document (id)
);

create index construction_contract_project_ix on pa.construction_contract (project_id);

create trigger construction_contract_stamp
  before insert or update on pa.construction_contract
  for each row execute function private.stamp();

create trigger construction_contract_audit
  after insert or update or delete on pa.construction_contract
  for each row execute function private.audit_capture();

alter table pa.construction_contract enable row level security;

create policy construction_contract_select on pa.construction_contract
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.construction_contract to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ---------------------------------------------------------------------------
-- pa.project_vessel
-- ---------------------------------------------------------------------------
create table pa.project_vessel (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  ship_id uuid not null,
  contract_id uuid,
  contract_basis text,
  option_exercised_date date,
  rules_edition text not null,
  basis_note text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint project_vessel_uk unique (project_id, ship_id),
  constraint project_vessel_basis_ck check (
    (contract_id is null and contract_basis is null and option_exercised_date is null)
    or (contract_id is not null and contract_basis = 'contract_vessel' and option_exercised_date is null)
    or (contract_id is not null and contract_basis = 'exercised_option' and option_exercised_date is not null)
  ),
  constraint project_vessel_project_fk foreign key (project_id) references pa.project (id),
  constraint project_vessel_ship_fk foreign key (ship_id) references fleet.ship (id),
  constraint project_vessel_contract_fk foreign key (contract_id) references pa.construction_contract (id)
);

create index project_vessel_ship_ix on pa.project_vessel (ship_id);
create index project_vessel_contract_ix on pa.project_vessel (contract_id);

create trigger project_vessel_stamp
  before insert or update on pa.project_vessel
  for each row execute function private.stamp();

create trigger project_vessel_audit
  after insert or update or delete on pa.project_vessel
  for each row execute function private.audit_capture();

alter table pa.project_vessel enable row level security;

create policy project_vessel_select on pa.project_vessel
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.project_vessel to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ============================================================================
-- PA-4: pa.project_discipline & pa.project_discipline_member (project-oriented)
-- ============================================================================
create table pa.project_discipline (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  discipline_row_code text not null,
  description text,
  status text not null default 'open',
  lead_user_id uuid,
  reviewer_user_id uuid,
  closed_at timestamptz,
  closed_by uuid,
  close_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint project_discipline_project_fk foreign key (project_id) references pa.project (id),
  constraint project_discipline_row_fk foreign key (discipline_row_code) references qual.matrix_row (code),
  constraint project_discipline_lead_fk foreign key (lead_user_id) references iam.app_user (id),
  constraint project_discipline_reviewer_fk foreign key (reviewer_user_id) references iam.app_user (id),
  constraint project_discipline_closed_by_fk foreign key (closed_by) references iam.app_user (id),
  constraint project_discipline_status_ck check (status in ('open', 'closed')),
  constraint project_discipline_sod_ck check (
    lead_user_id is null or reviewer_user_id is null or lead_user_id <> reviewer_user_id
  )
);

create index project_discipline_project_ix on pa.project_discipline (project_id, discipline_row_code);
create index project_discipline_lead_ix on pa.project_discipline (lead_user_id) where lead_user_id is not null;
create index project_discipline_reviewer_ix on pa.project_discipline (reviewer_user_id) where reviewer_user_id is not null;

create or replace function pa.project_discipline_validate()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function pa.project_discipline_validate() from public;

create trigger project_discipline_validate_trg
  before insert or update on pa.project_discipline
  for each row execute function pa.project_discipline_validate();

create trigger project_discipline_stamp
  before insert or update on pa.project_discipline
  for each row execute function private.stamp();

create trigger project_discipline_audit
  after insert or update or delete on pa.project_discipline
  for each row execute function private.audit_capture();

alter table pa.project_discipline enable row level security;

create policy project_discipline_select on pa.project_discipline
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.project_discipline to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.project_discipline_member (
  discipline_id uuid not null,
  user_id uuid not null,
  member_role text not null default 'participant',
  added_at timestamptz not null default now(),
  added_by uuid,
  constraint project_discipline_member_pk primary key (discipline_id, user_id),
  constraint project_discipline_member_disc_fk foreign key (discipline_id) references pa.project_discipline (id) on delete cascade,
  constraint project_discipline_member_user_fk foreign key (user_id) references iam.app_user (id),
  constraint project_discipline_member_added_by_fk foreign key (added_by) references iam.app_user (id),
  constraint project_discipline_member_role_ck check (member_role in ('participant', 'trainee'))
);

create index project_discipline_member_user_ix on pa.project_discipline_member (user_id);

create trigger project_discipline_member_audit
  after insert or update or delete on pa.project_discipline_member
  for each row execute function private.audit_capture();

alter table pa.project_discipline_member enable row level security;

create policy project_discipline_member_select on pa.project_discipline_member
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    exists (
      select 1 from pa.project_discipline pd
       where pd.id = discipline_id
         and private.pa_can_read_project(pd.project_id)
    )
  );

grant select on pa.project_discipline_member to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ============================================================================
-- PA-5: pa.document, pa.submission, pa.document_revision, pa.revision_vessel
-- ============================================================================
create table pa.document (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  document_no text not null,
  title varchar(300) not null,
  discipline_row_code text not null,
  plan_type_code text,
  purpose text not null default 'approval',
  primary_discipline_id uuid not null,
  default_vessel_scope text not null default 'all',
  alteration_basis_kind text,
  alteration_basis_date date,
  alteration_rules_edition text,
  core_document_id uuid,
  status text not null default 'active',
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint document_no_uk unique (project_id, document_no),
  constraint document_core_uk unique (core_document_id),
  constraint document_purpose_ck check (purpose in ('approval', 'information')),
  constraint document_status_ck check (status in ('active', 'cancelled')),
  constraint document_scope_ck check (default_vessel_scope in ('all', 'selected')),
  constraint document_alteration_ck check (
    (alteration_basis_kind is null and alteration_basis_date is null and alteration_rules_edition is null)
    or (
      alteration_basis_kind in ('alteration_contract', 'submission')
      and alteration_basis_date is not null
      and alteration_rules_edition is not null
      and default_vessel_scope = 'selected'
    )
  ),
  constraint document_project_fk foreign key (project_id) references pa.project (id),
  constraint document_plan_type_fk foreign key (plan_type_code) references core.plan_approval_type (code),
  constraint document_primary_discipline_fk foreign key (primary_discipline_id) references pa.project_discipline (id),
  constraint document_core_doc_fk foreign key (core_document_id) references core.document (id)
);

create index document_project_status_ix on pa.document (project_id, status);
create index document_primary_discipline_ix on pa.document (primary_discipline_id);

create trigger document_stamp
  before insert or update on pa.document
  for each row execute function private.stamp();

create trigger document_audit
  after insert or update or delete on pa.document
  for each row execute function private.audit_capture();

alter table pa.document enable row level security;

create policy document_select on pa.document
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.document to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.submission (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  submission_no int not null,
  transmittal_ref text,
  submitted_by_org_id uuid,
  status text not null default 'draft',
  submitted_at timestamptz,
  acknowledged_at timestamptz,
  acknowledged_by uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint submission_uk unique (project_id, submission_no),
  constraint submission_status_ck check (status in ('draft', 'submitted', 'acknowledged')),
  constraint submission_project_fk foreign key (project_id) references pa.project (id),
  constraint submission_org_fk foreign key (submitted_by_org_id) references party.organization (id)
);

create index submission_project_status_ix on pa.submission (project_id, status);

create trigger submission_stamp
  before insert or update on pa.submission
  for each row execute function private.stamp();

create trigger submission_audit
  after insert or update or delete on pa.submission
  for each row execute function private.audit_capture();

alter table pa.submission enable row level security;

create policy submission_select on pa.submission
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.submission to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.document_revision (
  id uuid primary key default uuidv7(),
  document_id uuid not null,
  revision_label text not null,
  core_version_id uuid not null,
  stamped_core_version_id uuid,
  stamped_at timestamptz,
  stamped_by uuid,
  submission_id uuid not null,
  status text not null default 'submitted',
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint document_revision_label_uk unique (document_id, revision_label),
  constraint document_revision_version_uk unique (core_version_id),
  constraint document_revision_stamped_version_uk unique (stamped_core_version_id),
  constraint document_revision_stamped_distinct_ck check (stamped_core_version_id is null or stamped_core_version_id <> core_version_id),
  constraint document_revision_label_ck check (revision_label ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,9}$'),
  constraint document_revision_status_ck check (status in ('submitted', 'under_review', 'disposed', 'superseded', 'withdrawn')),
  constraint document_revision_doc_fk foreign key (document_id) references pa.document (id),
  constraint document_revision_version_fk foreign key (core_version_id) references core.document_version (id),
  constraint document_revision_stamped_version_fk foreign key (stamped_core_version_id) references core.document_version (id),
  constraint document_revision_submission_fk foreign key (submission_id) references pa.submission (id)
);

create index document_revision_submission_ix on pa.document_revision (submission_id);

create trigger document_revision_stamp
  before insert or update on pa.document_revision
  for each row execute function private.stamp();

create trigger document_revision_audit
  after insert or update or delete on pa.document_revision
  for each row execute function private.audit_capture();

alter table pa.document_revision enable row level security;

create policy document_revision_select on pa.document_revision
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    exists (
      select 1 from pa.document d
       where d.id = document_id
         and private.pa_can_read_project(d.project_id)
    )
  );

grant select on pa.document_revision to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.revision_vessel (
  revision_id uuid not null,
  project_vessel_id uuid not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint revision_vessel_pk primary key (revision_id, project_vessel_id),
  constraint revision_vessel_rev_fk foreign key (revision_id) references pa.document_revision (id),
  constraint revision_vessel_pv_fk foreign key (project_vessel_id) references pa.project_vessel (id)
);

create index revision_vessel_pv_ix on pa.revision_vessel (project_vessel_id);

create trigger revision_vessel_audit
  after insert or update or delete on pa.revision_vessel
  for each row execute function private.audit_capture();

alter table pa.revision_vessel enable row level security;

create policy revision_vessel_select on pa.revision_vessel
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    exists (
      select 1 from pa.project_vessel pv
       where pv.id = project_vessel_id
         and private.pa_can_read_project(pv.project_id)
    )
  );

grant select on pa.revision_vessel to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


-- ============================================================================
-- PA-6: Review Comments, Applicant Responses & Cross-Discipline Consultations
-- ============================================================================

create table pa.comment (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  document_id uuid not null,
  revision_id uuid not null,
  discipline_id uuid,
  comment_no integer not null,
  severity text not null,
  rule_reference text,
  title text not null,
  body text not null,
  status text not null default 'open',
  raised_by uuid not null,
  raised_at timestamptz not null default now(),
  closed_by uuid,
  closed_at timestamptz,
  closure_note text,
  resolved_in_revision_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint comment_project_fk foreign key (project_id) references pa.project (id),
  constraint comment_document_fk foreign key (document_id) references pa.document (id),
  constraint comment_revision_fk foreign key (revision_id) references pa.document_revision (id),
  constraint comment_discipline_fk foreign key (discipline_id) references pa.project_discipline (id),
  constraint comment_raised_by_fk foreign key (raised_by) references iam.app_user (id),
  constraint comment_closed_by_fk foreign key (closed_by) references iam.app_user (id),
  constraint comment_resolved_rev_fk foreign key (resolved_in_revision_id) references pa.document_revision (id),
  constraint comment_doc_no_uk unique (document_id, comment_no),
  constraint comment_no_ck check (comment_no >= 1),
  constraint comment_severity_ck check (
    severity in ('non_conformity', 'observation', 'for_information', 'survey_attention')
  ),
  constraint comment_status_ck check (
    status in ('open', 'responded', 'closed', 'carried_to_survey', 'withdrawn')
  )
);

create index comment_project_ix on pa.comment (project_id);
create index comment_document_ix on pa.comment (document_id);
create index comment_revision_ix on pa.comment (revision_id);
create index comment_status_ix on pa.comment (project_id, status);

create trigger comment_stamp
  before insert or update on pa.comment
  for each row execute function private.stamp();

create trigger comment_audit
  after insert or update or delete on pa.comment
  for each row execute function private.audit_capture();

alter table pa.comment enable row level security;

create policy comment_select on pa.comment
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.comment to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.comment_response (
  id uuid primary key default uuidv7(),
  comment_id uuid not null,
  responder_org_id uuid,
  body text not null,
  proposed_revision_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint comment_response_comment_fk foreign key (comment_id) references pa.comment (id) on delete cascade,
  constraint comment_response_org_fk foreign key (responder_org_id) references party.organization (id),
  constraint comment_response_rev_fk foreign key (proposed_revision_id) references pa.document_revision (id)
);

create index comment_response_comment_ix on pa.comment_response (comment_id);

create trigger comment_response_audit
  after insert or update or delete on pa.comment_response
  for each row execute function private.audit_capture();

alter table pa.comment_response enable row level security;

create policy comment_response_select on pa.comment_response
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    exists (
      select 1 from pa.comment c
       where c.id = comment_id
         and private.pa_can_read_project(c.project_id)
    )
  );

grant select on pa.comment_response to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.consultation (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  document_id uuid not null,
  revision_id uuid not null,
  requesting_discipline_id uuid not null,
  target_discipline_row_code text not null,
  assigned_user_id uuid,
  question text not null,
  status text not null default 'requested',
  response_text text,
  responded_by uuid,
  responded_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint consultation_project_fk foreign key (project_id) references pa.project (id),
  constraint consultation_document_fk foreign key (document_id) references pa.document (id),
  constraint consultation_revision_fk foreign key (revision_id) references pa.document_revision (id),
  constraint consultation_discipline_req_fk foreign key (requesting_discipline_id) references pa.project_discipline (id),
  constraint consultation_discipline_fk foreign key (target_discipline_row_code)
    references qual.matrix_row (code),
  constraint consultation_assigned_fk foreign key (assigned_user_id) references iam.app_user (id),
  constraint consultation_responded_fk foreign key (responded_by) references iam.app_user (id),
  constraint consultation_status_ck check (
    status in ('requested', 'in_progress', 'completed', 'cancelled')
  )
);

create index consultation_project_ix on pa.consultation (project_id);
create index consultation_revision_ix on pa.consultation (revision_id);
create index consultation_assigned_ix on pa.consultation (assigned_user_id) where assigned_user_id is not null;

create trigger consultation_stamp
  before insert or update on pa.consultation
  for each row execute function private.stamp();

create trigger consultation_audit
  after insert or update or delete on pa.consultation
  for each row execute function private.audit_capture();

alter table pa.consultation enable row level security;

create policy consultation_select on pa.consultation
  for select to
    int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (private.pa_can_read_project(project_id));

grant select on pa.consultation to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

-- ============================================================================
-- PA-7: Plan Approval Letters, Determinations & Immutability Guards
-- ============================================================================

create sequence pa.letter_no_seq start with 1 increment by 1 no cycle;

create table pa.letter (
  id uuid primary key default uuidv7(),
  project_id uuid not null,
  discipline_id uuid not null,
  letter_no text,
  letter_kind text not null default 'approval',
  status text not null default 'draft',
  title text not null,
  summary_notes text,
  prepared_by uuid not null,
  issued_by uuid,
  issued_at timestamptz,
  superseded_by_letter_id uuid,
  pdf_document_id uuid,
  pdf_version_id uuid,
  render_status text not null default 'not_requested',
  render_error text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint letter_project_fk foreign key (project_id) references pa.project (id),
  constraint letter_discipline_fk foreign key (discipline_id) references pa.project_discipline (id),
  constraint letter_prepared_by_fk foreign key (prepared_by) references iam.app_user (id),
  constraint letter_issued_by_fk foreign key (issued_by) references iam.app_user (id),
  constraint letter_superseded_fk foreign key (superseded_by_letter_id) references pa.letter (id),
  constraint letter_pdf_doc_fk foreign key (pdf_document_id) references core.document (id),
  constraint letter_pdf_ver_fk foreign key (pdf_version_id) references core.document_version (id),
  constraint letter_no_uk unique (letter_no),
  constraint letter_kind_ck check (
    letter_kind in ('approval', 'comment_sheet', 'rejection', 'superseding_approval')
  ),
  constraint letter_status_ck check (
    status in ('draft', 'issued', 'superseded', 'voided')
  ),
  constraint letter_render_status_ck check (
    render_status in ('not_requested', 'pending', 'rendered', 'failed')
  ),
  constraint letter_issued_consistency_ck check (
    (status = 'draft' and letter_no is null and issued_by is null and issued_at is null)
    or (status <> 'draft' and letter_no is not null and issued_by is not null and issued_at is not null)
  )
);

create index letter_project_ix on pa.letter (project_id);
create index letter_discipline_ix on pa.letter (discipline_id);
create index letter_status_ix on pa.letter (project_id, status);

create or replace function pa.letter_immutability_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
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

revoke all on function pa.letter_immutability_guard() from public;

create trigger letter_immutability_guard
  before update or delete on pa.letter
  for each row execute function pa.letter_immutability_guard();

create trigger letter_stamp
  before insert or update on pa.letter
  for each row execute function private.stamp();

create trigger letter_audit
  after insert or update or delete on pa.letter
  for each row execute function private.audit_capture();

alter table pa.letter enable row level security;

create policy letter_select on pa.letter
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    private.pa_can_read_project(project_id)
    and (
      private.active_role() <> 'ext_user'
      or status in ('issued', 'superseded')
    )
  );

grant select on pa.letter to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.letter_item (
  id uuid primary key default uuidv7(),
  letter_id uuid not null,
  document_id uuid not null,
  revision_id uuid not null,
  determination text not null,
  conditions_text text,
  requires_survey_verification boolean not null default false,
  verification_scope text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint letter_item_letter_fk foreign key (letter_id) references pa.letter (id) on delete cascade,
  constraint letter_item_document_fk foreign key (document_id) references pa.document (id),
  constraint letter_item_revision_fk foreign key (revision_id) references pa.document_revision (id),
  constraint letter_item_rev_uk unique (letter_id, revision_id),
  constraint letter_item_determination_ck check (
    determination in (
      'approved',
      'approved_with_comments',
      'examined_no_objection',
      'returned_for_resubmission',
      'rejected',
      'noted_for_information'
    )
  )
);

create index letter_item_letter_ix on pa.letter_item (letter_id);
create index letter_item_document_ix on pa.letter_item (document_id);
create index letter_item_revision_ix on pa.letter_item (revision_id);

create or replace function pa.letter_child_draft_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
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

revoke all on function pa.letter_child_draft_guard() from public;

create trigger letter_item_draft_guard
  before insert or update or delete on pa.letter_item
  for each row execute function pa.letter_child_draft_guard();

create trigger letter_item_stamp
  before insert or update on pa.letter_item
  for each row execute function private.stamp();

create trigger letter_item_audit
  after insert or update or delete on pa.letter_item
  for each row execute function private.audit_capture();

alter table pa.letter_item enable row level security;

create policy letter_item_select on pa.letter_item
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    exists (
      select 1 from pa.letter l
       where l.id = letter_id
         and private.pa_can_read_project(l.project_id)
         and (private.active_role() <> 'ext_user' or l.status in ('issued', 'superseded'))
    )
  );

grant select on pa.letter_item to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create table pa.item_vessel (
  letter_item_id uuid not null,
  project_vessel_id uuid not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint item_vessel_pk primary key (letter_item_id, project_vessel_id),
  constraint item_vessel_item_fk foreign key (letter_item_id) references pa.letter_item (id) on delete cascade,
  constraint item_vessel_pv_fk foreign key (project_vessel_id) references pa.project_vessel (id)
);

create index item_vessel_pv_ix on pa.item_vessel (project_vessel_id);

create trigger item_vessel_draft_guard
  before insert or update or delete on pa.item_vessel
  for each row execute function pa.letter_child_draft_guard();

create trigger item_vessel_audit
  after insert or update or delete on pa.item_vessel
  for each row execute function private.audit_capture();

alter table pa.item_vessel enable row level security;

create policy item_vessel_select on pa.item_vessel
  for select to
    ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    exists (
      select 1
        from pa.letter_item li
        join pa.letter l on l.id = li.letter_id
       where li.id = letter_item_id
         and private.pa_can_read_project(l.project_id)
         and (private.active_role() <> 'ext_user' or l.status in ('issued', 'superseded'))
    )
  );

grant select on pa.item_vessel to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


-- ============================================================================
-- PA-8: Survey Attention Verification Handover
-- ============================================================================

create table pa.survey_attention_verification (
  id uuid primary key default uuidv7(),
  letter_item_id uuid not null,
  project_vessel_id uuid not null,
  ship_id uuid not null,
  survey_job_id uuid,
  status text not null default 'open',
  verified_by uuid,
  verified_at timestamptz,
  verification_note text,
  evidence_document_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint sav_letter_item_fk foreign key (letter_item_id) references pa.letter_item (id) on delete cascade,
  constraint sav_project_vessel_fk foreign key (project_vessel_id) references pa.project_vessel (id),
  constraint sav_ship_fk foreign key (ship_id) references fleet.ship (id),
  constraint sav_survey_job_fk foreign key (survey_job_id) references survey.job (id),
  constraint sav_verified_by_fk foreign key (verified_by) references iam.app_user (id),
  constraint sav_evidence_doc_fk foreign key (evidence_document_id) references core.document (id),
  constraint sav_item_vessel_uk unique (letter_item_id, project_vessel_id),
  constraint sav_status_ck check (status in ('open', 'verified', 'waived'))
);

create index sav_ship_status_ix on pa.survey_attention_verification (ship_id, status);
create index sav_letter_item_ix on pa.survey_attention_verification (letter_item_id);

create trigger sav_stamp
  before insert or update on pa.survey_attention_verification
  for each row execute function private.stamp();

create trigger sav_audit
  after insert or update or delete on pa.survey_attention_verification
  for each row execute function private.audit_capture();

alter table pa.survey_attention_verification enable row level security;

create policy sav_staff_select on pa.survey_attention_verification
  for select to
    int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
    int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker
  using (
    exists (
      select 1
        from pa.letter_item li
        join pa.letter l on l.id = li.letter_id
       where li.id = letter_item_id
         and private.pa_can_read_project(l.project_id)
    )
    or exists (
      select 1 from fleet.ship s
       where s.id = ship_id
         and s.responsible_office_unit_id = any (private.my_handling_offices())
    )
  );

create policy sav_ext_select on pa.survey_attention_verification
  for select to ext_user
  using (
    private.ext_can_read_ship(ship_id)
    or exists (
      select 1
        from pa.letter_item li
        join pa.letter l on l.id = li.letter_id
       where li.id = letter_item_id
         and private.pa_can_read_project(l.project_id)
    )
  );

grant select on pa.survey_attention_verification to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

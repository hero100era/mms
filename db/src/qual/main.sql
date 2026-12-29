-- qual: staff competence, certification, theoretical training, and regulated sign-off qualification.
-- Card H-14: assert_authority enforces requires_qualification per §7.2 / §7.6.
-- ADR-0030 & RO Code Part 2 §3 / Appendix 1: scope-aware qualifications & theoretical training records.

create table qual.qualification (
  code text not null,
  name text not null,
  job_family text,
  category text not null default 'role_signoff',
  validity_months integer,
  monitoring_interval_months integer,
  min_practical_count integer not null default 0,
  is_statutory boolean not null default false,
  active boolean not null default true,
  description text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  row_version int not null default 1,
  constraint qualification_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint qualification_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint qualification_pk primary key (code),
  constraint qualification_job_family_fk foreign key (job_family) references iam.job_family (code),
  constraint qualification_category_ck check (
    category in ('role_signoff', 'survey_scope', 'vessel_type', 'audit_scheme', 'plan_approval', 'flag_authorization')
  ),
  constraint qualification_validity_months_ck check (validity_months is null or validity_months > 0),
  constraint qualification_monitoring_months_ck check (monitoring_interval_months is null or monitoring_interval_months > 0),
  constraint qualification_min_practical_ck check (min_practical_count >= 0)
);
create index qualification_family_ix on qual.qualification (job_family);
create index qualification_category_ix on qual.qualification (category);

create table qual.qualification_action (
  qualification_code text not null,
  action_code text not null,
  constraint qualification_action_pk primary key (qualification_code, action_code),
  constraint qualification_action_code_fk foreign key (qualification_code) references qual.qualification (code) on delete cascade
);
create index qualification_action_action_ix on qual.qualification_action (action_code);

create table qual.staff_qualification (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  qualification_code text not null,
  status text not null default 'active',
  valid tstzrange not null default tstzrange(now(), null),
  vessel_type_codes text[] not null default '{}'::text[],
  flag_codes text[] not null default '{}'::text[],
  granted_by uuid not null,
  grant_reason text not null,
  suspended_at timestamptz,
  suspended_by uuid,
  suspend_reason text,
  revoked_at timestamptz,
  revoked_by uuid,
  revoke_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint staff_qualification_pk primary key (id),
  constraint staff_qualification_user_fk foreign key (user_id) references iam.app_user (id),
  constraint staff_qualification_code_fk foreign key (qualification_code) references qual.qualification (code),
  constraint staff_qualification_granted_by_fk foreign key (granted_by) references iam.app_user (id),
  constraint staff_qualification_suspended_by_fk foreign key (suspended_by) references iam.app_user (id),
  constraint staff_qualification_revoked_by_fk foreign key (revoked_by) references iam.app_user (id),
  constraint staff_qualification_status_ck check (status in ('active', 'suspended', 'revoked')),
  constraint staff_qualification_granted_by_ck check (granted_by <> user_id),
  constraint staff_qualification_grant_reason_ck check (length(trim(grant_reason)) >= 3),
  constraint staff_qualification_suspended_by_ck check (suspended_by is null or suspended_by <> user_id),
  constraint staff_qualification_suspend_reason_ck check (suspend_reason is null or length(trim(suspend_reason)) >= 3),
  constraint staff_qualification_suspension_ck check (
    (suspended_at is null) = (suspended_by is null)
    and (suspended_at is null) = (suspend_reason is null)
  ),
  constraint staff_qualification_revoked_by_ck check (revoked_by is null or revoked_by <> user_id),
  constraint staff_qualification_revoke_reason_ck check (revoke_reason is null or length(trim(revoke_reason)) >= 3),
  constraint staff_qualification_revocation_ck check (
    (revoked_at is null) = (revoked_by is null)
    and (revoked_at is null) = (revoke_reason is null)
  ),
  constraint staff_qualification_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint staff_qualification_ex exclude using gist (user_id with =, qualification_code with =, valid with &&)
    where (revoked_at is null)
);
create index staff_qualification_user_ix on qual.staff_qualification (user_id);
create index staff_qualification_code_ix on qual.staff_qualification (qualification_code);
create index staff_qualification_status_ix on qual.staff_qualification (status);

create table qual.training_course (
  id uuid not null default uuidv7(),
  code text not null,
  title text not null,
  training_kind text not null,
  delivery_mode text not null default 'classroom',
  duration_hours numeric(6,2) not null default 0,
  passing_score numeric(5,2),
  validity_months integer,
  description text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint training_course_pk primary key (id),
  constraint training_course_code_uk unique (code),
  constraint training_course_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint training_course_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint training_course_kind_ck check (
    training_kind in ('theoretical', 'refresher', 'flag_briefing', 'regulatory_update')
  ),
  constraint training_course_delivery_ck check (
    delivery_mode in ('classroom', 'elearning', 'external', 'blended')
  ),
  constraint training_course_hours_ck check (duration_hours >= 0),
  constraint training_course_passing_score_ck check (
    passing_score is null or (passing_score >= 0 and passing_score <= 100)
  ),
  constraint training_course_validity_months_ck check (validity_months is null or validity_months > 0)
);
create index training_course_kind_ix on qual.training_course (training_kind);

create table qual.qualification_prerequisite (
  qualification_code text not null,
  course_id uuid not null,
  is_refresher boolean not null default false,
  constraint qualification_prerequisite_pk primary key (qualification_code, course_id),
  constraint qualification_prerequisite_qual_fk foreign key (qualification_code) references qual.qualification (code) on delete cascade,
  constraint qualification_prerequisite_course_fk foreign key (course_id) references qual.training_course (id) on delete cascade
);
create index qualification_prerequisite_course_ix on qual.qualification_prerequisite (course_id);

create table qual.staff_training_record (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  course_id uuid not null,
  provider_name text not null,
  instructor_name text,
  completed_on date not null,
  valid_until date,
  duration_hours numeric(6,2) not null default 0,
  exam_score numeric(5,2),
  passed boolean not null default true,
  certificate_ref text,
  notes text,
  status text not null default 'submitted',
  verified_by uuid,
  verified_at timestamptz,
  verify_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint staff_training_record_pk primary key (id),
  constraint staff_training_record_user_fk foreign key (user_id) references iam.app_user (id),
  constraint staff_training_record_course_fk foreign key (course_id) references qual.training_course (id),
  constraint staff_training_record_verified_by_fk foreign key (verified_by) references iam.app_user (id),
  constraint staff_training_record_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint staff_training_record_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint staff_training_record_provider_ck check (length(trim(provider_name)) >= 2),
  constraint staff_training_record_dates_ck check (valid_until is null or valid_until >= completed_on),
  constraint staff_training_record_hours_ck check (duration_hours >= 0),
  constraint staff_training_record_score_ck check (
    exam_score is null or (exam_score >= 0 and exam_score <= 100)
  ),
  constraint staff_training_record_status_ck check (status in ('submitted', 'verified', 'rejected')),
  constraint staff_training_record_verified_by_ck check (verified_by is null or verified_by <> user_id),
  constraint staff_training_record_verify_reason_ck check (verify_reason is null or length(trim(verify_reason)) >= 3),
  constraint staff_training_record_verify_state_ck check (
    (status = 'submitted' and verified_by is null and verified_at is null and verify_reason is null)
    or (status in ('verified', 'rejected') and verified_by is not null and verified_at is not null and verify_reason is not null)
  )
);
create index staff_training_record_user_ix on qual.staff_training_record (user_id, completed_on desc);
create index staff_training_record_course_ix on qual.staff_training_record (course_id);
create index staff_training_record_status_ix on qual.staff_training_record (status);

create trigger qualification_stamp
  before insert or update on qual.qualification
  for each row execute function private.stamp();

create trigger qualification_audit_capture
  after insert or update or delete on qual.qualification
  for each row execute function private.audit_capture();

create trigger qualification_action_audit_capture
  after insert or update or delete on qual.qualification_action
  for each row execute function private.audit_capture();

create trigger staff_qualification_stamp
  before insert or update on qual.staff_qualification
  for each row execute function private.stamp();

create trigger staff_qualification_audit_capture
  after insert or update or delete on qual.staff_qualification
  for each row execute function private.audit_capture();

create trigger training_course_stamp
  before insert or update on qual.training_course
  for each row execute function private.stamp();

create trigger training_course_audit_capture
  after insert or update or delete on qual.training_course
  for each row execute function private.audit_capture();

create trigger qualification_prerequisite_audit_capture
  after insert or update or delete on qual.qualification_prerequisite
  for each row execute function private.audit_capture();

create trigger staff_training_record_stamp
  before insert or update on qual.staff_training_record
  for each row execute function private.stamp();

create trigger staff_training_record_audit_capture
  after insert or update or delete on qual.staff_training_record
  for each row execute function private.audit_capture();

alter table qual.qualification enable row level security;
alter table qual.qualification_action enable row level security;
alter table qual.staff_qualification enable row level security;
alter table qual.training_course enable row level security;
alter table qual.qualification_prerequisite enable row level security;
alter table qual.staff_training_record enable row level security;

create policy qualification_read on qual.qualification
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy qualification_action_read on qual.qualification_action
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy staff_qualification_self_read on qual.staff_qualification
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());

create policy staff_qualification_report_read on qual.staff_qualification
  for select to int_manager
  using (user_id in (select private.my_reports()));

create policy staff_qualification_admin_read on qual.staff_qualification
  for select to int_hr, int_training, int_compliance, int_sysadmin
  using (true);

create policy training_course_read on qual.training_course
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy qualification_prerequisite_read on qual.qualification_prerequisite
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy staff_training_record_self_read on qual.staff_training_record
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());

create policy staff_training_record_report_read on qual.staff_training_record
  for select to int_manager
  using (user_id in (select private.my_reports()));

create policy staff_training_record_admin_read on qual.staff_training_record
  for select to int_hr, int_training, int_compliance, int_sysadmin
  using (true);

grant select on qual.qualification to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.qualification_action to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.staff_qualification to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.training_course to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.qualification_prerequisite to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.staff_training_record to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- Phase 3: Supervised practical training logbook linked to survey.job (RO Code App. 1 / IACS PR 7)
create table qual.practical_training_log (
  id uuid not null default uuidv7(),
  job_id uuid not null,
  survey_line_id uuid,
  qualification_code text not null,
  matrix_row_code text,
  matrix_col_code text,
  module_code text,
  plan_id uuid,
  trainee_user_id uuid not null,
  mentor_user_id uuid not null,
  activity_date date not null,
  vessel_type_code text,
  role_performed text not null default 'assisted',
  competency_rating text not null,
  remarks text,
  signed_off_at timestamptz,
  signed_off_by uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint practical_training_log_pk primary key (id),
  constraint practical_training_log_job_fk foreign key (job_id) references survey.job (id) on delete cascade,
  constraint practical_training_log_survey_line_fk foreign key (survey_line_id) references survey.survey_line (id) on delete set null,
  constraint practical_training_log_qual_fk foreign key (qualification_code) references qual.qualification (code),
  constraint practical_training_log_trainee_fk foreign key (trainee_user_id) references iam.app_user (id),
  constraint practical_training_log_mentor_fk foreign key (mentor_user_id) references iam.app_user (id),
  constraint practical_training_log_signed_by_fk foreign key (signed_off_by) references iam.app_user (id),
  constraint practical_training_log_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint practical_training_log_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint practical_training_log_four_eyes_ck check (mentor_user_id <> trainee_user_id),
  constraint practical_training_log_signed_four_eyes_ck check (signed_off_by is null or signed_off_by <> trainee_user_id),
  constraint practical_training_log_signed_state_ck check ((signed_off_at is null) = (signed_off_by is null)),
  constraint practical_training_log_role_ck check (role_performed in ('observed', 'assisted', 'led_under_supervision')),
  constraint practical_training_log_rating_ck check (competency_rating in ('satisfactory', 'needs_improvement', 'unsatisfactory'))
);
create index practical_training_log_trainee_ix on qual.practical_training_log (trainee_user_id, activity_date desc);
create index practical_training_log_job_ix on qual.practical_training_log (job_id);
create index practical_training_log_qual_ix on qual.practical_training_log (qualification_code);

-- Phase 3: Periodic witnessed field activity monitoring (RO Code Part 2 §3.3 / IACS PR 7)
create table qual.activity_monitoring_record (
  id uuid not null default uuidv7(),
  monitored_user_id uuid not null,
  monitor_user_id uuid not null,
  job_id uuid,
  qualification_code text,
  monitoring_date date not null,
  monitoring_kind text not null default 'field_survey',
  outcome text not null,
  next_monitoring_due date not null,
  findings_summary text not null,
  corrective_action text,
  report_document_id uuid,
  review_status text not null default 'submitted',
  reviewed_by uuid,
  reviewed_at timestamptz,
  review_notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint activity_monitoring_pk primary key (id),
  constraint activity_monitoring_monitored_fk foreign key (monitored_user_id) references iam.app_user (id),
  constraint activity_monitoring_monitor_fk foreign key (monitor_user_id) references iam.app_user (id),
  constraint activity_monitoring_job_fk foreign key (job_id) references survey.job (id) on delete set null,
  constraint activity_monitoring_qual_fk foreign key (qualification_code) references qual.qualification (code),
  constraint activity_monitoring_doc_fk foreign key (report_document_id) references core.document (id) on delete set null,
  constraint activity_monitoring_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint activity_monitoring_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint activity_monitoring_four_eyes_ck check (monitor_user_id <> monitored_user_id),
  constraint activity_monitoring_kind_ck check (
    monitoring_kind in ('field_survey', 'audit_witness', 'plan_approval_review', 'office_review')
  ),
  constraint activity_monitoring_outcome_ck check (
    outcome in ('satisfactory', 'satisfactory_with_observations', 'unsatisfactory')
  ),
  constraint activity_monitoring_due_ck check (next_monitoring_due >= monitoring_date),
  constraint activity_monitoring_findings_ck check (length(trim(findings_summary)) >= 5),
  constraint activity_monitoring_reviewed_by_fk foreign key (reviewed_by) references iam.app_user (id),
  constraint activity_monitoring_review_status_ck check (review_status in ('submitted', 'verified', 'remedial_opened')),
  constraint activity_monitoring_review_four_eyes_ck check (
    reviewed_by is null or (reviewed_by <> monitor_user_id and reviewed_by <> monitored_user_id)
  )
);
create index activity_monitoring_monitored_ix on qual.activity_monitoring_record (monitored_user_id, monitoring_date desc);
create index activity_monitoring_job_ix on qual.activity_monitoring_record (job_id);
create index activity_monitoring_due_ix on qual.activity_monitoring_record (next_monitoring_due);

-- Phase 4: Flag administration authorizations (ADR-0030)
create table qual.flag_authorization (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  flag_code text not null,
  scope_codes text[] not null default '{}'::text[],
  status text not null default 'active',
  valid tstzrange not null default tstzrange(now(), null),
  granted_by uuid not null,
  grant_reason text not null,
  revoked_at timestamptz,
  revoked_by uuid,
  revoke_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint flag_authorization_pk primary key (id),
  constraint flag_authorization_user_fk foreign key (user_id) references iam.app_user (id),
  constraint flag_authorization_granted_by_fk foreign key (granted_by) references iam.app_user (id),
  constraint flag_authorization_revoked_by_fk foreign key (revoked_by) references iam.app_user (id),
  constraint flag_authorization_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint flag_authorization_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint flag_authorization_flag_ck check (flag_code ~ '^[A-Z]{2,3}$'),
  constraint flag_authorization_status_ck check (status in ('active', 'suspended', 'revoked')),
  constraint flag_authorization_granted_by_ck check (granted_by <> user_id),
  constraint flag_authorization_grant_reason_ck check (length(trim(grant_reason)) >= 3),
  constraint flag_authorization_revoked_by_ck check (revoked_by is null or revoked_by <> user_id),
  constraint flag_authorization_revoke_reason_ck check (revoke_reason is null or length(trim(revoke_reason)) >= 3),
  constraint flag_authorization_revocation_ck check (
    (revoked_at is null) = (revoked_by is null)
    and (revoked_at is null) = (revoke_reason is null)
  ),
  constraint flag_authorization_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint flag_authorization_ex exclude using gist (user_id with =, flag_code with =, valid with &&)
    where (revoked_at is null)
);
create index flag_authorization_user_ix on qual.flag_authorization (user_id);
create index flag_authorization_flag_ix on qual.flag_authorization (flag_code);
create index flag_authorization_status_ix on qual.flag_authorization (status);

create trigger practical_training_log_stamp
  before insert or update on qual.practical_training_log
  for each row execute function private.stamp();

create trigger practical_training_log_audit_capture
  after insert or update or delete on qual.practical_training_log
  for each row execute function private.audit_capture();

create trigger activity_monitoring_stamp
  before insert or update on qual.activity_monitoring_record
  for each row execute function private.stamp();

create trigger activity_monitoring_audit_capture
  after insert or update or delete on qual.activity_monitoring_record
  for each row execute function private.audit_capture();

create trigger flag_authorization_stamp
  before insert or update on qual.flag_authorization
  for each row execute function private.stamp();

create trigger flag_authorization_audit_capture
  after insert or update or delete on qual.flag_authorization
  for each row execute function private.audit_capture();

alter table qual.practical_training_log enable row level security;
alter table qual.activity_monitoring_record enable row level security;
alter table qual.flag_authorization enable row level security;

create policy practical_training_log_self_read on qual.practical_training_log
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (trainee_user_id = private.uid() or mentor_user_id = private.uid());

create policy practical_training_log_report_read on qual.practical_training_log
  for select to int_manager
  using (trainee_user_id in (select private.my_reports()));

create policy practical_training_log_admin_read on qual.practical_training_log
  for select to int_hr, int_training, int_compliance, int_sysadmin
  using (true);

create policy activity_monitoring_self_read on qual.activity_monitoring_record
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (monitored_user_id = private.uid() or monitor_user_id = private.uid());

create policy activity_monitoring_report_read on qual.activity_monitoring_record
  for select to int_manager
  using (monitored_user_id in (select private.my_reports()));

create policy activity_monitoring_admin_read on qual.activity_monitoring_record
  for select to int_hr, int_training, int_compliance, int_sysadmin
  using (true);

create policy flag_authorization_self_read on qual.flag_authorization
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());

create policy flag_authorization_report_read on qual.flag_authorization
  for select to int_manager
  using (user_id in (select private.my_reports()));

create policy flag_authorization_admin_read on qual.flag_authorization
  for select to int_hr, int_training, int_compliance, int_sysadmin
  using (true);

grant select on qual.practical_training_log to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.activity_monitoring_record to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.flag_authorization to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- Phase 5: Structured Surveyor Qualification Matrix (Class / Class Modules / Statutory)
-- Strictly flag-agnostic; composes cleanly with a future Flag Administration module.
-- ---------------------------------------------------------------------------

create table qual.matrix_row (
  code text not null,
  section text not null,
  label text not null,
  description text,
  sort_order integer not null default 100,
  vessel_type_iacs_codes text[] not null default '{}',
  vessel_type_mms_codes text[] not null default '{}',
  certificate_type_code text,
  survey_catalog_codes text[] not null default '{}',
  reverification_months integer,
  inactivity_limit_months integer,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  row_version int not null default 1,
  constraint matrix_row_pk primary key (code),
  constraint matrix_row_code_ck check (code ~ '^[A-Z0-9][A-Z0-9_-]{0,31}$'),
  constraint matrix_row_section_ck check (section in ('class', 'class_module', 'statutory')),
  constraint matrix_row_label_ck check (length(trim(label)) >= 1),
  constraint matrix_row_cert_fk foreign key (certificate_type_code) references core.certificate_type (code),
  constraint matrix_row_reverification_ck check (reverification_months is null or reverification_months > 0),
  constraint matrix_row_inactivity_ck check (inactivity_limit_months is null or inactivity_limit_months between 6 and 60),
  constraint matrix_row_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint matrix_row_updated_by_fk foreign key (updated_by) references iam.app_user (id)
);
create index matrix_row_section_ix on qual.matrix_row (section, sort_order, code);
create index matrix_row_cert_ix on qual.matrix_row (certificate_type_code) where certificate_type_code is not null;

create table qual.matrix_column (
  section text not null,
  code text not null,
  group_label text,
  label text not null,
  survey_audit_type_codes text[] not null default '{}',
  sort_order integer not null default 100,
  constraint matrix_column_pk primary key (section, code),
  constraint matrix_column_section_ck check (section in ('class', 'class_module', 'statutory')),
  constraint matrix_column_code_ck check (code ~ '^[A-Z0-9][A-Z0-9_-]{0,31}$'),
  constraint matrix_column_label_ck check (length(trim(label)) >= 1)
);
create index matrix_column_section_ix on qual.matrix_column (section, sort_order, code);

create table qual.matrix_cell_rule (
  row_code text not null,
  section text not null,
  col_code text not null,
  is_applicable boolean not null default true,
  min_practical_count integer not null default 0,
  note text,
  constraint matrix_cell_rule_pk primary key (row_code, col_code),
  constraint matrix_cell_rule_row_fk foreign key (row_code) references qual.matrix_row (code) on delete cascade,
  constraint matrix_cell_rule_col_fk foreign key (section, col_code) references qual.matrix_column (section, code) on delete cascade,
  constraint matrix_cell_rule_practical_ck check (min_practical_count >= 0)
);
create index matrix_cell_rule_section_ix on qual.matrix_cell_rule (section, row_code, col_code);

alter table qual.practical_training_log
  add constraint practical_training_log_matrix_row_fk
    foreign key (matrix_row_code) references qual.matrix_row (code);

create table qual.staff_matrix_entry (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  row_code text not null,
  col_code text not null,
  level text not null,
  status text not null default 'active',
  valid tstzrange not null default tstzrange(now(), null),
  basis_type text not null default 'training_and_practical',
  evidence_note text,
  granted_by uuid not null,
  grant_reason text not null,
  revoked_at timestamptz,
  revoked_by uuid,
  revoke_reason text,
  suspension_reason_code text,
  suspended_at timestamptz,
  suspended_by uuid,
  training_plan_id uuid,
  remedial_case_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid,
  updated_by uuid,
  row_version int not null default 1,
  constraint staff_matrix_entry_pk primary key (id),
  constraint staff_matrix_entry_user_fk foreign key (user_id) references iam.app_user (id),
  constraint staff_matrix_entry_row_fk foreign key (row_code) references qual.matrix_row (code),
  constraint staff_matrix_entry_granted_by_fk foreign key (granted_by) references iam.app_user (id),
  constraint staff_matrix_entry_revoked_by_fk foreign key (revoked_by) references iam.app_user (id),
  constraint staff_matrix_entry_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint staff_matrix_entry_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint staff_matrix_entry_level_ck check (level in ('T', 'Q', 'L')),
  constraint staff_matrix_entry_status_ck check (status in ('active', 'suspended', 'revoked')),
  constraint staff_matrix_entry_basis_ck check (
    basis_type in ('training_and_practical', 'grandfathered', 'prior_ro_transfer', 'compliance_override')
  ),
  constraint staff_matrix_entry_susp_reason_ck check (
    suspension_reason_code is null or suspension_reason_code in (
      'monitoring_overdue', 'refresher_overdue', 'corrective_action', 'administrative', 'inactivity_lapse'
    )
  ),
  constraint staff_matrix_entry_susp_by_fk foreign key (suspended_by) references iam.app_user (id),
  constraint staff_matrix_entry_granted_by_ck check (granted_by <> user_id),
  constraint staff_matrix_entry_grant_reason_ck check (length(trim(grant_reason)) >= 3),
  constraint staff_matrix_entry_revoked_by_ck check (revoked_by is null or revoked_by <> user_id),
  constraint staff_matrix_entry_revoke_reason_ck check (revoke_reason is null or length(trim(revoke_reason)) >= 3),
  constraint staff_matrix_entry_revocation_ck check (
    (revoked_at is null) = (revoked_by is null)
    and (revoked_at is null) = (revoke_reason is null)
  ),
  constraint staff_matrix_entry_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint staff_matrix_entry_ex exclude using gist (
    user_id with =, row_code with =, col_code with =, valid with &&
  ) where (revoked_at is null)
);
create index staff_matrix_entry_user_ix on qual.staff_matrix_entry (user_id, status);
create index staff_matrix_entry_cell_ix on qual.staff_matrix_entry (row_code, col_code);

create function qual.staff_matrix_entry_validate_cell()
returns trigger
language plpgsql
set search_path = ''
as $$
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

revoke all on function qual.staff_matrix_entry_validate_cell() from public;

create trigger staff_matrix_entry_validate_cell_tg
  before insert or update of row_code, col_code on qual.staff_matrix_entry
  for each row execute function qual.staff_matrix_entry_validate_cell();

create trigger matrix_row_stamp
  before insert or update on qual.matrix_row
  for each row execute function private.stamp();

create trigger matrix_row_audit_capture
  after insert or update or delete on qual.matrix_row
  for each row execute function private.audit_capture();

create trigger staff_matrix_entry_stamp
  before insert or update on qual.staff_matrix_entry
  for each row execute function private.stamp();

create trigger staff_matrix_entry_audit_capture
  after insert or update or delete on qual.staff_matrix_entry
  for each row execute function private.audit_capture();

alter table qual.matrix_row enable row level security;
alter table qual.matrix_column enable row level security;
alter table qual.matrix_cell_rule enable row level security;
alter table qual.staff_matrix_entry enable row level security;

create policy matrix_row_read on qual.matrix_row
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy matrix_column_read on qual.matrix_column
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy matrix_cell_rule_read on qual.matrix_cell_rule
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy staff_matrix_entry_self_read on qual.staff_matrix_entry
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());

create policy staff_matrix_entry_report_read on qual.staff_matrix_entry
  for select to int_manager
  using (user_id in (select private.my_reports()));

create policy staff_matrix_entry_admin_read on qual.staff_matrix_entry
  for select to int_hr, int_training, int_compliance, int_sysadmin
  using (true);

grant select on qual.matrix_row to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.matrix_column to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.matrix_cell_rule to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.staff_matrix_entry to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- Phase 5: RO Code Appendix 2 Training Plans, T/P Modules, Auto-Enrollment,
--          2-Year Monitoring & 3-Month Grace Auto-Suspension, Remedial Cases
-- =============================================================================

-- Surveyor RO Code entry profile, exclusivity & Trainer/Tutor/Monitor designations
create table qual.staff_competency_profile (
  user_id uuid not null,
  is_exclusive boolean not null default true,
  academic_qualification text,
  prior_maritime_years numeric(4,1),
  prior_ro_name text,
  english_proficiency_verified boolean not null default false,
  english_proficiency_note text,
  entry_verified_at timestamptz,
  entry_verified_by uuid,
  is_authorized_trainer boolean not null default false,
  is_authorized_tutor boolean not null default false,
  is_authorized_monitor boolean not null default false,
  monitoring_interval_months int not null default 24,
  grace_period_months int not null default 3,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint staff_competency_profile_pk primary key (user_id),
  constraint staff_competency_profile_user_fk foreign key (user_id) references iam.app_user (id) on delete cascade,
  constraint staff_competency_profile_verified_by_fk foreign key (entry_verified_by) references iam.app_user (id),
  constraint staff_competency_profile_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint staff_competency_profile_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint staff_competency_profile_four_eyes_ck check (entry_verified_by is null or entry_verified_by <> user_id),
  constraint staff_competency_profile_mon_interval_ck check (monitoring_interval_months between 1 and 60),
  constraint staff_competency_profile_grace_ck check (grace_period_months between 0 and 12)
);

-- RO Code Appendix 2 Theoretical (T) and Practical (P) training modules
create table qual.training_module (
  code text not null,
  module_type text not null,
  title text not null,
  description text,
  ro_code_ref text,
  evaluation_criteria text,
  is_general boolean not null default false,
  min_exam_score numeric(5,2) not null default 70.00,
  min_practical_count int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint training_module_pk primary key (code),
  constraint training_module_type_ck check (module_type in ('T', 'P')),
  constraint training_module_score_ck check (min_exam_score >= 0 and min_exam_score <= 100),
  constraint training_module_practical_ck check (min_practical_count >= 0),
  constraint training_module_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint training_module_updated_by_fk foreign key (updated_by) references iam.app_user (id)
);

-- Mapping of Theoretical modules to constituent training courses
create table qual.module_course_map (
  module_code text not null,
  course_code text not null,
  is_mandatory boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint module_course_map_pk primary key (module_code, course_code),
  constraint module_course_map_module_fk foreign key (module_code) references qual.training_module (code) on delete cascade,
  constraint module_course_map_course_fk foreign key (course_code) references qual.training_course (code) on delete cascade,
  constraint module_course_map_created_by_fk foreign key (created_by) references iam.app_user (id)
);

-- RO Code Appendix 2 & IACS PR 7 module-to-module prerequisite DAG
create table qual.training_module_dependency (
  module_code text not null,
  prerequisite_module_code text not null,
  dependency_kind text not null default 'strict',
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint training_module_dependency_pk primary key (module_code, prerequisite_module_code),
  constraint training_module_dependency_mod_fk foreign key (module_code) references qual.training_module (code) on delete cascade,
  constraint training_module_dependency_pre_fk foreign key (prerequisite_module_code) references qual.training_module (code) on delete cascade,
  constraint training_module_dependency_kind_ck check (dependency_kind in ('strict', 'recommended')),
  constraint training_module_dependency_no_self_ck check (module_code <> prerequisite_module_code),
  constraint training_module_dependency_created_by_fk foreign key (created_by) references iam.app_user (id)
);
create index training_module_dependency_pre_ix on qual.training_module_dependency (prerequisite_module_code);

create function qual.trg_training_module_dependency_no_cycle()
returns trigger
language plpgsql
set search_path = ''
as $$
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

revoke all on function qual.trg_training_module_dependency_no_cycle() from public;

create trigger training_module_dependency_no_cycle
  before insert or update on qual.training_module_dependency
  for each row execute function qual.trg_training_module_dependency_no_cycle();

-- Mapping of Qualification Matrix rows (and optional survey column, '*' = all columns) to required T and P modules
create table qual.matrix_row_module_map (
  row_code text not null,
  col_code text not null default '*',
  module_code text not null,
  min_target_level text not null default 'Q',
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint matrix_row_module_map_pk primary key (row_code, col_code, module_code),
  constraint matrix_row_module_map_row_fk foreign key (row_code) references qual.matrix_row (code) on delete cascade,
  constraint matrix_row_module_map_module_fk foreign key (module_code) references qual.training_module (code) on delete cascade,
  constraint matrix_row_module_map_level_ck check (min_target_level in ('T', 'Q', 'L')),
  constraint matrix_row_module_map_created_by_fk foreign key (created_by) references iam.app_user (id)
);

-- Onboarding / Scope-Expansion Training Plan
create table qual.training_plan (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  title text not null,
  plan_kind text not null default 'onboarding',
  status text not null default 'draft',
  target_completion_date date,
  assigned_tutor_id uuid,
  prepared_by uuid not null,
  approved_by uuid,
  approved_at timestamptz,
  rejection_reason text,
  completed_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint training_plan_pk primary key (id),
  constraint training_plan_user_fk foreign key (user_id) references iam.app_user (id),
  constraint training_plan_tutor_fk foreign key (assigned_tutor_id) references iam.app_user (id),
  constraint training_plan_prepared_by_fk foreign key (prepared_by) references iam.app_user (id),
  constraint training_plan_approved_by_fk foreign key (approved_by) references iam.app_user (id),
  constraint training_plan_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint training_plan_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint training_plan_kind_ck check (plan_kind in ('onboarding', 'scope_expansion', 'remedial', 'prior_ro_transfer')),
  constraint training_plan_status_ck check (status in ('draft', 'pending_approval', 'active', 'completed', 'cancelled', 'rejected')),
  constraint training_plan_tutor_four_eyes_ck check (assigned_tutor_id is null or assigned_tutor_id <> user_id),
  constraint training_plan_approver_four_eyes_ck check (approved_by is null or (approved_by <> user_id and approved_by <> prepared_by))
);
create index training_plan_user_ix on qual.training_plan (user_id, created_at desc);

-- Intended qualification matrix targets inside a training plan
create table qual.training_plan_target (
  id uuid not null default uuidv7(),
  plan_id uuid not null,
  row_code text not null,
  col_code text not null,
  target_level text not null default 'Q',
  status text not null default 'in_progress',
  recommended_by uuid,
  recommended_at timestamptz,
  recommendation_notes text,
  granted_at timestamptz,
  granted_by uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint training_plan_target_pk primary key (id),
  constraint training_plan_target_plan_fk foreign key (plan_id) references qual.training_plan (id) on delete cascade,
  constraint training_plan_target_row_fk foreign key (row_code) references qual.matrix_row (code),
  constraint training_plan_target_granted_by_fk foreign key (granted_by) references iam.app_user (id),
  constraint training_plan_target_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint training_plan_target_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint training_plan_target_level_ck check (target_level in ('T', 'Q', 'L')),
  constraint training_plan_target_recommended_by_fk foreign key (recommended_by) references iam.app_user (id),
  constraint training_plan_target_status_ck check (status in ('in_progress', 'ready_for_grant', 'recommended', 'granted')),
  constraint training_plan_target_four_eyes_ck check (granted_by is null or recommended_by is null or granted_by <> recommended_by),
  constraint training_plan_target_uq unique (plan_id, row_code, col_code)
);
create index training_plan_target_plan_ix on qual.training_plan_target (plan_id);

-- Surveyor module enrollment with Trainer T-module examination & Tutor P-module confirmation
create table qual.staff_module_enrollment (
  id uuid not null default uuidv7(),
  plan_id uuid,
  user_id uuid not null,
  module_code text not null,
  status text not null default 'enrolled',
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
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint staff_module_enrollment_pk primary key (id),
  constraint staff_module_enrollment_plan_fk foreign key (plan_id) references qual.training_plan (id) on delete set null,
  constraint staff_module_enrollment_user_fk foreign key (user_id) references iam.app_user (id),
  constraint staff_module_enrollment_module_fk foreign key (module_code) references qual.training_module (code),
  constraint staff_module_enrollment_exam_by_fk foreign key (examined_by) references iam.app_user (id),
  constraint staff_module_enrollment_tutor_by_fk foreign key (tutor_confirmed_by) references iam.app_user (id),
  constraint staff_module_enrollment_exempt_by_fk foreign key (exempted_by) references iam.app_user (id),
  constraint staff_module_enrollment_exempt_req_fk foreign key (exemption_requested_by) references iam.app_user (id),
  constraint staff_module_enrollment_evidence_doc_fk foreign key (evidence_document_id) references core.document (id) on delete set null,
  constraint staff_module_enrollment_exempt_four_eyes_ck check (exempted_by is null or exempted_by <> user_id),
  constraint staff_module_enrollment_exempt_two_step_ck check (exempted_by is null or exemption_requested_by is null or exempted_by <> exemption_requested_by),
  constraint staff_module_enrollment_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint staff_module_enrollment_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint staff_module_enrollment_status_ck check (
    status in ('enrolled', 'in_progress', 'credit_requested', 'examined_passed', 'tutor_confirmed', 'exempted_prior_ro', 'failed')
  ),
  constraint staff_module_enrollment_exam_method_ck check (
    exam_method is null or exam_method in ('written', 'oral', 'case_study', 'practical_demo')
  ),
  constraint staff_module_enrollment_exam_four_eyes_ck check (examined_by is null or examined_by <> user_id),
  constraint staff_module_enrollment_tutor_four_eyes_ck check (tutor_confirmed_by is null or tutor_confirmed_by <> user_id)
);
create unique index staff_module_enrollment_plan_uq
  on qual.staff_module_enrollment (plan_id, user_id, module_code)
  where plan_id is not null;
create index staff_module_enrollment_user_ix on qual.staff_module_enrollment (user_id, status);

-- Corrective action / remedial suspension cases opened by HO Training or HO Compliance
create table qual.remedial_case (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  source_type text not null,
  job_id uuid,
  affected_row_codes text[] not null default '{}',
  suspend_immediately boolean not null default true,
  status text not null default 'open',
  opened_by uuid not null,
  opened_by_role text not null,
  reason text not null,
  probation_monitoring_months int not null default 6,
  reinstatement_proposed_by uuid,
  reinstatement_proposed_at timestamptz,
  reinstatement_proposal_notes text,
  closed_by uuid,
  closed_at timestamptz,
  closure_notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint remedial_case_pk primary key (id),
  constraint remedial_case_user_fk foreign key (user_id) references iam.app_user (id),
  constraint remedial_case_job_fk foreign key (job_id) references survey.job (id) on delete set null,
  constraint remedial_case_opened_by_fk foreign key (opened_by) references iam.app_user (id),
  constraint remedial_case_closed_by_fk foreign key (closed_by) references iam.app_user (id),
  constraint remedial_case_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint remedial_case_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint remedial_case_four_eyes_ck check (opened_by <> user_id),
  constraint remedial_case_close_four_eyes_ck check (closed_by is null or closed_by <> user_id),
  constraint remedial_case_source_ck check (
    source_type in (
      'unqualified_survey', 'psc_detention', 'flag_complaint',
      'monitoring_unsatisfactory', 'internal_audit', 'monitoring_overdue', 'refresher_overdue'
    )
  ),
  constraint remedial_case_reinst_proposed_by_fk foreign key (reinstatement_proposed_by) references iam.app_user (id),
  constraint remedial_case_reinst_four_eyes_ck check (closed_by is null or reinstatement_proposed_by is null or closed_by <> reinstatement_proposed_by),
  constraint remedial_case_status_ck check (status in ('open', 'ready_for_reinstatement', 'reinstatement_proposed', 'closed')),
  constraint remedial_case_probation_ck check (probation_monitoring_months between 1 and 24),
  constraint remedial_case_reason_ck check (length(trim(reason)) >= 5)
);
create index remedial_case_user_ix on qual.remedial_case (user_id, status);

-- Mandatory remedial conditions required before a corrective suspension can be lifted
create table qual.remedial_requirement (
  id uuid not null default uuidv7(),
  case_id uuid not null,
  requirement_type text not null,
  course_code text,
  required_count int not null default 1,
  description text not null,
  status text not null default 'pending',
  completed_at timestamptz,
  verified_by uuid,
  verification_notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint remedial_requirement_pk primary key (id),
  constraint remedial_requirement_case_fk foreign key (case_id) references qual.remedial_case (id) on delete cascade,
  constraint remedial_requirement_course_fk foreign key (course_code) references qual.training_course (code),
  constraint remedial_requirement_verified_by_fk foreign key (verified_by) references iam.app_user (id),
  constraint remedial_requirement_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint remedial_requirement_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint remedial_requirement_type_ck check (requirement_type in ('course', 'supervised_survey', 're_monitoring')),
  constraint remedial_requirement_status_ck check (status in ('pending', 'completed')),
  constraint remedial_requirement_count_ck check (required_count >= 1)
);
create index remedial_requirement_case_ix on qual.remedial_requirement (case_id, status);

-- Staff course enrollments (from training plans, refreshers, regulatory updates, or remedial cases)
create table qual.staff_course_enrollment (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  course_code text not null,
  plan_id uuid,
  module_code text,
  remedial_case_id uuid,
  enrollment_reason text not null default 'training_plan',
  affected_row_codes text[] not null default '{}',
  due_date date,
  grace_until date,
  status text not null default 'enrolled',
  completed_record_id uuid,
  completed_at timestamptz,
  enrolled_by uuid not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint staff_course_enrollment_pk primary key (id),
  constraint staff_course_enrollment_user_fk foreign key (user_id) references iam.app_user (id),
  constraint staff_course_enrollment_course_fk foreign key (course_code) references qual.training_course (code),
  constraint staff_course_enrollment_plan_fk foreign key (plan_id) references qual.training_plan (id) on delete set null,
  constraint staff_course_enrollment_module_fk foreign key (module_code) references qual.training_module (code) on delete set null,
  constraint staff_course_enrollment_remedial_fk foreign key (remedial_case_id) references qual.remedial_case (id) on delete set null,
  constraint staff_course_enrollment_record_fk foreign key (completed_record_id) references qual.staff_training_record (id) on delete set null,
  constraint staff_course_enrollment_enrolled_by_fk foreign key (enrolled_by) references iam.app_user (id),
  constraint staff_course_enrollment_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint staff_course_enrollment_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint staff_course_enrollment_reason_ck check (
    enrollment_reason in ('training_plan', 'refresher', 'regulatory_update', 'remedial')
  ),
  constraint staff_course_enrollment_status_ck check (
    status in ('enrolled', 'completed', 'overdue', 'waived')
  )
);
create index staff_course_enrollment_user_ix on qual.staff_course_enrollment (user_id, status);
create index staff_course_enrollment_due_ix on qual.staff_course_enrollment (grace_until) where status in ('enrolled', 'overdue');

-- Deferred FKs from existing tables to new Phase 5 tables
alter table qual.practical_training_log
  add constraint practical_training_log_module_fk foreign key (module_code) references qual.training_module (code) on delete set null,
  add constraint practical_training_log_plan_fk foreign key (plan_id) references qual.training_plan (id) on delete set null;

alter table qual.staff_matrix_entry
  add constraint staff_matrix_entry_plan_fk foreign key (training_plan_id) references qual.training_plan (id) on delete set null,
  add constraint staff_matrix_entry_remedial_fk foreign key (remedial_case_id) references qual.remedial_case (id) on delete set null;

-- Stamp & audit capture triggers
create trigger staff_competency_profile_stamp before insert or update on qual.staff_competency_profile for each row execute function private.stamp();
create trigger staff_competency_profile_audit_capture after insert or update or delete on qual.staff_competency_profile for each row execute function private.audit_capture();

create trigger training_module_stamp before insert or update on qual.training_module for each row execute function private.stamp();
create trigger training_module_audit_capture after insert or update or delete on qual.training_module for each row execute function private.audit_capture();

create trigger training_plan_stamp before insert or update on qual.training_plan for each row execute function private.stamp();
create trigger training_plan_audit_capture after insert or update or delete on qual.training_plan for each row execute function private.audit_capture();

create trigger training_plan_target_stamp before insert or update on qual.training_plan_target for each row execute function private.stamp();
create trigger training_plan_target_audit_capture after insert or update or delete on qual.training_plan_target for each row execute function private.audit_capture();

create trigger staff_module_enrollment_stamp before insert or update on qual.staff_module_enrollment for each row execute function private.stamp();
create trigger staff_module_enrollment_audit_capture after insert or update or delete on qual.staff_module_enrollment for each row execute function private.audit_capture();

create trigger staff_course_enrollment_stamp before insert or update on qual.staff_course_enrollment for each row execute function private.stamp();
create trigger staff_course_enrollment_audit_capture after insert or update or delete on qual.staff_course_enrollment for each row execute function private.audit_capture();

create trigger remedial_case_stamp before insert or update on qual.remedial_case for each row execute function private.stamp();
create trigger remedial_case_audit_capture after insert or update or delete on qual.remedial_case for each row execute function private.audit_capture();

create trigger remedial_requirement_stamp before insert or update on qual.remedial_requirement for each row execute function private.stamp();
create trigger remedial_requirement_audit_capture after insert or update or delete on qual.remedial_requirement for each row execute function private.audit_capture();

-- RLS & Grants for Phase 5 tables
alter table qual.staff_competency_profile enable row level security;
alter table qual.training_module enable row level security;
alter table qual.training_module_dependency enable row level security;
alter table qual.module_course_map enable row level security;
alter table qual.matrix_row_module_map enable row level security;
alter table qual.training_plan enable row level security;
alter table qual.training_plan_target enable row level security;
alter table qual.staff_module_enrollment enable row level security;
alter table qual.staff_course_enrollment enable row level security;
alter table qual.remedial_case enable row level security;
alter table qual.remedial_requirement enable row level security;

create policy training_module_read on qual.training_module
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin using (true);
create policy training_module_dependency_read on qual.training_module_dependency
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin using (true);
create policy module_course_map_read on qual.module_course_map
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin using (true);
create policy matrix_row_module_map_read on qual.matrix_row_module_map
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin using (true);

create policy staff_competency_profile_self_read on qual.staff_competency_profile
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());
create policy staff_competency_profile_report_read on qual.staff_competency_profile
  for select to int_manager using (user_id in (select private.my_reports()));
create policy staff_competency_profile_admin_read on qual.staff_competency_profile
  for select to int_hr, int_training, int_compliance, int_sysadmin using (true);

create policy training_plan_self_read on qual.training_plan
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid() or assigned_tutor_id = private.uid());
create policy training_plan_report_read on qual.training_plan
  for select to int_manager using (user_id in (select private.my_reports()));
create policy training_plan_admin_read on qual.training_plan
  for select to int_hr, int_training, int_compliance, int_sysadmin using (true);

create policy training_plan_target_read on qual.training_plan_target
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (exists (select 1 from qual.training_plan tp where tp.id = plan_id));

create policy staff_module_enrollment_self_read on qual.staff_module_enrollment
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid() or examined_by = private.uid() or tutor_confirmed_by = private.uid());
create policy staff_module_enrollment_report_read on qual.staff_module_enrollment
  for select to int_manager using (user_id in (select private.my_reports()));
create policy staff_module_enrollment_admin_read on qual.staff_module_enrollment
  for select to int_hr, int_training, int_compliance, int_sysadmin using (true);

create policy staff_course_enrollment_self_read on qual.staff_course_enrollment
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());
create policy staff_course_enrollment_report_read on qual.staff_course_enrollment
  for select to int_manager using (user_id in (select private.my_reports()));
create policy staff_course_enrollment_admin_read on qual.staff_course_enrollment
  for select to int_hr, int_training, int_compliance, int_sysadmin using (true);

create policy remedial_case_self_read on qual.remedial_case
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());
create policy remedial_case_report_read on qual.remedial_case
  for select to int_manager using (user_id in (select private.my_reports()));
create policy remedial_case_admin_read on qual.remedial_case
  for select to int_hr, int_training, int_compliance, int_sysadmin using (true);

create policy remedial_requirement_read on qual.remedial_requirement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (exists (select 1 from qual.remedial_case rc where rc.id = case_id));

grant select on
  qual.staff_competency_profile,
  qual.training_module,
  qual.training_module_dependency,
  qual.module_course_map,
  qual.matrix_row_module_map,
  qual.training_plan,
  qual.training_plan_target,
  qual.staff_module_enrollment,
  qual.staff_course_enrollment,
  qual.remedial_case,
  qual.remedial_requirement
to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
   int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function qual.refresh_training_plan_targets(p_plan_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_plan qual.training_plan;
  v_actor_id uuid;
  v_target record;
  v_entry_id uuid;
begin
  if p_plan_id is null then
    return;
  end if;

  select * into v_plan from qual.training_plan where id = p_plan_id;
  if not found then
    return;
  end if;

  -- Mark targets ready_for_grant once all required modules for their target_level are complete.
  -- Targets at level 'T' (Trainee) require only Theoretical (T) modules; 'Q'/'L' require both T and P.
  update qual.training_plan_target t
     set status = 'ready_for_grant'
   where t.plan_id = p_plan_id
     and t.status = 'in_progress'
     and not exists (
       with recursive req_mods(code) as (
         select mm.module_code
           from qual.matrix_row_module_map mm
           join qual.training_module m on m.code = mm.module_code
          where mm.row_code = t.row_code
            and mm.col_code in ('*', t.col_code)
            and (t.target_level in ('Q', 'L') or m.module_type = 'T')
         union
         select m.code
           from qual.training_module m
           join qual.training_plan tp on tp.id = t.plan_id
          where m.active
            and m.is_general
            and tp.plan_kind = 'onboarding'
            and (t.target_level in ('Q', 'L') or m.module_type = 'T')
         union
         select d.prerequisite_module_code
           from qual.training_module_dependency d
           join req_mods rm on rm.code = d.module_code
           join qual.training_module pm on pm.code = d.prerequisite_module_code
          where d.dependency_kind = 'strict'
            and (t.target_level in ('Q', 'L') or pm.module_type = 'T')
       )
       select 1
         from qual.staff_module_enrollment e
        where e.plan_id = p_plan_id
          and e.module_code in (select code from req_mods)
          and e.status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')
     );

  -- RO Code / IACS PR 7 two-stage progression (Stage 1: Theoretical T -> Trainee T):
  -- For active plans targeting Q or L, once all required Theoretical (T) modules for a target
  -- are complete, automatically assign Trainee ('T') on the qualification matrix if no active
  -- or suspended matrix entry currently exists for that cell (never downgrades existing Q or L).
  if v_plan.status <> 'active' then
    return;
  end if;

  v_actor_id := coalesce(nullif(private.uid(), v_plan.user_id), v_plan.approved_by, v_plan.prepared_by);
  if v_actor_id is null or v_actor_id = v_plan.user_id then
    return;
  end if;

  for v_target in
    select t.id, t.row_code, t.col_code, t.target_level
      from qual.training_plan_target t
     where t.plan_id = p_plan_id
       and t.target_level in ('Q', 'L')
       and t.status in ('in_progress', 'ready_for_grant', 'recommended')
       and not exists (
         select 1
           from qual.staff_matrix_entry sme
          where sme.user_id = v_plan.user_id
            and sme.row_code = t.row_code
            and sme.col_code = t.col_code
            and sme.revoked_at is null
            and sme.valid @> now()
       )
       and exists (
         with recursive req_t_mods(code) as (
           select mm.module_code
             from qual.matrix_row_module_map mm
             join qual.training_module m on m.code = mm.module_code
            where mm.row_code = t.row_code
              and mm.col_code in ('*', t.col_code)
              and m.module_type = 'T'
           union
           select m.code
             from qual.training_module m
            where m.active
              and m.is_general
              and v_plan.plan_kind = 'onboarding'
              and m.module_type = 'T'
           union
           select d.prerequisite_module_code
             from qual.training_module_dependency d
             join req_t_mods rm on rm.code = d.module_code
             join qual.training_module pm on pm.code = d.prerequisite_module_code
            where d.dependency_kind = 'strict'
              and pm.module_type = 'T'
         )
         select 1
           from qual.staff_module_enrollment e
          where e.plan_id = p_plan_id
            and e.module_code in (select code from req_t_mods)
       )
       and not exists (
         with recursive req_t_mods(code) as (
           select mm.module_code
             from qual.matrix_row_module_map mm
             join qual.training_module m on m.code = mm.module_code
            where mm.row_code = t.row_code
              and mm.col_code in ('*', t.col_code)
              and m.module_type = 'T'
           union
           select m.code
             from qual.training_module m
            where m.active
              and m.is_general
              and v_plan.plan_kind = 'onboarding'
              and m.module_type = 'T'
           union
           select d.prerequisite_module_code
             from qual.training_module_dependency d
             join req_t_mods rm on rm.code = d.module_code
             join qual.training_module pm on pm.code = d.prerequisite_module_code
            where d.dependency_kind = 'strict'
              and pm.module_type = 'T'
         )
         select 1
           from qual.staff_module_enrollment e
          where e.plan_id = p_plan_id
            and e.module_code in (select code from req_t_mods)
            and e.status not in ('examined_passed', 'exempted_prior_ro')
       )
  loop
    perform private.set_change_context('Stage 1 Trainee (T) granted upon completing Theoretical (T) modules');

    insert into qual.staff_matrix_entry (
      user_id, row_code, col_code, level, status, valid,
      basis_type, evidence_note, granted_by, grant_reason, training_plan_id
    ) values (
      v_plan.user_id, v_target.row_code, v_target.col_code, 'T', 'active',
      tstzrange(now(), null, '[)'),
      'training_and_practical',
      'Stage 1 Trainee (T): Theoretical (T) modules completed for plan: ' || v_plan.title,
      v_actor_id,
      'Stage 1 Trainee (T) authorization granted upon completing required Theoretical (T) modules',
      p_plan_id
    )
    returning id into v_entry_id;

    perform private.emit_event(
      'qual.matrix.updated', 'success', 'staff_matrix_entry', v_entry_id, null,
      'Stage 1 Trainee (T) granted upon completing Theoretical (T) modules',
      jsonb_build_object(
        'plan_id', p_plan_id,
        'user_id', v_plan.user_id,
        'row_code', v_target.row_code,
        'col_code', v_target.col_code,
        'level', 'T',
        'stage', 'stage_1_trainee'
      )
    );
  end loop;
end;
$$;
revoke all on function qual.refresh_training_plan_targets(uuid) from public;

create function qual.sync_plan_theoretical_modules(
  p_plan_id uuid,
  p_actor_id uuid default null
)
returns int
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function qual.sync_plan_theoretical_modules(uuid, uuid) from public;


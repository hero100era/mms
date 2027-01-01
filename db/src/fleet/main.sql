-- fleet: commercial vessels and legal/commercial affiliations.

create sequence fleet.class_number_seq
  as integer
  start with 10000
  increment by 1;

-- Sequence usage is owned by mms_owner / SECURITY DEFINER functions; do not expose to capability roles.
revoke all on sequence fleet.class_number_seq from public;

create table fleet.ship (
  id uuid not null default uuidv7(),
  class_number integer not null default nextval('fleet.class_number_seq'),
  imo_number text,
  name text not null,
  previous_names varchar(500),
  gross_tonnage decimal(9, 2),
  build_year int,
  build_date date,
  delivery_date date,
  commissioning_date date,
  keel_laid_date date,
  contract_date date,
  class_entry_date date,
  administration_type varchar(2) not null default 'C' references core.administration_type (code),
  classed_by varchar(20) references core.classification_society (code),
  previous_society varchar(20) references core.classification_society (code),
  port_of_registry varchar(50),
  date_of_registry date,
  registry_number varchar(20),
  call_sign varchar(10),
  official_number varchar(10),
  type_iacs varchar(2) not null references core.vessel_type_iacs (code),
  type_other varchar(50),
  type_mms varchar(2) not null references core.vessel_type_mms (code),
  class_status varchar(2) references core.class_status (code),
  national_tons decimal(9, 2),
  deadweight integer,
  flag_code varchar(3) references core.flag (code),
  builder_org_id uuid references party.organization (id),
  yard_hull_no text,
  imo_exemption_code text,
  imo_exemption_note text,
  mmsi_number varchar(10),
  net_tons decimal(9, 2),
  light_ship decimal(9, 2),
  ballast_capacity decimal(9, 2),
  equipment_number integer,
  length decimal(9, 2),
  length_oa decimal(9, 2),
  length_bp decimal(9, 2),
  moulded_depth decimal(9, 2),
  moulded_breadth decimal(9, 2),
  moulded_draft decimal(9, 2),
  design_draft decimal(9, 2),
  dual_class varchar(20) references core.classification_society (code),
  signal_letter varchar(10),
  is_international_voyage boolean default true,
  is_commercial boolean default true,
  is_inland_waterway boolean default false,
  max_passengers integer default 0,
  certified_persons_count integer default 25,
  has_ballast_water_tanks boolean default true,
  is_self_propelled boolean default true,
  propulsion_power_kw integer,
  status varchar(20) not null default 'in_service',
  responsible_office_unit_id uuid,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_pk primary key (id),
  constraint ship_class_number_uk unique (class_number),
  constraint ship_imo_number_uk unique (imo_number),
  constraint ship_imo_number_ck check (imo_number is null or private.is_valid_imo_number(imo_number)),
  constraint ship_flag_required_ck check (flag_code is not null or status = 'under_construction'),
  constraint ship_imo_or_exemption_ck check (imo_number is not null or status = 'under_construction' or imo_exemption_code is not null),
  constraint ship_imo_exemption_excl_ck check (imo_number is null or imo_exemption_code is null),
  constraint ship_imo_exemption_code_ck check (
    imo_exemption_code is null or imo_exemption_code in (
      'below_scheme_tonnage', 'no_mechanical_propulsion', 'pleasure_yacht_not_trading', 'other'
    )
  ),
  constraint ship_imo_exemption_note_ck check (
    imo_exemption_code is distinct from 'other' or length(btrim(coalesce(imo_exemption_note, ''))) >= 3
  ),
  constraint ship_yard_identity_ck check ((builder_org_id is null) = (yard_hull_no is null)),
  constraint ship_yard_hull_no_ck check (yard_hull_no is null or length(btrim(yard_hull_no)) between 1 and 30),
  constraint ship_identity_ck check (
    imo_number is not null or yard_hull_no is not null or official_number is not null or registry_number is not null
  ),
  constraint ship_yard_identity_uk unique (builder_org_id, yard_hull_no),
  constraint ship_gross_tonnage_ck check (gross_tonnage is null or gross_tonnage > 0),
  constraint ship_build_year_ck check (build_year is null or (build_year between 1900 and 2100)),
  constraint ship_status_fk foreign key (status) references core.ship_status (code),
  constraint ship_responsible_office_fk foreign key (responsible_office_unit_id) references core.org_unit (id)
);
create index ship_responsible_office_ix on fleet.ship (responsible_office_unit_id);
create index ship_search_fts_ix on fleet.ship
  using gin (
    to_tsvector(
      'simple',
      coalesce(name, '') || ' ' || coalesce(imo_number, '') || ' ' ||
      coalesce(call_sign, '') || ' ' || coalesce(mmsi_number, '') || ' ' ||
      coalesce(port_of_registry, '')
    )
  );
create index ship_yard_hull_no_ix on fleet.ship (yard_hull_no) where yard_hull_no is not null;

create function fleet.ship_identity_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.imo_number is distinct from old.imo_number then
    if old.imo_number is not null then
      raise exception 'imo_already_assigned' using errcode = '22023';
    end if;
    if coalesce(current_setting('mms.allow_imo_assign', true), '') <> 'on' then
      raise exception 'imo_assignment_requires_rpc' using errcode = '42501';
    end if;
    new.imo_exemption_code := null;
    new.imo_exemption_note := null;
  end if;

  if old.status <> 'under_construction'
     and (new.builder_org_id is distinct from old.builder_org_id
          or new.yard_hull_no is distinct from old.yard_hull_no) then
    raise exception 'yard_identity_immutable' using errcode = '22023';
  end if;

  return new;
end;
$$;
revoke all on function fleet.ship_identity_guard() from public;

create trigger ship_identity_guard_tg
  before update on fleet.ship
  for each row execute function fleet.ship_identity_guard();

create table fleet.ship_additional_type (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  type_iacs varchar(2) not null references core.vessel_type_iacs (code),
  type_mms varchar(2) not null references core.vessel_type_mms (code),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_additional_type_pk primary key (id),
  constraint ship_additional_type_ship_fk foreign key (ship_id) references fleet.ship (id) on delete cascade,
  constraint ship_additional_type_uk unique (ship_id, type_iacs, type_mms)
);
create index ship_additional_type_ship_ix on fleet.ship_additional_type (ship_id);

create table fleet.ship_party (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  org_id uuid not null,
  party_role text not null,
  valid tstzrange not null default tstzrange(now(), null),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_party_pk primary key (id),
  constraint ship_party_ship_fk foreign key (ship_id) references fleet.ship (id),
  constraint ship_party_org_fk foreign key (org_id) references party.organization (id),
  constraint ship_party_role_ck check (
    party_role in (
      'registered_owner',
      'bareboat_charterer',
      'doc_company',
      'ism_manager',
      'isps_operator',
      'commercial_operator',
      'builder',
      'agent',
      'mlc_owner'
    )
  ),
  constraint ship_party_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint ship_party_ex exclude using gist (ship_id with =, org_id with =, party_role with =, valid with &&)
);
create index ship_party_ship_ix on fleet.ship_party (ship_id);
create index ship_party_org_ix on fleet.ship_party (org_id);

create table fleet.ship_breakdown (
  id uuid not null default uuidv7() primary key,
  ship_id uuid not null references fleet.ship (id) on delete cascade,
  template_id integer references core.breakdown_template (id) on delete set null,
  instantiated_at timestamptz not null default now(),
  instantiated_by uuid references iam.app_user (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint ship_breakdown_ship_uk unique (ship_id)
);
create index ship_breakdown_template_fk_ix on fleet.ship_breakdown (template_id);

create table fleet.ship_breakdown_node (
  id uuid not null default uuidv7() primary key,
  ship_breakdown_id uuid not null references fleet.ship_breakdown (id) on delete cascade,
  ship_id uuid not null references fleet.ship (id) on delete cascade,
  parent_node_id uuid,
  template_node_id integer references core.breakdown_template_node (id) on delete set null,
  node_kind varchar(30) not null default 'system' references core.breakdown_node_kind (code),
  space_type varchar(30) references core.space_type (code),
  equipment_type varchar(30) references core.equipment_type (code),
  code varchar(50) not null,
  instance_no integer,
  name varchar(200) not null,
  description text,
  depth integer not null default 0,
  sort_order integer not null default 0,
  status varchar(20) not null default 'active',
  installed_date date,
  removed_date date,
  replaces_node_id uuid references fleet.ship_breakdown_node (id) on delete set null,
  is_from_template boolean not null default true,
  is_modified boolean not null default false,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint uq_ship_node_breakdown_id_id unique (ship_breakdown_id, id),
  constraint fk_ship_node_parent_same_breakdown
    foreign key (ship_breakdown_id, parent_node_id)
    references fleet.ship_breakdown_node (ship_breakdown_id, id) on delete restrict,
  constraint chk_no_self_parent_ship check (parent_node_id is null or id <> parent_node_id),
  constraint chk_ship_node_status check (status in ('active', 'removed')),
  constraint chk_ship_node_removed_date check (
    (status = 'removed' and removed_date is not null)
    or (status = 'active' and removed_date is null)
  )
);
create unique index uq_ship_node_live_code on fleet.ship_breakdown_node (ship_breakdown_id, code) where (status = 'active');
create index ship_breakdown_node_breakdown_ix on fleet.ship_breakdown_node (ship_breakdown_id);
create index ship_breakdown_node_ship_ix on fleet.ship_breakdown_node (ship_id, status);
create index ship_breakdown_node_parent_ix on fleet.ship_breakdown_node (parent_node_id);
create index ship_breakdown_node_template_ix on fleet.ship_breakdown_node (template_node_id);
create index ship_breakdown_node_replaces_ix on fleet.ship_breakdown_node (replaces_node_id);

create table fleet.ship_breakdown_node_particular (
  id uuid not null default uuidv7() primary key,
  ship_breakdown_node_id uuid not null references fleet.ship_breakdown_node (id) on delete cascade,
  template_particular_id integer references core.breakdown_template_node_particular (id) on delete set null,
  attr_key varchar(100) not null,
  attr_title varchar(200) not null,
  attr_value text,
  data_type core.data_type_enum not null default 'text',
  unit varchar(20),
  selection_options jsonb,
  is_internal boolean not null default false,
  is_modified boolean not null default false,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint uq_snode_attr unique (ship_breakdown_node_id, attr_key)
);
create index ship_breakdown_node_part_node_ix on fleet.ship_breakdown_node_particular (ship_breakdown_node_id);
create index ship_breakdown_node_part_tmpl_ix on fleet.ship_breakdown_node_particular (template_particular_id);

create table fleet.ship_breakdown_event (
  id uuid not null default uuidv7() primary key,
  ship_id uuid not null references fleet.ship (id) on delete cascade,
  ship_breakdown_id uuid not null references fleet.ship_breakdown (id) on delete cascade,
  ship_breakdown_node_id uuid references fleet.ship_breakdown_node (id) on delete set null,
  event_type varchar(40) not null,
  reason_code varchar(40) references core.breakdown_change_reason (code),
  public_summary text,
  internal_note text,
  reference_no varchar(100),
  job_id uuid,
  old_values jsonb,
  new_values jsonb,
  recorded_by uuid references iam.app_user (id),
  recorded_at timestamptz not null default now(),
  constraint ship_breakdown_event_type_ck check (
    event_type in (
      'instantiated', 'cloned', 'node_added', 'node_updated', 'node_moved',
      'particulars_updated', 'node_removed', 'node_replaced',
      'template_upgraded', 'condition_recorded',
      'survey_item_credited', 'survey_item_postponed'
    )
  )
);
create index ship_breakdown_event_ship_ix on fleet.ship_breakdown_event (ship_id, recorded_at desc);
create index ship_breakdown_event_breakdown_ix on fleet.ship_breakdown_event (ship_breakdown_id);
create index ship_breakdown_event_node_ix on fleet.ship_breakdown_event (ship_breakdown_node_id);
create index ship_breakdown_event_job_ix on fleet.ship_breakdown_event (job_id);

create table fleet.ship_breakdown_survey_item (
  id uuid not null default uuidv7() primary key,
  ship_id uuid not null references fleet.ship (id) on delete cascade,
  ship_breakdown_node_id uuid not null references fleet.ship_breakdown_node (id) on delete cascade,
  survey_catalog_id integer not null references core.survey_audit_catalog (id) on delete restrict,
  scheme varchar(20) not null default 'CMS',
  interval_months integer not null default 60,
  last_credited_date date,
  last_credited_job_id uuid,
  next_due_date date,
  postponed_to date,
  ce_eligible boolean not null default false,
  postponement_count integer not null default 0,
  last_credit_method varchar(30),
  status varchar(20) not null default 'active',
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint uq_ship_breakdown_survey_item unique (ship_breakdown_node_id, survey_catalog_id, scheme),
  constraint chk_sbsi_scheme check (scheme in ('CMS', 'CHS', 'PERIODIC')),
  constraint chk_sbsi_interval check (interval_months between 1 and 120),
  constraint chk_sbsi_postponement_count check (postponement_count >= 0),
  constraint chk_sbsi_last_credit_method check (
    last_credit_method is null
    or last_credit_method in (
      'surveyor_open_up', 'surveyor_external_running', 'ce_confirmatory', 'pms_audit', 'checklist_auto'
    )
  ),
  constraint chk_sbsi_status check (status in ('active', 'retired'))
);
create index ship_breakdown_survey_item_ship_ix on fleet.ship_breakdown_survey_item (ship_id, status, next_due_date);
create index ship_breakdown_survey_item_node_ix on fleet.ship_breakdown_survey_item (ship_breakdown_node_id);
create index ship_breakdown_survey_item_cat_ix on fleet.ship_breakdown_survey_item (survey_catalog_id);
create index ship_breakdown_survey_item_job_ix on fleet.ship_breakdown_survey_item (last_credited_job_id);

create table fleet.ship_breakdown_condition (
  id uuid not null default uuidv7() primary key,
  ship_id uuid not null references fleet.ship (id) on delete cascade,
  ship_breakdown_node_id uuid not null references fleet.ship_breakdown_node (id) on delete cascade,
  assessed_date date not null,
  coating_condition varchar(20),
  coating_type varchar(20),
  corrosion_level varchar(20),
  wastage_pct numeric(5, 2),
  job_id uuid,
  assessed_by uuid references iam.app_user (id),
  remarks text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version integer not null default 1,
  constraint chk_sbc_coating_condition check (
    coating_condition is null or coating_condition in ('good', 'fair', 'poor', 'not_coated')
  ),
  constraint chk_sbc_coating_type check (
    coating_type is null or coating_type in ('hard', 'soft', 'semi_hard', 'none')
  ),
  constraint chk_sbc_corrosion_level check (
    corrosion_level is null or corrosion_level in ('none', 'slight', 'moderate', 'substantial', 'excessive')
  ),
  constraint chk_sbc_wastage_pct check (
    wastage_pct is null or (wastage_pct >= 0 and wastage_pct <= 100)
  )
);
create index ship_breakdown_condition_ship_ix on fleet.ship_breakdown_condition (ship_id, assessed_date desc);
create index ship_breakdown_condition_node_ix on fleet.ship_breakdown_condition (ship_breakdown_node_id, assessed_date desc);
create index ship_breakdown_condition_job_ix on fleet.ship_breakdown_condition (job_id);

create trigger ship_stamp
  before insert or update on fleet.ship
  for each row execute function private.stamp();

create trigger ship_audit_capture
  after insert or update or delete on fleet.ship
  for each row execute function private.audit_capture();

create trigger ship_additional_type_stamp
  before insert or update on fleet.ship_additional_type
  for each row execute function private.stamp();

create trigger ship_additional_type_audit_capture
  after insert or update or delete on fleet.ship_additional_type
  for each row execute function private.audit_capture();

create trigger ship_party_stamp
  before insert or update on fleet.ship_party
  for each row execute function private.stamp();

create trigger ship_party_audit_capture
  after insert or update or delete on fleet.ship_party
  for each row execute function private.audit_capture();

create trigger ship_breakdown_stamp
  before insert or update on fleet.ship_breakdown
  for each row execute function private.stamp();

create trigger ship_breakdown_audit_capture
  after insert or update or delete on fleet.ship_breakdown
  for each row execute function private.audit_capture();

create trigger ship_breakdown_node_tree_check
  before insert or update on fleet.ship_breakdown_node
  for each row execute function private.ship_breakdown_node_tree_check();

create trigger ship_breakdown_node_stamp
  before insert or update on fleet.ship_breakdown_node
  for each row execute function private.stamp();

create trigger ship_breakdown_node_audit_capture
  after insert or update or delete on fleet.ship_breakdown_node
  for each row execute function private.audit_capture();

create trigger ship_breakdown_node_particular_stamp
  before insert or update on fleet.ship_breakdown_node_particular
  for each row execute function private.stamp();

create trigger ship_breakdown_node_particular_audit_capture
  after insert or update or delete on fleet.ship_breakdown_node_particular
  for each row execute function private.audit_capture();

create trigger ship_breakdown_event_append_only
  before update or delete on fleet.ship_breakdown_event
  for each row execute function private.breakdown_event_append_only();

create trigger ship_breakdown_survey_item_stamp
  before insert or update on fleet.ship_breakdown_survey_item
  for each row execute function private.stamp();

create trigger ship_breakdown_survey_item_audit_capture
  after insert or update or delete on fleet.ship_breakdown_survey_item
  for each row execute function private.audit_capture();

create trigger ship_breakdown_condition_stamp
  before insert or update on fleet.ship_breakdown_condition
  for each row execute function private.stamp();

create trigger ship_breakdown_condition_audit_capture
  after insert or update or delete on fleet.ship_breakdown_condition
  for each row execute function private.audit_capture();

alter table fleet.ship enable row level security;
alter table fleet.ship_additional_type enable row level security;
alter table fleet.ship_party enable row level security;
alter table fleet.ship_breakdown enable row level security;
alter table fleet.ship_breakdown_node enable row level security;
alter table fleet.ship_breakdown_node_particular enable row level security;
alter table fleet.ship_breakdown_event enable row level security;
alter table fleet.ship_breakdown_survey_item enable row level security;
alter table fleet.ship_breakdown_condition enable row level security;

create policy ship_staff_read on fleet.ship
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_ext_read on fleet.ship
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.ship.id)));

create policy ship_additional_type_staff_read on fleet.ship_additional_type
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_additional_type_ext_read on fleet.ship_additional_type
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.ship_additional_type.ship_id)));

create policy ship_party_staff_read on fleet.ship_party
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_party_ext_read on fleet.ship_party
  for select to ext_user
  using (org_id = any ((select private.my_org_ids())::uuid[]));

create policy ship_breakdown_staff_read on fleet.ship_breakdown
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_breakdown_ext_read on fleet.ship_breakdown
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.ship_breakdown.ship_id)));

create policy ship_breakdown_node_staff_read on fleet.ship_breakdown_node
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_breakdown_node_ext_read on fleet.ship_breakdown_node
  for select to ext_user
  using (exists (
    select 1
    from fleet.ship_breakdown sb
    where sb.id = fleet.ship_breakdown_node.ship_breakdown_id
      and private.ext_can_read_ship(sb.ship_id)
  ));

create policy ship_breakdown_node_particular_staff_read on fleet.ship_breakdown_node_particular
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_breakdown_node_particular_ext_read on fleet.ship_breakdown_node_particular
  for select to ext_user
  using (
    is_internal is false
    and exists (
      select 1
      from fleet.ship_breakdown_node sbn
      join fleet.ship_breakdown sb on sb.id = sbn.ship_breakdown_id
      where sbn.id = fleet.ship_breakdown_node_particular.ship_breakdown_node_id
        and private.ext_can_read_ship(sb.ship_id)
    )
  );

create policy ship_breakdown_event_staff_read on fleet.ship_breakdown_event
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_breakdown_event_ext_read on fleet.ship_breakdown_event
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.ship_breakdown_event.ship_id)));

create policy ship_breakdown_survey_item_staff_read on fleet.ship_breakdown_survey_item
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_breakdown_survey_item_ext_read on fleet.ship_breakdown_survey_item
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.ship_breakdown_survey_item.ship_id)));

create policy ship_breakdown_condition_staff_read on fleet.ship_breakdown_condition
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_breakdown_condition_ext_read on fleet.ship_breakdown_condition
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.ship_breakdown_condition.ship_id)));

grant select on fleet.ship to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_additional_type to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_party to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_breakdown to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_breakdown_node to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_breakdown_node_particular to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_breakdown_event to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_breakdown_survey_item to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_breakdown_condition to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- Vessel register: class notations, certificates, survey schedule, findings
-- ---------------------------------------------------------------------------

create sequence fleet.certificate_no_seq
  as bigint
  start with 100000
  increment by 1;

revoke all on sequence fleet.certificate_no_seq from public;

create table fleet.ship_class_notation (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  notation_id integer not null,
  status text not null default 'requested',
  display_order integer not null default 0,
  assigned_date date,
  effective_date date,
  expiry_date date,
  parameter_values jsonb,
  construction_mark varchar(10),
  approved_by uuid,
  approval_reference varchar(200),
  survey_request_id uuid,
  job_id uuid,
  remarks text,
  is_current boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_class_notation_pk primary key (id),
  constraint ship_class_notation_status_ck check (
    status in ('requested', 'active', 'suspended', 'withdrawn', 'cancelled')
  ),
  constraint ship_class_notation_construction_mark_ck check (
    construction_mark is null or construction_mark in ('✠', '✠·', '●')
  ),
  constraint ship_class_notation_assigned_date_ck check (
    status in ('requested', 'cancelled') or assigned_date is not null
  ),
  constraint ship_class_notation_is_current_ck check (
    (status in ('requested', 'active', 'suspended') and is_current is true)
    or (status in ('withdrawn', 'cancelled') and is_current is false)
  ),
  constraint ship_class_notation_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint ship_class_notation_notation_fk foreign key (notation_id) references core.class_notation (id) on delete restrict,
  constraint ship_class_notation_approved_by_fk foreign key (approved_by) references iam.app_user (id)
);
create index ship_class_notation_ship_ix on fleet.ship_class_notation (ship_id);
create index ship_class_notation_notation_ix on fleet.ship_class_notation (notation_id);
create index ship_class_notation_approved_by_ix on fleet.ship_class_notation (approved_by);
create index ship_class_notation_survey_req_ix on fleet.ship_class_notation (survey_request_id);
create index ship_class_notation_job_ix on fleet.ship_class_notation (job_id);
create unique index ship_class_notation_current_uk
  on fleet.ship_class_notation (ship_id, notation_id)
  where (is_current is true);

create table fleet.ship_class_notation_event (
  id uuid not null default uuidv7(),
  ship_class_notation_id uuid not null,
  ship_id uuid not null,
  event_type text not null,
  from_status text,
  to_status text not null,
  effective_date date not null,
  reason_code varchar(40),
  reason_text text,
  internal_note text,
  parameter_values_before jsonb,
  parameter_values_after jsonb,
  approval_reference varchar(200),
  survey_request_id uuid,
  job_id uuid,
  finding_id uuid,
  actor_id uuid not null,
  occurred_at timestamptz not null default now(),
  constraint ship_class_notation_event_pk primary key (id),
  constraint ship_class_notation_event_type_ck check (
    event_type in ('requested', 'assigned', 'suspended', 'reinstated', 'withdrawn', 'cancelled', 'amended', 'superseded')
  ),
  constraint ship_class_notation_event_scn_fk foreign key (ship_class_notation_id) references fleet.ship_class_notation (id) on delete restrict,
  constraint ship_class_notation_event_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint ship_class_notation_event_reason_fk foreign key (reason_code) references core.notation_status_reason (code),
  constraint ship_class_notation_event_actor_fk foreign key (actor_id) references iam.app_user (id)
);
create index ship_class_notation_event_scn_ix on fleet.ship_class_notation_event (ship_class_notation_id, occurred_at desc);
create index ship_class_notation_event_ship_ix on fleet.ship_class_notation_event (ship_id, occurred_at desc);
create index ship_class_notation_event_reason_ix on fleet.ship_class_notation_event (reason_code);
create index ship_class_notation_event_actor_ix on fleet.ship_class_notation_event (actor_id);
create index ship_class_notation_event_finding_ix on fleet.ship_class_notation_event (finding_id);

-- =============================================================================
-- ADR-0041: Vessel-Scoped Flag Case Authorizations & Immutable Evaluation Ledger
-- =============================================================================

create table fleet.flag_case_authorization (
  id uuid not null default uuidv7() primary key,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  ship_id uuid not null references fleet.ship (id) on delete restrict,
  auth_scope text not null default 'certificate' check (auth_scope in ('certificate', 'survey', 'plan')),
  cert_code varchar(10) references core.certificate_type (code) on delete restrict,
  survey_catalog_id integer references core.survey_audit_catalog (id) on delete restrict,
  plan_type_code text references core.plan_approval_type (code) on delete restrict,
  operation_code text check (operation_code is null or operation_code in ('full_term', 'short_term', 'conditional', 'endorse', 'extend', 'exemption')),
  reference_no text not null,
  effective_period tstzrange not null,
  max_validity_months integer check (max_validity_months is null or max_validity_months > 0),
  conditions_text text,
  source_document_id uuid references core.document (id) on delete set null,
  status text not null default 'draft' check (status in ('draft', 'pending_review', 'active', 'used', 'expired', 'revoked')),
  created_by uuid references iam.app_user (id),
  created_at timestamptz not null default now(),
  submitted_by uuid references iam.app_user (id),
  submitted_at timestamptz,
  approved_by uuid references iam.app_user (id),
  approved_at timestamptz,
  updated_by uuid references iam.app_user (id),
  updated_at timestamptz not null default now(),
  constraint flag_case_auth_target_ck check (
    (auth_scope = 'certificate' and cert_code is not null)
    or (auth_scope = 'survey' and survey_catalog_id is not null)
    or (auth_scope = 'plan' and plan_type_code is not null)
  ),
  constraint flag_case_auth_period_ck check (not isempty(effective_period)),
  constraint flag_case_auth_four_eyes_ck check (
    status not in ('active', 'used')
    or (
      approved_by is not null
      and approved_at is not null
      and (submitted_by is null or approved_by <> submitted_by)
      and (created_by is null or approved_by <> created_by)
    )
  )
);
create index flag_case_auth_ship_ix on fleet.flag_case_authorization (ship_id, flag_code, auth_scope, status);
create index flag_case_auth_period_gist on fleet.flag_case_authorization using gist (effective_period);

create table fleet.flag_authorization_evaluation (
  id uuid not null default uuidv7() primary key,
  ship_id uuid not null references fleet.ship (id) on delete restrict,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  eval_scope text not null default 'certificate' check (eval_scope in ('certificate', 'survey', 'plan')),
  cert_code varchar(10) references core.certificate_type (code) on delete restrict,
  survey_catalog_id integer references core.survey_audit_catalog (id) on delete restrict,
  plan_type_code text references core.plan_approval_type (code) on delete restrict,
  convention_code text references core.maritime_convention (code) on delete restrict,
  operation_code text not null,
  decision text not null check (decision in ('AUTHORIZED', 'NOT_AUTHORIZED', 'APPROVAL_REQUIRED', 'UNDETERMINED')),
  auth_level text,
  document_outcome_code text references core.certificate_document_outcome (code) on delete restrict,
  template_code varchar(10) references core.certificate_template (code) on delete set null,
  max_validity_months integer,
  instrument_id uuid references core.ro_delegation_instrument (id) on delete set null,
  instrument_version integer,
  case_authorization_id uuid references fleet.flag_case_authorization (id) on delete set null,
  convention_applicability_id uuid references core.flag_convention_applicability (id) on delete set null,
  personnel_user_id uuid references iam.app_user (id),
  personnel_authorized boolean,
  reason_code text not null,
  reason_detail text not null,
  input_snapshot_json jsonb not null default '{}'::jsonb,
  evaluated_at timestamptz not null default now(),
  evaluated_by uuid references iam.app_user (id),
  job_id uuid,
  certificate_line_id uuid
);
create index flag_auth_eval_ship_ix on fleet.flag_authorization_evaluation (ship_id, evaluated_at desc);
create index flag_auth_eval_job_ix on fleet.flag_authorization_evaluation (job_id) where job_id is not null;
create index flag_auth_eval_line_ix on fleet.flag_authorization_evaluation (certificate_line_id) where certificate_line_id is not null;

create trigger flag_auth_eval_immutable_tr
  before update or delete on fleet.flag_authorization_evaluation
  for each row execute function private.block_flag_evaluation_mutation();

create table fleet.certificate (
  id uuid not null default uuidv7(),
  certificate_no bigint not null default nextval('fleet.certificate_no_seq'),
  version integer not null default 1,
  ship_id uuid,
  org_id uuid,
  certificate_template_code varchar(32),
  status varchar(2) not null,
  remarks text,
  issuing_society_code varchar(20) not null,
  cert_code varchar(10) not null,
  validity_type varchar(2) not null,
  category varchar(3) not null,
  internal_category varchar(3) not null,
  description varchar(120),
  issue_date date not null,
  expiry_date date,
  extended_date date,
  mlc_declaration_date date,
  mlc_declaration_place varchar(50),
  doc_administration varchar(3),
  cert_document_id uuid,
  draft_document_id uuid,
  class_notation_text text,
  notation_reissue_required boolean not null default false,
  document_outcome_code text,
  delegation_evaluation_id uuid,
  flag_code_at_issuance varchar(3),
  superseded_by_id uuid,
  utn text,
  place_of_issue varchar(100),
  form_data jsonb not null default '{}'::jsonb,
  data_snapshot jsonb,
  pdf_sha256 text,
  signed_at timestamptz,
  signer_subject text,
  signature_level text,
  issued_pdf_storage_key text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint certificate_pk primary key (id),
  constraint certificate_no_version_uk unique (certificate_no, version),
  constraint certificate_version_ck check (version >= 1),
  constraint certificate_target_ck check (ship_id is not null or org_id is not null),
  constraint certificate_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint certificate_org_fk foreign key (org_id) references party.organization (id) on delete restrict,
  constraint certificate_template_fk foreign key (certificate_template_code) references core.certificate_template (code) on delete set null,
  constraint certificate_status_fk foreign key (status) references core.certificate_status (code),
  constraint certificate_issuing_society_fk foreign key (issuing_society_code) references core.classification_society (code),
  constraint certificate_cert_code_fk foreign key (cert_code) references core.certificate_type (code),
  constraint certificate_validity_type_fk foreign key (validity_type) references core.certificate_validity_type (code),
  constraint certificate_category_fk foreign key (category) references core.certificate_category (code),
  constraint certificate_internal_category_fk foreign key (internal_category) references core.certificate_internal_category (code),
  constraint certificate_cert_doc_fk foreign key (cert_document_id) references core.document (id) on delete set null,
  constraint certificate_draft_doc_fk foreign key (draft_document_id) references core.document (id) on delete set null,
  constraint certificate_doc_admin_fk foreign key (doc_administration) references core.flag (code),
  constraint certificate_doc_outcome_fk foreign key (document_outcome_code) references core.certificate_document_outcome (code),
  constraint certificate_delegation_eval_fk foreign key (delegation_evaluation_id) references fleet.flag_authorization_evaluation (id) on delete set null,
  constraint certificate_flag_at_issuance_fk foreign key (flag_code_at_issuance) references core.flag (code),
  constraint certificate_superseded_by_fk foreign key (superseded_by_id) references fleet.certificate (id) on delete set null,
  constraint certificate_form_data_ck check (jsonb_typeof(form_data) = 'object')
);
create unique index certificate_utn_uk
  on fleet.certificate (utn)
  where utn is not null;

create table fleet.ship_certificate_data (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  cert_code varchar(10) not null,
  form_data jsonb not null default '{}'::jsonb,
  last_certificate_id uuid,
  last_template_code varchar(32),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_certificate_data_pk primary key (id),
  constraint ship_certificate_data_uk unique (ship_id, cert_code),
  constraint ship_certificate_data_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint ship_certificate_data_cert_type_fk foreign key (cert_code) references core.certificate_type (code) on delete restrict,
  constraint ship_certificate_data_last_cert_fk foreign key (last_certificate_id) references fleet.certificate (id) on delete set null,
  constraint ship_certificate_data_last_tpl_fk foreign key (last_template_code) references core.certificate_template (code) on delete set null,
  constraint ship_certificate_data_json_ck check (jsonb_typeof(form_data) = 'object')
);
create index ship_certificate_data_ship_ix on fleet.ship_certificate_data (ship_id);

create table fleet.external_admin_certificate (
  id uuid not null default uuidv7() primary key,
  ship_id uuid not null references fleet.ship (id) on delete restrict,
  flag_code varchar(3) not null references core.flag (code) on delete restrict,
  cert_code varchar(10) not null references core.certificate_type (code) on delete restrict,
  job_id uuid,
  certificate_line_id uuid,
  evaluation_id uuid references fleet.flag_authorization_evaluation (id) on delete set null,
  status text not null default 'pending_submission' check (status in ('pending_submission', 'submitted_to_admin', 'admin_issued', 'admin_rejected', 'cancelled')),
  submitted_at timestamptz,
  submitted_by uuid references iam.app_user (id),
  submission_reference text,
  admin_response_at timestamptz,
  admin_certificate_no text,
  admin_issue_date date,
  admin_expiry_date date,
  admin_document_id uuid references core.document (id) on delete set null,
  linked_certificate_id uuid references fleet.certificate (id) on delete set null,
  notes text,
  created_by uuid references iam.app_user (id),
  created_at timestamptz not null default now(),
  updated_by uuid references iam.app_user (id),
  updated_at timestamptz not null default now()
);
create index ext_admin_cert_ship_ix on fleet.external_admin_certificate (ship_id, status);
create index ext_admin_cert_flag_ix on fleet.external_admin_certificate (flag_code, cert_code, status);
create index ext_admin_cert_line_ix on fleet.external_admin_certificate (certificate_line_id) where certificate_line_id is not null;
create index certificate_ship_ix on fleet.certificate (ship_id);
create index certificate_superseded_by_ix on fleet.certificate (superseded_by_id);
create index certificate_org_ix on fleet.certificate (org_id);
create index certificate_cert_code_ix on fleet.certificate (cert_code);
create index certificate_doc_admin_ix on fleet.certificate (doc_administration);
create unique index certificate_active_no_uk on fleet.certificate (certificate_no) where (is_active is true);

create table fleet.survey_cycle (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  cycle_kind text not null,
  certificate_id uuid,
  anniversary_month smallint not null,
  anniversary_day smallint not null,
  cycle_start_date date not null,
  cycle_expiry_date date not null,
  harmonised_with_id uuid,
  status text not null default 'active',
  is_provisional boolean not null default false,
  supersedes_id uuid,
  basis_note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint survey_cycle_pk primary key (id),
  constraint survey_cycle_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint survey_cycle_certificate_fk foreign key (certificate_id) references fleet.certificate (id) on delete restrict,
  constraint survey_cycle_harmonised_fk foreign key (harmonised_with_id) references fleet.survey_cycle (id) on delete set null,
  constraint survey_cycle_supersedes_fk foreign key (supersedes_id) references fleet.survey_cycle (id) on delete set null,
  constraint survey_cycle_kind_ck check (cycle_kind in ('hssc', 'class', 'certificate', 'ism', 'isps', 'mlc', 'tailshaft', 'boiler')),
  constraint survey_cycle_cert_scope_ck check (
    (cycle_kind = 'certificate' and certificate_id is not null)
    or (cycle_kind <> 'certificate' and certificate_id is null)
  ),
  constraint survey_cycle_anniv_ck check (anniversary_month between 1 and 12 and anniversary_day between 1 and 31),
  constraint survey_cycle_dates_ck check (cycle_expiry_date > cycle_start_date),
  constraint survey_cycle_status_ck check (status in ('active', 'superseded'))
);
create index survey_cycle_ship_ix on fleet.survey_cycle (ship_id);
create index survey_cycle_harmonised_ix on fleet.survey_cycle (harmonised_with_id);
create unique index survey_cycle_active_ship_kind_uk on fleet.survey_cycle (ship_id, cycle_kind)
  where (status = 'active' and certificate_id is null);
create unique index survey_cycle_active_cert_uk on fleet.survey_cycle (certificate_id)
  where (status = 'active' and certificate_id is not null);

create table fleet.survey_audit (
  id uuid not null default uuidv7(),
  ship_id uuid,
  org_id uuid,
  certificate_type_code varchar(10),
  certificate_id uuid,
  survey_catalog_id integer,
  ship_class_notation_id uuid,
  survey_cycle_id uuid,
  obligation_kind text,
  cycle_anniversary_index smallint,
  description varchar(120) not null,
  last_held_date date,
  place_held varchar(50) not null,
  completed_for_cycle boolean not null default false,
  commenced_date date,
  commenced_job_id uuid,
  last_completed_job_id uuid,
  due_date date,
  postponement_date date,
  extension_until date,
  extension_basis text,
  extension_document_id uuid,
  satisfied_by_survey_audit_id uuid,
  schedule_status varchar(2) references core.survey_audit_status (code),
  window_from date,
  window_to date,
  fee decimal(9, 2),
  is_ordered boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint survey_audit_pk primary key (id),
  constraint survey_audit_target_ck check (ship_id is not null or org_id is not null or certificate_id is not null),
  constraint survey_audit_range_ck check (window_from is null or window_to is null or window_to >= window_from),
  constraint survey_audit_obligation_kind_ck check (
    obligation_kind is null
    or obligation_kind in (
      'annual', 'intermediate', 'periodical', 'renewal', 'bottom',
      'continuous_item', 'audit_initial', 'audit_intermediate', 'audit_renewal',
      'tailshaft', 'boiler', 'other'
    )
  ),
  constraint survey_audit_anniv_idx_ck check (cycle_anniversary_index is null or cycle_anniversary_index between 1 and 5),
  constraint survey_audit_extension_basis_ck check (
    extension_basis is null
    or extension_basis in ('solas_i_14_e', 'solas_i_14_f', 'class_postponement', 'iacs_ur_z21', 'force_majeure_class')
  ),
  constraint survey_audit_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint survey_audit_org_fk foreign key (org_id) references party.organization (id) on delete restrict,
  constraint survey_audit_certificate_type_fk foreign key (certificate_type_code) references core.certificate_type (code) on delete set null,
  constraint survey_audit_certificate_fk foreign key (certificate_id) references fleet.certificate (id) on delete restrict,
  constraint survey_audit_catalog_fk foreign key (survey_catalog_id) references core.survey_audit_catalog (id) on delete set null,
  constraint survey_audit_ship_notation_fk foreign key (ship_class_notation_id) references fleet.ship_class_notation (id) on delete set null,
  constraint survey_audit_cycle_fk foreign key (survey_cycle_id) references fleet.survey_cycle (id) on delete restrict,
  constraint survey_audit_extension_doc_fk foreign key (extension_document_id) references core.document (id) on delete set null,
  constraint survey_audit_satisfied_by_fk foreign key (satisfied_by_survey_audit_id) references fleet.survey_audit (id) on delete set null
);
create index survey_audit_cycle_ix on fleet.survey_audit (survey_cycle_id);
create index survey_audit_satisfied_by_ix on fleet.survey_audit (satisfied_by_survey_audit_id);

-- ADR-0041: Append-only certificate endorsement ledger (HSSC Annual/Intermediate/Periodical + IACS PR1C Extension)
create table fleet.certificate_endorsement (
  id uuid not null default uuidv7(),
  certificate_id uuid not null,
  endorsement_kind text not null,
  anniversary_index smallint,
  survey_audit_id uuid,
  endorsed_date date not null,
  place_endorsed varchar(100),
  endorsed_by_user_id uuid,
  job_id uuid,
  job_report_id uuid,
  certificate_line_id uuid,
  remarks text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint certificate_endorsement_pk primary key (id),
  constraint certificate_endorsement_cert_fk foreign key (certificate_id) references fleet.certificate (id) on delete restrict,
  constraint certificate_endorsement_sa_fk foreign key (survey_audit_id) references fleet.survey_audit (id) on delete set null,
  constraint certificate_endorsement_user_fk foreign key (endorsed_by_user_id) references iam.app_user (id) on delete set null,
  constraint certificate_endorsement_kind_ck check (
    endorsement_kind in ('annual', 'intermediate', 'periodical', 'bottom', 'extension', 'statement')
  ),
  constraint certificate_endorsement_anniv_ck check (
    anniversary_index is null or anniversary_index between 1 and 4
  ),
  constraint certificate_endorsement_interm_window_ck check (
    endorsement_kind <> 'intermediate'
    or anniversary_index is null
    or anniversary_index in (2, 3)
  )
);
create unique index certificate_endorsement_slot_uk
  on fleet.certificate_endorsement (certificate_id, anniversary_index)
  where (endorsement_kind in ('annual', 'intermediate', 'periodical') and anniversary_index is not null);
create unique index certificate_endorsement_intermediate_uk
  on fleet.certificate_endorsement (certificate_id)
  where (endorsement_kind = 'intermediate');
create unique index certificate_endorsement_cert_line_uk
  on fleet.certificate_endorsement (certificate_line_id)
  where (certificate_line_id is not null);
create index certificate_endorsement_cert_ix on fleet.certificate_endorsement (certificate_id);
create index certificate_endorsement_job_ix on fleet.certificate_endorsement (job_id);

create table fleet.survey_schedule_event (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  survey_cycle_id uuid,
  survey_audit_id uuid,
  event_type text not null,
  legal_basis text,
  before_values jsonb,
  after_values jsonb,
  job_id uuid,
  job_report_id uuid,
  authorisation_document_id uuid,
  actor_id uuid,
  occurred_at timestamptz not null default now(),
  constraint survey_schedule_event_pk primary key (id),
  constraint survey_schedule_event_type_ck check (
    event_type in (
      'credited', 'partial_credited', 'renewal_commenced', 'cycle_created',
      'cycle_rebased', 'anniversary_amended', 'extension_granted',
      'postponement_granted', 'became_overdue', 'overdue_cleared',
      'obligation_waived_by_intermediate', 'manual_correction',
      'window_recomputed', 'completed_overdue', 'harmonisation_broken'
    )
  ),
  constraint survey_schedule_event_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint survey_schedule_event_cycle_fk foreign key (survey_cycle_id) references fleet.survey_cycle (id) on delete restrict,
  constraint survey_schedule_event_sa_fk foreign key (survey_audit_id) references fleet.survey_audit (id) on delete restrict,
  constraint survey_schedule_event_auth_doc_fk foreign key (authorisation_document_id) references core.document (id) on delete set null,
  constraint survey_schedule_event_actor_fk foreign key (actor_id) references iam.app_user (id)
);
create index survey_schedule_event_ship_ix on fleet.survey_schedule_event (ship_id, occurred_at desc);
create index survey_schedule_event_cycle_ix on fleet.survey_schedule_event (survey_cycle_id, occurred_at desc);
create index survey_schedule_event_sa_ix on fleet.survey_schedule_event (survey_audit_id, occurred_at desc);
create index survey_audit_ship_ix on fleet.survey_audit (ship_id);
create index survey_audit_org_ix on fleet.survey_audit (org_id);
create index survey_audit_certificate_ix on fleet.survey_audit (certificate_id);
create index survey_audit_catalog_ix on fleet.survey_audit (survey_catalog_id);
create index survey_audit_ship_notation_ix on fleet.survey_audit (ship_class_notation_id);
create index survey_audit_due_ix on fleet.survey_audit (due_date) where (is_active is true);

create table fleet.finding_comment (
  id uuid not null default uuidv7(),
  ship_id uuid,
  org_id uuid,
  finding_type varchar(2) not null,
  is_private boolean not null default false,
  date_issued date not null,
  place_issued varchar(50),
  due_date date,
  status varchar(1) not null,
  postponed_due_date date,
  mms_reference varchar(20),
  subject varchar(500) not null,
  body text not null,
  risk_mitigation text,
  regulatory_reference text,
  severity text,
  raised_by uuid,
  closed_by uuid,
  closed_at timestamptz,
  closing_job_id uuid,
  flag_concurrence_doc_id uuid,
  ship_breakdown_node_id uuid,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint finding_comment_pk primary key (id),
  constraint finding_comment_target_ck check (ship_id is not null or org_id is not null),
  constraint finding_comment_severity_ck check (
    severity is null or severity in (
      'detainable', 'major_non_conformity', 'action_required_prior_to_departure',
      'rectify_within_14_days', 'rectify_within_30_days', 'next_scheduled_survey'
    )
  ),
  constraint finding_comment_ship_fk foreign key (ship_id) references fleet.ship (id) on delete cascade,
  constraint finding_comment_org_fk foreign key (org_id) references party.organization (id) on delete cascade,
  constraint finding_comment_type_fk foreign key (finding_type) references core.finding_type (code),
  constraint finding_comment_status_fk foreign key (status) references core.finding_status (code),
  constraint finding_comment_raised_by_fk foreign key (raised_by) references iam.app_user (id),
  constraint finding_comment_closed_by_fk foreign key (closed_by) references iam.app_user (id),
  constraint finding_comment_flag_doc_fk foreign key (flag_concurrence_doc_id) references core.document (id) on delete set null,
  constraint finding_comment_breakdown_node_fk foreign key (ship_breakdown_node_id) references fleet.ship_breakdown_node (id) on delete restrict
);
create index finding_comment_ship_ix on fleet.finding_comment (ship_id);
create index finding_comment_org_ix on fleet.finding_comment (org_id);
create index finding_comment_status_ix on fleet.finding_comment (status) where (is_active is true);
create index finding_comment_breakdown_node_ix on fleet.finding_comment (ship_breakdown_node_id);

create table fleet.finding_comment_certificate (
  finding_comment_id uuid not null references fleet.finding_comment (id) on delete cascade,
  certificate_id uuid not null references fleet.certificate (id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint finding_comment_certificate_pk primary key (finding_comment_id, certificate_id)
);
create index finding_comment_cert_cert_ix on fleet.finding_comment_certificate (certificate_id);

create table fleet.finding_comment_survey_audit (
  finding_comment_id uuid not null references fleet.finding_comment (id) on delete cascade,
  survey_audit_id uuid not null references fleet.survey_audit (id) on delete cascade,
  is_postponed boolean not null default false,
  created_at timestamptz not null default now(),
  constraint finding_comment_survey_audit_pk primary key (finding_comment_id, survey_audit_id)
);
create index finding_comment_sa_audit_ix on fleet.finding_comment_survey_audit (survey_audit_id);

alter table fleet.ship_class_notation_event
  add constraint ship_class_notation_event_finding_fk
  foreign key (finding_id) references fleet.finding_comment (id) on delete set null;

create trigger ship_class_notation_event_append_only
  before update or delete on fleet.ship_class_notation_event
  for each row execute function private.notation_event_append_only();

create trigger ship_class_notation_stamp
  before insert or update on fleet.ship_class_notation
  for each row execute function private.stamp();

create trigger ship_class_notation_audit_capture
  after insert or update or delete on fleet.ship_class_notation
  for each row execute function private.audit_capture();

create trigger certificate_stamp
  before insert or update on fleet.certificate
  for each row execute function private.stamp();

create trigger certificate_issuance_immutability
  before update on fleet.certificate
  for each row execute function private.guard_certificate_issuance_immutability();

create trigger certificate_audit_capture
  after insert or update or delete on fleet.certificate
  for each row execute function private.audit_capture();

create trigger certificate_endorsement_stamp
  before insert or update on fleet.certificate_endorsement
  for each row execute function private.stamp();

create trigger certificate_endorsement_audit_capture
  after insert or update or delete on fleet.certificate_endorsement
  for each row execute function private.audit_capture();

create trigger survey_cycle_stamp
  before insert or update on fleet.survey_cycle
  for each row execute function private.stamp();

create trigger survey_cycle_audit_capture
  after insert or update or delete on fleet.survey_cycle
  for each row execute function private.audit_capture();

create trigger survey_schedule_event_append_only
  before update or delete on fleet.survey_schedule_event
  for each row execute function private.survey_schedule_event_append_only();

create trigger survey_audit_stamp
  before insert or update on fleet.survey_audit
  for each row execute function private.stamp();

create trigger survey_audit_audit_capture
  after insert or update or delete on fleet.survey_audit
  for each row execute function private.audit_capture();

create trigger finding_comment_stamp
  before insert or update on fleet.finding_comment
  for each row execute function private.stamp();

create trigger finding_comment_audit_capture
  after insert or update or delete on fleet.finding_comment
  for each row execute function private.audit_capture();

create trigger finding_comment_certificate_audit_capture
  after insert or update or delete on fleet.finding_comment_certificate
  for each row execute function private.audit_capture();

create trigger finding_comment_survey_audit_audit_capture
  after insert or update or delete on fleet.finding_comment_survey_audit
  for each row execute function private.audit_capture();

alter table fleet.ship_class_notation enable row level security;
alter table fleet.ship_class_notation_event enable row level security;
alter table fleet.certificate enable row level security;
alter table fleet.certificate_endorsement enable row level security;
alter table fleet.survey_cycle enable row level security;
alter table fleet.survey_schedule_event enable row level security;
alter table fleet.survey_audit enable row level security;
alter table fleet.finding_comment enable row level security;
alter table fleet.finding_comment_certificate enable row level security;
alter table fleet.finding_comment_survey_audit enable row level security;

create policy ship_class_notation_staff_read on fleet.ship_class_notation
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_class_notation_ext_read on fleet.ship_class_notation
  for select to ext_user
  using (
    status in ('active', 'suspended', 'withdrawn')
    and (private.ext_can_read_ship(fleet.ship_class_notation.ship_id))
  );

create policy ship_class_notation_event_staff_read on fleet.ship_class_notation_event
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_class_notation_event_ext_read on fleet.ship_class_notation_event
  for select to ext_user
  using (
    event_type in ('assigned', 'suspended', 'reinstated', 'withdrawn', 'amended', 'superseded')
    and (private.ext_can_read_ship(fleet.ship_class_notation_event.ship_id))
  );

create policy certificate_staff_read on fleet.certificate
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy certificate_ext_read on fleet.certificate
  for select to ext_user
  using (
    (ship_id is not null and private.ext_can_read_ship(fleet.certificate.ship_id))
    or (ship_id is null and org_id = any ((select private.my_org_ids())::uuid[]))
  );

create policy certificate_endorsement_staff_read on fleet.certificate_endorsement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy certificate_endorsement_ext_read on fleet.certificate_endorsement
  for select to ext_user
  using (exists (
    select 1
    from fleet.certificate c
    where c.id = fleet.certificate_endorsement.certificate_id
  ));

create policy survey_cycle_staff_read on fleet.survey_cycle
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy survey_cycle_ext_read on fleet.survey_cycle
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.survey_cycle.ship_id)));

create policy survey_schedule_event_staff_read on fleet.survey_schedule_event
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy survey_schedule_event_ext_read on fleet.survey_schedule_event
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.survey_schedule_event.ship_id)));

create policy survey_audit_staff_read on fleet.survey_audit
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy survey_audit_ext_read on fleet.survey_audit
  for select to ext_user
  using (
    (ship_id is not null and private.ext_can_read_ship(fleet.survey_audit.ship_id))
    or (
      ship_id is null and (
        org_id = any ((select private.my_org_ids())::uuid[])
        or exists (
          select 1
          from fleet.certificate c
          where c.id = fleet.survey_audit.certificate_id
        )
      )
    )
  );

create policy finding_comment_staff_read on fleet.finding_comment
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy finding_comment_ext_read on fleet.finding_comment
  for select to ext_user
  using (
    is_private is false
    and (
      (ship_id is not null and private.ext_can_read_ship(fleet.finding_comment.ship_id))
      or (ship_id is null and org_id = any ((select private.my_org_ids())::uuid[]))
    )
  );

create policy finding_comment_certificate_staff_read on fleet.finding_comment_certificate
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy finding_comment_certificate_ext_read on fleet.finding_comment_certificate
  for select to ext_user
  using (exists (
    select 1
    from fleet.finding_comment fc
    where fc.id = fleet.finding_comment_certificate.finding_comment_id
  ));

create policy finding_comment_survey_audit_staff_read on fleet.finding_comment_survey_audit
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy finding_comment_survey_audit_ext_read on fleet.finding_comment_survey_audit
  for select to ext_user
  using (exists (
    select 1
    from fleet.finding_comment fc
    where fc.id = fleet.finding_comment_survey_audit.finding_comment_id
  ));

grant select on fleet.ship_class_notation to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.ship_class_notation_event to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.certificate to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.certificate_endorsement to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.survey_cycle to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.survey_schedule_event to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.survey_audit to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.finding_comment to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.finding_comment_certificate to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.finding_comment_survey_audit to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ADR-0041 triggers, RLS, and grants
create trigger flag_case_auth_audit_capture
  after insert or update or delete on fleet.flag_case_authorization
  for each row execute function private.audit_capture();
create trigger external_admin_cert_audit_capture
  after insert or update or delete on fleet.external_admin_certificate
  for each row execute function private.audit_capture();

alter table fleet.flag_case_authorization enable row level security;
alter table fleet.flag_authorization_evaluation enable row level security;
alter table fleet.external_admin_certificate enable row level security;

create policy flag_case_auth_staff_read on fleet.flag_case_authorization
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy flag_auth_eval_staff_read on fleet.flag_authorization_evaluation
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy external_admin_cert_staff_read on fleet.external_admin_certificate
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on fleet.flag_case_authorization to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.flag_authorization_evaluation to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on fleet.external_admin_certificate to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- =============================================================================
-- ADR-0043: Ship-Level Retroactive Requirement Ledger
-- Bridges core.retroactive_requirement to fleet.finding_comment (type 'R').
-- =============================================================================

create table fleet.ship_retroactive_requirement (
  id uuid not null default uuidv7(),
  ship_id uuid not null references fleet.ship (id) on delete cascade,
  retroactive_requirement_id uuid not null references core.retroactive_requirement (id) on delete restrict,
  applicability_status text not null default 'applicable',
  applicability_reason text,
  applicability_snapshot jsonb not null default '{}'::jsonb,
  computed_due_date date,
  due_survey_audit_id uuid references fleet.survey_audit (id) on delete set null,
  finding_comment_id uuid references fleet.finding_comment (id) on delete set null,
  exemption_document_id uuid references core.document (id) on delete set null,
  exclusion_reason text,
  evaluated_at timestamptz not null default now(),
  evaluated_by uuid references iam.app_user (id),
  closed_job_id uuid,
  closed_report_id uuid,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid references iam.app_user (id),
  updated_at timestamptz not null default now(),
  updated_by uuid references iam.app_user (id),
  row_version int not null default 1,
  constraint ship_retroactive_req_pk primary key (id),
  constraint ship_retroactive_req_uk unique (ship_id, retroactive_requirement_id),
  constraint ship_retroactive_req_status_ck check (
    applicability_status in ('applicable', 'not_applicable_verified', 'exempted', 'superseded')
  )
);
create index ship_retroactive_req_ship_ix on fleet.ship_retroactive_requirement (ship_id);
create index ship_retroactive_req_req_ix on fleet.ship_retroactive_requirement (retroactive_requirement_id);
create index ship_retroactive_req_fc_ix on fleet.ship_retroactive_requirement (finding_comment_id) where (finding_comment_id is not null);

create trigger ship_retroactive_req_audit_capture
  after insert or update or delete on fleet.ship_retroactive_requirement
  for each row execute function private.audit_capture();

alter table fleet.ship_retroactive_requirement enable row level security;

create policy ship_retroactive_req_staff_read on fleet.ship_retroactive_requirement
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_retroactive_req_ext_read on fleet.ship_retroactive_requirement
  for select to ext_user
  using (private.ext_can_read_ship(ship_id));

grant select on fleet.ship_retroactive_requirement to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create trigger ship_certificate_data_stamp
  before insert or update on fleet.ship_certificate_data
  for each row execute function private.stamp();

create trigger ship_certificate_data_audit_capture
  after insert or update or delete on fleet.ship_certificate_data
  for each row execute function private.audit_capture();

alter table fleet.ship_certificate_data enable row level security;

create policy ship_certificate_data_staff_read on fleet.ship_certificate_data
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_certificate_data_ext_read on fleet.ship_certificate_data
  for select to ext_user
  using (private.ext_can_read_ship(ship_id));

grant select on fleet.ship_certificate_data to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- ---------------------------------------------------------------------------
-- ADR-0046: Versioned Vessel Regulatory Applicability Assessment
-- ---------------------------------------------------------------------------
create table fleet.ship_applicability_assessment (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  context text not null default 'registration',
  revision_no integer not null default 1,
  status text not null default 'draft',
  effective_date date not null default current_date,
  input_snapshot jsonb not null default '{}'::jsonb,
  input_digest text not null,
  evaluated_at timestamptz not null default now(),
  activated_by uuid,
  activated_at timestamptz,
  activation_ref text,
  supersedes_id uuid,
  remarks text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_app_assess_pk primary key (id),
  constraint ship_app_assess_ship_fk foreign key (ship_id) references fleet.ship (id) on delete restrict,
  constraint ship_app_assess_supersedes_fk foreign key (supersedes_id) references fleet.ship_applicability_assessment (id) on delete set null,
  constraint ship_app_assess_ship_ctx_rev_uk unique (ship_id, context, revision_no),
  constraint ship_app_assess_ctx_ck check (context in ('registration', 'class_admission', 'flag_change', 'reassessment')),
  constraint ship_app_assess_status_ck check (
    status in ('draft', 'evaluated', 'needs_information', 'activated', 'superseded', 'rejected')
  )
);
create index ship_app_assess_ship_ix on fleet.ship_applicability_assessment (ship_id, created_at desc);

create table fleet.ship_applicability_decision (
  id uuid not null default uuidv7(),
  assessment_id uuid not null,
  target_kind text not null default 'certificate',
  target_code varchar(30) not null,
  decision text not null,
  delegation_route text,
  reason_code text not null,
  explanation text not null,
  clause_reference text,
  missing_inputs jsonb not null default '[]'::jsonb,
  override_reason text,
  evidence_document_id uuid,
  materialized_survey_cycle_id uuid,
  materialized_survey_audit_id uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_app_dec_pk primary key (id),
  constraint ship_app_dec_assess_fk foreign key (assessment_id) references fleet.ship_applicability_assessment (id) on delete cascade,
  constraint ship_app_dec_doc_fk foreign key (evidence_document_id) references core.document (id) on delete set null,
  constraint ship_app_dec_cycle_fk foreign key (materialized_survey_cycle_id) references fleet.survey_cycle (id) on delete set null,
  constraint ship_app_dec_sa_fk foreign key (materialized_survey_audit_id) references fleet.survey_audit (id) on delete set null,
  constraint ship_app_dec_uk unique (assessment_id, target_kind, target_code),
  constraint ship_app_dec_kind_ck check (target_kind in ('certificate', 'survey', 'notation', 'plan', 'other')),
  constraint ship_app_dec_val_ck check (
    decision in ('REQUIRED', 'NOT_APPLICABLE', 'CONDITIONAL', 'OPTIONAL', 'UNDETERMINED')
  )
);
create index ship_app_dec_assess_ix on fleet.ship_applicability_decision (assessment_id);

create trigger ship_app_assess_stamp
  before insert or update on fleet.ship_applicability_assessment
  for each row execute function private.stamp();

create trigger ship_app_assess_audit_capture
  after insert or update or delete on fleet.ship_applicability_assessment
  for each row execute function private.audit_capture();

create trigger ship_app_dec_stamp
  before insert or update on fleet.ship_applicability_decision
  for each row execute function private.stamp();

create trigger ship_app_dec_audit_capture
  after insert or update or delete on fleet.ship_applicability_decision
  for each row execute function private.audit_capture();

alter table fleet.ship_applicability_assessment enable row level security;
alter table fleet.ship_applicability_decision enable row level security;

create policy ship_app_assess_staff_read on fleet.ship_applicability_assessment
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_app_assess_ext_read on fleet.ship_applicability_assessment
  for select to ext_user
  using (private.ext_can_read_ship(ship_id));

create policy ship_app_dec_staff_read on fleet.ship_applicability_decision
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_app_dec_ext_read on fleet.ship_applicability_decision
  for select to ext_user
  using (
    exists (
      select 1 from fleet.ship_applicability_assessment a
       where a.id = fleet.ship_applicability_decision.assessment_id
         and private.ext_can_read_ship(a.ship_id)
    )
  );

grant select on fleet.ship_applicability_assessment, fleet.ship_applicability_decision to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- Controlled Change-of-Flag effective transition history (SOLAS / IACS PR28)
create table fleet.ship_flag_history (
  id uuid not null default uuidv7(),
  ship_id uuid not null references fleet.ship (id) on delete restrict,
  assessment_id uuid,
  previous_flag_code varchar(3) not null references core.flag (code),
  new_flag_code varchar(3) not null references core.flag (code),
  effective_date date not null,
  registry_evidence_doc_id uuid not null references core.document (id) on delete restrict,
  effected_by uuid references iam.app_user (id),
  effected_at timestamptz not null default now(),
  remarks text,
  created_at timestamptz not null default now(),
  created_by uuid,
  constraint ship_flag_history_pk primary key (id),
  constraint ship_flag_history_diff_ck check (previous_flag_code <> new_flag_code)
);
create index ship_flag_history_ship_ix on fleet.ship_flag_history (ship_id, effective_date desc);
create unique index ship_flag_history_assess_uk on fleet.ship_flag_history (assessment_id)
  where assessment_id is not null;

create trigger ship_flag_history_audit_capture
  after insert or update or delete on fleet.ship_flag_history
  for each row execute function private.audit_capture();

alter table fleet.ship_flag_history enable row level security;

create policy ship_flag_history_staff_read on fleet.ship_flag_history
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_flag_history_ext_read on fleet.ship_flag_history
  for select to ext_user
  using (private.ext_can_read_ship(ship_id));

grant select on fleet.ship_flag_history to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

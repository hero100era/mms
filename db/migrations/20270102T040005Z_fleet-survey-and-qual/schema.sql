-- ===== schema: fleet =====

set local search_path = '';

-- ----- source: db/src/fleet/main.sql -----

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
  type_other varchar(50),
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

create table fleet.ship_type (
  id uuid not null default uuidv7(),
  ship_id uuid not null,
  type_iacs varchar(2) not null references core.vessel_type_iacs (code),
  type_mms varchar(2) not null references core.vessel_type_mms (code),
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint ship_type_pk primary key (id),
  constraint ship_type_ship_fk foreign key (ship_id) references fleet.ship (id) on delete cascade,
  constraint ship_type_uk unique (ship_id, type_iacs, type_mms)
);
create index ship_type_ship_ix on fleet.ship_type (ship_id);
create unique index ship_type_one_primary_ux on fleet.ship_type (ship_id) where is_primary is true;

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

create trigger ship_type_stamp
  before insert or update on fleet.ship_type
  for each row execute function private.stamp();

create trigger ship_type_audit_capture
  after insert or update or delete on fleet.ship_type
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
alter table fleet.ship_type enable row level security;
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

create policy ship_type_staff_read on fleet.ship_type
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy ship_type_ext_read on fleet.ship_type
  for select to ext_user
  using ((private.ext_can_read_ship(fleet.ship_type.ship_id)));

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

grant select on fleet.ship_type to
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

-- ===== schema: survey =====

set local search_path = '';

-- ----- source: db/src/survey/main.sql -----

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
  constraint job_type_ck check (job_type in ('survey', 'audit', 'mc_testing', 'newbuilding', 'manual_support')),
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

-- ===== schema: qual =====

set local search_path = '';

-- ----- source: db/src/qual/main.sql -----

-- qual: staff competence, certification, theoretical training, and regulated sign-off qualification.
-- Card H-14: assert_authority enforces requires_qualification per §7.2 / §7.6.
-- ADR-0030 & RO Code Part 2 §3 / Appendix 1: scope-aware qualifications & theoretical training records.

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
    delivery_mode in ('classroom', 'elearning', 'external', 'blended', 'self_study', 'seminar', 'individual')
  ),
  constraint training_course_hours_ck check (duration_hours >= 0),
  constraint training_course_passing_score_ck check (
    passing_score is null or (passing_score >= 0 and passing_score <= 100)
  ),
  constraint training_course_validity_months_ck check (validity_months is null or validity_months > 0)
);
create index training_course_kind_ix on qual.training_course (training_kind);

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

create trigger training_course_stamp
  before insert or update on qual.training_course
  for each row execute function private.stamp();

create trigger training_course_audit_capture
  after insert or update or delete on qual.training_course
  for each row execute function private.audit_capture();

create trigger staff_training_record_stamp
  before insert or update on qual.staff_training_record
  for each row execute function private.stamp();

create trigger staff_training_record_audit_capture
  after insert or update or delete on qual.staff_training_record
  for each row execute function private.audit_capture();

alter table qual.training_course enable row level security;
alter table qual.staff_training_record enable row level security;

create policy training_course_read on qual.training_course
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

grant select on qual.training_course to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant select on qual.staff_training_record to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- Phase 3: Supervised practical training logbook linked to survey.job (RO Code App. 1 / IACS PR 7)
create table qual.practical_training_log (
  id uuid not null default uuidv7(),
  job_id uuid,
  activity_kind text not null default 'field_survey',
  activity_ref text,
  survey_line_id uuid,
  qualification_code text,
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
  constraint practical_training_log_trainee_fk foreign key (trainee_user_id) references iam.app_user (id),
  constraint practical_training_log_mentor_fk foreign key (mentor_user_id) references iam.app_user (id),
  constraint practical_training_log_signed_by_fk foreign key (signed_off_by) references iam.app_user (id),
  constraint practical_training_log_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint practical_training_log_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint practical_training_log_four_eyes_ck check (mentor_user_id <> trainee_user_id),
  constraint practical_training_log_signed_four_eyes_ck check (signed_off_by is null or signed_off_by <> trainee_user_id),
  constraint practical_training_log_signed_state_ck check ((signed_off_at is null) = (signed_off_by is null)),
  constraint practical_training_log_role_ck check (role_performed in ('observed', 'assisted', 'led_under_supervision')),
  constraint practical_training_log_rating_ck check (competency_rating in ('satisfactory', 'needs_improvement', 'unsatisfactory')),
  constraint practical_training_log_activity_kind_ck check (activity_kind in ('field_survey', 'plan_approval', 'audit', 'works_inspection')),
  constraint practical_training_log_activity_ref_ck check (
    (activity_kind = 'field_survey' and job_id is not null)
    or (activity_kind in ('plan_approval', 'audit', 'works_inspection') and (job_id is not null or length(trim(coalesce(activity_ref, ''))) >= 3))
  )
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
  eval_safety_awareness text,
  eval_requirements_application text,
  eval_technical_capability text,
  eval_related_requirements text,
  eval_reporting_communication text,
  conclusion_capability text,
  conclusion_improvements text,
  conclusion_recommended_training text,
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
  constraint activity_monitoring_doc_fk foreign key (report_document_id) references core.document (id) on delete set null,
  constraint activity_monitoring_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint activity_monitoring_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint activity_monitoring_four_eyes_ck check (monitor_user_id <> monitored_user_id),
  constraint activity_monitoring_kind_ck check (
    monitoring_kind in ('field_survey', 'audit_witness', 'plan_approval_review', 'works_inspection', 'office_review')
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
  ),
  constraint activity_monitoring_eval_safety_ck check (
    eval_safety_awareness is null or eval_safety_awareness in ('satisfactory', 'needs_improvement', 'unsatisfactory', 'not_applicable')
  ),
  constraint activity_monitoring_eval_req_ck check (
    eval_requirements_application is null or eval_requirements_application in ('satisfactory', 'needs_improvement', 'unsatisfactory', 'not_applicable')
  ),
  constraint activity_monitoring_eval_tech_ck check (
    eval_technical_capability is null or eval_technical_capability in ('satisfactory', 'needs_improvement', 'unsatisfactory', 'not_applicable')
  ),
  constraint activity_monitoring_eval_rel_ck check (
    eval_related_requirements is null or eval_related_requirements in ('satisfactory', 'needs_improvement', 'unsatisfactory', 'not_applicable')
  ),
  constraint activity_monitoring_eval_rep_ck check (
    eval_reporting_communication is null or eval_reporting_communication in ('satisfactory', 'needs_improvement', 'unsatisfactory', 'not_applicable')
  )
);
create index activity_monitoring_monitored_ix on qual.activity_monitoring_record (monitored_user_id, monitoring_date desc);
create index activity_monitoring_job_ix on qual.activity_monitoring_record (job_id);
create index activity_monitoring_due_ix on qual.activity_monitoring_record (next_monitoring_due);

-- Phase 4: Flag administration & Notified/Approved Body authorizations (ADR-0030)
create table qual.flag_authorization (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  authority_kind text not null default 'flag_state',
  flag_code text not null,
  scope_codes text[] not null default '{}'::text[],
  status text not null default 'active',
  valid tstzrange not null default tstzrange(now(), null),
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
  constraint flag_authorization_pk primary key (id),
  constraint flag_authorization_user_fk foreign key (user_id) references iam.app_user (id),
  constraint flag_authorization_granted_by_fk foreign key (granted_by) references iam.app_user (id),
  constraint flag_authorization_suspended_by_fk foreign key (suspended_by) references iam.app_user (id),
  constraint flag_authorization_revoked_by_fk foreign key (revoked_by) references iam.app_user (id),
  constraint flag_authorization_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint flag_authorization_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint flag_authorization_authority_kind_ck check (authority_kind in ('flag_state', 'notified_body', 'approved_body')),
  constraint flag_authorization_flag_ck check (
    (authority_kind = 'flag_state' and flag_code ~ '^[A-Z]{2,3}$')
    or (authority_kind in ('notified_body', 'approved_body') and flag_code ~ '^[A-Z][A-Z0-9_]{1,15}$')
  ),
  constraint flag_authorization_status_ck check (status in ('active', 'suspended', 'revoked')),
  constraint flag_authorization_granted_by_ck check (granted_by <> user_id),
  constraint flag_authorization_grant_reason_ck check (length(trim(grant_reason)) >= 3),
  constraint flag_authorization_suspended_by_ck check (suspended_by is null or suspended_by <> user_id),
  constraint flag_authorization_suspend_reason_ck check (suspend_reason is null or length(trim(suspend_reason)) >= 3),
  constraint flag_authorization_suspension_ck check (
    (suspended_at is null) = (suspended_by is null)
    and (suspended_at is null) = (suspend_reason is null)
  ),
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
  constraint matrix_row_section_ck check (section in ('class', 'class_module', 'statutory', 'auditor', 'plan_approval', 'materials_testing', 'technical')),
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
  constraint matrix_column_section_ck check (section in ('class', 'class_module', 'statutory', 'auditor', 'plan_approval', 'materials_testing', 'technical')),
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
  staff_category text not null default 'surveyor',
  education_pathway text,
  radio_4b_verified boolean not null default false,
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
  constraint staff_competency_profile_grace_ck check (grace_period_months between 0 and 12),
  constraint staff_competency_profile_category_ck check (staff_category in ('surveyor', 'plan_approval', 'auditor', 'support')),
  constraint staff_competency_profile_edu_pathway_ck check (
    education_pathway is null or education_pathway in ('tertiary_engineering', 'marine_nautical_officer', 'radio_technical_4b', 'support_equivalent')
  )
);

-- RO Code Appendix 2 Theoretical (T) and Practical (P) training modules
create table qual.training_module (
  code text not null,
  module_type text not null,
  title text not null,
  description text,
  ro_code_ref text,
  learning_objectives text,
  training_scope text,
  evaluation_criteria text,
  is_general boolean not null default false,
  min_exam_score numeric(5,2) not null default 70.00,
  min_practical_count int not null default 0,
  max_delivery_months int,
  min_classroom_pct numeric(5,2),
  max_exam_attempts int,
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
  constraint training_module_max_delivery_ck check (max_delivery_months is null or max_delivery_months > 0),
  constraint training_module_min_classroom_ck check (min_classroom_pct is null or (min_classroom_pct >= 0 and min_classroom_pct <= 100)),
  constraint training_module_max_attempts_ck check (max_exam_attempts is null or max_exam_attempts >= 1),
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
  attempt_count int not null default 0,
  retraining_required boolean not null default false,
  is_plan_addition boolean not null default false,
  addition_reason text,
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
  constraint staff_module_enrollment_tutor_four_eyes_ck check (tutor_confirmed_by is null or tutor_confirmed_by <> user_id),
  constraint staff_module_enrollment_attempt_ck check (attempt_count >= 0),
  constraint staff_module_enrollment_addition_reason_ck check (addition_reason is null or length(trim(addition_reason)) >= 5)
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

-- RO Code Appendix 1 A1.8.3 & A1.9.5: Annual performance review verifying qualification maintenance & activity monitoring
create table qual.annual_performance_review (
  id uuid not null default uuidv7(),
  user_id uuid not null,
  review_year int not null,
  review_date date not null,
  reviewer_id uuid not null,
  qualifications_maintained boolean not null,
  monitoring_evaluated boolean not null default true,
  training_needs_notes text,
  outcome text not null default 'continued',
  remarks text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint annual_performance_review_pk primary key (id),
  constraint annual_performance_review_user_fk foreign key (user_id) references iam.app_user (id),
  constraint annual_performance_review_reviewer_fk foreign key (reviewer_id) references iam.app_user (id),
  constraint annual_performance_review_created_by_fk foreign key (created_by) references iam.app_user (id),
  constraint annual_performance_review_updated_by_fk foreign key (updated_by) references iam.app_user (id),
  constraint annual_performance_review_year_ck check (review_year between 2000 and 2100),
  constraint annual_performance_review_four_eyes_ck check (reviewer_id <> user_id),
  constraint annual_performance_review_outcome_ck check (
    outcome in ('continued', 'continued_with_training', 'remedial_required', 'scope_reduced')
  ),
  constraint annual_performance_review_user_year_uq unique (user_id, review_year)
);
create index annual_performance_review_user_ix on qual.annual_performance_review (user_id, review_year desc);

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

create trigger annual_performance_review_stamp before insert or update on qual.annual_performance_review for each row execute function private.stamp();
create trigger annual_performance_review_audit_capture after insert or update or delete on qual.annual_performance_review for each row execute function private.audit_capture();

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
alter table qual.annual_performance_review enable row level security;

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

create policy annual_performance_review_self_read on qual.annual_performance_review
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (user_id = private.uid());
create policy annual_performance_review_report_read on qual.annual_performance_review
  for select to int_manager using (user_id in (select private.my_reports()));
create policy annual_performance_review_admin_read on qual.annual_performance_review
  for select to int_hr, int_training, int_compliance, int_sysadmin using (true);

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
  qual.remedial_requirement,
  qual.annual_performance_review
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

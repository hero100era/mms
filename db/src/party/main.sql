-- party: organisations that are not internal org units.

create table party.organization (
  id uuid primary key default uuidv7(),
  name text not null,
  org_type text not null,
  status text not null default 'active',
  responsible_office_unit_id uuid,
  imo_company_number text,
  primary_email text,
  billing_email text,
  primary_phone text,
  emergency_phone_24h text,
  website text,
  registration_no text,
  tax_id text,
  portal_visible_party_roles text[] not null default array[
    'registered_owner', 'bareboat_charterer', 'doc_company', 'ism_manager',
    'isps_operator', 'commercial_operator', 'builder', 'agent', 'mlc_owner'
  ]::text[],
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint organization_org_type_ck check (org_type in ('company', 'other')),
  constraint organization_status_ck check (status in ('active', 'inactive')),
  constraint organization_responsible_office_fk foreign key (responsible_office_unit_id) references core.org_unit (id),
  constraint organization_imo_company_ck check (
    imo_company_number is null or private.is_valid_imo_number(imo_company_number)
  ),
  constraint organization_primary_email_lower_ck check (
    primary_email is null or primary_email = lower(primary_email)
  ),
  constraint organization_billing_email_lower_ck check (
    billing_email is null or billing_email = lower(billing_email)
  ),
  constraint organization_portal_visible_party_roles_ck check (
    portal_visible_party_roles <@ array[
      'registered_owner', 'bareboat_charterer', 'doc_company', 'ism_manager',
      'isps_operator', 'commercial_operator', 'builder', 'agent', 'mlc_owner'
    ]::text[]
  )
);
create index organization_responsible_office_ix on party.organization (responsible_office_unit_id);
create unique index organization_imo_company_uk on party.organization (imo_company_number)
  where imo_company_number is not null and status = 'active';

create table party.organization_address (
  id uuid primary key default uuidv7(),
  org_id uuid not null,
  address_type text not null,
  address_line_1 text not null,
  address_line_2 text,
  city text not null,
  state_province text,
  postal_code text,
  country_code varchar(3) not null,
  is_primary boolean not null default false,
  valid tstzrange not null default tstzrange(now(), null),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  row_version int not null default 1,
  constraint organization_address_org_fk foreign key (org_id) references party.organization (id),
  constraint organization_address_country_fk foreign key (country_code) references core.flag (code),
  constraint organization_address_type_ck check (address_type in ('registered', 'operations', 'billing')),
  constraint organization_address_line1_ck check (btrim(address_line_1) <> ''),
  constraint organization_address_city_ck check (btrim(city) <> ''),
  constraint organization_address_valid_bounds_ck check (
    isempty(valid) or (lower_inc(valid) and not upper_inc(valid))
  ),
  constraint organization_address_org_id_uk unique (org_id, id)
);
create index organization_address_org_ix on party.organization_address (org_id);
create unique index organization_address_primary_uk on party.organization_address (org_id, address_type)
  where is_primary and upper_inf(valid);

create trigger organization_stamp
before insert or update on party.organization
for each row execute function private.stamp();

create trigger organization_audit_capture
after insert or update or delete on party.organization
for each row execute function private.audit_capture();

create trigger organization_address_stamp
before insert or update on party.organization_address
for each row execute function private.stamp();

create trigger organization_address_audit_capture
after insert or update or delete on party.organization_address
for each row execute function private.audit_capture();


alter table party.organization enable row level security;
alter table party.organization_address enable row level security;

create policy organization_ext_read on party.organization
  for select to ext_user
  using (id = any ((select private.my_org_ids())::uuid[]));

create policy organization_staff_read on party.organization
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

create policy organization_address_ext_read on party.organization_address
  for select to ext_user
  using (org_id = any ((select private.my_org_ids())::uuid[]));

create policy organization_address_staff_read on party.organization_address
  for select to int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
                int_compliance, int_hr, int_training, int_finance, int_sysadmin
  using (true);

grant select on party.organization, party.organization_address to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;


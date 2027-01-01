-- R8.6 Deterministic Acceptance Test Fixtures
-- Synthetic, version-controlled, repeatable, safe to destroy.

-- 1. Regions
insert into core.region (code, name) values
  ('CN-EAST', 'East China'),
  ('CN-SOUTH', 'South China'),
  ('EUR', 'Europe')
on conflict (code) do update set name = excluded.name;

-- 2. Organizations / Org Units
insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
select 'HO', 'Head Office', 'head_office', null, null, null
where not exists (select 1 from core.org_unit where code = 'HO');

insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
select v.code, v.name, 'ho_department', ho.id, null, v.code
  from (values
    ('HO-COMP', 'HO Compliance'),
    ('HO-HR', 'HO Human Resources'),
    ('HO-FIN', 'HO Finance'),
    ('HO-IT', 'HO Information Technology')
  ) as v(code, name)
  cross join (select id from core.org_unit where code = 'HO') ho
where not exists (select 1 from core.org_unit u where u.code = v.code);

insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
select v.code, v.name, 'regional_office', ho.id, v.region_code, null
  from (values
    ('ASIA-RO', 'Asia Regional Office', 'CN-EAST'),
    ('CN-EAST-RO', 'East China Regional Office', 'CN-EAST'),
    ('EUR-RO', 'Europe Regional Office', 'EUR')
  ) as v(code, name, region_code)
  cross join (select id from core.org_unit where code = 'HO') ho
where not exists (select 1 from core.org_unit u where u.code = v.code);

insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
select v.code, v.name, 'station', ro.id, v.region_code, null
  from (values
    ('SHA', 'Shanghai Station', 'ASIA-RO', 'CN-EAST'),
    ('SIN', 'Singapore Station', 'ASIA-RO', 'CN-EAST'),
    ('PUS', 'Busan Station', 'ASIA-RO', 'CN-EAST'),
    ('GOA', 'Genoa Station', 'EUR-RO', 'EUR')
  ) as v(code, name, parent_code, region_code)
  join core.org_unit ro on ro.code = v.parent_code
where not exists (select 1 from core.org_unit u where u.code = v.code);

insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
select v.code, v.name, 'plan_approval_centre', ho.id, null, null
  from (values
    ('PA-CENTRAL', 'Central Plan Approval Centre'),
    ('PA-SHA', 'Shanghai Plan Approval Centre')
  ) as v(code, name)
  cross join (select id from core.org_unit where code = 'HO') ho
where not exists (select 1 from core.org_unit u where u.code = v.code);

insert into core.org_unit (code, name, unit_type, parent_id, region_code, function_code)
select v.code, v.name, 'mts_centre', ho.id, v.region_code, null
  from (values
    ('MTS-ASIA', 'Asia MTS Centre', 'CN-EAST'),
    ('MTS-EAST', 'East China MTS Centre', 'CN-EAST')
  ) as v(code, name, region_code)
  cross join (select id from core.org_unit where code = 'HO') ho
where not exists (select 1 from core.org_unit u where u.code = v.code);

-- Coverage
insert into core.org_unit_coverage (unit_id, covered_unit_id, set_by, reason)
select m.id, r.id, '00000000-0000-4000-8000-000000000001', 'fixture'
  from core.org_unit m
  join core.org_unit r on r.code = 'ASIA-RO'
 where m.code = 'MTS-ASIA'
   and not exists (
     select 1 from core.org_unit_coverage c
      where c.unit_id = m.id and c.covered_unit_id = r.id and upper_inf(c.valid)
   );

insert into core.org_unit_coverage (unit_id, covered_unit_id, set_by, reason)
select m.id, r.id, '00000000-0000-4000-8000-000000000001', 'fixture'
  from core.org_unit m
  join core.org_unit r on r.code in ('CN-EAST-RO', 'CN-SOUTH-RO')
 where m.code = 'ASIA-RO'
   and not exists (
     select 1 from core.org_unit_coverage c
      where c.unit_id = m.id and c.covered_unit_id = r.id and upper_inf(c.valid)
   );

-- 3. Synthetic Customer Companies
insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
select v.id, v.name, 'company', 'active', u.id
from (values
  ('00000000-0000-4000-8000-0000000000a1'::uuid, 'TEST ABC SHIPPING LTD', 'SIN'),
  ('00000000-0000-4000-8000-0000000000b1'::uuid, 'TEST XYZ MARITIME LTD', 'SIN')
) as v(id, name, office_code)
join core.org_unit u on u.code = v.office_code
on conflict (id) do update set
  name = excluded.name,
  org_type = excluded.org_type,
  status = excluded.status,
  responsible_office_unit_id = excluded.responsible_office_unit_id;

-- 4. Synthetic Vessels
insert into fleet.ship (id, imo_number, name, flag_code, status, responsible_office_unit_id)
select v.id, v.imo_number, v.name, v.flag_code, 'in_service', u.id
from (values
  ('00000000-0000-4000-8000-000000000a01'::uuid, '9990014', 'MV TEST ALPHA', 'PA', 'SIN'),
  ('00000000-0000-4000-8000-000000000a02'::uuid, '9990002', 'MV TEST BRAVO', 'LR', 'SHA'),
  ('00000000-0000-4000-8000-000000000b01'::uuid, '9990026', 'MV TEST CHARLIE', 'SG', 'SIN')
) as v(id, imo_number, name, flag_code, office_code)
join core.org_unit u on u.code = v.office_code
on conflict (id) do update set
  imo_number = excluded.imo_number,
  name = excluded.name,
  flag_code = excluded.flag_code,
  responsible_office_unit_id = excluded.responsible_office_unit_id;

insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary)
values
  ('00000000-0000-4000-8000-000000000a01'::uuid, 'BC', 'BC', true),
  ('00000000-0000-4000-8000-000000000a02'::uuid, 'BC', 'BC', true),
  ('00000000-0000-4000-8000-000000000b01'::uuid, 'BC', 'BC', true)
on conflict (ship_id, type_iacs, type_mms) do nothing;

-- Link Ships to Organizations
insert into fleet.ship_party (id, ship_id, org_id, party_role, valid)
values
  ('00000000-0000-4000-8000-000000000aa1', '00000000-0000-4000-8000-000000000a01', '00000000-0000-4000-8000-0000000000a1', 'registered_owner', tstzrange(now() - interval '1 year', null)),
  ('00000000-0000-4000-8000-000000000aa2', '00000000-0000-4000-8000-000000000a02', '00000000-0000-4000-8000-0000000000a1', 'registered_owner', tstzrange(now() - interval '1 year', null)),
  ('00000000-0000-4000-8000-000000000bb1', '00000000-0000-4000-8000-000000000b01', '00000000-0000-4000-8000-0000000000b1', 'registered_owner', tstzrange(now() - interval '1 year', null))
on conflict (id) do nothing;

-- 5. System Bootstrap User (for set_by / granted_by foreign keys)
insert into iam.app_user (id, kind, display_name, status, entra_tenant_id, entra_object_id)
values (
  '00000000-0000-4000-8000-000000000001',
  'internal',
  'System Bootstrap Admin',
  'active',
  '00000000-0000-4000-a000-000000000001',
  '00000000-0000-4000-b000-000000000001'
)
on conflict (id) do update set status = 'active';

-- 6. Test Personas
insert into iam.app_user (id, kind, display_name, email, email_verified_at, status, entra_tenant_id, entra_object_id)
values
  -- External Personas
  ('00000000-0000-4000-8000-000000000101', 'external', 'External Customer A', 'customer.a@test.mms.local', now(), 'active', null, null),
  ('00000000-0000-4000-8000-000000000102', 'external', 'External Customer B', 'customer.b@test.mms.local', now(), 'active', null, null),

  -- Internal Personas
  ('00000000-0000-4000-8000-000000000103', 'internal', 'Shanghai Surveyor', 'surveyor.shanghai@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000103'),
  ('00000000-0000-4000-8000-000000000104', 'internal', 'Shanghai Auditor', 'auditor.shanghai@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000104'),
  ('00000000-0000-4000-8000-000000000105', 'internal', 'Shanghai Station Manager', 'manager.shanghai@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000105'),
  ('00000000-0000-4000-8000-000000000106', 'internal', 'Singapore Surveyor', 'surveyor.singapore@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000106'),
  ('00000000-0000-4000-8000-000000000107', 'internal', 'Asia Coordinator', 'coordinator.asia@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000107'),
  ('00000000-0000-4000-8000-000000000108', 'internal', 'Asia MTS Specialist', 'mts.asia@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000108'),
  ('00000000-0000-4000-8000-000000000109', 'internal', 'Plan Approval Central Engineer', 'planapproval.central@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000109'),
  ('00000000-0000-4000-8000-000000000110', 'internal', 'HO Compliance Officer', 'compliance.ho@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000110'),
  ('00000000-0000-4000-8000-000000000111', 'internal', 'Test HR Officer', 'hr.test@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000111'),
  ('00000000-0000-4000-8000-000000000112', 'internal', 'Test Finance Officer', 'finance.test@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000112'),
  ('00000000-0000-4000-8000-000000000113', 'internal', 'Test Sysadmin', 'sysadmin.test@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000113'),
  ('00000000-0000-4000-8000-000000000114', 'internal', 'Expired Qualification Surveyor', 'surveyor.expired@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000114'),
  ('00000000-0000-4000-8000-000000000115', 'internal', 'Test Break Glass', 'breakglass.test@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000115'),
  ('00000000-0000-4000-8000-000000000116', 'internal', 'Test HO Training Officer', 'training.ho@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000116'),
  ('00000000-0000-4000-8000-000000000117', 'internal', 'Plan Approval Centre Manager', 'planapproval.manager@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000117'),
  ('00000000-0000-4000-8000-000000000118', 'internal', 'Plan Approval Centre Coordinator', 'planapproval.coordinator@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000118')
on conflict (id) do update set
  display_name = excluded.display_name,
  status = 'active',
  email = excluded.email;

-- External Memberships
insert into iam.org_membership (id, user_id, user_kind, org_id, member_role, valid, granted_by)
values
  ('00000000-0000-4000-8000-000000000ea1', '00000000-0000-4000-8000-000000000101', 'external', '00000000-0000-4000-8000-0000000000a1', 'org_admin', tstzrange(now() - interval '1 year', null), '00000000-0000-4000-8000-000000000001'),
  ('00000000-0000-4000-8000-000000000eb1', '00000000-0000-4000-8000-000000000102', 'external', '00000000-0000-4000-8000-0000000000b1', 'org_admin', tstzrange(now() - interval '1 year', null), '00000000-0000-4000-8000-000000000001')
on conflict (id) do nothing;

-- External Passwords ($argon2id$v=19$m=65536,t=3,p=4$4S9u... for 'TestPassword123!')
insert into iam.password_credential (user_id, user_kind, hash)
values
  ('00000000-0000-4000-8000-000000000101', 'external', '$argon2id$v=19$m=65536,t=3,p=4$rYm+8Y4QW/v6E7Lg4JjQzA$0yJ3Y7bWc7Y+xU7L6fU5HjE5R3o8mU7W1eY8bWc7Y+w'),
  ('00000000-0000-4000-8000-000000000102', 'external', '$argon2id$v=19$m=65536,t=3,p=4$rYm+8Y4QW/v6E7Lg4JjQzA$0yJ3Y7bWc7Y+xU7L6fU5HjE5R3o8mU7W1eY8bWc7Y+w')
on conflict (user_id) do nothing;

-- 7. Internal Positions & Role Assignments
-- Helper block using DO
do $$
declare
  v_sha_id uuid;
  v_sin_id uuid;
  v_asia_ro_id uuid;
  v_mts_asia_id uuid;
  v_pa_central_id uuid;
  v_ho_comp_id uuid;
  v_ho_hr_id uuid;
  v_ho_fin_id uuid;
  v_ho_it_id uuid;
  v_admin_id uuid := '00000000-0000-4000-8000-000000000001';
begin
  select id into v_sha_id from core.org_unit where code = 'SHA';
  select id into v_sin_id from core.org_unit where code = 'SIN';
  select id into v_asia_ro_id from core.org_unit where code = 'ASIA-RO';
  select id into v_mts_asia_id from core.org_unit where code = 'MTS-ASIA';
  select id into v_pa_central_id from core.org_unit where code = 'PA-CENTRAL';
  select id into v_ho_comp_id from core.org_unit where code = 'HO-COMP';
  select id into v_ho_hr_id from core.org_unit where code = 'HO-HR';
  select id into v_ho_fin_id from core.org_unit where code = 'HO-FIN';
  select id into v_ho_it_id from core.org_unit where code = 'HO-IT';

  -- surveyor.shanghai
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000103', 'internal', 'surveyors', 'survey', v_sha_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000103', 'internal', 'int_surveyor', 'unit', v_sha_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- auditor.shanghai
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000104', 'internal', 'auditors', 'audit', v_sha_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000104', 'internal', 'int_auditor', 'unit', v_sha_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- manager.shanghai
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000105', 'internal', 'managers', 'management', v_sha_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000105', 'internal', 'int_manager', 'unit', v_sha_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- surveyor.singapore
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000106', 'internal', 'surveyors', 'survey', v_sin_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000106', 'internal', 'int_surveyor', 'unit', v_sin_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- coordinator.asia
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000107', 'internal', 'senior_admins', 'office_admin', v_asia_ro_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000107', 'internal', 'int_coordinator', 'unit', v_asia_ro_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- mts.asia
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000108', 'internal', 'senior_engineers', 'mts', v_mts_asia_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000108', 'internal', 'int_surveyor', 'unit', v_mts_asia_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- planapproval.central
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000109', 'internal', 'senior_engineers', 'plan', v_pa_central_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000109', 'internal', 'int_surveyor', 'unit', v_pa_central_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- planapproval.manager
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000117', 'internal', 'managers', 'management', v_pa_central_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000117', 'internal', 'int_manager', 'unit', v_pa_central_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- planapproval.coordinator
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000118', 'internal', 'senior_admins', 'office_admin', v_pa_central_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000118', 'internal', 'int_coordinator', 'unit', v_pa_central_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- compliance.ho
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000110', 'internal', 'senior_compliance_officers', 'compliance', v_ho_comp_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000110', 'internal', 'int_compliance', 'global', 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- hr.test
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000111', 'internal', 'senior_hr', 'hr', v_ho_hr_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000111', 'internal', 'int_hr', 'global', 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- training.ho
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000116', 'internal', 'senior_hr', 'hr', v_ho_hr_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000116', 'internal', 'int_training', 'global', 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- finance.test
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000112', 'internal', 'senior_finance', 'finance', v_ho_fin_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000112', 'internal', 'int_finance', 'global', 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- sysadmin.test
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000113', 'internal', 'senior_admins', 'office_admin', v_ho_it_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000113', 'internal', 'int_sysadmin', 'global', 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- surveyor.expired
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000114', 'internal', 'surveyors', 'survey', v_sha_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
  insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, valid, granted_by, grant_reason)
  values ('00000000-0000-4000-8000-000000000114', 'internal', 'int_surveyor', 'unit', v_sha_id, 'manual', tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;

  -- breakglass.test
  insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
  values ('00000000-0000-4000-8000-000000000115', 'internal', 'senior_admins', 'office_admin', v_ho_it_id, tstzrange(now() - interval '1 year', null), v_admin_id, 'test fixture')
  on conflict do nothing;
end $$;

-- 8. Qualifications (Single Source of Truth: qual.staff_matrix_entry)
-- surveyor.shanghai (0103): active GEN · FIS_ANNUAL (L)
insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, basis_type, evidence_note, granted_by, grant_reason)
select '00000000-0000-4000-8000-000000000103', 'GEN', 'FIS_ANNUAL', 'L', 'active',
       tstzrange(now() - interval '1 year', null), 'grandfathered', 'Onboarding matrix qualification',
       '00000000-0000-4000-8000-000000000001', 'Onboarding qualification'
where not exists (
  select 1 from qual.staff_matrix_entry
   where user_id = '00000000-0000-4000-8000-000000000103' and row_code = 'GEN' and col_code = 'FIS_ANNUAL' and revoked_at is null
);

-- surveyor.singapore (0106): active GEN · FIS_SPECIAL (L)
insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, basis_type, evidence_note, granted_by, grant_reason)
select '00000000-0000-4000-8000-000000000106', 'GEN', 'FIS_SPECIAL', 'L', 'active',
       tstzrange(now() - interval '1 year', null), 'grandfathered', 'Onboarding matrix qualification',
       '00000000-0000-4000-8000-000000000001', 'Onboarding qualification'
where not exists (
  select 1 from qual.staff_matrix_entry
   where user_id = '00000000-0000-4000-8000-000000000106' and row_code = 'GEN' and col_code = 'FIS_SPECIAL' and revoked_at is null
);

-- planapproval.central (0109) & planapproval.manager (0117): active Lead (L) across all valid plan_approval matrix cells
insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, basis_type, evidence_note, granted_by, grant_reason)
select u.user_id, r.code, c.code, 'L', 'active',
       tstzrange(now() - interval '1 year', null), 'grandfathered', 'Plan Approval Centre Lead qualification',
       '00000000-0000-4000-8000-000000000001', 'Plan Approval demo fixture'
  from (values
    ('00000000-0000-4000-8000-000000000109'::uuid),
    ('00000000-0000-4000-8000-000000000117'::uuid)
  ) as u(user_id)
  cross join qual.matrix_row r
  cross join qual.matrix_column c
 where r.section = 'plan_approval'
   and r.active is true
   and c.section = 'plan_approval'
   and not exists (
     select 1 from qual.matrix_cell_rule na
      where na.row_code = r.code
        and na.col_code = c.code
        and na.is_applicable is false
   )
   and not exists (
     select 1 from qual.staff_matrix_entry e
      where e.user_id = u.user_id
        and e.row_code = r.code
        and e.col_code = c.code
        and e.revoked_at is null
   );

-- surveyor.expired (0114): EXPIRED GEN · FIS_ANNUAL (Q)
insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, basis_type, evidence_note, granted_by, grant_reason)
select '00000000-0000-4000-8000-000000000114', 'GEN', 'FIS_ANNUAL', 'Q', 'active',
       tstzrange(now() - interval '1 year', now() - interval '1 month'), 'grandfathered', 'Expired matrix qualification',
       '00000000-0000-4000-8000-000000000001', 'Expired qualification'
where not exists (
  select 1 from qual.staff_matrix_entry
   where user_id = '00000000-0000-4000-8000-000000000114' and row_code = 'GEN' and col_code = 'FIS_ANNUAL' and revoked_at is null
);

-- 9. Break Glass Account
insert into iam.break_glass_account (user_id, label, enabled, last_drill_at)
values ('00000000-0000-4000-8000-000000000115', 'Acceptance Test Break Glass Account', true, now())
on conflict (user_id) do update set enabled = true, last_drill_at = now();

-- 10. Workflow Fixtures: survey.survey_request
insert into survey.survey_request (
  id, request_no, request_kind, ship_id, org_id, office_unit_id, status,
  survey_types, port_name, port_country, port_code,
  estimated_arrival, estimated_departure, agent_contact, scope_description, triage_notes,
  created_by
)
select
  v.id, v.request_no, v.request_kind, v.ship_id, v.org_id, u.id, v.status,
  v.survey_types, v.port_name, v.port_country, v.port_code,
  now() + interval '3 days', now() + interval '7 days', '{"name":"Local Agent"}'::jsonb, v.scope_desc, v.triage_notes,
  '00000000-0000-4000-8000-000000000101'
from (values
  ('00000000-0000-4000-8000-000000000201'::uuid, 'SR-TEST-001', 'ship', '00000000-0000-4000-8000-000000000a01'::uuid, '00000000-0000-4000-8000-0000000000a1'::uuid, 'SHA', 'draft', array['annual_hull'], 'Shanghai Port', 'CN', 'CNSHA', 'Draft survey request', null),
  ('00000000-0000-4000-8000-000000000202'::uuid, 'SR-TEST-002', 'ship', '00000000-0000-4000-8000-000000000a01'::uuid, '00000000-0000-4000-8000-0000000000a1'::uuid, 'SHA', 'submitted', array['annual_machinery'], 'Shanghai Port', 'CN', 'CNSHA', 'Submitted survey request for triage', null),
  ('00000000-0000-4000-8000-000000000203'::uuid, 'SR-TEST-003', 'ship', '00000000-0000-4000-8000-000000000a02'::uuid, '00000000-0000-4000-8000-0000000000a1'::uuid, 'SHA', 'clarification_requested', array['special_survey'], 'Shanghai Port', 'CN', 'CNSHA', 'Under triage: clarification needed', 'Please provide latest drydock report'),
  ('00000000-0000-4000-8000-000000000204'::uuid, 'SR-TEST-004', 'ship', '00000000-0000-4000-8000-000000000a02'::uuid, '00000000-0000-4000-8000-0000000000a1'::uuid, 'SHA', 'accepted', array['intermediate_hull'], 'Shanghai Port', 'CN', 'CNSHA', 'Accepted survey request', 'Assigned team confirmed'),
  ('00000000-0000-4000-8000-000000000205'::uuid, 'SR-TEST-005', 'ship', '00000000-0000-4000-8000-000000000a02'::uuid, '00000000-0000-4000-8000-0000000000a1'::uuid, 'SHA', 'rejected', array['special_survey'], 'Shanghai Port', 'CN', 'CNSHA', 'Rejected survey request', 'Port not within service perimeter'),
  ('00000000-0000-4000-8000-000000000206'::uuid, 'SR-TEST-006', 'ship', '00000000-0000-4000-8000-000000000a01'::uuid, '00000000-0000-4000-8000-0000000000a1'::uuid, 'PUS', 'submitted', array['SC-A'], 'Busan Port', 'KR', 'KRPUS', 'Submitted survey request for Busan subordinate station', null),
  ('00000000-0000-4000-8000-000000000207'::uuid, 'SR-TEST-007', 'doc', null::uuid, '00000000-0000-4000-8000-0000000000a1'::uuid, 'ASIA-RO', 'submitted', array['DOC-A'], 'Company Office (DOC)', 'SG', null, 'Submitted regional DOC audit request for Asia Regional Office', null)
) as v(id, request_no, request_kind, ship_id, org_id, office_code, status, survey_types, port_name, port_country, port_code, scope_desc, triage_notes)
join core.org_unit u on u.code = v.office_code
on conflict (id) do update set
  request_kind = excluded.request_kind,
  office_unit_id = excluded.office_unit_id,
  status = excluded.status,
  triage_notes = excluded.triage_notes;

-- 11. Scanner Engine Fixtures (allow mock in test environment)
update private.approved_scanner_engine set production = true where engine = 'mock';

-- =============================================================================
-- 12. Full End-to-End Acceptance Vessel Seed: MV TEST ALPHA (IMO 9990014)
-- Populates all applicable vessel particulars, class notations, BC-STD ship
-- breakdown, open findings, and full surveyor qualifications / competency
-- matrix / PA flag authorisations so the full Survey Request -> Triage &
-- Assign -> Survey Execution workflow can be experienced in mms_acceptance.
-- =============================================================================

-- 12a. Complete vessel particulars on MV TEST ALPHA
update fleet.ship
   set previous_names     = 'MV PACIFIC HORIZON',
       gross_tonnage      = 36420.00,
       net_tons           = 21380.00,
       national_tons      = 36420.00,
       deadweight         = 63500,
       light_ship         = 11250.00,
       ballast_capacity   = 19800.00,
       equipment_number   = 2480,
       build_year         = extract(year from (current_date - interval '5 years'))::int,
       contract_date      = (current_date - interval '7 years')::date,
       keel_laid_date     = (current_date - interval '6 years' + interval '2 months')::date,
       build_date         = (current_date - interval '5 years' - interval '1 month')::date,
       commissioning_date = (current_date - interval '5 years')::date,
       class_entry_date   = (current_date - interval '5 years')::date,
       administration_type = 'C',
       classed_by         = 'RINA',
       previous_society   = 'NK',
       dual_class         = null,
       class_status       = 'V',
       port_of_registry   = 'Panama',
       date_of_registry   = (current_date - interval '5 years')::date,
       registry_number    = 'PA-54821-PEXT',
       call_sign          = '3FXY9',
       official_number    = '54821-21',
       mmsi_number        = '352987654',
       signal_letter      = '3FXY9',
       type_other         = 'Ultramax Geared Bulk Carrier (5 Holds)',
       length             = 199.90,
       length_oa          = 199.90,
       length_bp          = 196.50,
       moulded_breadth    = 32.26,
       moulded_depth      = 18.50,
       moulded_draft      = 13.30,
       design_draft       = 11.30
 where id = '00000000-0000-4000-8000-000000000a01';

-- 12b. Class notations, BC-STD ship breakdown, and open findings
do $$
declare
  v_alpha      uuid := '00000000-0000-4000-8000-000000000a01';
  v_admin      uuid := '00000000-0000-4000-8000-000000000001';
  v_surv_sin   uuid := '00000000-0000-4000-8000-000000000106';
  v_tpl_id     int;
  v_hold3_id   uuid;

  -- Anchor notation effective date 2 years before upcoming 2nd anniversary
  v_anniv_2    date := (current_date + interval '20 days')::date;
  v_cyc_start  date := (v_anniv_2 - interval '2 years')::date;
begin
  -- Class notations
  insert into fleet.ship_class_notation (
    ship_id, notation_id, status, display_order, assigned_date, effective_date,
    approved_by, approval_reference, is_current, created_by, updated_by
  )
  select v_alpha, cn.id, 'active', v.ord, v_cyc_start, v_cyc_start,
         v_admin, 'MMS-CL-ALPHA-001', true, v_admin, v_admin
    from (values
      ('MALTESE_CROSS', 1),
      ('100A1',         2),
      ('BULK_CARRIER',  3),
      ('UNRESTRICTED',  4),
      ('LMC',           5),
      ('ESP',           6),
      ('UMS',           7),
      ('IWS',           8)
    ) as v(code, ord)
    join core.class_notation cn on cn.notation_code = v.code
   where not exists (
     select 1 from fleet.ship_class_notation scn
      where scn.ship_id = v_alpha and scn.notation_id = cn.id and scn.is_current is true
   );

  -- Ship Breakdown (BC-STD: 5 Cargo Holds, Ballast Tanks, Machinery, etc.)
  if not exists (select 1 from fleet.ship_breakdown where ship_id = v_alpha) then
    select id into v_tpl_id from core.breakdown_template where code = 'BC-STD' limit 1;
    if v_tpl_id is not null then
      perform private.instantiate_breakdown(v_alpha, v_tpl_id, '{}'::jsonb, '{}'::integer[]);
    end if;
  end if;

  -- Open Findings / Conditions on MV TEST ALPHA (for CoC / Memo verification during survey)
  select id into v_hold3_id
    from fleet.ship_breakdown_node
   where ship_id = v_alpha and (name ilike '%Hold%3%' or code ilike '%HOLD%3%')
   limit 1;

  insert into fleet.finding_comment (
    id, ship_id, finding_type, is_private, date_issued, place_issued, due_date,
    status, mms_reference, subject, body, regulatory_reference, severity,
    raised_by, ship_breakdown_node_id, is_active, created_by, updated_by
  ) values
    (
      '00000000-0000-4000-8400-000000000001',
      v_alpha, 'C', false, (current_date - interval '45 days')::date, 'Singapore', (current_date + interval '45 days')::date,
      'A', 'COC-9990014-01',
      'No. 3 Cargo Hold hatch coaming stay bracket local wastage',
      'Localised corrosion wastage noted at port-side hatch coaming stay bracket No. 4 in Cargo Hold No. 3. Permanent crop and part-renewal to original scantlings to be verified at next annual/intermediate survey.',
      'MMS Rules Pt.1 Ch.3 / IACS UR Z10.2', null,
      v_surv_sin, v_hold3_id, true, v_admin, v_admin
    ),
    (
      '00000000-0000-4000-8400-000000000002',
      v_alpha, 'M', false, (current_date - interval '90 days')::date, 'Singapore', null,
      'A', 'MEM-9990014-01',
      'ECDIS backup power supply annual battery load test verification',
      'Owner to present documented annual battery load test log for ECDIS emergency power changeover during upcoming Safety Equipment Annual / Periodical survey.',
      'SOLAS Ch.V Reg.19', null,
      v_surv_sin, null, true, v_admin, v_admin
    )
  on conflict (id) do update set
    status    = 'A',
    due_date  = excluded.due_date,
    is_active = true;
end $$;

-- 12c. Surveyor Qualifications, Competency Matrix (Lead), and Flag Authorisations
--      for Singapore Surveyor (0106), Shanghai Surveyor (0103), Asia MTS (0108),
--      and Shanghai Auditor (0104) so triage & surveyor assignment work end-to-end.
do $$
declare
  v_admin uuid := '00000000-0000-4000-8000-000000000001';
  v_uid   uuid;
  v_qcode text;
  v_flag  text;
begin
  -- Core survey & release matrix qualifications for SIN surveyor, SHA surveyor, and Asia MTS
  foreach v_uid in array array[
    '00000000-0000-4000-8000-000000000106'::uuid,
    '00000000-0000-4000-8000-000000000103'::uuid,
    '00000000-0000-4000-8000-000000000108'::uuid
  ] loop
    -- Competency matrix entries at Lead ('L') level for all valid Bulk Carrier & Statutory cells
    insert into qual.staff_matrix_entry (
      user_id, row_code, col_code, level, status, valid, basis_type,
      evidence_note, granted_by, grant_reason
    )
    select v_uid, r.code, c.code, 'L', 'active',
           tstzrange(now() - interval '1 year', null),
           'grandfathered', 'Acceptance test fixture matrix qualification',
           v_admin, 'Acceptance test fixture'
      from qual.matrix_row r
      join qual.matrix_column c on c.section = r.section
      left join qual.matrix_cell_rule cr on cr.row_code = r.code and cr.col_code = c.code
     where r.code in ('BULK', 'GEN', 'DD', 'SHAFT', 'BOILER', 'IWS', 'SC', 'SE', 'SR', 'LL', 'IOPP', 'IAPP', 'BWM', 'AFS')
       and coalesce(cr.is_applicable, true) is true
       and not exists (
         select 1 from qual.staff_matrix_entry sme
          where sme.user_id = v_uid
            and sme.row_code = r.code
            and sme.col_code = c.code
            and sme.revoked_at is null
            and sme.valid @> now()
       );

    -- Flag authorisations for PA (Panama), SG (Singapore), LR (Liberia)
    foreach v_flag in array array['PA', 'SG', 'LR'] loop
      if not exists (
        select 1 from qual.flag_authorization fa
         where fa.user_id = v_uid
           and fa.flag_code = v_flag
           and fa.revoked_at is null
           and fa.valid @> now()
      ) then
        insert into qual.flag_authorization (
          user_id, flag_code, scope_codes, status, valid, granted_by, grant_reason
        ) values (
          v_uid, v_flag,
          array['SC', 'SE', 'SR', 'LL', 'OPP', 'APP', 'BWM', 'AFS'],
          'active', tstzrange(now() - interval '1 year', null),
          v_admin, 'Acceptance test fixture flag authorisation'
        );
      end if;
    end loop;
  end loop;

  -- Plan Approval RO Code App. 2 matrix qualification for Plan Approval Central Engineer (0109)
  foreach v_qcode in array array['BULK_OIL', 'CONVENTIONAL'] loop
    if not exists (
      select 1 from qual.staff_matrix_entry sme
       where sme.user_id = '00000000-0000-4000-8000-000000000109'::uuid
         and sme.row_code = 'PA_2A'
         and sme.col_code = v_qcode
         and sme.revoked_at is null
         and sme.valid @> now()
    ) then
      insert into qual.staff_matrix_entry (
        user_id, row_code, col_code, level, status, valid, basis_type,
        evidence_note, granted_by, grant_reason
      ) values (
        '00000000-0000-4000-8000-000000000109'::uuid, 'PA_2A', v_qcode, 'L', 'active',
        tstzrange(now() - interval '1 year', null), 'grandfathered',
        'Acceptance test fixture plan approval matrix qualification', v_admin, 'Acceptance test fixture'
      );
    end if;
  end loop;

  -- Audit matrix qualifications for Shanghai Auditor (0104)
  foreach v_qcode in array array['ISM', 'ISPS', 'MLC'] loop
    if not exists (
      select 1 from qual.staff_matrix_entry sme
       where sme.user_id = '00000000-0000-4000-8000-000000000104'::uuid
         and sme.row_code = v_qcode
         and sme.col_code = 'AUTHORIZED'
         and sme.revoked_at is null
         and sme.valid @> now()
    ) then
      insert into qual.staff_matrix_entry (
        user_id, row_code, col_code, level, status, valid, basis_type,
        evidence_note, granted_by, grant_reason
      ) values (
        '00000000-0000-4000-8000-000000000104'::uuid, v_qcode, 'AUTHORIZED', 'L', 'active',
        tstzrange(now() - interval '1 year', null), 'grandfathered',
        'Acceptance test fixture audit scheme qualification', v_admin, 'Acceptance test fixture'
      );
    end if;
  end loop;
end $$;

-- =============================================================================
-- 13. Panama (PA) Flag Delegation Fixtures (Drafted by int_compliance)
-- Converted from configured /admin/flag-delegations state for PA.
-- Status is draft (created_by = compliance.ho, unsubmitted/unapproved) so
-- submission and four-eyes approval can be exercised end-to-end.
-- =============================================================================
do $$
declare
  v_instrument_id uuid := '00000000-0000-4000-8500-000000000001';
  v_compliance    uuid := '00000000-0000-4000-8000-000000000110';
begin
  -- 13a. RO Delegation Agreement (Panama)
  insert into core.ro_delegation_instrument (
    id, flag_code, instrument_type, reference_no, title, signed_date,
    effective_period, contact_name, contact_email, contact_phone,
    status, version_no, created_by, updated_by,
    submitted_by, submitted_at, approved_by, approved_at
  ) values (
    v_instrument_id, 'PA', 'ro_agreement', 'RO-PAN_AGR_2016', 'RO Delegation Agreement', '2016-12-22'::date,
    tstzrange(now(), null, '[)'), null, null, null,
    'draft', 1, v_compliance, v_compliance,
    null, null, null, null
  )
  on conflict (id) do update set
    flag_code       = excluded.flag_code,
    instrument_type = excluded.instrument_type,
    reference_no    = excluded.reference_no,
    title           = excluded.title,
    signed_date     = excluded.signed_date,
    contact_name    = excluded.contact_name,
    contact_email   = excluded.contact_email,
    contact_phone   = excluded.contact_phone,
    status          = 'draft',
    version_no      = 1,
    created_by      = v_compliance,
    updated_by      = v_compliance,
    submitted_by    = null,
    submitted_at    = null,
    approved_by     = null,
    approved_at     = null;

  -- 13b. Certificates Authorization Matrix (38 rows)
  insert into core.flag_cert_matrix (
    instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
    full_term_auth, short_term_auth, conditional_auth,
    endorse_auth, extend_auth, exemption_auth,
    template_code, max_validity_months, ship_type_iacs,
    min_gt, max_gt, notes, created_by, updated_by
  )
  select
    v_instrument_id, 'PA', v.cert_code, v.convention_code, v.document_outcome_code,
    v.full_term_auth, v.short_term_auth, v.conditional_auth,
    v.endorse_auth, v.extend_auth, v.exemption_auth,
    v.template_code, v.max_validity_months, v.ship_type_iacs,
    v.min_gt, v.max_gt, v.notes, v_compliance, v_compliance
  from (values
      ('AFS', null, 'CONVENTION_CERT', 'full', 'none', 'none', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('APP', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('BWM', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('CSS', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('DG', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('DOC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('DSC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('EE', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('EU-MRV', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('FDCS', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('GPP', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('HSC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('IBC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('IGC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('ILO133', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('ILO152', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('ILO92', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('IMSBC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('INF', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('IP', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('ISPS', null, 'CONVENTION_CERT', 'admin_only', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('LL', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('MLC', null, 'CONVENTION_CERT', 'admin_only', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('MODU', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('NLS', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('OPP', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('OPP-T', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('POLAR', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('PSS', null, 'CONVENTION_CERT', 'full', 'full', 'none', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('RECYCL_HKC', null, 'CONVENTION_CERT', 'full', 'full', 'none', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('REFCS', null, 'CONVENTION_CERT', 'full', 'full', 'none', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('SC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('SE', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('SMC', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('SPP', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('SPS', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('SR', null, 'CONVENTION_CERT', 'full', 'full', 'full', 'full', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null),
      ('TM', null, 'CONVENTION_CERT', 'full', 'none', 'none', 'none', 'none', 'none', null, null::integer, null, null::numeric, null::numeric, null)
  ) as v(
    cert_code, convention_code, document_outcome_code,
    full_term_auth, short_term_auth, conditional_auth,
    endorse_auth, extend_auth, exemption_auth,
    template_code, max_validity_months, ship_type_iacs,
    min_gt, max_gt, notes
  )
  on conflict (instrument_id, cert_code) do update set
    convention_code       = excluded.convention_code,
    document_outcome_code = excluded.document_outcome_code,
    full_term_auth        = excluded.full_term_auth,
    short_term_auth       = excluded.short_term_auth,
    conditional_auth      = excluded.conditional_auth,
    endorse_auth          = excluded.endorse_auth,
    extend_auth           = excluded.extend_auth,
    exemption_auth        = excluded.exemption_auth,
    template_code         = excluded.template_code,
    max_validity_months   = excluded.max_validity_months,
    ship_type_iacs        = excluded.ship_type_iacs,
    min_gt                = excluded.min_gt,
    max_gt                = excluded.max_gt,
    notes                 = excluded.notes,
    updated_by            = v_compliance,
    updated_at            = now();

  -- 13c. Surveys & Audits Authorization Matrix (99 rows)
  insert into core.flag_survey_matrix (
    instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
  )
  select
    v_instrument_id, 'PA', sc.id, v.auth_level, v.notes, v_compliance, v_compliance
  from (values
      ('AFS-I', 'full', null),
      ('APP-A', 'full', null),
      ('APP-I', 'full', null),
      ('APP-In', 'case_by_case', null),
      ('APP-R', 'full', null),
      ('BWM-A', 'full', null),
      ('BWM-I', 'full', null),
      ('BWM-In', 'full', null),
      ('BWM-R', 'full', null),
      ('CSS-A', 'full', null),
      ('CSS-I', 'full', null),
      ('CSS-In', 'full', null),
      ('CSS-P', 'full', null),
      ('CSS-R', 'full', null),
      ('DG-I', 'full', null),
      ('DOC-A', 'full', null),
      ('DOC-Ad', 'full', null),
      ('DOC-I', 'full', null),
      ('DOC-It', 'full', null),
      ('DOC-R', 'full', null),
      ('DSC-I', 'full', null),
      ('DSC-P', 'full', null),
      ('DSC-R', 'full', null),
      ('EE-I', 'full', null),
      ('HKC-I', 'full', null),
      ('HKC-R', 'full', null),
      ('HSC-I', 'full', null),
      ('HSC-P', 'full', null),
      ('HSC-R', 'full', null),
      ('IBC-A', 'full', null),
      ('IBC-I', 'full', null),
      ('IBC-In', 'full', null),
      ('IBC-R', 'full', null),
      ('IGC-A', 'full', null),
      ('IGC-I', 'full', null),
      ('IGC-In', 'full', null),
      ('IGC-R', 'full', null),
      ('INF-I', 'full', null),
      ('IP-A', 'full', null),
      ('IP-I', 'full', null),
      ('IP-In', 'full', null),
      ('IP-P', 'full', null),
      ('IP-R', 'full', null),
      ('ISPS-I', 'full', null),
      ('ISPS-In', 'full', null),
      ('ISPS-R', 'full', null),
      ('LL-A', 'full', null),
      ('LL-I', 'full', null),
      ('LL-R', 'full', null),
      ('MLC-I', 'full', null),
      ('MLC-In', 'full', null),
      ('MLC-R', 'full', null),
      ('MODU-A', 'full', null),
      ('MODU-I', 'full', null),
      ('MODU-In', 'full', null),
      ('MODU-P', 'full', null),
      ('MODU-R', 'full', null),
      ('NLS-A', 'full', null),
      ('NLS-I', 'full', null),
      ('NLS-In', 'full', null),
      ('NLS-R', 'full', null),
      ('OPP-A', 'full', null),
      ('OPP-I', 'full', null),
      ('OPP-In', 'full', null),
      ('OPP-R', 'full', null),
      ('OPP-T-A', 'full', null),
      ('OPP-T-I', 'full', null),
      ('OPP-T-In', 'full', null),
      ('OPP-T-R', 'full', null),
      ('POLAR-A', 'full', null),
      ('POLAR-I', 'full', null),
      ('POLAR-In', 'full', null),
      ('POLAR-P', 'full', null),
      ('POLAR-R', 'full', null),
      ('PSS-I', 'full', null),
      ('PSS-R', 'full', null),
      ('SC-A', 'full', null),
      ('SC-I', 'full', null),
      ('SC-In', 'full', null),
      ('SC-R', 'full', null),
      ('SE-A', 'full', null),
      ('SE-I', 'full', null),
      ('SE-P', 'full', null),
      ('SE-R', 'full', null),
      ('SMC-I', 'full', null),
      ('SMC-In', 'full', null),
      ('SMC-It', 'full', null),
      ('SMC-R', 'full', null),
      ('SPP-I', 'full', null),
      ('SPP-R', 'full', null),
      ('SPS-A', 'full', null),
      ('SPS-I', 'full', null),
      ('SPS-In', 'full', null),
      ('SPS-P', 'full', null),
      ('SPS-R', 'full', null),
      ('SR-I', 'full', null),
      ('SR-P', 'full', null),
      ('SR-R', 'full', null),
      ('TM-I', 'full', null)
  ) as v(survey_code, auth_level, notes)
  join core.survey_audit_catalog sc on sc.code = v.survey_code
  on conflict (instrument_id, survey_catalog_id) do update set
    auth_level = excluded.auth_level,
    notes      = excluded.notes,
    updated_by = v_compliance,
    updated_at = now();

  -- 13d. Drawings & Plan Approval Authorization Matrix (21 rows)
  insert into core.flag_plan_matrix (
    instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
  )
  select
    v_instrument_id, 'PA', v.plan_type_code, v.auth_level, v.notes, v_compliance, v_compliance
  from (values
      ('BWMP', 'full_approval', null),
      ('COW_MANUAL', 'full_approval', null),
      ('CSM', 'full_approval', null),
      ('DAMAGE_STAB', 'full_approval', null),
      ('DG_ARRANGEMENT', 'full_approval', null),
      ('EEDI_EEXI_FILE', 'full_approval', null),
      ('FIRE_CONTROL_PLAN', 'full_approval', null),
      ('FREEBOARD_CALC', 'full_approval', null),
      ('GRAIN_MANUAL', 'full_approval', null),
      ('IHM_PART_I', 'full_approval', null),
      ('INTACT_STAB', 'full_approval', null),
      ('LSA_ARRANGEMENT', 'full_approval', null),
      ('NAV_LIGHTS_ARR', 'full_approval', null),
      ('NOX_TECH_FILE', 'full_approval', null),
      ('ODME_MANUAL', 'full_approval', null),
      ('P_AND_A_MANUAL', 'full_approval', null),
      ('SEEMP', 'full_approval', null),
      ('SMPEP', 'full_approval', null),
      ('SOPEP', 'full_approval', null),
      ('STRUCTURAL_FIRE_PROT', 'full_approval', null),
      ('TONNAGE_CALC', 'full_approval', null)
  ) as v(plan_type_code, auth_level, notes)
  on conflict (instrument_id, plan_type_code) do update set
    auth_level = excluded.auth_level,
    notes      = excluded.notes,
    updated_by = v_compliance,
    updated_at = now();
end $$;

-- =============================================================================
-- 14. Liberia (LR) Flag RO Delegation Agreement (copied from PA as draft)
-- =============================================================================
do $$
declare
  v_src_id     uuid := '00000000-0000-4000-8500-000000000001';
  v_dst_id     uuid := '00000000-0000-4000-8500-000000000002';
  v_compliance uuid := '00000000-0000-4000-8000-000000000110';
begin
  insert into core.ro_delegation_instrument (
    id, flag_code, instrument_type, reference_no, title, signed_date,
    effective_period, contact_name, contact_email, contact_phone,
    status, version_no, created_by, updated_by,
    submitted_by, submitted_at, approved_by, approved_at
  )
  select
    v_dst_id, 'LR', instrument_type, 'RO-LR_AGR_2016', title, signed_date,
    effective_period, contact_name, contact_email, contact_phone,
    'draft', 1, v_compliance, v_compliance,
    null, null, null, null
  from core.ro_delegation_instrument
  where id = v_src_id
  on conflict (id) do update set
    flag_code       = excluded.flag_code,
    instrument_type = excluded.instrument_type,
    reference_no    = excluded.reference_no,
    title           = excluded.title,
    signed_date     = excluded.signed_date,
    contact_name    = excluded.contact_name,
    contact_email   = excluded.contact_email,
    contact_phone   = excluded.contact_phone,
    status          = 'draft',
    version_no      = 1,
    created_by      = v_compliance,
    updated_by      = v_compliance,
    submitted_by    = null,
    submitted_at    = null,
    approved_by     = null,
    approved_at     = null;

  insert into core.flag_cert_matrix (
    instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
    full_term_auth, short_term_auth, conditional_auth,
    endorse_auth, extend_auth, exemption_auth,
    template_code, max_validity_months, ship_type_iacs,
    min_gt, max_gt, notes, created_by, updated_by
  )
  select
    v_dst_id, 'LR', cert_code, convention_code, document_outcome_code,
    full_term_auth, short_term_auth, conditional_auth,
    endorse_auth, extend_auth, exemption_auth,
    template_code, max_validity_months, ship_type_iacs,
    min_gt, max_gt, notes, v_compliance, v_compliance
  from core.flag_cert_matrix
  where instrument_id = v_src_id
  on conflict (instrument_id, cert_code) do update set
    convention_code       = excluded.convention_code,
    document_outcome_code = excluded.document_outcome_code,
    full_term_auth        = excluded.full_term_auth,
    short_term_auth       = excluded.short_term_auth,
    conditional_auth      = excluded.conditional_auth,
    endorse_auth          = excluded.endorse_auth,
    extend_auth           = excluded.extend_auth,
    exemption_auth        = excluded.exemption_auth,
    template_code         = excluded.template_code,
    max_validity_months   = excluded.max_validity_months,
    ship_type_iacs        = excluded.ship_type_iacs,
    min_gt                = excluded.min_gt,
    max_gt                = excluded.max_gt,
    notes                 = excluded.notes,
    updated_by            = v_compliance,
    updated_at            = now();

  insert into core.flag_survey_matrix (
    instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
  )
  select
    v_dst_id, 'LR', survey_catalog_id, auth_level, notes, v_compliance, v_compliance
  from core.flag_survey_matrix
  where instrument_id = v_src_id
  on conflict (instrument_id, survey_catalog_id) do update set
    auth_level = excluded.auth_level,
    notes      = excluded.notes,
    updated_by = v_compliance,
    updated_at = now();

  insert into core.flag_plan_matrix (
    instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
  )
  select
    v_dst_id, 'LR', plan_type_code, auth_level, notes, v_compliance, v_compliance
  from core.flag_plan_matrix
  where instrument_id = v_src_id
  on conflict (instrument_id, plan_type_code) do update set
    auth_level = excluded.auth_level,
    notes      = excluded.notes,
    updated_by = v_compliance,
    updated_at = now();
end $$;

-- =============================================================================
-- 15. Keep TOCA-01 checklist template in draft for testenv editing/publishing
-- =============================================================================
update core.checklist_template
   set status = 'draft',
       updated_at = now()
 where code = 'TOCA-01';

update core.checklist_template_version
   set status = 'draft',
       published_at = null,
       published_by = null,
       updated_at = now()
 where checklist_template_code = 'TOCA-01'
   and version_number = 1;

-- =============================================================================
-- 16. Plan Approval Demo Fixtures (ADR-0046)
-- =============================================================================
-- Pre-IMO Newbuilding Sister Vessels: MV TEST DELTA NB (NB-2026-001) & MV TEST EPSILON NB (NB-2026-002)
insert into fleet.ship (
  id, imo_number, name, flag_code, gross_tonnage, build_year,
  status, administration_type, responsible_office_unit_id, builder_org_id, yard_hull_no, contract_date
)
select
  v.id, null, v.name, 'PA', 36500, 2027,
  'under_construction', 'C', u.id, '00000000-0000-4000-8000-0000000000a1'::uuid,
  v.hull_no, date '2026-03-01'
  from (values
    ('00000000-0000-4000-8000-000000000a04'::uuid, 'MV TEST DELTA NB',   'NB-2026-001'),
    ('00000000-0000-4000-8000-000000000a05'::uuid, 'MV TEST EPSILON NB', 'NB-2026-002')
  ) as v(id, name, hull_no)
  cross join core.org_unit u
 where u.code = 'SHA'
on conflict (id) do update set
  name = excluded.name,
  status = excluded.status,
  yard_hull_no = excluded.yard_hull_no;

insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary)
values
  ('00000000-0000-4000-8000-000000000a04'::uuid, 'BC', 'BC', true),
  ('00000000-0000-4000-8000-000000000a05'::uuid, 'BC', 'BC', true)
on conflict (ship_id, type_iacs, type_mms) do nothing;

-- Seed complete demo Plan Approval Project (idempotent)
do $$
declare
  v_pac_unit uuid;
  v_sha_unit uuid;
  v_org_abc uuid := '00000000-0000-4000-8000-0000000000a1'::uuid;
  v_ship_nb uuid := '00000000-0000-4000-8000-000000000a04'::uuid;
  v_ship_sister uuid := '00000000-0000-4000-8000-000000000a05'::uuid;
  v_cust_a uuid := '00000000-0000-4000-8000-000000000101'::uuid;
  v_pa_eng uuid := '00000000-0000-4000-8000-000000000109'::uuid;
  v_pa_mgr uuid := '00000000-0000-4000-8000-000000000117'::uuid;
  v_pa_crd uuid := '00000000-0000-4000-8000-000000000118'::uuid;
  v_proj uuid;
  v_contract uuid;
  v_pv_nb uuid;
  v_pv_sister uuid;
  v_job_hull uuid;
  v_job_fire uuid;
  v_job_load uuid;
  v_doc_hull uuid;
  v_doc_fire uuid;
  v_doc_load uuid;
  v_cd uuid;
  v_cv_hull uuid;
  v_cv_fire uuid;
  v_cv_load uuid;
  v_sub uuid;
  v_rev_hull uuid;
  v_rev_fire uuid;
  v_rev_load uuid;
  v_c1 uuid;
  v_l_draft uuid;
  v_l_issued uuid;
begin
  if exists (select 1 from pa.project where title = '64,000 DWT Bulk Carrier Newbuilding Series') then
    return;
  end if;

  select id into v_pac_unit from core.org_unit where code = 'PA-CENTRAL';
  select id into v_sha_unit from core.org_unit where code = 'SHA';

  -- 1. PA Coordinator creates project, contract, vessels, discipline jobs, and drawing register
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_pa_crd, 'role', 'int_coordinator')::text, true);
  v_proj := api.pa_project_create('newbuilding', '64,000 DWT Bulk Carrier Newbuilding Series', v_sha_unit, v_pac_unit, v_org_abc);
  v_contract := api.pa_contract_create(v_proj, 'original', 'PA-NB-2026-001', date '2026-03-01', 'MMS Rules 2026');
  v_pv_nb := api.pa_project_vessel_add(v_proj, v_ship_nb, 'MMS Rules 2026', v_contract, 'contract_vessel');
  v_pv_sister := api.pa_project_vessel_add(v_proj, v_ship_sister, 'MMS Rules 2026', v_contract, 'contract_vessel');

  v_job_hull := api.pa_project_discipline_create(v_proj, 'PA_2A', 'Hull Structure Appraisal', v_pa_eng, v_pa_mgr);
  v_job_fire := api.pa_project_discipline_create(v_proj, 'PA_2F', 'Structural Fire Protection Review', v_pa_eng, v_pa_mgr);
  v_job_load := api.pa_project_discipline_create(v_proj, 'PA_2D', 'Load Line & Freeboard Appraisal', v_pa_eng, v_pa_mgr);

  v_doc_hull := api.pa_document_register(v_proj, 'DWG-HULL-001', 'Midship Section & Shell Expansion', 'PA_2A', v_job_hull);
  v_doc_fire := api.pa_document_register(v_proj, 'DWG-FIRE-001', 'Structural Fire Protection Plan', 'PA_2F', v_job_fire);
  v_doc_load := api.pa_document_register(v_proj, 'DWG-LOAD-001', 'Freeboard & Conditions of Assignment', 'PA_2D', v_job_load);

  -- 2. Clean PDF document versions backing each drawing
  insert into core.document (entity_type, entity_id, doc_type, title)
  values ('pa_document', v_doc_hull, 'pa_drawing', 'Midship Section & Shell Expansion') returning id into v_cd;
  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_cd, 1, 'pa/demo/dwg-hull-001-revA.pdf', 'DWG-HULL-001-RevA.pdf', 'application/pdf', 4096, decode(repeat('1', 64), 'hex'), 'clean') returning id into v_cv_hull;

  insert into core.document (entity_type, entity_id, doc_type, title)
  values ('pa_document', v_doc_fire, 'pa_drawing', 'Structural Fire Protection Plan') returning id into v_cd;
  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_cd, 1, 'pa/demo/dwg-fire-001-revA.pdf', 'DWG-FIRE-001-RevA.pdf', 'application/pdf', 3072, decode(repeat('2', 64), 'hex'), 'clean') returning id into v_cv_fire;

  insert into core.document (entity_type, entity_id, doc_type, title)
  values ('pa_document', v_doc_load, 'pa_drawing', 'Freeboard & Conditions of Assignment') returning id into v_cd;
  insert into core.document_version (document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status)
  values (v_cd, 1, 'pa/demo/dwg-load-001-revA.pdf', 'DWG-LOAD-001-RevA.pdf', 'application/pdf', 2560, decode(repeat('3', 64), 'hex'), 'clean') returning id into v_cv_load;

  -- 3. External Customer A creates submission package, attaches Rev A drawings, and submits
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_cust_a, 'role', 'ext_user')::text, true);
  v_sub := api.pa_submission_create(v_proj, 'T-2026-001', v_org_abc);
  v_rev_hull := api.pa_revision_attach(v_sub, v_doc_hull, 'A', v_cv_hull, array[v_pv_nb, v_pv_sister]);
  v_rev_fire := api.pa_revision_attach(v_sub, v_doc_fire, 'A', v_cv_fire, array[v_pv_nb]);
  v_rev_load := api.pa_revision_attach(v_sub, v_doc_load, 'A', v_cv_load, array[v_pv_nb]);
  perform api.pa_submission_submit(v_sub, 1, 'Initial newbuilding design submission');

  -- 4. PA Coordinator acknowledges submission
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_pa_crd, 'role', 'int_coordinator')::text, true);
  perform api.pa_submission_acknowledge(v_sub, 2, 'Submission complete and routed to PA-CENTRAL');

  -- 5. Technical review comments (1 responded non-conformity on Hull, 1 open observation on Fire)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_pa_eng, 'role', 'int_surveyor')::text, true);
  v_c1 := api.pa_comment_create(
    v_rev_hull,
    'non_conformity',
    'Sheer strake thickness below rule minimum',
    'Increase sheer strake plate thickness from 16 mm to 18 mm per MMS Rules Pt 3 Ch 4 Sec 2.',
    'Pt 3 Ch 4 Sec 2'
  );

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_cust_a, 'role', 'ext_user')::text, true);
  perform api.pa_comment_respond(v_c1, 'Agreed — updated sheer strake to 18 mm; revised calculation uploaded.');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_pa_mgr, 'role', 'int_manager')::text, true);
  perform api.pa_comment_create(
    v_rev_fire,
    'observation',
    'Confirm A-60 bulkhead insulation continuity at Deck 3',
    'Verify A-60 insulation overlap at machinery space casing penetrations during newbuilding survey.',
    'SOLAS II-2 Reg. 9'
  );

  -- 6. Draft Approval Letter (prepared by PA Engineer -> ready for PA Manager to issue under 4-eyes SoD)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_pa_eng, 'role', 'int_surveyor')::text, true);
  v_l_draft := api.pa_letter_create(v_proj, v_job_fire, 'Structural Fire Protection Approval Letter (Draft)');
  perform api.pa_letter_add_item(
    v_l_draft,
    v_rev_fire,
    'approved',
    'Approved subject to A-60 penetration check on board',
    true,
    'Verify A-60 bulkhead insulation continuity at Deck 3 machinery casing penetrations during newbuilding hull survey'
  );

  -- 7. Issued Approval Letter (prepared by PA Engineer, issued by PA Manager) -> auto-creates open SAV item for field survey handover
  v_l_issued := api.pa_letter_create(v_proj, v_job_load, 'Load Line & Freeboard Approval Letter');
  perform api.pa_letter_add_item(
    v_l_issued,
    v_rev_load,
    'approved',
    'Freeboard computation verified per ICLL 66/88',
    true,
    'Verify load line marks, draft marks, and hatch coaming heights (600 mm min) on MV TEST DELTA NB prior to delivery'
  );

  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_pa_mgr, 'role', 'int_manager')::text, true);
  perform api.pa_letter_issue(v_l_issued, 1, 'Issued Load Line approval letter under 4-eyes review');
end $$;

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
insert into fleet.ship (id, imo_number, name, type_iacs, type_mms, flag_code, status, responsible_office_unit_id)
select v.id, v.imo_number, v.name, v.type_iacs, v.type_mms, v.flag_code, 'in_service', u.id
from (values
  ('00000000-0000-4000-8000-000000000a01'::uuid, '9990001', 'MV TEST ALPHA', 'BC', 'BC', 'PA', 'SIN'),
  ('00000000-0000-4000-8000-000000000a02'::uuid, '9990002', 'MV TEST BRAVO', 'BC', 'BC', 'LR', 'SHA'),
  ('00000000-0000-4000-8000-000000000b01'::uuid, '9990003', 'MV TEST CHARLIE', 'BC', 'BC', 'SG', 'SIN')
) as v(id, imo_number, name, type_iacs, type_mms, flag_code, office_code)
join core.org_unit u on u.code = v.office_code
on conflict (id) do update set
  imo_number = excluded.imo_number,
  name = excluded.name,
  type_iacs = excluded.type_iacs,
  type_mms = excluded.type_mms,
  flag_code = excluded.flag_code,
  responsible_office_unit_id = excluded.responsible_office_unit_id;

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
  ('00000000-0000-4000-8000-000000000116', 'internal', 'Test HO Training Officer', 'training.ho@test.mms.local', now(), 'active', '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-b000-000000000116')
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

-- 8. Qualifications
insert into qual.qualification (code, name, job_family, description)
values
  ('TEST_GENERAL_SURVEY', 'Test General Survey Qualification', 'survey', 'Qualification for standard hull/machinery survey release'),
  ('TEST_SPECIAL_SURVEY', 'Test Special Survey Qualification', 'survey', 'Qualification for advanced statutory/special survey release')
on conflict (code) do update set
  name = excluded.name,
  job_family = excluded.job_family;

insert into qual.qualification_action (qualification_code, action_code) values
  ('TEST_GENERAL_SURVEY', 'survey.report.release'),
  ('TEST_SPECIAL_SURVEY', 'survey.report.release')
on conflict do nothing;

-- Staff qualifications:
-- surveyor.shanghai: active TEST_GENERAL_SURVEY
insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason)
values (
  '00000000-0000-4000-8000-000000000103',
  'TEST_GENERAL_SURVEY',
  tstzrange(now() - interval '1 year', null),
  '00000000-0000-4000-8000-000000000001',
  'Onboarding qualification'
)
on conflict do nothing;

-- surveyor.singapore: active TEST_SPECIAL_SURVEY
insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason)
values (
  '00000000-0000-4000-8000-000000000106',
  'TEST_SPECIAL_SURVEY',
  tstzrange(now() - interval '1 year', null),
  '00000000-0000-4000-8000-000000000001',
  'Onboarding qualification'
)
on conflict do nothing;

-- surveyor.expired: EXPIRED TEST_GENERAL_SURVEY
insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason)
values (
  '00000000-0000-4000-8000-000000000114',
  'TEST_GENERAL_SURVEY',
  tstzrange(now() - interval '1 year', now() - interval '1 month'),
  '00000000-0000-4000-8000-000000000001',
  'Expired qualification'
)
on conflict do nothing;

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
-- 12. Full End-to-End Acceptance Vessel Seed: MV TEST ALPHA (IMO 9990001)
-- Populates all applicable vessel particulars, class notations, BC-STD ship
-- breakdown, harmonised HSSC + Class + Audit cycles, valid certificates,
-- in-window periodical surveys (plus future/advance candidates), open findings,
-- and full surveyor qualifications / competency matrix / PA flag authorisations
-- so the full Survey Request -> Triage & Assign -> Survey Execution workflow
-- can be experienced immediately in mms_acceptance.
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
       classed_by         = 'MMS',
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

-- 12b. Class notations, BC-STD ship breakdown, HSSC/Class/Audit cycles,
--      certificates, in-window & future survey schedule, and open findings
do $$
declare
  v_alpha      uuid := '00000000-0000-4000-8000-000000000a01';
  v_admin      uuid := '00000000-0000-4000-8000-000000000001';
  v_surv_sin   uuid := '00000000-0000-4000-8000-000000000106';
  v_tpl_id     int;
  v_hold3_id   uuid;

  -- Anchor cycle so 2nd anniversary is 20 days from today (surveys actively in window)
  v_anniv_2    date := (current_date + interval '20 days')::date;
  v_cyc_start  date := (v_anniv_2 - interval '2 years')::date;
  v_cyc_expiry date := (v_anniv_2 + interval '3 years')::date;
  v_anniv_m    smallint := extract(month from v_cyc_expiry)::smallint;
  v_anniv_d    smallint := extract(day from v_cyc_expiry)::smallint;

  v_hssc_cyc   uuid := '00000000-0000-4000-8100-000000000001';
  v_class_cyc  uuid := '00000000-0000-4000-8100-000000000002';
  v_smc_cyc    uuid := '00000000-0000-4000-8100-000000000003';
  v_mlc_cyc    uuid := '00000000-0000-4000-8100-000000000004';

  v_cert_cl    uuid := '00000000-0000-4000-8200-000000000001';
  v_cert_sc    uuid := '00000000-0000-4000-8200-000000000002';
  v_cert_se    uuid := '00000000-0000-4000-8200-000000000003';
  v_cert_sr    uuid := '00000000-0000-4000-8200-000000000004';
  v_cert_ll    uuid := '00000000-0000-4000-8200-000000000005';
  v_cert_opp   uuid := '00000000-0000-4000-8200-000000000006';
  v_cert_app   uuid := '00000000-0000-4000-8200-000000000007';
  v_cert_bwm   uuid := '00000000-0000-4000-8200-000000000008';
  v_cert_afs   uuid := '00000000-0000-4000-8200-000000000009';
  v_cert_smc   uuid := '00000000-0000-4000-8200-000000000010';
  v_cert_mlc   uuid := '00000000-0000-4000-8200-000000000011';

  r_item       record;
  v_cat        record;
  v_win        record;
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

  -- Certificates (valid, full-term, aligned to HSSC cycle expiry)
  insert into fleet.certificate (
    id, ship_id, status, issuing_society_code, cert_code,
    validity_type, category, internal_category,
    description, class_notation_text, issue_date, expiry_date,
    is_active, created_by, updated_by
  ) values
    (v_cert_cl,  v_alpha, 'V', 'MMS', 'CL',  'F', 'C', 'CL', 'Certificate of Classification', '★ 100A1 Bulk Carrier Unrestricted +LMC ESP UMS IWS', v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_sc,  v_alpha, 'V', 'MMS', 'SC',  'F', 'C', 'ST', 'Cargo Ship Safety Construction Certificate', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_se,  v_alpha, 'V', 'MMS', 'SE',  'F', 'C', 'ST', 'Cargo Ship Safety Equipment Certificate', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_sr,  v_alpha, 'V', 'MMS', 'SR',  'F', 'C', 'ST', 'Cargo Ship Safety Radio Certificate', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_ll,  v_alpha, 'V', 'MMS', 'LL',  'F', 'C', 'ST', 'International Load Line Certificate', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_opp, v_alpha, 'V', 'MMS', 'OPP', 'F', 'C', 'ST', 'International Oil Pollution Prevention Certificate', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_app, v_alpha, 'V', 'MMS', 'APP', 'F', 'C', 'ST', 'International Air Pollution Prevention Certificate', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_bwm, v_alpha, 'V', 'MMS', 'BWM', 'F', 'C', 'ST', 'International Ballast Water Management Certificate', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_afs, v_alpha, 'V', 'MMS', 'AFS', 'F', 'C', 'ST', 'International Anti-Fouling System Certificate', null, v_cyc_start, null, true, v_admin, v_admin),
    (v_cert_smc, v_alpha, 'V', 'MMS', 'SMC', 'F', 'C', 'ST', 'Safety Management Certificate (ISM)', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin),
    (v_cert_mlc, v_alpha, 'V', 'MMS', 'MLC', 'F', 'C', 'ST', 'Maritime Labour Certificate (MLC 2006)', null, v_cyc_start, v_cyc_expiry, true, v_admin, v_admin)
  on conflict (id) do update set
    issue_date  = excluded.issue_date,
    expiry_date = excluded.expiry_date,
    status      = 'V',
    is_active   = true;

  -- Survey Cycles: Shared HSSC master + Harmonised Class + Per-Cert Audit cycles
  insert into fleet.survey_cycle (
    id, ship_id, cycle_kind, certificate_id, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, harmonised_with_id, status, is_provisional, basis_note,
    created_by, updated_by
  ) values
    (v_hssc_cyc,  v_alpha, 'hssc',        null,       v_anniv_m, v_anniv_d, v_cyc_start, v_cyc_expiry, null,       'active', false, 'Harmonised under IMO Res. A.1207(34) (Panama HSSC)', v_admin, v_admin),
    (v_class_cyc, v_alpha, 'class',       null,       v_anniv_m, v_anniv_d, v_cyc_start, v_cyc_expiry, v_hssc_cyc, 'active', false, 'Harmonised with HSSC master cycle',                  v_admin, v_admin),
    (v_smc_cyc,   v_alpha, 'certificate', v_cert_smc, v_anniv_m, v_anniv_d, v_cyc_start, v_cyc_expiry, null,       'active', false, 'ISM Code SMC per-certificate 5-year cycle',          v_admin, v_admin),
    (v_mlc_cyc,   v_alpha, 'certificate', v_cert_mlc, v_anniv_m, v_anniv_d, v_cyc_start, v_cyc_expiry, null,       'active', false, 'MLC 2006 per-certificate 5-year cycle',              v_admin, v_admin)
  on conflict (id) do update set
    anniversary_month = excluded.anniversary_month,
    anniversary_day   = excluded.anniversary_day,
    cycle_start_date  = excluded.cycle_start_date,
    cycle_expiry_date = excluded.cycle_expiry_date,
    status            = 'active',
    is_provisional    = false;

  -- Survey & Audit Schedule (computed strictly via private.survey_window)
  for r_item in
    select * from (values
      -- In-Window Class & Statutory Annual / Intermediate / Periodical / Docking surveys (2nd Anniversary)
      ('00000000-0000-4000-8300-000000000001'::uuid, 'CL-A',   v_cert_cl,  v_class_cyc, 2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000002'::uuid, 'CL-In',  v_cert_cl,  v_class_cyc, 2::smallint, v_cyc_start,                                         'Singapore'),
      ('00000000-0000-4000-8300-000000000003'::uuid, 'CL-DS',  v_cert_cl,  v_class_cyc, null::smallint, (current_date - interval '34 months')::date,        'Shanghai'),
      ('00000000-0000-4000-8300-000000000004'::uuid, 'SC-A',   v_cert_sc,  v_hssc_cyc,  2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000005'::uuid, 'SC-In',  v_cert_sc,  v_hssc_cyc,  2::smallint, v_cyc_start,                                         'Singapore'),
      ('00000000-0000-4000-8300-000000000006'::uuid, 'SE-A',   v_cert_se,  v_hssc_cyc,  2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000007'::uuid, 'SE-P',   v_cert_se,  v_hssc_cyc,  2::smallint, v_cyc_start,                                         'Singapore'),
      ('00000000-0000-4000-8300-000000000008'::uuid, 'SR-P',   v_cert_sr,  v_hssc_cyc,  2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000009'::uuid, 'LL-A',   v_cert_ll,  v_hssc_cyc,  2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000010'::uuid, 'OPP-A',  v_cert_opp, v_hssc_cyc,  2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000011'::uuid, 'OPP-In', v_cert_opp, v_hssc_cyc,  2::smallint, v_cyc_start,                                         'Singapore'),
      ('00000000-0000-4000-8300-000000000012'::uuid, 'APP-A',  v_cert_app, v_hssc_cyc,  2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000013'::uuid, 'APP-In', v_cert_app, v_hssc_cyc,  2::smallint, v_cyc_start,                                         'Singapore'),
      ('00000000-0000-4000-8300-000000000014'::uuid, 'BWM-A',  v_cert_bwm, v_hssc_cyc,  2::smallint, (v_anniv_2 - interval '1 year')::date,               'Singapore'),
      ('00000000-0000-4000-8300-000000000015'::uuid, 'BWM-In', v_cert_bwm, v_hssc_cyc,  2::smallint, v_cyc_start,                                         'Singapore'),
      -- Future / Not-Due-Yet items (available for Advance Survey testing)
      ('00000000-0000-4000-8300-000000000016'::uuid, 'CL-TS',  v_cert_cl,  v_class_cyc, null::smallint, v_cyc_start,                                      'Shanghai'),
      ('00000000-0000-4000-8300-000000000017'::uuid, 'CL-R',   v_cert_cl,  v_class_cyc, 5::smallint, v_cyc_start,                                         'Shanghai'),
      ('00000000-0000-4000-8300-000000000018'::uuid, 'SC-R',   v_cert_sc,  v_hssc_cyc,  5::smallint, v_cyc_start,                                         'Shanghai'),
      ('00000000-0000-4000-8300-000000000019'::uuid, 'SE-R',   v_cert_se,  v_hssc_cyc,  5::smallint, v_cyc_start,                                         'Shanghai'),
      ('00000000-0000-4000-8300-000000000020'::uuid, 'SR-R',   v_cert_sr,  v_hssc_cyc,  5::smallint, v_cyc_start,                                         'Shanghai'),
      ('00000000-0000-4000-8300-000000000021'::uuid, 'LL-R',   v_cert_ll,  v_hssc_cyc,  5::smallint, v_cyc_start,                                         'Shanghai'),
      ('00000000-0000-4000-8300-000000000022'::uuid, 'OPP-R',  v_cert_opp, v_hssc_cyc,  5::smallint, v_cyc_start,                                         'Shanghai'),
      ('00000000-0000-4000-8300-000000000023'::uuid, 'APP-R',  v_cert_app, v_hssc_cyc,  5::smallint, v_cyc_start,                                         'Shanghai'),
      ('00000000-0000-4000-8300-000000000024'::uuid, 'BWM-R',  v_cert_bwm, v_hssc_cyc,  5::smallint, v_cyc_start,                                         'Shanghai'),
      -- Per-certificate ISM / MLC Intermediate Audits
      ('00000000-0000-4000-8300-000000000025'::uuid, 'SMC-In', v_cert_smc, v_smc_cyc,   2::smallint, v_cyc_start,                                         'Singapore'),
      ('00000000-0000-4000-8300-000000000026'::uuid, 'MLC-In', v_cert_mlc, v_mlc_cyc,   2::smallint, v_cyc_start,                                         'Singapore')
    ) as t(sa_id, cat_code, cert_id, cyc_id, anniv_idx, last_held, place_held)
  loop
    select id, name, obligation_kind into v_cat
      from core.survey_audit_catalog
     where code = r_item.cat_code
     limit 1;

    if v_cat.id is null then
      continue;
    end if;

    select * into v_win
      from private.survey_window(
        r_item.cyc_id,
        v_cat.obligation_kind,
        r_item.anniv_idx,
        r_item.last_held,
        v_cat.id
      );

    insert into fleet.survey_audit (
      id, ship_id, certificate_id, survey_catalog_id, survey_cycle_id,
      obligation_kind, cycle_anniversary_index,
      description, last_held_date, place_held,
      due_date, window_from, window_to,
      schedule_status, completed_for_cycle, is_active, created_by, updated_by
    ) values (
      r_item.sa_id, v_alpha, r_item.cert_id, v_cat.id, r_item.cyc_id,
      v_cat.obligation_kind, r_item.anniv_idx,
      v_cat.name, r_item.last_held, r_item.place_held,
      v_win.due_date, v_win.window_from, v_win.window_to,
      case when current_date >= v_win.window_from and current_date <= v_win.window_to then 'D' else 'B' end,
      false, true, v_admin, v_admin
    )
    on conflict (id) do update set
      survey_cycle_id         = excluded.survey_cycle_id,
      obligation_kind         = excluded.obligation_kind,
      cycle_anniversary_index = excluded.cycle_anniversary_index,
      last_held_date          = excluded.last_held_date,
      due_date                = excluded.due_date,
      window_from             = excluded.window_from,
      window_to               = excluded.window_to,
      schedule_status         = excluded.schedule_status,
      completed_for_cycle     = false,
      is_active               = true;
  end loop;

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
      'A', 'COC-9990001-01',
      'No. 3 Cargo Hold hatch coaming stay bracket local wastage',
      'Localised corrosion wastage noted at port-side hatch coaming stay bracket No. 4 in Cargo Hold No. 3. Permanent crop and part-renewal to original scantlings to be verified at next annual/intermediate survey.',
      'MMS Rules Pt.1 Ch.3 / IACS UR Z10.2', 'next_scheduled_survey',
      v_surv_sin, v_hold3_id, true, v_admin, v_admin
    ),
    (
      '00000000-0000-4000-8400-000000000002',
      v_alpha, 'M', false, (current_date - interval '90 days')::date, 'Singapore', null,
      'A', 'MEM-9990001-01',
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
  -- Core survey & release qualifications for SIN surveyor, SHA surveyor, and Asia MTS
  foreach v_uid in array array[
    '00000000-0000-4000-8000-000000000106'::uuid,
    '00000000-0000-4000-8000-000000000103'::uuid,
    '00000000-0000-4000-8000-000000000108'::uuid
  ] loop
    foreach v_qcode in array array[
      'survey.report.release',
      'survey.report.countersign',
      'scope.hull_machinery',
      'scope.solas_statutory',
      'scope.load_line',
      'scope.marpol_statutory',
      'vessel.bulk_carrier_esp'
    ] loop
      if not exists (
        select 1 from qual.staff_qualification sq
         where sq.user_id = v_uid
           and sq.qualification_code = v_qcode
           and sq.revoked_at is null
           and sq.valid @> now()
      ) then
        insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason)
        values (v_uid, v_qcode, tstzrange(now() - interval '1 year', null), v_admin, 'Acceptance test fixture qualification');
      end if;
    end loop;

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

  -- MTS technical review & CoC approval qualifications for Asia MTS (0108)
  foreach v_qcode in array array['mts.report.technical_review', 'mts.condition_of_class.approve'] loop
    if not exists (
      select 1 from qual.staff_qualification sq
       where sq.user_id = '00000000-0000-4000-8000-000000000108'::uuid
         and sq.qualification_code = v_qcode
         and sq.revoked_at is null
         and sq.valid @> now()
    ) then
      insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason)
      values ('00000000-0000-4000-8000-000000000108'::uuid, v_qcode, tstzrange(now() - interval '1 year', null), v_admin, 'Acceptance test fixture qualification');
    end if;
  end loop;

  -- Audit qualifications for Shanghai Auditor (0104)
  foreach v_qcode in array array['audit_trail.report.release', 'scope.ism_lead_auditor', 'scope.isps_auditor', 'scope.mlc_inspector'] loop
    if not exists (
      select 1 from qual.staff_qualification sq
       where sq.user_id = '00000000-0000-4000-8000-000000000104'::uuid
         and sq.qualification_code = v_qcode
         and sq.revoked_at is null
         and sq.valid @> now()
    ) then
      insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason)
      values ('00000000-0000-4000-8000-000000000104'::uuid, v_qcode, tstzrange(now() - interval '1 year', null), v_admin, 'Acceptance test fixture qualification');
    end if;
  end loop;
end $$;

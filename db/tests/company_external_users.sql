begin;
set search_path = extensions, public;

select plan(50);

\i db/fixtures/org.sql

-- 1. Schema and function checks (5)
select has_table('party', 'organization_address', 'party.organization_address table exists');
select has_table('iam', 'user_contact', 'iam.user_contact table exists');
select has_view('api', 'organization_addresses', 'api.organization_addresses view exists');
select has_function('private', 'my_admin_org_ids', 'private.my_admin_org_ids() exists');
select has_function('private', 'is_valid_imo_number', 'private.is_valid_imo_number() exists');

-- 2. IMO check-digit validation (3 -> 8)
select is(private.is_valid_imo_number('1234567'), true, 'valid IMO number 1234567 accepted');
select is(private.is_valid_imo_number('1234568'), false, 'invalid IMO check digit 1234568 rejected');
select is(private.is_valid_imo_number('123456'), false, 'short IMO number rejected');

-- 3. Fixtures: staff and companies
insert into iam.app_user (id, kind, display_name, entra_tenant_id, entra_object_id, email, status) values
  ('f1000000-0000-0000-0000-000000000001', 'internal', 'SHA Coord', '11111111-1111-1111-1111-111111111111', 'f1000000-1111-1111-1111-111111111111', 'sha.coord@mms.example.com', 'active'),
  ('f1000000-0000-0000-0000-000000000002', 'internal', 'NGB Coord', '11111111-1111-1111-1111-111111111111', 'f1000000-2222-2222-2222-222222222222', 'ngb.coord@mms.example.com', 'active'),
  ('f1000000-0000-0000-0000-000000000003', 'internal', 'SHA Viewer', '11111111-1111-1111-1111-111111111111', 'f1000000-3333-3333-3333-333333333333', 'sha.viewer@mms.example.com', 'active'),
  ('f1000000-0000-0000-0000-000000000004', 'internal', 'Sysadmin', '11111111-1111-1111-1111-111111111111', 'f1000000-4444-4444-4444-444444444444', 'sysadmin.adr36@mms.example.com', 'active');

insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'f1000000-0000-0000-0000-000000000001', 'internal', 'senior_admins', 'office_admin', id, tstzrange(now() - interval '1 hour', null), '00000000-0000-0000-0000-000000000001', 'test'
  from core.org_unit where code = 'SHA';
insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'f1000000-0000-0000-0000-000000000002', 'internal', 'senior_admins', 'office_admin', id, tstzrange(now() - interval '1 hour', null), '00000000-0000-0000-0000-000000000001', 'test'
  from core.org_unit where code = 'NGB';
insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
select 'f1000000-0000-0000-0000-000000000003', 'internal', 'interns', 'office_admin', id, tstzrange(now() - interval '1 hour', null), '00000000-0000-0000-0000-000000000001', 'test'
  from core.org_unit where code = 'SHA';

insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
select 'f1000000-0000-0000-0000-000000000001', 'internal', 'int_coordinator', 'unit', id, 'manual', '00000000-0000-0000-0000-000000000001', 'test'
  from core.org_unit where code = 'SHA';
insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
select 'f1000000-0000-0000-0000-000000000002', 'internal', 'int_coordinator', 'unit', id, 'manual', '00000000-0000-0000-0000-000000000001', 'test'
  from core.org_unit where code = 'NGB';
insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
select 'f1000000-0000-0000-0000-000000000003', 'internal', 'int_viewer', 'unit', id, 'manual', '00000000-0000-0000-0000-000000000001', 'test'
  from core.org_unit where code = 'SHA';
insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
values ('f1000000-0000-0000-0000-000000000004', 'internal', 'int_sysadmin', 'global', 'manual', '00000000-0000-0000-0000-000000000001', 'test');

insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
select 'f2000000-0000-0000-0000-000000000001', 'Pacific Maritime DOC Ltd', 'company', 'active', id
  from core.org_unit where code = 'SHA';
insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
select 'f2000000-0000-0000-0000-000000000002', 'Ningbo Ocean SPV Ltd', 'company', 'active', id
  from core.org_unit where code = 'NGB';

-- 4. SHA Coordinator updates company profile and adds addresses (4 -> 12)
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', 'f1000000-0000-0000-0000-000000000001',
  'role', 'int_coordinator',
  'sid', '11111111-1111-1111-1111-111111111111'
)::text, true);

select lives_ok(
  $$select api.organization_update(
    'f2000000-0000-0000-0000-000000000001',
    'Pacific Maritime DOC Ltd',
    '1234567',
    'ops@pacific.example.com',
    'billing@pacific.example.com',
    '+862155550100',
    '+8613800009999',
    'https://pacific.example.com',
    'REG-SHA-001',
    'TAX-SHA-001',
    'Initial company contact setup'
  )$$,
  'SHA coordinator can update in-scope company profile with valid IMO company number'
);

select throws_ok(
  $$select api.organization_update(
    'f2000000-0000-0000-0000-000000000001',
    null,
    '1234568',
    null, null, null, null, null, null, null, 'Invalid IMO test'
  )$$,
  '22023', 'invalid_imo_company_number',
  'organization_update rejects invalid IMO company check digit'
);

select throws_ok(
  $$select api.organization_update(
    'f2000000-0000-0000-0000-000000000002',
    null, null, 'hack@ngb.example.com', null, null, null, null, null, null, 'Out of scope'
  )$$,
  '42501', 'out_of_scope',
  'SHA coordinator cannot update NGB company'
);

select lives_ok(
  $$select api.organization_address_upsert(
    'f2000000-0000-0000-0000-000000000001',
    'operations',
    '88 Century Avenue',
    'Shanghai',
    'CN',
    'Suite 1201',
    'Shanghai',
    '200120',
    true,
    null,
    'Added operations HQ'
  )$$,
  'SHA coordinator can add operations address'
);

-- 5. SHA Coordinator invites initial org_admin + requester (3 -> 15)
select lives_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000001',
    'admin.pacific@example.com',
    'Alice Admin',
    'org_admin',
    'authorized_signatory',
    'Fleet Director',
    'Management',
    'alice.dir@pacific.example.com',
    '+862155550101',
    '+8613800001111',
    '+8613900001111',
    'Ms.',
    'Asia/Shanghai',
    (select id from party.organization_address where org_id = 'f2000000-0000-0000-0000-000000000001' limit 1),
    'CNSHA',
    true,
    true,
    true,
    false,
    'LOA-2026-001',
    'Onboard initial org_admin'
  )$$,
  'coordinator can onboard initial org_admin with maritime contact details'
);

select throws_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000001',
    'second.admin@example.com',
    'Second Admin',
    'org_admin',
    'general',
    null, null, null, null, null, null, null, 'UTC', null, null,
    false, true, true, false, null,
    'Attempt second org_admin'
  )$$,
  '23505', 'org_admin_already_exists',
  'second active org_admin on same company is rejected'
);

select lives_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000001',
    'dpa.pacific@example.com',
    'Bob DPA',
    'requester',
    'dpa',
    'Designated Person Ashore',
    'HSSEQ',
    null,
    '+862155550102',
    '+8613800002222',
    '+8613900002222',
    'Capt.',
    'Asia/Shanghai',
    null,
    'CNSHA',
    false,
    true,
    true,
    false,
    null,
    'Onboard company DPA'
  )$$,
  'coordinator can invite DPA as requester'
);

reset role;

-- 6. Direct SQL GIST exclusion check for single org_admin (1 -> 16)
select throws_ok(
  $$insert into iam.org_membership (user_id, user_kind, org_id, member_role, granted_by)
    values (
      (select id from iam.app_user where email = 'dpa.pacific@example.com'),
      'external',
      'f2000000-0000-0000-0000-000000000001',
      'org_admin',
      'f1000000-0000-0000-0000-000000000001'
    )$$,
  '23P01', null,
  'GIST exclusion constraint org_membership_single_admin_ex blocks concurrent org_admin inserts'
);

-- Activate Alice Admin and Bob DPA
update iam.app_user
   set status = 'active', email_verified_at = now()
 where email in ('admin.pacific@example.com', 'dpa.pacific@example.com');

-- NGB coordinator assigns Alice Admin as requester on Ningbo SPV and onboards NGB org_admin (2 -> 18)
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', 'f1000000-0000-0000-0000-000000000002',
  'role', 'int_coordinator',
  'sid', '22222222-2222-2222-2222-222222222222'
)::text, true);

select lives_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000002',
    'admin.pacific@example.com',
    'Alice Admin',
    'requester',
    'fleet_manager',
    'Group Fleet Manager',
    null, null, '+8657488880001', null, null, null, 'Asia/Shanghai',
    null, 'CNNGB', true, true, true, false, null,
    'Link group manager to NGB SPV'
  )$$,
  'existing external user can hold memberships in multiple companies'
);

select lives_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000002',
    'ngb.admin@example.com',
    'NGB Admin',
    'org_admin',
    'authorized_signatory',
    null, null, null, null, null, '+8613988889999', null, 'Asia/Shanghai',
    null, null, false, true, true, false, null,
    'Onboard NGB org_admin'
  )$$,
  'second company can have its own org_admin'
);
reset role;

update iam.app_user set status = 'active', email_verified_at = now() where email = 'ngb.admin@example.com';

-- Capture external user IDs into psql variables before switching to ext_user
select id as alice_id from iam.app_user where email = 'admin.pacific@example.com' \gset
select id as bob_id from iam.app_user where email = 'dpa.pacific@example.com' \gset
select id as ngb_admin_id from iam.app_user where email = 'ngb.admin@example.com' \gset

-- 7. External org_admin delegated capabilities & security boundaries (12 -> 30)
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', :'alice_id',
  'role', 'ext_user',
  'sid', '33333333-3333-3333-3333-333333333333'
)::text, true);

select is(
  (select count(*) from api.my_organizations()),
  2::bigint,
  'multi-company user sees both companies in api.my_organizations()'
);

select is(
  cardinality(private.my_admin_org_ids()),
  1,
  'private.my_admin_org_ids() returns only company where caller is org_admin'
);

select lives_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000001',
    'agent.pacific@example.com',
    'Charlie Port Agent',
    'viewer',
    'port_agent',
    'Local Port Agent',
    'Agency',
    null,
    '+862155550199',
    '+8613800009988',
    '+8613900009988',
    'Mr.',
    'Asia/Shanghai',
    null,
    'CNSHA',
    false,
    true,
    false,
    false,
    null,
    'Invite port agent'
  )$$,
  'org_admin can invite viewer colleague into own company'
);

-- Anti-enumeration: invited user mobile_phone suppressed for ext_user until active
select is(
  (select mobile_phone from api.org_members('f2000000-0000-0000-0000-000000000001') where login_email = 'agent.pacific@example.com'),
  null::text,
  'anti-enumeration suppresses mobile_phone for unactivated invited user'
);

select throws_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000001',
    'rogue.admin@example.com',
    'Rogue Admin',
    'org_admin',
    'general',
    null, null, null, null, null, null, null, 'UTC', null, null,
    false, true, true, false, null,
    'Cannot invite org_admin'
  )$$,
  '42501', 'org_admin_cannot_self_grant_admin',
  'org_admin cannot invite another org_admin'
);

select throws_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000002',
    'unauth.ngb@example.com',
    'Unauth NGB',
    'viewer',
    'general',
    null, null, null, null, null, null, null, 'UTC', null, null,
    false, true, true, false, null,
    'Cross-org attempt'
  )$$,
  '42501', 'insufficient_privilege',
  'requester on Company 2 cannot invite members into Company 2'
);

select lives_ok(
  $$select api.organization_update(
    'f2000000-0000-0000-0000-000000000001',
    null, null, 'updated.ops@pacific.example.com', null, '+862155550111', null, null, null, null,
    'org_admin updates company contact phone/email'
  )$$,
  'org_admin can update own company contact phone and email'
);

select throws_ok(
  $$select api.organization_update(
    'f2000000-0000-0000-0000-000000000001',
    'Renamed Pacific Shipping', null, null, null, null, null, null, null, null,
    'Attempt legal name rename'
  )$$,
  '42501', 'organization_name_change_requires_staff',
  'org_admin cannot rename legal company entity'
);

select throws_ok(
  $$select api.org_member_revoke(
    (select membership_id from api.org_members('f2000000-0000-0000-0000-000000000001') where member_role = 'org_admin'),
    'Self revoke attempt'
  )$$,
  '42501', 'cannot_revoke_own_org_admin',
  'org_admin cannot self-revoke without handover'
);

select throws_ok(
  $$select api.org_member_update(
    (select membership_id from api.org_members('f2000000-0000-0000-0000-000000000001') where login_email = 'dpa.pacific@example.com'),
    'org_admin', null, null, null, null, null, null, null, null, null, null, null, null, null, 'Promote attempt'
  )$$,
  '42501', 'use_org_admin_transfer',
  'org_member_update rejects direct promotion to org_admin'
);

select lives_ok(
  $$select api.org_member_update(
    (select membership_id from api.org_members('f2000000-0000-0000-0000-000000000001') where login_email = 'agent.pacific@example.com'),
    'requester', 'port_agent', 'Lead Port Agent', null, null, '+862155550188', null, null, 'CNSHA', false, true, false, false, null, 'Promote agent to requester'
  )$$,
  'org_admin can update non-admin role and contact details'
);

select lives_ok(
  $$select api.my_contact_update(
    'Alice Admin', 'zh', 'Ms.', '+8613900008888', '+862155558888', 'Asia/Shanghai',
    '100 Pudong Rd', null, 'Shanghai', 'Shanghai', '200120', 'CN'
  )$$,
  'external user can update personal contact information'
);

-- Capture Charlie (agent) id under owner role
reset role;
select id as agent_id from iam.app_user where email = 'agent.pacific@example.com' \gset

-- 8. NGB admin scoped revocation & user_contact RLS isolation (5 -> 35)
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', :'ngb_admin_id',
  'role', 'ext_user',
  'sid', '44444444-4444-4444-4444-444444444444'
)::text, true);

select throws_ok(
  $$select api.org_members('f2000000-0000-0000-0000-000000000001')$$,
  '42501', 'out_of_scope',
  'NGB org_admin cannot query Pacific members'
);

select is(
  (select count(*) from iam.user_contact where user_id = :'alice_id'::uuid),
  1::bigint,
  'NGB org_admin shares NGB membership with Alice so RLS allows user_contact read while Alice is member'
);

select lives_ok(
  $$select api.org_member_revoke(
    (select membership_id from api.org_members('f2000000-0000-0000-0000-000000000002') where login_email = 'admin.pacific@example.com'),
    'No longer manages NGB SPV'
  )$$,
  'NGB org_admin can revoke Alice membership in NGB'
);

select is(
  (select count(*) from iam.user_contact where user_id = :'alice_id'::uuid),
  0::bigint,
  'once Alice is revoked from NGB, NGB org_admin can no longer read Alice user_contact via RLS'
);

reset role;
select is(
  (select status from iam.app_user where id = :'alice_id'::uuid),
  'active',
  'revoking NGB membership leaves Alice app_user active for Pacific'
);

-- 9. Bob DPA (requester) restrictions & atomic org_admin transfer (4 -> 39)
set local role ext_user;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', :'bob_id',
  'role', 'ext_user',
  'sid', '55555555-5555-5555-5555-555555555555'
)::text, true);

select throws_ok(
  $$select api.org_member_invite(
    'f2000000-0000-0000-0000-000000000001',
    'blocked@example.com', 'Blocked', 'viewer', 'general',
    null, null, null, null, null, null, null, 'UTC', null, null,
    false, true, true, false, null, 'Requester cannot invite'
  )$$,
  '42501', 'insufficient_privilege',
  'requester cannot invite company members'
);

select throws_ok(
  format(
    $$select api.org_admin_transfer('f2000000-0000-0000-0000-000000000001', %L::uuid, true, null, 'Unauthorized self-promotion')$$,
    :'bob_id'
  ),
  '42501', 'insufficient_privilege',
  'requester cannot call org_admin_transfer'
);

-- Alice transfers org_admin on Pacific to Bob DPA
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', :'alice_id',
  'role', 'ext_user',
  'sid', '33333333-3333-3333-3333-333333333333'
)::text, true);

select throws_ok(
  format(
    $$select api.org_admin_transfer('f2000000-0000-0000-0000-000000000001', %L::uuid, true, 'LOA-2026-002', 'Transfer to unactivated user')$$,
    :'agent_id'
  ),
  '42501', 'target_must_be_active_org_member',
  'ext_user org_admin cannot transfer admin to an unactivated invited user'
);

select lives_ok(
  format(
    $$select api.org_admin_transfer('f2000000-0000-0000-0000-000000000001', %L::uuid, true, 'LOA-2026-002', 'Annual rotation of company org_admin')$$,
    :'bob_id'
  ),
  'org_admin can atomically transfer org_admin to active company member'
);

reset role;

-- 10. Post-transfer state, audit trail, int_viewer PII denial, and staff recovery (11 -> 50)
select is(
  (select count(*) from iam.org_membership where org_id = 'f2000000-0000-0000-0000-000000000001' and member_role = 'org_admin' and revoked_at is null),
  1::bigint,
  'company still has exactly 1 active org_admin after handover'
);

select is(
  (select member_role from iam.org_membership where org_id = 'f2000000-0000-0000-0000-000000000001' and user_id = :'alice_id'::uuid and revoked_at is null),
  'requester',
  'outgoing org_admin retained as requester'
);

select is(
  (select count(*) from audit_trail.event
    where event_type = 'auth.org_admin.transferred'
      and detail ->> 'org_id' = 'f2000000-0000-0000-0000-000000000001'),
  1::bigint,
  'auth.org_admin.transferred audit event emitted'
);

select is(
  (select count(*) from audit_trail.event
    where event_type = 'auth.user_contact.updated'
      and subject_id = :'alice_id'::uuid),
  1::bigint,
  'auth.user_contact.updated audit event emitted'
);

select is(
  (select count(*) from audit_trail.event
    where event_type = 'party.organization.updated'
      and subject_id = 'f2000000-0000-0000-0000-000000000001'),
  2::bigint,
  'party.organization.updated audit events emitted'
);

set local role int_viewer;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', 'f1000000-0000-0000-0000-000000000003',
  'role', 'int_viewer',
  'sid', '66666666-6666-6666-6666-666666666666'
)::text, true);

select throws_ok(
  $$select api.org_members('f2000000-0000-0000-0000-000000000001')$$,
  '42501', null,
  'int_viewer cannot read company member PII via api.org_members'
);

select throws_ok(
  $$select count(*) from iam.user_contact$$,
  '42501', null,
  'int_viewer has no SELECT privilege on iam.user_contact'
);

reset role;

-- Staff recovery handover (SHA coordinator reassigns org_admin back to Alice)
set local role int_coordinator;
select set_config('request.jwt.claims', jsonb_build_object(
  'sub', 'f1000000-0000-0000-0000-000000000001',
  'role', 'int_coordinator',
  'sid', '11111111-1111-1111-1111-111111111111'
)::text, true);

select lives_ok(
  format(
    $$select api.org_admin_transfer('f2000000-0000-0000-0000-000000000001', %L::uuid, true, 'LOA-RECOVERY-003', 'Verified recovery request from company')$$,
    :'alice_id'
  ),
  'in-scope coordinator can perform recovery org_admin transfer'
);
reset role;

select is(
  (select u.email from iam.org_membership m join iam.app_user u on u.id = m.user_id where m.org_id = 'f2000000-0000-0000-0000-000000000001' and m.member_role = 'org_admin' and m.revoked_at is null),
  'admin.pacific@example.com',
  'recovery transfer restored Alice as sole active org_admin'
);

select is(
  (select count(*) from audit_trail.change_log
    where schema_name = 'party'
      and table_name = 'organization_address'
      and new_row ->> 'org_id' = 'f2000000-0000-0000-0000-000000000001'),
  1::bigint,
  'organization_address change captured in audit_trail.change_log'
);

select is(
  (select count(*) from audit_trail.change_log
    where schema_name = 'iam'
      and table_name = 'user_contact'
      and row_id in (:'alice_id'::uuid, :'bob_id'::uuid, :'agent_id'::uuid, :'ngb_admin_id'::uuid)),
  5::bigint,
  'user_contact inserts/updates captured in audit_trail.change_log'
);

select * from finish();
rollback;

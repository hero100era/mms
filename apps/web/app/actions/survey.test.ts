import * as assert from 'remix/assert'
import { after, before, describe, it } from 'remix/test'
import { Pool } from 'pg'
import { ensureTestJwtKey, extractFirstCookie, getTestDbUrl } from '@mms/test-utils'

import { sessionStorage, sessionCookie } from '../auth/session-cookie.ts'
import { sessionCreate } from '../auth/service.ts'
import { router } from '../router.ts'
import { makeSignedSessionCookie } from './test-helpers.ts'
import { routes } from '../routes.ts'
import { resetStorageForTest } from '../storage/service.ts'

const adminUrl = getTestDbUrl()


interface TestUserSession {
  userId: string
  cookie: string
  csrf: string
}

describe('Card S-04: Survey Request & Station Triage Whole-Slice (SLICE-01)', () => {
  let adminPool: Pool

  // Dedicated test UUIDs for S-04 suite (d0000000 prefix)
  const orgAId = 'd0000000-0000-0000-0000-000000000001'
  const orgBId = 'd0000000-0000-0000-0000-000000000002'
  const shipAId = 'd0000000-0000-0000-0000-000000000010'
  const shipBId = 'd0000000-0000-0000-0000-000000000020'

  const userAId = 'd0000000-0000-0000-0000-000000000031' // Alice (ext_user, Org A)
  const userBId = 'd0000000-0000-0000-0000-000000000032' // Bob (ext_user, Org B)

  const coordShaId = 'd0000000-0000-0000-0000-000000000041' // Sam Coord (SHA Station)
  const coordSzxId = 'd0000000-0000-0000-0000-000000000042' // Sally Coord (SZX Station)
  const mgrShaId = 'd0000000-0000-0000-0000-000000000043' // Max Mgr (SHA Station)
  const mgrEastAreaId = 'd0000000-0000-0000-0000-000000000044' // Carl Area Mgr (CN-EAST-RO)
  const internShaId = 'd0000000-0000-0000-0000-000000000045' // Tim Intern (SHA Station)
  const compId = 'd0000000-0000-0000-0000-000000000046' // Helen Compliance (HO-COMP)
  const coordNgbId = 'd0000000-0000-0000-0000-000000000047' // Ned Coord (NGB Station)
  const mgrSzxId = 'd0000000-0000-0000-0000-000000000048' // Simon Mgr (SZX Station)
  const sysadminId = 'd0000000-0000-0000-0000-000000000049' // Global Sysadmin
  const globalMgrId = 'd0000000-0000-0000-0000-000000000050' // Global Fleet Manager
  const coordEastAreaId = 'd0000000-0000-0000-0000-000000000051' // Regional Coord (CN-EAST-RO)

  let shaStationId: string
  let ngbStationId: string
  let szxStationId: string
  let cnEastRoId: string

  let userA: TestUserSession
  let userB: TestUserSession
  let coordSha: TestUserSession
  let coordSzx: TestUserSession
  let mgrSha: TestUserSession
  let mgrEastArea: TestUserSession
  let internSha: TestUserSession
  let comp: TestUserSession
  let coordNgb: TestUserSession
  let mgrSzx: TestUserSession
  let sysadmin: TestUserSession
  let globalMgr: TestUserSession
  let coordEastArea: TestUserSession

  let createdRequestId: string

  before(async () => {
    ensureTestJwtKey(import.meta.url)

    adminPool = new Pool({ connectionString: adminUrl })
    resetStorageForTest()

    // 1. Fetch station IDs
    let stRes = await adminPool.query(
      `select id, code from core.org_unit where code in ('SHA', 'NGB', 'SZX', 'CN-EAST-RO')`,
    )
    for (let row of stRes.rows) {
      if (row.code === 'SHA') shaStationId = row.id
      if (row.code === 'NGB') ngbStationId = row.id
      if (row.code === 'SZX') szxStationId = row.id
      if (row.code === 'CN-EAST-RO') cnEastRoId = row.id
    }

    // 2. Clean previous test artifacts
    let testUserIds = [
      userAId,
      userBId,
      coordShaId,
      coordSzxId,
      mgrShaId,
      mgrEastAreaId,
      internShaId,
      compId,
      coordNgbId,
      mgrSzxId,
      sysadminId,
      globalMgrId,
      coordEastAreaId,
    ]
    await cleanupSurveyFixtures(testUserIds)

    // 3. Seed Organizations
    await adminPool.query(`
      insert into party.organization (id, name, org_type, status) values
        ('${orgAId}', 'Acme Shipping Line', 'company', 'active'),
        ('${orgBId}', 'Bravo Tankers Corp', 'company', 'active')
      on conflict (id) do nothing;
    `)

    // 4. Seed Ships and Affiliations
    await adminPool.query(`
      insert into fleet.ship (id, imo_number, name, flag_code, gross_tonnage, build_year, status)
      values
        ('${shipAId}', '9111228', 'MV Acme Horizon', 'PA', 38000, 2019, 'in_service'),
        ('${shipBId}', '9333448', 'MV Bravo Neptune', 'LR', 52000, 2022, 'in_service')
      on conflict (id) do nothing;
      insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
        ('${shipAId}', 'BC', 'BC', true),
        ('${shipBId}', 'OT', 'OT', true)
      on conflict (ship_id, type_iacs, type_mms) do nothing;

      insert into fleet.ship_party (ship_id, org_id, party_role, valid) values
        ('${shipAId}', '${orgAId}', 'registered_owner', tstzrange(now() - interval '1 year', null)),
        ('${shipBId}', '${orgBId}', 'registered_owner', tstzrange(now() - interval '1 year', null))
      on conflict do nothing;

      insert into fleet.survey_audit (
        ship_id, survey_catalog_id, description, last_held_date, place_held,
        due_date, window_from, window_to, schedule_status, is_active
      )
      select '${shipAId}'::uuid, id, name, current_date - 350, 'Shanghai',
             current_date + 15, current_date - 15, current_date + 45, 'D', true
        from core.survey_audit_catalog where code = 'CL-A'
      union all
      select '${shipAId}'::uuid, id, name, current_date - 60, 'Singapore',
             current_date + 150, current_date + 120, current_date + 180, 'B', true
        from core.survey_audit_catalog where code = 'SC-R';
    `)

    // 5. Seed Users
    await adminPool.query(`
      insert into iam.app_user (id, kind, display_name, email, status, email_verified_at, entra_tenant_id, entra_object_id) values
        ('${userAId}', 'external', 'Alice Acme Requester', 'alice.s04@example.com', 'active', now(), null, null),
        ('${userBId}', 'external', 'Bob Bravo Requester', 'bob.s04@example.com', 'active', now(), null, null),
        ('${coordShaId}', 'internal', 'Sam Coord Shanghai', 'sam.coord.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${coordShaId}'),
        ('${coordSzxId}', 'internal', 'Sally Coord Shenzhen', 'sally.coord.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${coordSzxId}'),
        ('${mgrShaId}', 'internal', 'Max Mgr Shanghai', 'max.mgr.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${mgrShaId}'),
        ('${mgrEastAreaId}', 'internal', 'Carl Area East', 'carl.area.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${mgrEastAreaId}'),
        ('${internShaId}', 'internal', 'Tim Intern Shanghai', 'tim.intern.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${internShaId}'),
        ('${compId}', 'internal', 'Helen Compliance', 'helen.comp.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${compId}'),
        ('${coordNgbId}', 'internal', 'Ned Coord Ningbo', 'ned.coord.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${coordNgbId}'),
        ('${mgrSzxId}', 'internal', 'Simon Mgr Shenzhen', 'simon.mgr.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${mgrSzxId}'),
        ('${sysadminId}', 'internal', 'Global Sysadmin', 'sysadmin.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${sysadminId}'),
        ('${globalMgrId}', 'internal', 'Global Fleet Manager', 'global.mgr.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${globalMgrId}'),
        ('${coordEastAreaId}', 'internal', 'East Area Coord', 'coord.area.s04@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${coordEastAreaId}')
      on conflict (id) do update set status = 'active';

      insert into iam.org_membership (user_id, user_kind, org_id, member_role, granted_by) values
        ('${userAId}', 'external', '${orgAId}', 'requester', '00000000-0000-0000-0000-000000000001'),
        ('${userBId}', 'external', '${orgBId}', 'requester', '00000000-0000-0000-0000-000000000001')
      on conflict do nothing;
    `)

    // 6. Seed Positions & Role Assignments
    await adminPool.query(`
      -- Sam: Coordinator @ SHA Station (office_admin, grade 3 -> int_coordinator)
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${coordShaId}', 'internal', 'senior_admins', 'office_admin', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${coordShaId}', 'internal', 'int_coordinator', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';

      -- Sally: Coordinator @ SZX Station
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${coordSzxId}', 'internal', 'senior_admins', 'office_admin', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SZX';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${coordSzxId}', 'internal', 'int_coordinator', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SZX';

      -- Ned: Coordinator @ NGB Station
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${coordNgbId}', 'internal', 'senior_admins', 'office_admin', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'NGB';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${coordNgbId}', 'internal', 'int_coordinator', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'NGB';

      -- Max: Manager @ SHA Station
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${mgrShaId}', 'internal', 'managers', 'management', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${mgrShaId}', 'internal', 'int_manager', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';

      -- Carl: Manager @ East China Regional Office (CN-EAST-RO)
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${mgrEastAreaId}', 'internal', 'managers', 'management', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'CN-EAST-RO';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${mgrEastAreaId}', 'internal', 'int_manager', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'CN-EAST-RO';

      -- Regional Coordinator @ East China Regional Office (CN-EAST-RO)
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${coordEastAreaId}', 'internal', 'senior_admins', 'office_admin', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'CN-EAST-RO';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${coordEastAreaId}', 'internal', 'int_coordinator', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'CN-EAST-RO';

      -- Simon: Manager @ SZX Station
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${mgrSzxId}', 'internal', 'managers', 'management', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SZX';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${mgrSzxId}', 'internal', 'int_manager', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SZX';

      -- Tim: Intern @ SHA Station (grade 0 -> int_viewer)
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${internShaId}', 'internal', 'interns', 'office_admin', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${internShaId}', 'internal', 'int_viewer', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';

      -- Helen: Compliance @ HO-COMP (global int_compliance)
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${compId}', 'internal', 'senior_compliance_officers', 'compliance', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'HO-COMP';
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${globalMgrId}', 'internal', 'managers', 'management', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'HO';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason) values
        ('${compId}', 'internal', 'int_compliance', 'global', 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'),
        ('${sysadminId}', 'internal', 'int_sysadmin', 'global', 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'),
        ('${globalMgrId}', 'internal', 'int_manager', 'global', 'manual', '00000000-0000-0000-0000-000000000001', 'fixture');
    `)

    // Helper for sessions
    async function createTestSession(
      userId: string,
      role: string,
      kind: 'internal' | 'external',
    ): Promise<TestUserSession> {
      let created = await sessionCreate(
        userId,
        kind === 'internal' ? 'entra' : 'pwd',
        role,
        '127.0.0.1',
        'test-agent',
      )
      let sid = created.session_id
      let session = await sessionStorage.read(sid)
      let csrf = 'csrf-' + userId
      session.set('_csrf', csrf)
      session.set('auth', {
        userId,
        kind,
        activeRole: role,
        authMethod: kind === 'internal' ? 'entra' : 'pwd',
        // External password users have already satisfied the second factor (H-09)
        // when the BFF lets them past requireMfa().
        mfaVerifiedAt: kind === 'internal' ? undefined : new Date().toISOString(),
        authTime: new Date().toISOString(),
        assignableRoles: [role],
      })
      await sessionStorage.save(session)
      let cookie = await makeSignedSessionCookie(sid)
      return { userId, cookie, csrf }
    }

    userA = await createTestSession(userAId, 'ext_user', 'external')
    userB = await createTestSession(userBId, 'ext_user', 'external')
    coordSha = await createTestSession(coordShaId, 'int_coordinator', 'internal')
    coordSzx = await createTestSession(coordSzxId, 'int_coordinator', 'internal')
    mgrSha = await createTestSession(mgrShaId, 'int_manager', 'internal')
    mgrEastArea = await createTestSession(mgrEastAreaId, 'int_manager', 'internal')
    internSha = await createTestSession(internShaId, 'int_viewer', 'internal')
    comp = await createTestSession(compId, 'int_compliance', 'internal')
    coordNgb = await createTestSession(coordNgbId, 'int_coordinator', 'internal')
    mgrSzx = await createTestSession(mgrSzxId, 'int_manager', 'internal')
    sysadmin = await createTestSession(sysadminId, 'int_sysadmin', 'internal')
    globalMgr = await createTestSession(globalMgrId, 'int_manager', 'internal')
    coordEastArea = await createTestSession(coordEastAreaId, 'int_coordinator', 'internal')
  })

  after(async () => {
    if (adminPool) {
      let testUserIds = [
        userAId,
        userBId,
        coordShaId,
        coordSzxId,
        mgrShaId,
        mgrEastAreaId,
        internShaId,
        compId,
        coordNgbId,
        mgrSzxId,
        sysadminId,
        globalMgrId,
        coordEastAreaId,
      ]
      await cleanupSurveyFixtures(testUserIds)
      resetStorageForTest()
      await adminPool.end()
    }
  })

  async function cleanupSurveyFixtures(testUserIds: string[]) {
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(
      `delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`,
      [testUserIds],
    )
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from iam.org_membership where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(
      `delete from core.upload where entity_id in (select id from survey.survey_request where org_id in ($1, $2))`,
      [orgAId, orgBId],
    )
    await adminPool.query(
      `delete from core.document_version where document_id in (select id from core.document where entity_type = 'survey_request' and entity_id in (select id from survey.survey_request where org_id in ($1, $2)))`,
      [orgAId, orgBId],
    )
    await adminPool.query(
      `delete from core.document where entity_type = 'survey_request' and entity_id in (select id from survey.survey_request where org_id in ($1, $2))`,
      [orgAId, orgBId],
    )
    await adminPool.query(
      `delete from core.outbox where kind = 'survey_request_submitted_email'
        and payload ->> 'request_id' in (select id::text from survey.survey_request where org_id in ($1, $2))`,
      [orgAId, orgBId],
    )
    let jobWhere = `select id from survey.job where ship_id in ($1, $2) or org_id in ($3, $4)`
    let jobParams = [shipAId, shipBId, orgAId, orgBId]
    {
      let c = await adminPool.connect()
      try {
        await c.query('begin')
        await c.query("set local session_replication_role = 'replica'")
        await c.query(`delete from survey.job_report_event where job_report_id in (select id from survey.job_report where job_id in (${jobWhere}))`, jobParams)
        await c.query(`delete from survey.job_review where job_id in (${jobWhere})`, jobParams)
        await c.query(`delete from fleet.survey_schedule_event where ship_id in ($1, $2)`, [shipAId, shipBId])
        await c.query('commit')
      } finally {
        c.release()
      }
    }
    await adminPool.query(`delete from survey.job_report where job_id in (${jobWhere}) and supersedes_report_id is not null`, jobParams)
    await adminPool.query(`delete from survey.job_report where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.checklist_entry where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.survey_line where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.finding_line where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.certificate_line where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.attendance_record where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.billing_milestone where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.job_participant where job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.job where parent_job_id in (${jobWhere})`, jobParams)
    await adminPool.query(`delete from survey.job where ship_id in ($1, $2) or org_id in ($3, $4)`, jobParams)
    await adminPool.query(`delete from survey.survey_request where org_id in ($1, $2)`, [orgAId, orgBId])
    await adminPool.query(`delete from fleet.survey_audit where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.survey_cycle where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.ship_party where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.ship where id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from party.organization where id in ($1, $2)`, [orgAId, orgBId])
  }

  // ----------------------------------------------------
  // 1. Unauthenticated Redirection
  // ----------------------------------------------------
  it('unauthenticated access redirects to /login', async () => {
    let endpoints = [
      routes.requests.index.href(),
      routes.requests.new.href(),
      routes.triage.queue.href(),
      routes.triage.detail.href({ id: '00000000-0000-0000-0000-000000000001' }),
    ]
    for (let path of endpoints) {
      let res = await router.fetch(new URL(path, 'http://localhost'))
      assert.equal(res.status, 302, `expected 302 for ${path}`)
      assert.ok(res.headers.get('location')?.startsWith('/login'))
    }
  })

  // ----------------------------------------------------
  // 2. External Access Restrictions on Internal Triage
  // ----------------------------------------------------
  it('external users are denied access to station triage queue and triage decisions (403)', async () => {
    let dummyId = '00000000-0000-0000-0000-000000000001'

    let queueRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(queueRes.status, 403, 'external user cannot view triage queue')

    let detailRes = await router.fetch(new URL(routes.triage.detail.href({ id: dummyId }), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(detailRes.status, 403, 'external user cannot view triage detail')

    let acceptRes = await router.fetch(new URL(routes.triage.accept.href({ id: dummyId }), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
    })
    assert.equal(acceptRes.status, 403, 'external user cannot triage accept')

    let transferRes = await router.fetch(new URL(routes.triage.transfer.href({ id: dummyId }), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
    })
    assert.equal(transferRes.status, 403, 'external user cannot triage transfer')
  })

  // ----------------------------------------------------
  // 3. Flow 1: External User Creates Draft Request
  // ----------------------------------------------------
  it('Flow 1: external user A creates survey request as draft', async () => {
    let newPageRes = await router.fetch(new URL(routes.requests.new.href(), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(newPageRes.status, 200)
    let pageHtml = await newPageRes.text()
    assert.ok(pageHtml.includes('MV Acme Horizon'), 'lists eligible fleet vessel')
    assert.ok(pageHtml.includes('name="additional_emails"'), 'includes additional notification emails input')
    assert.ok(!pageHtml.includes('name="office_unit_id"'), 'omits station selection dropdown from request form')
    assert.ok(!pageHtml.includes('Preferred Attending Station'), 'removes Preferred Attending Station label')
    assert.ok(
      pageHtml.includes('Attending station is automatically assigned by port'),
      'explains automatic port-based station assignment and triage transfer',
    )
    assert.ok(pageHtml.includes('value="CL-A"'), 'includes scheduled periodical survey with due date & window')
    assert.ok(
      /<input[^>]*value="CL-A"[^>]*checked/i.test(pageHtml),
      'periodical survey in window/due/overdue is checked by default',
    )
    assert.ok(pageHtml.includes('value="CL-I"'), 'includes non-periodical catalog survey')
    assert.ok(
      !/<input[^>]*value="CL-I"[^>]*checked/i.test(pageHtml),
      'non-periodical catalog survey is not checked by default',
    )
    assert.ok(pageHtml.includes('+ Add Non-Periodical Surveys'), 'renders collapsible add toggle for non-periodical surveys')
    assert.ok(!/<details\b[^>]*\bopen\b/i.test(pageHtml), 'non-periodical surveys section starts collapsed by default')
    assert.ok(!pageHtml.includes('value="SC-R"'), 'excludes future scheduled periodical survey outside window')
    assert.ok(!pageHtml.includes('value="SC-A"'), 'excludes unscheduled periodical catalog survey')

    let form = new FormData()
    form.set('_csrf', userA.csrf)
    form.set('ship_id', shipAId)
    form.set('org_id', orgAId)
    form.set('port_name', 'Port of Shanghai (Yangshan)')
    form.set('port_country', 'CN')
    form.set('port_code', 'CNSHA')
    form.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
    form.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
    form.append('survey_types', 'CL-A')
    form.append('survey_types', 'CL-I')
    form.set('scope_description', 'Annual class surveys and intermediate drydock inspection.')
    form.set('agent_name', 'Oceanic Port Services')
    form.set('agent_email', 'ops.sha@oceanic.example.com')
    form.set('agent_phone', '+86 21 5555 1234')
    form.set('submit_action', 'draft')

    let createRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: form,
    })
    assert.equal(createRes.status, 302)
    let location = createRes.headers.get('location') ?? ''
    assert.ok(location.startsWith('/requests/'), `expected /requests/:id, got ${location}`)

    createdRequestId = location.split('/requests/')[1] ?? ''
    assert.ok(createdRequestId.length > 20)

    // Verify DB state
    let rowRes = await adminPool.query(`select * from survey.survey_request where id = $1`, [createdRequestId])
    assert.equal(rowRes.rows.length, 1)
    let r = rowRes.rows[0]
    assert.equal(r.status, 'draft')
    assert.equal(r.ship_id, shipAId)
    assert.equal(r.org_id, orgAId)
    assert.equal(r.office_unit_id, shaStationId)
    assert.deepEqual(r.survey_types, ['CL-A', 'CL-I'])

    // Verify Audit Event
    let eventRes = await adminPool.query(
      `select * from audit_trail.event where subject_id = $1 and event_type = 'survey.request.created'`,
      [createdRequestId],
    )
    assert.equal(eventRes.rows.length, 1)
  })

  // ----------------------------------------------------
  // 4. Flow 2: External User Submits Survey Request
  // ----------------------------------------------------
  it('Flow 2: external user A submits survey request for station attendance', async () => {
    let form = new FormData()
    form.set('_csrf', userA.csrf)
    form.set('reason', 'Notice of upcoming arrival at Shanghai Yangshan port')

    let submitRes = await router.fetch(
      new URL(routes.requests.submit.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: form,
      },
    )
    assert.equal(submitRes.status, 302)
    assert.equal(submitRes.headers.get('location'), `/requests/${createdRequestId}`)

    // Check DB status is submitted
    let rowRes = await adminPool.query(`select status, updated_by from survey.survey_request where id = $1`, [
      createdRequestId,
    ])
    assert.equal(rowRes.rows[0].status, 'submitted')
    assert.equal(rowRes.rows[0].updated_by, userAId)

    // Check audit event
    let eventRes = await adminPool.query(
      `select * from audit_trail.event where subject_id = $1 and event_type = 'survey.request.submitted'`,
      [createdRequestId],
    )
    assert.equal(eventRes.rows.length, 1)
    assert.equal(eventRes.rows[0].actor_id, userAId)
    assert.equal(eventRes.rows[0].reason, 'Notice of upcoming arrival at Shanghai Yangshan port')
  })

  // ----------------------------------------------------
  // 5. Flow 3: Multi-Tenant RLS Isolation (Org B denied)
  // ----------------------------------------------------
  it('Flow 3: Org B cannot view, list, or submit Org A survey requests (404/RLS)', async () => {
    // Org B detail view -> 404
    let detailRes = await router.fetch(
      new URL(routes.requests.detail.href({ id: createdRequestId }), 'http://localhost'),
      {
        headers: { cookie: userB.cookie },
      },
    )
    assert.equal(detailRes.status, 404, 'Org B viewing Org A request must receive 404')

    // Org B submit attempt -> 403 or 404
    let form = new FormData()
    form.set('_csrf', userB.csrf)
    form.set('reason', 'Unauthorized submission from Org B')

    let submitRes = await router.fetch(
      new URL(routes.requests.submit.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: userB.cookie },
        body: form,
      },
    )
    assert.ok(
      submitRes.status === 403 || submitRes.status === 404,
      `expected 403 or 404, got ${submitRes.status}`,
    )

    // Org B list view -> does not contain Org A's request
    let listRes = await router.fetch(new URL(routes.requests.index.href(), 'http://localhost'), {
      headers: { cookie: userB.cookie },
    })
    assert.equal(listRes.status, 200)
    let listHtml = await listRes.text()
    assert.ok(!listHtml.includes(createdRequestId))
    assert.ok(!listHtml.includes('MV Acme Horizon'))

    // Org B create attempt with Org A vessel -> 403 Forbidden
    let fakeCreateForm = new FormData()
    fakeCreateForm.set('_csrf', userB.csrf)
    fakeCreateForm.set('ship_id', shipAId)
    fakeCreateForm.set('org_id', orgBId)
    fakeCreateForm.set('port_name', 'Port of Shanghai')
    fakeCreateForm.set('port_country', 'CN')
    fakeCreateForm.append('survey_types', 'CL-I')
    fakeCreateForm.set('submit_action', 'draft')

    let fakeCreateRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userB.cookie },
      body: fakeCreateForm,
    })
    assert.equal(fakeCreateRes.status, 403, 'Org B attempting to create request for Org A vessel must be 403 Forbidden')
  })

  // ----------------------------------------------------
  // 6. Flow 4: Station Scope Visibility (Shanghai & Area see it, Shenzhen does NOT)
  // ----------------------------------------------------
  it('Flow 4: Shanghai coordinator, Shanghai station manager, and East China area manager see request; Shenzhen station does NOT', async () => {
    // Shanghai Coordinator sees it in triage queue
    let shaCoordRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: coordSha.cookie },
    })
    assert.equal(shaCoordRes.status, 200)
    let shaCoordHtml = await shaCoordRes.text()
    assert.ok(shaCoordHtml.includes(createdRequestId))
    assert.ok(shaCoordHtml.includes('MV Acme Horizon'))
    assert.ok(shaCoordHtml.includes('Triage Decision'))

    // Shanghai Station Manager sees it
    let shaMgrRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: mgrSha.cookie },
    })
    assert.equal(shaMgrRes.status, 200)
    let shaMgrHtml = await shaMgrRes.text()
    assert.ok(shaMgrHtml.includes(createdRequestId))

    // East China Area Manager sees it (regional office covers SHA)
    let areaMgrRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: mgrEastArea.cookie },
    })
    assert.equal(areaMgrRes.status, 200)
    let areaMgrHtml = await areaMgrRes.text()
    assert.ok(areaMgrHtml.includes(createdRequestId))

    // Shenzhen Station Manager does NOT see it in queue
    let szxMgrRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: mgrSzx.cookie },
    })
    assert.equal(szxMgrRes.status, 200)
    let szxMgrHtml = await szxMgrRes.text()
    assert.ok(!szxMgrHtml.includes(createdRequestId), 'Shenzhen manager must not see Shanghai request in queue')

    // Shenzhen Coordinator receives 404 when directly requesting triage detail
    let szxCoordRes = await router.fetch(
      new URL(routes.triage.detail.href({ id: createdRequestId }), 'http://localhost'),
      {
        headers: { cookie: coordSzx.cookie },
      },
    )
    assert.equal(szxCoordRes.status, 404, 'Shenzhen coordinator must receive 404 for out-of-scope station request')
  })

  // ----------------------------------------------------
  // 7. Flow 5: Read-Only / Segregation of Duties Enforcement (Intern & Compliance)
  // ----------------------------------------------------
  it('Flow 5: interns and HO Compliance can view detail, but cannot perform triage decisions (403)', async () => {
    // Intern can view triage detail
    let internViewRes = await router.fetch(
      new URL(routes.triage.detail.href({ id: createdRequestId }), 'http://localhost'),
      {
        headers: { cookie: internSha.cookie },
      },
    )
    assert.equal(internViewRes.status, 200)
    let internHtml = await internViewRes.text()
    assert.ok(internHtml.includes('Read-only:'), 'intern sees read-only notice')

    // Intern denied triageAccept (403)
    let formAccept = new FormData()
    formAccept.set('_csrf', internSha.csrf)
    formAccept.set('reason', 'Intern attempting unauthorized acceptance')
    let internAcceptRes = await router.fetch(
      new URL(routes.triage.accept.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: internSha.cookie },
        body: formAccept,
      },
    )
    assert.equal(internAcceptRes.status, 403, 'intern cannot accept')

    // Intern denied triageClarify (403)
    let internClarifyRes = await router.fetch(
      new URL(routes.triage.clarify.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: internSha.cookie },
        body: formAccept,
      },
    )
    assert.equal(internClarifyRes.status, 403, 'intern cannot clarify')

    // Intern denied triageReject (403)
    let internRejectRes = await router.fetch(
      new URL(routes.triage.reject.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: internSha.cookie },
        body: formAccept,
      },
    )
    assert.equal(internRejectRes.status, 403, 'intern cannot reject')

    // Intern denied triageTransfer (403)
    let formTransfer = new FormData()
    formTransfer.set('_csrf', internSha.csrf)
    formTransfer.set('new_office_unit_id', ngbStationId)
    formTransfer.set('reason', 'Intern attempting unauthorized transfer')
    let internTransferRes = await router.fetch(
      new URL(routes.triage.transfer.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: internSha.cookie },
        body: formTransfer,
      },
    )
    assert.equal(internTransferRes.status, 403, 'intern cannot transfer')

    // HO Compliance can view triage detail
    let compViewRes = await router.fetch(
      new URL(routes.triage.detail.href({ id: createdRequestId }), 'http://localhost'),
      {
        headers: { cookie: comp.cookie },
      },
    )
    assert.equal(compViewRes.status, 200)

    // HO Compliance denied triageAccept (403)
    let compAcceptRes = await router.fetch(
      new URL(routes.triage.accept.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: comp.cookie },
        body: formAccept,
      },
    )
    assert.equal(compAcceptRes.status, 403, 'HO compliance cannot accept')

    // HO Compliance denied triageTransfer (403)
    let compTransferRes = await router.fetch(
      new URL(routes.triage.transfer.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: comp.cookie },
        body: formTransfer,
      },
    )
    assert.equal(compTransferRes.status, 403, 'HO compliance cannot transfer')
  })

  // ----------------------------------------------------
  // 8. Flow 6: Mandatory Reason Validation
  // ----------------------------------------------------
  it('Flow 6: coordinator triage decisions reject empty reasons (400)', async () => {
    // Empty reason for Accept -> 400
    let emptyForm = new FormData()
    emptyForm.set('_csrf', coordSha.csrf)
    emptyForm.set('reason', '   ')

    let acceptRes = await router.fetch(
      new URL(routes.triage.accept.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: emptyForm,
      },
    )
    assert.ok(acceptRes.status === 400 || acceptRes.status === 422, 'accept requires mandatory non-whitespace reason')

    // Empty reason for Transfer -> 400
    emptyForm.set('new_office_unit_id', ngbStationId)
    let transferRes = await router.fetch(
      new URL(routes.triage.transfer.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: emptyForm,
      },
    )
    assert.ok(transferRes.status === 400 || transferRes.status === 422, 'transfer requires mandatory non-whitespace reason')

    // Missing target station for Transfer -> 400
    let noStationForm = new FormData()
    noStationForm.set('_csrf', coordSha.csrf)
    noStationForm.set('reason', 'Valid reason but missing destination')
    let noStationRes = await router.fetch(
      new URL(routes.triage.transfer.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: noStationForm,
      },
    )
    assert.ok(noStationRes.status === 400 || noStationRes.status === 422, 'transfer requires target station UUID')

    // Non-existent request UUID returns 404 Not Found
    let nonExistentId = '00000000-0000-0000-0000-999999999999'
    let validForm = new FormData()
    validForm.set('_csrf', coordSha.csrf)
    validForm.set('reason', 'Valid reason on ghost request')
    let notFoundAccept = await router.fetch(
      new URL(routes.triage.accept.href({ id: nonExistentId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: validForm,
      },
    )
    assert.equal(notFoundAccept.status, 404, 'triageAccept on non-existent request returns 404')

    let notFoundTransfer = await router.fetch(
      new URL(routes.triage.transfer.href({ id: nonExistentId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: (() => {
          let f = new FormData()
          f.set('_csrf', coordSha.csrf)
          f.set('new_office_unit_id', ngbStationId)
          f.set('reason', 'Valid reason')
          return f
        })(),
      },
    )
    assert.equal(notFoundTransfer.status, 404, 'triageTransfer on non-existent request returns 404')
  })

  // ----------------------------------------------------
  // 9. Flow 7: Clarification Request and Client Resubmission
  // ----------------------------------------------------
  it('Flow 7: coordinator requests clarification, client resubmits back to submitted', async () => {
    let clarifyForm = new FormData()
    clarifyForm.set('_csrf', coordSha.csrf)
    clarifyForm.set('reason', 'Missing bunker delivery notes (BDN) for fuel tanks')
    clarifyForm.set('notes', 'Please upload fuel test reports and confirm berthing berth 4 at Yangshan')

    let clarifyRes = await router.fetch(
      new URL(routes.triage.clarify.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: clarifyForm,
      },
    )
    assert.equal(clarifyRes.status, 302)
    assert.equal(clarifyRes.headers.get('location'), `/triage/${createdRequestId}`)

    // Check status in DB
    let dbRow = await adminPool.query(`select status, triage_notes from survey.survey_request where id = $1`, [
      createdRequestId,
    ])
    assert.equal(dbRow.rows[0].status, 'clarification_requested')
    assert.ok(dbRow.rows[0].triage_notes.includes('fuel test reports'))

    // Client views detail page and sees clarification requested notice
    let clientDetailRes = await router.fetch(
      new URL(routes.requests.detail.href({ id: createdRequestId }), 'http://localhost'),
      {
        headers: { cookie: userA.cookie },
      },
    )
    assert.equal(clientDetailRes.status, 200)
    let clientHtml = await clientDetailRes.text()
    assert.ok(clientHtml.includes('Clarification Requested'))
    assert.ok(clientHtml.includes('fuel test reports'))

    // Client uploads requested document (fuel_test_report.pdf)
    let samplePdfBytes = Buffer.from('%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF')
    let prepRes = await router.fetch(new URL(routes.uploads.prepare.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        cookie: userA.cookie,
        'X-Csrf-Token': userA.csrf,
      },
      body: JSON.stringify({
        entityType: 'survey_request',
        entityId: createdRequestId,
        docType: 'specification',
        fileName: 'fuel_test_report.pdf',
      }),
    })
    assert.equal(prepRes.status, 200)
    let prepJson = await prepRes.json()

    let upRes = await router.fetch(new URL(prepJson.uploadUrl), {
      method: 'PUT',
      headers: { 'Content-Type': 'application/pdf' },
      body: samplePdfBytes,
    })
    assert.equal(upRes.status, 201)

    let finRes = await router.fetch(new URL(routes.uploads.finalize.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        cookie: userA.cookie,
        'X-Csrf-Token': userA.csrf,
      },
      body: JSON.stringify({
        uploadId: prepJson.uploadId,
        quarantinePath: prepJson.quarantinePath,
        entityType: 'survey_request',
        entityId: createdRequestId,
        docType: 'specification',
        title: 'Fuel Test Report BDN',
        fileName: 'fuel_test_report.pdf',
      }),
    })
    assert.equal(finRes.status, 200)
    let finJson = await finRes.json()

    // Client detail page now shows attached document
    let detailWithDoc = await router.fetch(
      new URL(routes.requests.detail.href({ id: createdRequestId }), 'http://localhost'),
      {
        headers: { cookie: userA.cookie },
      },
    )
    assert.equal(detailWithDoc.status, 200)
    let detailDocHtml = await detailWithDoc.text()
    assert.ok(detailDocHtml.includes('fuel_test_report.pdf'))

    // Client can download the document
    let downloadRes = await router.fetch(
      new URL(
        routes.uploads.documentDownload.href({
          documentId: finJson.documentId,
          versionId: finJson.versionId,
        }),
        'http://localhost',
      ),
      {
        headers: { cookie: userA.cookie },
      },
    )
    assert.equal(downloadRes.status, 200)
    assert.equal(downloadRes.headers.get('content-type'), 'application/pdf')

    // Client resubmits
    let resubmitForm = new FormData()
    resubmitForm.set('_csrf', userA.csrf)
    resubmitForm.set('reason', 'Uploaded BDN certificate; berth 4 confirmed with port authority')

    let resubmitRes = await router.fetch(
      new URL(routes.requests.submit.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: resubmitForm,
      },
    )
    assert.equal(resubmitRes.status, 302)

    let afterResubmit = await adminPool.query(`select status from survey.survey_request where id = $1`, [
      createdRequestId,
    ])
    assert.equal(afterResubmit.rows[0].status, 'submitted')
  })

  // ----------------------------------------------------
  // 10. Flow 8: Station Transfer (SHA -> NGB)
  // ----------------------------------------------------
  it('Flow 8: Shanghai coordinator transfers request to Ningbo station with reason; queues reflect change', async () => {
    let transferForm = new FormData()
    transferForm.set('_csrf', coordSha.csrf)
    transferForm.set('new_office_unit_id', ngbStationId)
    transferForm.set('reason', 'Vessel diverted to Ningbo Beilun port due to weather conditions')

    let transferRes = await router.fetch(
      new URL(routes.triage.transfer.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: transferForm,
      },
    )
    assert.equal(transferRes.status, 302)
    assert.equal(transferRes.headers.get('location'), `/triage/${createdRequestId}`)

    // Verify DB station change
    let dbRow = await adminPool.query(
      `select office_unit_id, status from survey.survey_request where id = $1`,
      [createdRequestId],
    )
    assert.equal(dbRow.rows[0].office_unit_id, ngbStationId, 'office_unit_id must be updated to NGB')
    assert.equal(dbRow.rows[0].status, 'submitted')

    // Audit event emitted
    let auditTransfer = await adminPool.query(
      `select * from audit_trail.event where subject_id = $1 and event_type = 'survey.request.transferred'`,
      [createdRequestId],
    )
    assert.equal(auditTransfer.rows.length, 1)
    assert.equal(auditTransfer.rows[0].actor_id, coordShaId)
    assert.equal(auditTransfer.rows[0].actor_title, 'senior_admins')
    assert.equal(auditTransfer.rows[0].actor_grade, 3)
    assert.equal(auditTransfer.rows[0].reason, 'Vessel diverted to Ningbo Beilun port due to weather conditions')

    // Shanghai Coordinator queue NO LONGER contains the request
    let shaQueueRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: coordSha.cookie },
    })
    let shaQueueHtml = await shaQueueRes.text()
    assert.ok(!shaQueueHtml.includes(createdRequestId), 'Shanghai queue must no longer list transferred request')

    // Ningbo Coordinator queue NOW CONTAINS the request
    let ngbQueueRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: coordNgb.cookie },
    })
    let ngbQueueHtml = await ngbQueueRes.text()
    assert.ok(ngbQueueHtml.includes(createdRequestId), 'Ningbo queue must now list the transferred request')

    // Shenzhen Manager STILL does NOT see it
    let szxMgrRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: mgrSzx.cookie },
    })
    let szxMgrHtml = await szxMgrRes.text()
    assert.ok(!szxMgrHtml.includes(createdRequestId), 'Shenzhen manager still does not see request')
  })

  // ----------------------------------------------------
  // 11. Flow 9: Target Station Coordinator Accepts Request
  // ----------------------------------------------------
  it('Flow 9: Ningbo coordinator accepts request with reason and attending team notes', async () => {
    let acceptForm = new FormData()
    acceptForm.set('_csrf', coordNgb.csrf)
    acceptForm.set('reason', 'Ningbo surveyor team capacity confirmed for Beilun berth 2')
    acceptForm.set('triage_notes', 'Assigned surveyor lead: Senior Surveyor Zhang; intermediate inspection scheduled')

    let acceptRes = await router.fetch(
      new URL(routes.triage.accept.href({ id: createdRequestId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordNgb.cookie },
        body: acceptForm,
      },
    )
    assert.equal(acceptRes.status, 302)
    assert.equal(acceptRes.headers.get('location'), `/triage/${createdRequestId}`)

    // Check status in DB
    let dbRow = await adminPool.query(
      `select status, triage_notes, updated_by from survey.survey_request where id = $1`,
      [createdRequestId],
    )
    assert.equal(dbRow.rows[0].status, 'accepted')
    assert.equal(dbRow.rows[0].updated_by, coordNgbId)
    assert.ok(dbRow.rows[0].triage_notes.includes('Senior Surveyor Zhang'))

    // Verify audit event
    let auditAccept = await adminPool.query(
      `select * from audit_trail.event where subject_id = $1 and event_type = 'survey.request.accepted'`,
      [createdRequestId],
    )
    assert.equal(auditAccept.rows.length, 1)
    assert.equal(auditAccept.rows[0].actor_id, coordNgbId)
    assert.equal(auditAccept.rows[0].actor_title, 'senior_admins')
    assert.equal(auditAccept.rows[0].actor_grade, 3)
    assert.equal(auditAccept.rows[0].scope_unit_id, ngbStationId)
  })

  // ----------------------------------------------------
  // 12. Flow 10: Complete Audit Trail Reconstructability
  // ----------------------------------------------------
  it('Flow 10: full operational history reconstructable from audit_trail.* with title, grade, station, reason, and tx_id matching change_log', async () => {
    let eventsRes = await adminPool.query(
      `select e.event_type, e.actor_id, e.actor_title, e.actor_grade, e.scope_unit_id,
              e.reason, e.tx_id, e.occurred_at
         from audit_trail.event e
        where e.subject_id = $1
        order by e.occurred_at asc`,
      [createdRequestId],
    )
    let eventTypes = eventsRes.rows.map((r: any) => r.event_type)

    assert.deepEqual(eventTypes, [
      'survey.request.created',
      'survey.request.submitted',
      'survey.request.clarification_requested',
      'survey.request.submitted',
      'survey.request.transferred',
      'survey.request.accepted',
    ])

    // Verify each event's tx_id matches an entry in audit_trail.change_log
    for (let ev of eventsRes.rows) {
      assert.ok(ev.tx_id, `tx_id must be populated on ${ev.event_type}`)
      let clRes = await adminPool.query(`select 1 from audit_trail.change_log where tx_id = $1 limit 1`, [ev.tx_id])
      assert.ok(clRes.rows.length > 0, `tx_id ${ev.tx_id} for ${ev.event_type} must exist in audit_trail.change_log`)
    }

    // Check specific attribution on clarification event
    let clarifyEv = eventsRes.rows.find((r: any) => r.event_type === 'survey.request.clarification_requested')
    assert.equal(clarifyEv.actor_id, coordShaId)
    assert.equal(clarifyEv.actor_title, 'senior_admins')
    assert.equal(clarifyEv.actor_grade, 3)
    assert.equal(clarifyEv.scope_unit_id, shaStationId)

    // Check specific attribution on transfer event
    let transferEv = eventsRes.rows.find((r: any) => r.event_type === 'survey.request.transferred')
    assert.equal(transferEv.actor_id, coordShaId)
    assert.equal(transferEv.scope_unit_id, ngbStationId)

    // Check specific attribution on accepted event
    let acceptEv = eventsRes.rows.find((r: any) => r.event_type === 'survey.request.accepted')
    assert.equal(acceptEv.actor_id, coordNgbId)
    assert.equal(acceptEv.actor_title, 'senior_admins')
    assert.equal(acceptEv.actor_grade, 3)
    assert.equal(acceptEv.scope_unit_id, ngbStationId)
  })

  // ----------------------------------------------------
  // 13. Flow 11: Save & Submit Single-Step and Rejection Flow
  // ----------------------------------------------------
  it('Flow 11: Save & Submit single-step creates submitted request; coordinator rejection terminates request', async () => {
    let form = new FormData()
    form.set('_csrf', userA.csrf)
    form.set('ship_id', shipAId)
    form.set('org_id', orgAId)
    form.set('port_name', 'Port of Shanghai (Waigaoqiao)')
    form.set('port_country', 'CN')
    form.set('port_code', 'CNSHA')
    form.set('estimated_arrival', new Date(Date.now() + 10 * 86400000).toISOString().slice(0, 16))
    form.set('estimated_departure', new Date(Date.now() + 14 * 86400000).toISOString().slice(0, 16))
    form.append('survey_types', 'CL-Ad')
    form.set('scope_description', 'Emergency drydock inspection following minor hull abrasion')
    form.set('submit_action', 'submit') // Single-step create & submit

    let createRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: form,
    })
    assert.equal(createRes.status, 302)
    let loc = createRes.headers.get('location') ?? ''
    let req2Id = loc.split('/requests/')[1] ?? ''

    // Directly in submitted state
    let rowRes = await adminPool.query(`select status from survey.survey_request where id = $1`, [req2Id])
    assert.equal(rowRes.rows[0].status, 'submitted')

    // Coordinator rejects with mandatory reason
    let rejectForm = new FormData()
    rejectForm.set('_csrf', coordSha.csrf)
    rejectForm.set('reason', 'Vessel classification suspended due to overdue conditions of class')
    rejectForm.set('notes', 'Operator must settle outstanding class conditions prior to attendance request')

    let rejectRes = await router.fetch(
      new URL(routes.triage.reject.href({ id: req2Id }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: coordSha.cookie },
        body: rejectForm,
      },
    )
    assert.equal(rejectRes.status, 302)

    let rejectedRow = await adminPool.query(
      `select status, triage_notes from survey.survey_request where id = $1`,
      [req2Id],
    )
    assert.equal(rejectedRow.rows[0].status, 'rejected')
    assert.ok(rejectedRow.rows[0].triage_notes.includes('outstanding class conditions'))

    // Audit event emitted
    let rejectAudit = await adminPool.query(
      `select * from audit_trail.event where subject_id = $1 and event_type = 'survey.request.rejected'`,
      [req2Id],
    )
    assert.equal(rejectAudit.rows.length, 1)
    assert.equal(rejectAudit.rows[0].actor_id, coordShaId)
    assert.equal(rejectAudit.rows[0].reason, 'Vessel classification suspended due to overdue conditions of class')

    // Cannot re-submit a rejected request
    let reSubmitForm = new FormData()
    reSubmitForm.set('_csrf', userA.csrf)
    reSubmitForm.set('reason', 'Attempting resubmit on rejected request')
    let reSubmitRes = await router.fetch(
      new URL(routes.requests.submit.href({ id: req2Id }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: reSubmitForm,
      },
    )
    assert.ok(reSubmitRes.status === 400 || reSubmitRes.status === 422, 'resubmit of rejected request must return 400 or 422')
    let afterRejectRow = await adminPool.query(`select status from survey.survey_request where id = $1`, [req2Id])
    assert.equal(afterRejectRow.rows[0].status, 'rejected', 'rejected status is terminal')
  })

  // ----------------------------------------------------
  // 14. Validation Edge Cases
  // ----------------------------------------------------
  it('Bounds survey request input and never defaults the requesting organization', async () => {
    function baseForm(): FormData {
      let form = new FormData()
      form.set('_csrf', userA.csrf)
      form.set('ship_id', shipAId)
      form.set('org_id', orgAId)
      form.set('port_name', 'Port of Shanghai')
      form.set('port_country', 'CN')
      form.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
      form.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
      form.set('submit_action', 'draft')
      return form
    }

    // 21 survey types is more than the form can produce.
    let tooMany = baseForm()
    for (let i = 0; i < 21; i++) tooMany.append('survey_types', `type_${i}`)
    let capped = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: tooMany,
    })
    assert.equal(capped.status, 422)
    assert.match(await capped.text(), /at most 20/)

    // No org_id must be rejected, not silently attributed to lookups.orgs[0].
    let noOrg = baseForm()
    noOrg.delete('org_id')
    noOrg.append('survey_types', 'CL-A')
    let rejected = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: noOrg,
    })
    assert.equal(rejected.status, 422)
    assert.match(await rejected.text(), /Requesting organization is required/)
  })

  it('Validation edge cases: empty survey_types fails with 400; invalid triage filter safely falls back to all', async () => {
    // 1. Create with empty survey_types
    let form = new FormData()
    form.set('_csrf', userA.csrf)
    form.set('ship_id', shipAId)
    form.set('org_id', orgAId)
    form.set('port_name', 'Port of Shanghai')
    form.set('port_country', 'CN')
    form.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
    form.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
    form.set('submit_action', 'submit')
    // Deliberately no survey_types appended

    let emptyTypeRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: form,
    })
    assert.ok(emptyTypeRes.status === 400 || emptyTypeRes.status === 422, 'empty survey types must return 400 or 422')
    let emptyHtml = await emptyTypeRes.text()
    assert.ok(emptyHtml.includes('survey_types_required') || emptyHtml.includes('Failed to create'), 'displays constraint error')

    // 2. Rejects periodical survey type not eligible/in-window on this vessel's schedule
    let unscheduledForm = new FormData()
    unscheduledForm.set('_csrf', userA.csrf)
    unscheduledForm.set('ship_id', shipAId)
    unscheduledForm.set('org_id', orgAId)
    unscheduledForm.set('port_name', 'Port of Shanghai')
    unscheduledForm.set('port_country', 'CN')
    unscheduledForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
    unscheduledForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
    unscheduledForm.append('survey_types', 'SC-R')
    let unscheduledRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: unscheduledForm,
    })
    assert.equal(unscheduledRes.status, 422, 'out-of-window / unscheduled periodical survey type must be rejected')
    let unscheduledHtml = await unscheduledRes.text()
    assert.ok(unscheduledHtml.includes('not eligible for this vessel'))

    // 3. Triage queue with invalid statusFilter parameter
    let filterRes = await router.fetch(
      new URL(routes.triage.queue.href() + '?status=invalid_status_injection', 'http://localhost'),
      {
        headers: { cookie: coordSha.cookie },
      },
    )
    assert.equal(filterRes.status, 200, 'invalid status filter safely returns 200')
    let filterHtml = await filterRes.text()
    assert.ok(filterHtml.includes('Station Triage Queue'), 'renders queue with fallback')
  })

  it('POST /requests/create auto-assigns station by port or fallback without office_unit_id', async () => {
    // 1. Port of Ningbo (CNNGB) -> routes to NGB station
    let ngbForm = new FormData()
    ngbForm.set('_csrf', userA.csrf)
    ngbForm.set('ship_id', shipAId)
    ngbForm.set('org_id', orgAId)
    ngbForm.set('port_name', 'Port of Ningbo')
    ngbForm.set('port_country', 'CN')
    ngbForm.set('port_code', 'CNNGB')
    ngbForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
    ngbForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
    ngbForm.append('survey_types', 'CL-I')

    let ngbRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: ngbForm,
    })
    assert.equal(ngbRes.status, 302)
    let ngbReqId = (ngbRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''
    let ngbRow = await adminPool.query<{ office_unit_id: string }>(
      `select office_unit_id from survey.survey_request where id = $1`,
      [ngbReqId],
    )
    assert.equal(ngbRow.rows[0]?.office_unit_id, ngbStationId, 'CNNGB routes to Ningbo Station')

    // 2. Unrecognized foreign port without office_unit_id -> falls back to default active station (SHA)
    let fallbackForm = new FormData()
    fallbackForm.set('_csrf', userA.csrf)
    fallbackForm.set('ship_id', shipAId)
    fallbackForm.set('org_id', orgAId)
    fallbackForm.set('port_name', 'Port of Rotterdam')
    fallbackForm.set('port_country', 'NL')
    fallbackForm.set('port_code', 'NLRTM')
    fallbackForm.set('estimated_arrival', new Date(Date.now() + 6 * 86400000).toISOString().slice(0, 16))
    fallbackForm.set('estimated_departure', new Date(Date.now() + 9 * 86400000).toISOString().slice(0, 16))
    fallbackForm.append('survey_types', 'CL-I')

    let fbRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: fallbackForm,
    })
    assert.equal(fbRes.status, 302)
    let fbReqId = (fbRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''
    let fbRow = await adminPool.query<{ office_unit_id: string }>(
      `select office_unit_id from survey.survey_request where id = $1`,
      [fbReqId],
    )
    assert.equal(fbRow.rows[0]?.office_unit_id, shaStationId, 'Fallback station assigns SHA')
  })

  it('routes unrecognized port to vessel or DOC company responsible office and supports company DOC requests', async () => {
    try {
      // 1. Set vessel responsible office to SZX Station via /ships/:id/responsible-office
      let setShipOfficeRes = await router.fetch(
        new URL(routes.ships.setResponsibleOffice.href({ id: shipAId }), 'http://localhost'),
        {
          method: 'POST',
          headers: { cookie: globalMgr.cookie },
          body: new URLSearchParams({
            _csrf: globalMgr.csrf,
            responsible_office_unit_id: szxStationId,
            reason: 'Assign Shenzhen Station as vessel responsible office',
          }),
        },
      )
      assert.equal(setShipOfficeRes.status, 302)

      // 1a. Unrecognized port NLRTM routes to vessel's responsible office (SZX)
      let respForm = new FormData()
      respForm.set('_csrf', userA.csrf)
      respForm.set('ship_id', shipAId)
      respForm.set('org_id', orgAId)
      respForm.set('port_name', 'Port of Rotterdam')
      respForm.set('port_country', 'NL')
      respForm.set('port_code', 'NLRTM')
      respForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
      respForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
      respForm.append('survey_types', 'CL-I')

      let respRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: respForm,
      })
      assert.equal(respRes.status, 302)
      let respReqId = (respRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''
      let respRow = await adminPool.query<{ office_unit_id: string }>(
        `select office_unit_id from survey.survey_request where id = $1`,
        [respReqId],
      )
      assert.equal(respRow.rows[0]?.office_unit_id, szxStationId, 'Unrecognized port routes to vessel responsible office SZX')

      // 1b. Matched port CNNGB still auto-assigns to NGB even when vessel responsible office is SZX
      let ngbForm = new FormData()
      ngbForm.set('_csrf', userA.csrf)
      ngbForm.set('ship_id', shipAId)
      ngbForm.set('org_id', orgAId)
      ngbForm.set('port_name', 'Port of Ningbo')
      ngbForm.set('port_country', 'CN')
      ngbForm.set('port_code', 'CNNGB')
      ngbForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
      ngbForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
      ngbForm.append('survey_types', 'CL-I')

      let ngbRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: ngbForm,
      })
      assert.equal(ngbRes.status, 302)
      let ngbReqId = (ngbRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''
      let ngbRow = await adminPool.query<{ office_unit_id: string }>(
        `select office_unit_id from survey.survey_request where id = $1`,
        [ngbReqId],
      )
      assert.equal(ngbRow.rows[0]?.office_unit_id, ngbStationId, 'Port match takes precedence over vessel responsible office')

      // 2. Clear vessel responsible office, configure Org A responsible office to CN-EAST-RO via /admin/organizations
      await adminPool.query(`update fleet.ship set responsible_office_unit_id = null where id = $1`, [shipAId])

      let orgAdminRes = await router.fetch(
        new URL(routes.admin.organizations.index.href(), 'http://localhost'),
        { headers: { cookie: coordSha.cookie } },
      )
      assert.equal(orgAdminRes.status, 200)
      let orgAdminHtml = await orgAdminRes.text()
      assert.ok(orgAdminHtml.includes('Acme Shipping Line'))

      let setOrgOfficeRes = await router.fetch(
        new URL(routes.admin.organizations.setResponsibleOffice.href(), 'http://localhost'),
        {
          method: 'POST',
          headers: { cookie: sysadmin.cookie },
          body: new URLSearchParams({
            _csrf: sysadmin.csrf,
            org_id: orgAId,
            responsible_office_unit_id: cnEastRoId,
            reason: 'Assign East China Regional Office for DOC and fallback routing',
          }),
        },
      )
      assert.equal(setOrgOfficeRes.status, 302)

      // 2a. Vessel without responsible office falls back to requesting/DOC company responsible office (CN-EAST-RO)
      let orgFallbackForm = new FormData()
      orgFallbackForm.set('_csrf', userA.csrf)
      orgFallbackForm.set('ship_id', shipAId)
      orgFallbackForm.set('org_id', orgAId)
      orgFallbackForm.set('port_name', 'Port of Antwerp')
      orgFallbackForm.set('port_country', 'BE')
      orgFallbackForm.set('port_code', 'BEANR')
      orgFallbackForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
      orgFallbackForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
      orgFallbackForm.append('survey_types', 'CL-I')

      let orgFallbackRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: orgFallbackForm,
      })
      assert.equal(orgFallbackRes.status, 302)
      let orgFbReqId = (orgFallbackRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''
      let orgFbRow = await adminPool.query<{ office_unit_id: string }>(
        `select office_unit_id from survey.survey_request where id = $1`,
        [orgFbReqId],
      )
      assert.equal(orgFbRow.rows[0]?.office_unit_id, cnEastRoId, 'Falls back to company responsible office CN-EAST-RO')

      // 3. Submit company-level DOC audit request without ship_id -> routes directly to company responsible office
      let docForm = new FormData()
      docForm.set('_csrf', userA.csrf)
      docForm.set('request_kind', 'doc')
      docForm.set('org_id', orgAId)
      docForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
      docForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
      docForm.append('survey_types', 'DOC-A')
      docForm.set('scope_description', 'Annual ISM DOC company audit')
      docForm.set('submit_action', 'submit')

      let docRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: docForm,
      })
      assert.equal(docRes.status, 302)
      let docReqId = (docRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''
      let docRow = await adminPool.query<{ request_kind: string; ship_id: string | null; office_unit_id: string }>(
        `select request_kind, ship_id, office_unit_id from survey.survey_request where id = $1`,
        [docReqId],
      )
      assert.equal(docRow.rows[0]?.request_kind, 'doc')
      assert.equal(docRow.rows[0]?.ship_id, null)
      assert.equal(docRow.rows[0]?.office_unit_id, cnEastRoId, 'Company DOC request routes directly to CN-EAST-RO')

      // 3a. Renders cleanly on /requests/:id, /triage (visible to East China RO manager, hidden from SHA coordinator), and /triage/:id
      let docDetailRes = await router.fetch(
        new URL(routes.requests.detail.href({ id: docReqId }), 'http://localhost'),
        { headers: { cookie: userA.cookie } },
      )
      assert.equal(docDetailRes.status, 200)
      let docDetailHtml = await docDetailRes.text()
      assert.ok(docDetailHtml.includes('Company DOC Audit'))
      assert.ok(docDetailHtml.includes('East China Regional Office'))

      let roQueueRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
        headers: { cookie: mgrEastArea.cookie },
      })
      assert.equal(roQueueRes.status, 200)
      let roQueueHtml = await roQueueRes.text()
      assert.ok(roQueueHtml.includes(docReqId), 'Regional office manager sees DOC request in triage queue')

      let shaQueueRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
        headers: { cookie: coordSha.cookie },
      })
      let shaQueueHtml = await shaQueueRes.text()
      assert.ok(!shaQueueHtml.includes(docReqId), 'SHA station coordinator does not see parent regional office DOC request')

      let roTriageDetailRes = await router.fetch(
        new URL(routes.triage.detail.href({ id: docReqId }), 'http://localhost'),
        { headers: { cookie: mgrEastArea.cookie } },
      )
      assert.equal(roTriageDetailRes.status, 200)
      let roTriageDetailHtml = await roTriageDetailRes.text()
      assert.ok(roTriageDetailHtml.includes('Company DOC Audit'))
    } finally {
      await adminPool.query(`update fleet.ship set responsible_office_unit_id = null where id = $1`, [shipAId]).catch(() => {})
      await adminPool.query(`update party.organization set responsible_office_unit_id = null where id = $1`, [orgAId]).catch(() => {})
    }
  })

  it('validates additional_emails on /requests/new and enqueues scope email notification only on submit', async () => {
    // 1. Invalid email list returns 422 and preserves entered text
    let badForm = new FormData()
    badForm.set('_csrf', userA.csrf)
    badForm.set('ship_id', shipAId)
    badForm.set('org_id', orgAId)
    badForm.set('port_name', 'Port of Shanghai')
    badForm.set('port_country', 'CN')
    badForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
    badForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
    badForm.append('survey_types', 'CL-I')
    badForm.set('additional_emails', 'good@acme.example.com; invalid-email')
    badForm.set('submit_action', 'draft')

    let badRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: badForm,
    })
    assert.equal(badRes.status, 422)
    let badHtml = await badRes.text()
    assert.match(badHtml, /Invalid additional email address format/)
    assert.ok(badHtml.includes('good@acme.example.com; invalid-email'), 'preserves additional_emails on validation failure')

    // 2. Draft with ";" and "," separated emails saves normalized array without enqueuing email yet
    let draftForm = new FormData()
    draftForm.set('_csrf', userA.csrf)
    draftForm.set('ship_id', shipAId)
    draftForm.set('org_id', orgAId)
    draftForm.set('port_name', 'Port of Shanghai')
    draftForm.set('port_country', 'CN')
    draftForm.set('port_code', 'CNSHA')
    draftForm.set('estimated_arrival', new Date(Date.now() + 5 * 86400000).toISOString().slice(0, 16))
    draftForm.set('estimated_departure', new Date(Date.now() + 8 * 86400000).toISOString().slice(0, 16))
    draftForm.append('survey_types', 'CL-A')
    draftForm.append('survey_types', 'CL-I')
    draftForm.set('scope_description', 'Annual & intermediate hull scope for email test.')
    draftForm.set('additional_emails', ' Ops.Notify@Acme.Example.com ; master@acme.example.com, ops.notify@acme.example.com ')
    draftForm.set('submit_action', 'draft')

    let draftRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: draftForm,
    })
    assert.equal(draftRes.status, 302)
    let draftId = (draftRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''

    let dbDraft = await adminPool.query<{ additional_emails: string[] }>(
      `select additional_emails from survey.survey_request where id = $1`,
      [draftId],
    )
    assert.deepEqual(dbDraft.rows[0]?.additional_emails, [
      'ops.notify@acme.example.com',
      'master@acme.example.com',
    ])

    let detailRes = await router.fetch(
      new URL(routes.requests.detail.href({ id: draftId }), 'http://localhost'),
      { headers: { cookie: userA.cookie } },
    )
    assert.equal(detailRes.status, 200)
    let detailHtml = await detailRes.text()
    assert.ok(detailHtml.includes('ops.notify@acme.example.com; master@acme.example.com'))

    let outboxDraft = await adminPool.query(
      `select id from core.outbox where kind = 'survey_request_submitted_email' and payload ->> 'request_id' = $1`,
      [draftId],
    )
    assert.equal(outboxDraft.rows.length, 0, 'draft must not enqueue email notification')

    // 3. Submitting draft enqueues survey_request_submitted_email with scope payload
    let submitForm = new FormData()
    submitForm.set('_csrf', userA.csrf)
    submitForm.set('reason', 'Submitting scope for notification check')
    let submitRes = await router.fetch(
      new URL(routes.requests.submit.href({ id: draftId }), 'http://localhost'),
      {
        method: 'POST',
        headers: { cookie: userA.cookie },
        body: submitForm,
      },
    )
    assert.equal(submitRes.status, 302)

    let outboxSubmitted = await adminPool.query<{ payload: Record<string, unknown> }>(
      `select payload from core.outbox where kind = 'survey_request_submitted_email' and payload ->> 'request_id' = $1 order by id`,
      [draftId],
    )
    assert.equal(outboxSubmitted.rows.length, 2, 'submit enqueues one email outbox job per recipient')
    assert.deepEqual(
      outboxSubmitted.rows.map((r) => r.payload.recipient),
      ['ops.notify@acme.example.com', 'master@acme.example.com'],
    )
    let jobPayload = outboxSubmitted.rows[0]!.payload
    assert.equal(jobPayload.is_resubmission, false)
    assert.equal(jobPayload.scope_description, 'Annual & intermediate hull scope for email test.')
    assert.deepEqual(jobPayload.survey_types, ['CL-A', 'CL-I'])

    // 4. Single-step Save & Submit on /requests/new also enqueues notification email
    let oneStepForm = new FormData()
    oneStepForm.set('_csrf', userA.csrf)
    oneStepForm.set('ship_id', shipAId)
    oneStepForm.set('org_id', orgAId)
    oneStepForm.set('port_name', 'Port of Shanghai')
    oneStepForm.set('port_country', 'CN')
    oneStepForm.set('estimated_arrival', new Date(Date.now() + 6 * 86400000).toISOString().slice(0, 16))
    oneStepForm.set('estimated_departure', new Date(Date.now() + 9 * 86400000).toISOString().slice(0, 16))
    oneStepForm.append('survey_types', 'CL-I')
    oneStepForm.set('scope_description', 'One-step submit scope notification test')
    oneStepForm.set('additional_emails', 'onestep@acme.example.com')
    oneStepForm.set('submit_action', 'submit')

    let oneStepRes = await router.fetch(new URL(routes.requests.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: { cookie: userA.cookie },
      body: oneStepForm,
    })
    assert.equal(oneStepRes.status, 302)
    let oneStepId = (oneStepRes.headers.get('location') ?? '').split('/requests/')[1] ?? ''
    let oneStepOutbox = await adminPool.query<{ payload: Record<string, unknown> }>(
      `select payload from core.outbox where kind = 'survey_request_submitted_email' and payload ->> 'request_id' = $1`,
      [oneStepId],
    )
    assert.equal(oneStepOutbox.rows.length, 1, 'single-step Save & Submit enqueues email outbox job')
    assert.equal(oneStepOutbox.rows[0]!.payload.recipient, 'onestep@acme.example.com')
    assert.equal(oneStepOutbox.rows[0]!.payload.is_resubmission, false)
  })

  it('Regional coordinator sees and triages both direct regional requests and subordinate station requests via /triage', async () => {
    let client = await adminPool.connect()
    let directRoReqId: string
    let subStationReqId: string
    let outOfRegionReqId: string
    try {
      await client.query('begin')
      await client.query('set local role ext_user')
      await client.query(
        `select set_config('request.jwt.claims', json_build_object('role', 'ext_user', 'sub', $1::text)::text, true)`,
        [userAId],
      )
      let roRes = await client.query<{ id: string }>(
        `select api.survey_request_create(null, $1::uuid, $2::uuid, 'East China Regional Office', 'CN', null, now() + interval '5 days', now() + interval '6 days', array['DOC-A'], 'Direct RO DOC request', '{}'::jsonb, 'doc') as id`,
        [orgAId, cnEastRoId],
      )
      directRoReqId = roRes.rows[0]!.id
      await client.query(`select api.survey_request_submit($1::uuid, 'Submit direct RO')`, [directRoReqId])

      let subRes = await client.query<{ id: string }>(
        `select api.survey_request_create($1::uuid, $2::uuid, $3::uuid, 'Ningbo Port', 'CN', 'CNNGB', now() + interval '5 days', now() + interval '6 days', array['CL-A'], 'Subordinate NGB request', '{}'::jsonb, 'ship') as id`,
        [shipAId, orgAId, ngbStationId],
      )
      subStationReqId = subRes.rows[0]!.id
      await client.query(`select api.survey_request_submit($1::uuid, 'Submit NGB')`, [subStationReqId])

      let outRes = await client.query<{ id: string }>(
        `select api.survey_request_create($1::uuid, $2::uuid, $3::uuid, 'Shenzhen Port', 'CN', 'CNSZX', now() + interval '5 days', now() + interval '6 days', array['CL-A'], 'Out of region SZX request', '{}'::jsonb, 'ship') as id`,
        [shipAId, orgAId, szxStationId],
      )
      outOfRegionReqId = outRes.rows[0]!.id
      await client.query(`select api.survey_request_submit($1::uuid, 'Submit SZX')`, [outOfRegionReqId])
      await client.query('commit')
    } finally {
      client.release()
    }

    // 1. /triage queue shows direct regional and subordinate station requests, excludes out-of-region
    let queueRes = await router.fetch(new URL(routes.triage.queue.href(), 'http://localhost'), {
      headers: { cookie: coordEastArea.cookie },
    })
    assert.equal(queueRes.status, 200)
    let queueHtml = await queueRes.text()
    assert.ok(queueHtml.includes(directRoReqId), 'regional coordinator sees direct regional request in /triage')
    assert.ok(queueHtml.includes(subStationReqId), 'regional coordinator sees subordinate NGB request in /triage')
    assert.ok(!queueHtml.includes(outOfRegionReqId), 'regional coordinator must not see out-of-region SZX request in /triage')

    // 2. /triage/:id accessible for both direct regional and subordinate station, 404 for out-of-region
    let directDetailRes = await router.fetch(
      new URL(routes.triage.detail.href({ id: directRoReqId }), 'http://localhost'),
      { headers: { cookie: coordEastArea.cookie } },
    )
    assert.equal(directDetailRes.status, 200)

    let subDetailRes = await router.fetch(
      new URL(routes.triage.detail.href({ id: subStationReqId }), 'http://localhost'),
      { headers: { cookie: coordEastArea.cookie } },
    )
    assert.equal(subDetailRes.status, 200)

    let outDetailRes = await router.fetch(
      new URL(routes.triage.detail.href({ id: outOfRegionReqId }), 'http://localhost'),
      { headers: { cookie: coordEastArea.cookie } },
    )
    assert.equal(outDetailRes.status, 404)

    // 3. Regional coordinator can operate on both direct regional and subordinate station requests
    let acceptDirectForm = new FormData()
    acceptDirectForm.set('_csrf', coordEastArea.csrf)
    acceptDirectForm.set('reason', 'Accepted direct regional DOC audit')
    let acceptDirectRes = await router.fetch(
      new URL(routes.triage.accept.href({ id: directRoReqId }), 'http://localhost'),
      { method: 'POST', headers: { cookie: coordEastArea.cookie }, body: acceptDirectForm },
    )
    assert.equal(acceptDirectRes.status, 302)

    let acceptSubForm = new FormData()
    acceptSubForm.set('_csrf', coordEastArea.csrf)
    acceptSubForm.set('reason', 'Accepted subordinate Ningbo request')
    let acceptSubRes = await router.fetch(
      new URL(routes.triage.accept.href({ id: subStationReqId }), 'http://localhost'),
      { method: 'POST', headers: { cookie: coordEastArea.cookie }, body: acceptSubForm },
    )
    assert.equal(acceptSubRes.status, 302)

    let acceptOutForm = new FormData()
    acceptOutForm.set('_csrf', coordEastArea.csrf)
    acceptOutForm.set('reason', 'Unauthorized out-of-region triage')
    let acceptOutRes = await router.fetch(
      new URL(routes.triage.accept.href({ id: outOfRegionReqId }), 'http://localhost'),
      { method: 'POST', headers: { cookie: coordEastArea.cookie }, body: acceptOutForm },
    )
    assert.equal(acceptOutRes.status, 403)
  })
})

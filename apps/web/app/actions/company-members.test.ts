import * as assert from 'remix/assert'
import { after, before, describe, it } from 'remix/test'
import { randomUUID } from 'node:crypto'
import { Pool } from 'pg'
import { ensureTestJwtKey, getTestDbUrl } from '@mms/test-utils'

import { router } from '../router.ts'
import { makeSignedSessionCookie } from './test-helpers.ts'
import { routes } from '../routes.ts'
import { sessionStorage } from '../auth/session-cookie.ts'
import { sessionCreate } from '../auth/service.ts'

const dbUrl = getTestDbUrl()

describe('Company External Users, Single org_admin & Contact Directory (ADR-0036)', () => {
  let pool: Pool

  const coordId = 'c6500000-0000-0000-0000-000000000001'
  const viewerId = 'c6500000-0000-0000-0000-000000000002'
  const adminExtId = 'c6500000-0000-0000-0000-000000000003'
  const requesterExtId = 'c6500000-0000-0000-0000-000000000004'
  const orgId = 'c6510000-0000-0000-0000-000000000001'

  let shaUnitId: string
  let coordSession: { cookie: string; csrf: string }
  let viewerSession: { cookie: string; csrf: string }
  let adminExtSession: { cookie: string; csrf: string }
  let staleAdminSession: { cookie: string; csrf: string }
  let requesterExtSession: { cookie: string; csrf: string }

  const testEmails = [
    'c65.coord@mms.example.com',
    'c65.viewer@mms.example.com',
    'c65.admin@pacific.example.com',
    'c65.req@pacific.example.com',
    'c65.agent@pacific.example.com',
    'c65.supt@pacific.example.com',
  ]

  before(async () => {
    ensureTestJwtKey(import.meta.url)
    pool = new Pool({ connectionString: dbUrl })

    let unitRes = await pool.query<{ id: string }>(
      `select id from core.org_unit where code = 'SHA'`,
    )
    shaUnitId = unitRes.rows[0]!.id

    let existingUsers = await pool.query<{ id: string }>(
      `select id from iam.app_user where email = any($1::text[])`,
      [testEmails],
    )
    let allUserIds = Array.from(
      new Set([coordId, viewerId, adminExtId, requesterExtId, ...existingUsers.rows.map((r) => r.id)]),
    )

    await pool.query(`delete from iam.session where user_id = any($1::uuid[])`, [allUserIds])
    await pool.query(`delete from iam.one_time_token where user_id = any($1::uuid[])`, [allUserIds])
    await pool.query(`delete from iam.org_membership where user_id = any($1::uuid[]) or org_id = $2`, [
      allUserIds,
      orgId,
    ])
    await pool.query(`delete from iam.user_contact where user_id = any($1::uuid[])`, [allUserIds])
    await pool.query(
      `delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`,
      [allUserIds],
    )
    await pool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [allUserIds])
    await pool.query(`delete from party.organization_address where org_id = $1`, [orgId])
    await pool.query(`delete from party.organization where id = $1`, [orgId])
    await pool.query(`delete from iam.app_user where id = any($1::uuid[])`, [allUserIds])

    await pool.query(
      `insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
       values ($1, 'ADR36 Test Shipping Co', 'company', 'active', $2)`,
      [orgId, shaUnitId],
    )
    await pool.query(`
      insert into iam.app_user (id, kind, display_name, email, status, email_verified_at, entra_tenant_id, entra_object_id) values
        ('${coordId}', 'internal', 'C65 Coordinator', 'c65.coord@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${coordId}'),
        ('${viewerId}', 'internal', 'C65 Viewer', 'c65.viewer@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${viewerId}'),
        ('${adminExtId}', 'external', 'C65 Org Admin', 'c65.admin@pacific.example.com', 'active', now(), null, null),
        ('${requesterExtId}', 'external', 'C65 Requester', 'c65.req@pacific.example.com', 'active', now(), null, null);

      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason) values
        ('${coordId}', 'internal', 'senior_admins', 'office_admin', '${shaUnitId}', tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'c65 fixture'),
        ('${viewerId}', 'internal', 'interns', 'office_admin', '${shaUnitId}', tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'c65 fixture');

      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason) values
        ('${coordId}', 'internal', 'int_coordinator', 'unit', '${shaUnitId}', 'manual', '00000000-0000-0000-0000-000000000001', 'c65 fixture'),
        ('${viewerId}', 'internal', 'int_viewer', 'unit', '${shaUnitId}', 'manual', '00000000-0000-0000-0000-000000000001', 'c65 fixture');
    `)

    async function createUserSession(
      userId: string,
      kind: 'internal' | 'external',
      role: string,
      email: string,
      stepUpMinutesAgo = 0,
    ) {
      let authMethod = kind === 'external' ? 'pwd' : 'entra'
      let created = await sessionCreate(userId, authMethod, role, '127.0.0.1', 'test-agent')
      let sid = created.session_id
      let session = await sessionStorage.read(sid)
      let csrf = randomUUID()
      let stepUpIso = new Date(Date.now() - stepUpMinutesAgo * 60_000).toISOString()
      session.set('_csrf', csrf)
      session.set('auth', {
        userId,
        kind,
        email,
        activeRole: role,
        authMethod,
        mfaVerifiedAt: kind === 'internal' ? undefined : stepUpIso,
        authTime: stepUpIso,
        stepUpAt: stepUpIso,
        assignableRoles: [role],
      })
      await sessionStorage.save(session)
      return { cookie: await makeSignedSessionCookie(sid), csrf }
    }

    coordSession = await createUserSession(coordId, 'internal', 'int_coordinator', 'c65.coord@mms.example.com')
    viewerSession = await createUserSession(viewerId, 'internal', 'int_viewer', 'c65.viewer@mms.example.com')
    adminExtSession = await createUserSession(adminExtId, 'external', 'ext_user', 'c65.admin@pacific.example.com')
    staleAdminSession = await createUserSession(adminExtId, 'external', 'ext_user', 'c65.admin@pacific.example.com', 15)
    requesterExtSession = await createUserSession(requesterExtId, 'external', 'ext_user', 'c65.req@pacific.example.com')
  })

  after(async () => {
    if (pool) {
      let existingUsers = await pool.query<{ id: string }>(
        `select id from iam.app_user where email = any($1::text[])`,
        [testEmails],
      )
      let allUserIds = Array.from(
        new Set([coordId, viewerId, adminExtId, requesterExtId, ...existingUsers.rows.map((r) => r.id)]),
      )
      await pool.query(`delete from iam.session where user_id = any($1::uuid[])`, [allUserIds]).catch(() => {})
      await pool.query(`delete from iam.one_time_token where user_id = any($1::uuid[])`, [allUserIds]).catch(() => {})
      await pool.query(`delete from iam.org_membership where user_id = any($1::uuid[]) or org_id = $2`, [
        allUserIds,
        orgId,
      ]).catch(() => {})
      await pool.query(`delete from iam.user_contact where user_id = any($1::uuid[])`, [allUserIds]).catch(() => {})
      await pool.query(
        `delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`,
        [allUserIds],
      ).catch(() => {})
      await pool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [allUserIds]).catch(() => {})
      await pool.query(`delete from party.organization_address where org_id = $1`, [orgId]).catch(() => {})
      await pool.query(`delete from party.organization where id = $1`, [orgId]).catch(() => {})
      await pool.query(`delete from iam.app_user where id = any($1::uuid[])`, [allUserIds]).catch(() => {})
      await pool.end().catch(() => {})
    }
  })

  function postForm(path: string, session: { cookie: string; csrf: string }, params: Record<string, string>) {
    return router.fetch(new URL(path, 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: session.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({ _csrf: session.csrf, ...params }),
    })
  }

  it('coordinator onboards company profile, address, org_admin, and requester; rejects second org_admin', async () => {
    let viewerGet = await router.fetch(
      new URL(routes.admin.organizations.detail.href({ id: orgId }), 'http://localhost'),
      { headers: { cookie: viewerSession.cookie } },
    )
    assert.equal(viewerGet.status, 403)

    let detailRes = await router.fetch(
      new URL(routes.admin.organizations.detail.href({ id: orgId }), 'http://localhost'),
      { headers: { cookie: coordSession.cookie } },
    )
    assert.equal(detailRes.status, 200)
    let detailHtml = await detailRes.text()
    assert.ok(detailHtml.includes('ADR36 Test Shipping Co'))
    assert.ok(detailHtml.includes('Unassigned'))

    let profileRes = await postForm(routes.admin.organizations.update.href({ id: orgId }), coordSession, {
      name: 'ADR36 Test Shipping Co',
      imo_company_number: '1234567',
      primary_email: 'ops@adr36.example.com',
      primary_phone: '+862155551000',
      emergency_phone_24h: '+8613800001000',
      reason: 'Initial onboarding',
    })
    assert.equal(profileRes.status, 302)

    let addrRes = await postForm(routes.admin.organizations.addressUpsert.href({ id: orgId }), coordSession, {
      address_type: 'operations',
      address_line_1: '100 Marine Tower',
      city: 'Shanghai',
      country_code: 'CN',
      is_primary: 'true',
      reason: 'Add operations address',
    })
    assert.equal(addrRes.status, 302)

    let inviteAdminRes = await postForm(
      routes.admin.organizations.memberInvite.href({ id: orgId }),
      coordSession,
      {
        email: 'c65.admin@pacific.example.com',
        display_name: 'C65 Org Admin',
        member_role: 'org_admin',
        maritime_designation: 'authorized_signatory',
        work_phone: '+862155551001',
        emergency_phone_24h: '+8613800001001',
        is_primary_contact: 'true',
        authorization_ref: 'LOA-C65-1',
        reason: 'Assign initial org_admin',
      },
    )
    assert.equal(inviteAdminRes.status, 302)

    // Attempting a second org_admin returns 409 Conflict
    let secondAdminRes = await postForm(
      routes.admin.organizations.memberInvite.href({ id: orgId }),
      coordSession,
      {
        email: 'c65.req@pacific.example.com',
        display_name: 'C65 Requester',
        member_role: 'org_admin',
        maritime_designation: 'dpa',
        reason: 'Duplicate admin attempt',
      },
    )
    assert.equal(secondAdminRes.status, 409)

    let inviteReqRes = await postForm(
      routes.admin.organizations.memberInvite.href({ id: orgId }),
      coordSession,
      {
        email: 'c65.req@pacific.example.com',
        display_name: 'C65 Requester',
        member_role: 'requester',
        maritime_designation: 'dpa',
        work_phone: '+862155551002',
        emergency_phone_24h: '+8613800001002',
        reason: 'Assign company DPA',
      },
    )
    assert.equal(inviteReqRes.status, 302)

    let updatedDetail = await router.fetch(
      new URL(routes.admin.organizations.detail.href({ id: orgId }), 'http://localhost'),
      { headers: { cookie: coordSession.cookie } },
    )
    let updatedHtml = await updatedDetail.text()
    assert.ok(updatedHtml.includes('1 active org_admin'))
    assert.ok(updatedHtml.includes('C65 Org Admin'))
    assert.ok(updatedHtml.includes('C65 Requester'))
  })

  it('enforces step-up auth and delegated permissions in /company portal and /profile/contact', async () => {
    // Home page exposes My companies & contacts to external users
    let homeRes = await router.fetch(new URL(routes.session.home.href(), 'http://localhost'), {
      headers: { cookie: adminExtSession.cookie },
    })
    assert.equal(homeRes.status, 200)
    assert.ok((await homeRes.text()).includes(routes.company.index.href()))

    // Stale step-up redirects to /step-up on org_admin mutation
    let staleRes = await postForm(routes.company.memberInvite.href(), staleAdminSession, {
      org_id: orgId,
      email: 'c65.agent@pacific.example.com',
      display_name: 'C65 Agent',
      member_role: 'viewer',
      maritime_designation: 'port_agent',
      reason: 'Stale step-up test',
    })
    assert.equal(staleRes.status, 302)
    assert.ok((staleRes.headers.get('location') ?? '').startsWith(routes.mfa.stepUp.href()))

    // Requester cannot invite colleagues via /company
    let reqInviteRes = await postForm(routes.company.memberInvite.href(), requesterExtSession, {
      org_id: orgId,
      email: 'c65.agent@pacific.example.com',
      display_name: 'C65 Agent',
      member_role: 'viewer',
      maritime_designation: 'port_agent',
      reason: 'Unauthorized invite',
    })
    assert.equal(reqInviteRes.status, 403)

    // Fresh org_admin can invite viewer colleague
    let adminInviteRes = await postForm(routes.company.memberInvite.href(), adminExtSession, {
      org_id: orgId,
      email: 'c65.agent@pacific.example.com',
      display_name: 'C65 Agent',
      member_role: 'viewer',
      maritime_designation: 'port_agent',
      work_phone: '+862155551099',
      based_port_code: 'CNSHA',
      reason: 'Add local port agent',
    })
    assert.equal(adminInviteRes.status, 302)

    // org_admin updates personal contact via /profile/contact
    let contactRes = await postForm(routes.session.profileContact.href(), adminExtSession, {
      display_name: 'C65 Org Admin',
      preferred_locale: 'en',
      salutation: 'Capt.',
      mobile_phone: '+8613900001001',
      timezone: 'Asia/Shanghai',
      mailing_city: 'Shanghai',
      mailing_country_code: 'CN',
    })
    assert.equal(contactRes.status, 302)
    assert.equal(contactRes.headers.get('location'), `${routes.session.profile.href()}?success=contact_updated`)

    // org_admin transfers role to C65 Requester
    let transferRes = await postForm(routes.company.transferAdmin.href(), adminExtSession, {
      org_id: orgId,
      new_admin_user_id: requesterExtId,
      keep_previous_as_requester: 'true',
      authorization_ref: 'LOA-C65-2',
      reason: 'Handover to DPA',
    })
    assert.equal(transferRes.status, 302)

    // Verify new org_admin in DB
    let adminRow = await pool.query<{ user_id: string }>(
      `select user_id from iam.org_membership
        where org_id = $1 and member_role = 'org_admin' and revoked_at is null`,
      [orgId],
    )
    assert.equal(adminRow.rows.length, 1)
    assert.equal(adminRow.rows[0]!.user_id, requesterExtId)
  })
})

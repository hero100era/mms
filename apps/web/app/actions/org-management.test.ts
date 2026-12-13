import * as assert from 'remix/assert'
import { after, before, describe, it } from 'remix/test'
import { Pool } from 'pg'
import { ensureTestJwtKey, extractFirstCookie, getTestDbUrl } from '@mms/test-utils'

import { sessionStorage } from '../auth/session-cookie.ts'
import { sessionCreate } from '../auth/service.ts'
import { router } from '../router.ts'
import { makeSignedSessionCookie } from './test-helpers.ts'
import { routes } from '../routes.ts'

const adminUrl = getTestDbUrl()

interface TestSession {
  userId: string
  cookie: string
  csrf: string
}

async function createSession(
  userId: string,
  kind: 'internal' | 'external',
  role: string,
): Promise<TestSession> {
  let created = await sessionCreate(userId, kind === 'internal' ? 'entra' : 'pwd', role, '127.0.0.1', 'test-agent')
  let session = await sessionStorage.read(created.session_id)
  let csrf = 'csrf-' + userId
  session.set('_csrf', csrf)
  session.set('auth', {
    userId,
    kind,
    activeRole: role,
    authMethod: kind === 'internal' ? 'entra' : 'pwd',
    mfaVerifiedAt: kind === 'internal' ? undefined : new Date().toISOString(),
    authTime: new Date().toISOString(),
    assignableRoles: [role],
  })
  await sessionStorage.save(session)
  let cookieVal = await makeSignedSessionCookie(created.session_id)
  return { userId, cookie: extractFirstCookie(cookieVal) || cookieVal, csrf }
}

function postForm(path: string, session: TestSession, fields: Record<string, string>): Request {
  let body = new URLSearchParams()
  body.set('_csrf', session.csrf)
  for (let [k, v] of Object.entries(fields)) {
    body.set(k, v)
  }
  return new Request(`http://localhost:3000${path}`, {
    method: 'POST',
    headers: {
      Cookie: session.cookie,
      'Content-Type': 'application/x-www-form-urlencoded',
    },
    body: body.toString(),
  })
}

describe('Org Units Admin (/admin/org-units), Org Chart (/org-chart) & Transfer-Drift Proposals', () => {
  let adminPool: Pool

  // Disjoint UUID prefix f4000000
  const sysadminId = 'f4000000-0000-0000-0000-000000000001'
  const hrId = 'f4000000-0000-0000-0000-000000000002'
  const mgrId = 'f4000000-0000-0000-0000-000000000003'
  const staffId = 'f4000000-0000-0000-0000-000000000004'
  const extId = 'f4000000-0000-0000-0000-000000000005'
  const testUnitCode = 'TST_OU99'

  let shaUnitId: string
  let eastRoId: string
  let sysadminSession: TestSession
  let hrSession: TestSession
  let staffSession: TestSession
  let extSession: TestSession

  before(async () => {
    ensureTestJwtKey(import.meta.url)
    adminPool = new Pool({ connectionString: adminUrl })

    let unitsRes = await adminPool.query<{ id: string; code: string }>(
      `select id, code from core.org_unit where code in ('SHA', 'CN-EAST-RO')`,
    )
    shaUnitId = unitsRes.rows.find((r) => r.code === 'SHA')!.id
    eastRoId = unitsRes.rows.find((r) => r.code === 'CN-EAST-RO')!.id

    let userIds = [sysadminId, hrId, mgrId, staffId, extId]
    await adminPool.query(`delete from iam.position_proposal where user_id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[]) or set_by = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from core.org_unit where code = $1`, [testUnitCode])
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [userIds])

    await adminPool.query(
      `insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
        ($1, 'internal', 'active', 'OrgTest Sysadmin', 'orgtest-sys@mms.test', 'f4000000-0000-0000-0000-0000000000ff', 'f4000000-0000-0000-0000-000000000101'),
        ($2, 'internal', 'active', 'OrgTest HR', 'orgtest-hr@mms.test', 'f4000000-0000-0000-0000-0000000000ff', 'f4000000-0000-0000-0000-000000000102'),
        ($3, 'internal', 'active', 'OrgTest Manager', 'orgtest-mgr@mms.test', 'f4000000-0000-0000-0000-0000000000ff', 'f4000000-0000-0000-0000-000000000103'),
        ($4, 'internal', 'active', 'OrgTest Surveyor', 'orgtest-surv@mms.test', 'f4000000-0000-0000-0000-0000000000ff', 'f4000000-0000-0000-0000-000000000104'),
        ($5, 'external', 'active', 'OrgTest External', 'orgtest-ext@example.test', null, null)`,
      userIds,
    )

    await adminPool.query(
      `insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, line_manager_id, valid, reason, set_by) values
        ($1, $4, 'senior_hr', 'hr', null, tstzrange(now() - interval '1 day', null), 'test', $2),
        ($2, $4, 'managers', 'management', null, tstzrange(now() - interval '1 day', null), 'test', $1),
        ($3, $4, 'surveyors', 'survey', $2, tstzrange(now() - interval '1 day', null), 'test', $1)`,
      [hrId, mgrId, staffId, shaUnitId],
    )

    await adminPool.query(
      `insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
        ($1, 'int_sysadmin', 'global', null, tstzrange(now() - interval '1 day', null), 'manual', $2, 'test'),
        ($2, 'int_hr', 'global', null, tstzrange(now() - interval '1 day', null), 'manual', $1, 'test'),
        ($3, 'int_viewer', 'unit', $4, tstzrange(now() - interval '1 day', null), 'manual', $1, 'test')`,
      [sysadminId, hrId, staffId, shaUnitId],
    )

    sysadminSession = await createSession(sysadminId, 'internal', 'int_sysadmin')
    hrSession = await createSession(hrId, 'internal', 'int_hr')
    staffSession = await createSession(staffId, 'internal', 'int_viewer')
    extSession = await createSession(extId, 'external', 'ext_user')
  })

  after(async () => {
    let userIds = [sysadminId, hrId, mgrId, staffId, extId]
    await adminPool.query(`delete from iam.position_proposal where user_id = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[]) or set_by = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from core.org_unit where code = $1`, [testUnitCode]).catch(() => {})
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.end().catch(() => {})
  })

  it('GET /org-chart denies external users and renders reporting chain for internal staff', async () => {
    let extRes = await router.fetch(
      new Request(`http://localhost:3000${routes.orgChart.index.href()}`, {
        headers: { Cookie: extSession.cookie },
      }),
    )
    assert.equal(extRes.status, 403)

    let staffRes = await router.fetch(
      new Request(`http://localhost:3000${routes.orgChart.index.href()}?user_id=${staffId}`, {
        headers: { Cookie: staffSession.cookie },
      }),
    )
    assert.equal(staffRes.status, 200)
    let html = await staffRes.text()
    assert.ok(html.includes('OrgTest Surveyor'))
    assert.ok(html.includes('OrgTest Manager'))
    assert.ok(html.includes('Reporting Focus'))
    assert.ok(!/\sstyle\s*=/i.test(html), 'Rendered /org-chart HTML must not contain inline style attributes')

    // Visual tree mode renders interactive 3-level explorer
    let treeRes = await router.fetch(
      new Request(`http://localhost:3000${routes.orgChart.index.href()}?user_id=${mgrId}&view=tree`, {
        headers: { Cookie: staffSession.cookie },
      }),
    )
    assert.equal(treeRes.status, 200)
    let treeHtml = await treeRes.text()
    assert.ok(treeHtml.includes('Interactive Reporting Tree'))
    assert.ok(treeHtml.includes('OrgTest Manager'))

    // Lazy JSON node endpoint enforces RBAC and returns structured focus payload
    let extNodeRes = await router.fetch(
      new Request(`http://localhost:3000${routes.orgChart.node.href({ userId: mgrId })}`, {
        headers: { Cookie: extSession.cookie },
      }),
    )
    assert.equal(extNodeRes.status, 403)

    let nodeRes = await router.fetch(
      new Request(`http://localhost:3000${routes.orgChart.node.href({ userId: mgrId })}`, {
        headers: { Cookie: staffSession.cookie },
      }),
    )
    assert.equal(nodeRes.status, 200)
    let nodeJson = (await nodeRes.json()) as { person?: { display_name?: string }; direct_reports?: { total_count?: number } }
    assert.equal(nodeJson.person?.display_name, 'OrgTest Manager')
    assert.ok((nodeJson.direct_reports?.total_count ?? 0) >= 1)
  })

  it('/admin/org-units enforces RBAC and lets sysadmin create, rename, and close a station', async () => {
    let viewerRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.orgUnits.index.href()}`, {
        headers: { Cookie: staffSession.cookie },
      }),
    )
    assert.equal(viewerRes.status, 403)

    let listRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.orgUnits.index.href()}`, {
        headers: { Cookie: sysadminSession.cookie },
      }),
    )
    assert.equal(listRes.status, 200)
    let listHtml = await listRes.text()
    assert.ok(listHtml.includes('Organization Units'))

    let createRes = await router.fetch(
      postForm(routes.admin.orgUnits.create.href(), sysadminSession, {
        code: testUnitCode,
        name: 'Test Coastal Station',
        unit_type: 'station',
        parent_id: eastRoId,
        region_code: 'CN-EAST',
        function_code: '',
        reason: 'Open test coastal station',
      }),
    )
    assert.equal(createRes.status, 302)

    let created = await adminPool.query<{ id: string; name: string; active: boolean }>(
      `select id, name, active from core.org_unit where code = $1`,
      [testUnitCode],
    )
    assert.equal(created.rows.length, 1)
    assert.equal(created.rows[0]!.active, true)
    let unitId = created.rows[0]!.id

    let updRes = await router.fetch(
      postForm(routes.admin.orgUnits.update.href(), sysadminSession, {
        id: unitId,
        name: 'Test Coastal Station Updated',
        parent_id: eastRoId,
        region_code: 'CN-EAST',
        function_code: '',
        reason: 'Rename coastal station',
      }),
    )
    assert.equal(updRes.status, 302)

    let closeRes = await router.fetch(
      postForm(routes.admin.orgUnits.close.href(), sysadminSession, {
        id: unitId,
        reason: 'Closing temporary test station',
      }),
    )
    assert.equal(closeRes.status, 302)

    let closed = await adminPool.query<{ active: boolean; name: string }>(
      `select active, name from core.org_unit where id = $1`,
      [unitId],
    )
    assert.equal(closed.rows[0]!.name, 'Test Coastal Station Updated')
    assert.equal(closed.rows[0]!.active, false)
  })

  it('/admin/proposals renders transfer_drift proposal and confirms line_manager_id into iam.staff_position', async () => {
    let propInsert = await adminPool.query<{ id: string }>(
      `insert into iam.position_proposal (
         user_id, job_title_code, unit_id, line_manager_id,
         entra_job_title, entra_office, entra_manager_oid, proposal_kind, source, proposed_by
       ) values (
         $1, 'senior_surveyors', $2, $3,
         'senior_surveyors', 'SHA', 'f4000000-0000-0000-0000-000000000103', 'transfer_drift', 'entra', $4
       ) returning id`,
      [staffId, shaUnitId, mgrId, sysadminId],
    )
    let proposalId = propInsert.rows[0]!.id

    let pageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.proposals.index.href()}`, {
        headers: { Cookie: hrSession.cookie },
      }),
    )
    assert.equal(pageRes.status, 200)
    let html = await pageRes.text()
    assert.ok(html.includes('transfer drift'))
    assert.ok(html.includes('OrgTest Manager'))

    let confirmRes = await router.fetch(
      postForm(routes.admin.proposals.confirm.href(), hrSession, {
        id: proposalId,
        job_title_code: 'senior_surveyors',
        unit_id: shaUnitId,
        line_manager_id: mgrId,
        reason: 'Confirmed promotion and reporting line',
      }),
    )
    assert.equal(confirmRes.status, 302)

    let posRes = await adminPool.query<{ job_title_code: string; line_manager_id: string | null }>(
      `select job_title_code, line_manager_id from iam.staff_position where user_id = $1 and upper_inf(valid)`,
      [staffId],
    )
    assert.equal(posRes.rows[0]!.job_title_code, 'senior_surveyors')
    assert.equal(posRes.rows[0]!.line_manager_id, mgrId)
  })
})

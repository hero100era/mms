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

describe('Company Registration (/admin/organizations/new, /admin/organizations/create)', () => {
  let pool: Pool

  const extUserId = 'c5400000-0000-0000-0000-000000000001'
  const viewerUserId = 'c5400000-0000-0000-0000-000000000002'
  const shaCoordId = 'c5400000-0000-0000-0000-000000000003'
  const sysadminId = 'c5400000-0000-0000-0000-000000000004'

  let shaUnitId: string
  let ngbUnitId: string

  let extSession: { cookie: string; csrf: string }
  let viewerSession: { cookie: string; csrf: string }
  let coordSession: { cookie: string; csrf: string }
  let sysadminSession: { cookie: string; csrf: string }

  const createdOrgNames = [
    'OrgTest Pacific Maritime Ltd',
    'OrgTest Classification Liaison',
    'OrgTest API Created Shipping',
  ]

  before(async () => {
    ensureTestJwtKey(import.meta.url)
    pool = new Pool({ connectionString: dbUrl })

    let unitRes = await pool.query<{ id: string; code: string }>(
      `select id, code from core.org_unit where code in ('SHA', 'NGB')`,
    )
    for (let row of unitRes.rows) {
      if (row.code === 'SHA') shaUnitId = row.id
      if (row.code === 'NGB') ngbUnitId = row.id
    }
    assert.ok(shaUnitId && ngbUnitId, 'Expected SHA and NGB org units')

    let testUserIds = [extUserId, viewerUserId, shaCoordId, sysadminId]
    await pool.query(`delete from iam.session where user_id = any($1::uuid[])`, [testUserIds])
    await pool.query(
      `delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`,
      [testUserIds],
    )
    await pool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [testUserIds])
    await pool.query(`delete from iam.app_user where id = any($1::uuid[])`, [testUserIds])
    await pool.query(`delete from party.organization where name = any($1::text[])`, [createdOrgNames])

    await pool.query(`
      insert into iam.app_user (id, kind, display_name, email, status, email_verified_at, entra_tenant_id, entra_object_id) values
        ('${extUserId}', 'external', 'OrgTest Ext', 'orgtest.ext@example.com', 'active', now(), null, null),
        ('${viewerUserId}', 'internal', 'OrgTest Viewer', 'orgtest.viewer@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${viewerUserId}'),
        ('${shaCoordId}', 'internal', 'OrgTest Coordinator', 'orgtest.coord@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${shaCoordId}'),
        ('${sysadminId}', 'internal', 'OrgTest Sysadmin', 'orgtest.sysadmin@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${sysadminId}');

      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${viewerUserId}', 'internal', 'interns', 'office_admin', '${shaUnitId}', tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'orgtest fixture';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason) values
        ('${viewerUserId}', 'internal', 'int_viewer', 'unit', '${shaUnitId}', 'manual', '00000000-0000-0000-0000-000000000001', 'orgtest fixture');

      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${shaCoordId}', 'internal', 'senior_admins', 'office_admin', '${shaUnitId}', tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'orgtest fixture';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason) values
        ('${shaCoordId}', 'internal', 'int_coordinator', 'unit', '${shaUnitId}', 'manual', '00000000-0000-0000-0000-000000000001', 'orgtest fixture');

      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${sysadminId}', 'internal', 'senior_admins', 'office_admin', '${shaUnitId}', tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'orgtest fixture';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason) values
        ('${sysadminId}', 'internal', 'int_sysadmin', 'global', 'manual', '00000000-0000-0000-0000-000000000001', 'orgtest fixture');
    `)

    async function createUserSession(userId: string, kind: 'internal' | 'external', role: string, email: string) {
      let authMethod = kind === 'external' ? 'pwd' : 'entra'
      let created = await sessionCreate(userId, authMethod, role, '127.0.0.1', 'test-agent')
      let sid = created.session_id
      let session = await sessionStorage.read(sid)
      let csrf = randomUUID()
      session.set('_csrf', csrf)
      session.set('auth', {
        userId,
        kind,
        email,
        activeRole: role,
        authMethod,
        mfaVerifiedAt: kind === 'internal' ? undefined : new Date().toISOString(),
        authTime: new Date().toISOString(),
        stepUpAt: new Date().toISOString(),
        assignableRoles: [role],
      })
      await sessionStorage.save(session)
      let cookie = await makeSignedSessionCookie(sid)
      return { cookie, csrf }
    }

    extSession = await createUserSession(extUserId, 'external', 'ext_user', 'orgtest.ext@example.com')
    viewerSession = await createUserSession(viewerUserId, 'internal', 'int_viewer', 'orgtest.viewer@mms.example.com')
    coordSession = await createUserSession(shaCoordId, 'internal', 'int_coordinator', 'orgtest.coord@mms.example.com')
    sysadminSession = await createUserSession(sysadminId, 'internal', 'int_sysadmin', 'orgtest.sysadmin@mms.example.com')
  })

  after(async () => {
    if (pool) {
      let testUserIds = [extUserId, viewerUserId, shaCoordId, sysadminId]
      await pool.query(`delete from party.organization where name = any($1::text[])`, [createdOrgNames]).catch(() => {})
      await pool.query(`delete from iam.session where user_id = any($1::uuid[])`, [testUserIds]).catch(() => {})
      await pool.query(
        `delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`,
        [testUserIds],
      ).catch(() => {})
      await pool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [testUserIds]).catch(() => {})
      await pool.query(`delete from iam.app_user where id = any($1::uuid[])`, [testUserIds]).catch(() => {})
      await pool.end().catch(() => {})
    }
  })

  it('redirects unauthenticated requests and denies unauthorized roles', async () => {
    let unauthRes = await router.fetch(new URL(routes.admin.organizations.new.href(), 'http://localhost'), {
      headers: { Accept: 'text/html' },
    })
    assert.equal(unauthRes.status, 302)
    assert.equal(unauthRes.headers.get('location'), '/login?returnTo=%2Fadmin%2Forganizations%2Fnew')

    for (let session of [extSession, viewerSession]) {
      let getRes = await router.fetch(new URL(routes.admin.organizations.new.href(), 'http://localhost'), {
        headers: { cookie: session.cookie },
      })
      assert.equal(getRes.status, 403)

      let postRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
        method: 'POST',
        headers: {
          cookie: session.cookie,
          'Sec-Fetch-Site': 'same-origin',
          Origin: 'http://localhost',
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: session.csrf,
          name: 'OrgTest Denied',
          org_type: 'company',
          responsible_office_unit_id: shaUnitId,
        }),
      })
      assert.equal(postRes.status, 403)

      let homeRes = await router.fetch(new URL(routes.session.home.href(), 'http://localhost'), {
        headers: { cookie: session.cookie },
      })
      let homeHtml = await homeRes.text()
      assert.ok(!homeHtml.includes(routes.admin.organizations.new.href()), 'Unauthorized role should not see Register company link on Home')
    }
  })

  it('renders /admin/organizations/new cleanly and links from / and /admin/organizations', async () => {
    let homeRes = await router.fetch(new URL(routes.session.home.href(), 'http://localhost'), {
      headers: { cookie: coordSession.cookie },
    })
    assert.equal(homeRes.status, 200)
    let homeHtml = await homeRes.text()
    assert.ok(homeHtml.includes(routes.admin.organizations.new.href()), 'Coordinator sees Register company link on Home')

    let listRes = await router.fetch(new URL(routes.admin.organizations.index.href(), 'http://localhost'), {
      headers: { cookie: coordSession.cookie },
    })
    assert.equal(listRes.status, 200)
    let listHtml = await listRes.text()
    assert.ok(listHtml.includes(routes.admin.organizations.new.href()), 'Companies page includes Register Company CTA')
    assert.ok(listHtml.includes('+ Register Company'))

    let newRes = await router.fetch(new URL(routes.admin.organizations.new.href(), 'http://localhost'), {
      headers: { cookie: coordSession.cookie },
    })
    assert.equal(newRes.status, 200)
    let html = await newRes.text()
    assert.ok(html.includes('Register New Company'))
    assert.ok(html.includes(`action="${routes.admin.organizations.create.href()}"`))
    assert.ok(html.includes('name="name"'))
    assert.ok(html.includes('name="org_type"'))
    assert.ok(html.includes('name="responsible_office_unit_id"'))
    assert.ok(html.includes('SHA — Shanghai Station'))
    assert.ok(!/\sstyle\s*=/i.test(html), 'Rendered HTML must not contain inline style attributes')
  })

  it('validates input, enforces office scope, registers company, and rejects duplicates', async () => {
    // 1. Blank company name returns 422 and preserves entered values
    let invalidRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: coordSession.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: coordSession.csrf,
        name: '   ',
        org_type: 'other',
        responsible_office_unit_id: shaUnitId,
        reason: 'Preserved note',
      }),
    })
    assert.equal(invalidRes.status, 422)
    let invalidHtml = await invalidRes.text()
    assert.ok(invalidHtml.includes('Preserved note'), 'Preserves reason after validation failure')
    assert.ok(invalidHtml.includes('value="other" checked'), 'Preserves selected org_type after validation failure')

    // 2. Unit-scoped coordinator cannot register out-of-scope station (NGB)
    let oosRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: coordSession.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: coordSession.csrf,
        name: 'OrgTest Out Of Scope',
        org_type: 'company',
        responsible_office_unit_id: ngbUnitId,
      }),
    })
    assert.equal(oosRes.status, 403)

    // 3. Valid creation redirects to /admin/organizations?notice=company_registered and persists row
    let okRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: coordSession.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: coordSession.csrf,
        name: 'OrgTest Pacific Maritime Ltd',
        org_type: 'company',
        responsible_office_unit_id: shaUnitId,
        reason: 'Initial client onboarding',
      }),
    })
    assert.equal(okRes.status, 302)
    assert.equal(okRes.headers.get('location'), `${routes.admin.organizations.index.href()}?notice=company_registered`)

    let listAfterRes = await router.fetch(
      new URL(`${routes.admin.organizations.index.href()}?notice=company_registered`, 'http://localhost'),
      { headers: { cookie: coordSession.cookie } },
    )
    assert.equal(listAfterRes.status, 200)
    let listAfterHtml = await listAfterRes.text()
    assert.ok(listAfterHtml.includes('Company registered in party directory.'))
    assert.ok(listAfterHtml.includes('OrgTest Pacific Maritime Ltd'))

    let dbOrg = await pool.query<{ id: string; org_type: string; status: string; responsible_office_unit_id: string | null }>(
      `select id, org_type, status, responsible_office_unit_id from party.organization where name = $1`,
      ['OrgTest Pacific Maritime Ltd'],
    )
    assert.equal(dbOrg.rows.length, 1)
    assert.equal(dbOrg.rows[0]!.org_type, 'company')
    assert.equal(dbOrg.rows[0]!.status, 'active')
    assert.equal(dbOrg.rows[0]!.responsible_office_unit_id, shaUnitId)

    // 4. Duplicate active company name returns 409 and preserves input
    let dupRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: coordSession.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: coordSession.csrf,
        name: 'orgtest pacific maritime ltd',
        org_type: 'company',
        responsible_office_unit_id: shaUnitId,
      }),
    })
    assert.equal(dupRes.status, 409)
    let dupHtml = await dupRes.text()
    assert.ok(dupHtml.includes('An active company with this name is already registered.'))
  })

  it('allows sysadmin to register unassigned other organization and supports JSON / Problem Details responses', async () => {
    let sysRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: sysadminSession.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: sysadminSession.csrf,
        name: 'OrgTest Classification Liaison',
        org_type: 'other',
        responsible_office_unit_id: '',
      }),
    })
    assert.equal(sysRes.status, 302)

    let dbRow = await pool.query<{ org_type: string; responsible_office_unit_id: string | null }>(
      `select org_type, responsible_office_unit_id from party.organization where name = $1`,
      ['OrgTest Classification Liaison'],
    )
    assert.equal(dbRow.rows[0]!.org_type, 'other')
    assert.equal(dbRow.rows[0]!.responsible_office_unit_id, null)

    let jsonOkRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: sysadminSession.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        Accept: 'application/json',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: sysadminSession.csrf,
        name: 'OrgTest API Created Shipping',
        org_type: 'company',
        responsible_office_unit_id: shaUnitId,
      }),
    })
    assert.equal(jsonOkRes.status, 201)
    let created = await jsonOkRes.json()
    assert.ok(typeof created.id === 'string' && created.id.length > 0)

    let problemRes = await router.fetch(new URL(routes.admin.organizations.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: sysadminSession.cookie,
        'Sec-Fetch-Site': 'same-origin',
        Origin: 'http://localhost',
        Accept: 'application/problem+json',
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: sysadminSession.csrf,
        name: '',
        org_type: 'company',
      }),
    })
    assert.equal(problemRes.status, 422)
    let problem = await problemRes.json()
    assert.equal(problem.code, 'VALIDATION_FAILED')
  })
})

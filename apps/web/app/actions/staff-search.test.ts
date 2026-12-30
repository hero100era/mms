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

interface TestUserSession {
  userId: string
  cookie: string
}

async function createSession(
  userId: string,
  kind: 'internal' | 'external',
  role: string,
): Promise<TestUserSession> {
  let created = await sessionCreate(
    userId,
    kind === 'internal' ? 'entra' : 'pwd',
    role,
    '127.0.0.1',
    'test-agent',
  )
  let session = await sessionStorage.read(created.session_id)
  session.set('_csrf', 'csrf-' + userId)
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
  return { userId, cookie: extractFirstCookie(cookieVal) || cookieVal }
}

describe('Scalable Staff Search (/staff/search) & StaffPicker SSR integration', () => {
  let pool: Pool
  let hrSession: TestUserSession
  let trnSession: TestUserSession
  let extSession: TestUserSession
  let sampleStaffName = ''
  let sampleStaffId = ''
  let sampleUnitId: string | null = null

  before(async () => {
    ensureTestJwtKey()
    pool = new Pool({ connectionString: adminUrl })

    let hrRow = await pool.query(
      `select u.id from iam.app_user u
         join iam.role_assignment ra on ra.user_id = u.id and ra.db_role = 'int_hr' and ra.revoked_at is null
        where u.kind = 'internal' and u.status = 'active'
        limit 1`,
    )
    let trnRow = await pool.query(
      `select u.id from iam.app_user u
         join iam.role_assignment ra on ra.user_id = u.id and ra.db_role = 'int_training' and ra.revoked_at is null
        where u.kind = 'internal' and u.status = 'active'
        limit 1`,
    )
    let extRow = await pool.query(
      `select u.id from iam.app_user u
        where u.kind = 'external' and u.status = 'active'
        limit 1`,
    )
    let sampleRow = await pool.query(
      `select u.id, u.display_name, p.unit_id
         from iam.app_user u
         left join iam.staff_position p on p.user_id = u.id and p.valid @> now()
        where u.kind = 'internal' and u.status = 'active'
        order by p.unit_id nulls last, u.display_name
        limit 1`,
    )

    assert.ok(hrRow.rows[0]?.id, 'Seeded HR user required')
    assert.ok(trnRow.rows[0]?.id, 'Seeded Training user required')
    assert.ok(extRow.rows[0]?.id, 'Seeded external user required')
    assert.ok(sampleRow.rows[0]?.id, 'Seeded internal staff required')

    sampleStaffId = sampleRow.rows[0].id
    sampleStaffName = sampleRow.rows[0].display_name
    sampleUnitId = sampleRow.rows[0].unit_id ?? null

    hrSession = await createSession(hrRow.rows[0].id, 'internal', 'int_hr')
    trnSession = await createSession(trnRow.rows[0].id, 'internal', 'int_training')
    extSession = await createSession(extRow.rows[0].id, 'external', 'ext_user')
  })

  after(async () => {
    await pool.end()
  })

  it('rejects unauthenticated and external-user access to /staff/search', async () => {
    let unauthRes = await router.fetch(
      new Request(`http://localhost:3000${routes.staff.search.href()}`),
    )
    assert.ok(unauthRes.status === 302 || unauthRes.status === 401)

    let extRes = await router.fetch(
      new Request(`http://localhost:3000${routes.staff.search.href()}`, {
        headers: { Cookie: extSession.cookie, Accept: 'application/json' },
      }),
    )
    assert.equal(extRes.status, 403)
  })

  it('supports paginated server-side search, unit filtering, self-exclusion, and unit list loading', async () => {
    // 1. Substring search + include_units
    let token = sampleStaffName.split(/\s+/)[0] || sampleStaffName
    let searchRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.staff.search.href()}?q=${encodeURIComponent(token)}&include_units=1&limit=20`,
        { headers: { Cookie: trnSession.cookie, Accept: 'application/json' } },
      ),
    )
    assert.equal(searchRes.status, 200)
    assert.equal(searchRes.headers.get('cache-control'), 'no-store')
    let payload = (await searchRes.json()) as {
      items: Array<{ id: string; displayName: string; unitCode?: string | null }>
      hasMore: boolean
      units?: Array<{ id: string; code: string; name: string }>
    }
    assert.ok(payload.items.some((i) => i.id === sampleStaffId), 'Expected sample staff in search results')
    assert.ok(Array.isArray(payload.units) && payload.units.length > 0, 'Expected active org units')

    // 2. Pagination limit=1 sets hasMore=true when >1 staff exist
    let pageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.staff.search.href()}?limit=1`, {
        headers: { Cookie: trnSession.cookie, Accept: 'application/json' },
      }),
    )
    assert.equal(pageRes.status, 200)
    let pagePayload = (await pageRes.json()) as { items: Array<{ id: string }>; hasMore: boolean }
    assert.equal(pagePayload.items.length, 1)
    assert.equal(pagePayload.hasMore, true)

    // 3. Exclude user_id (four-eyes SoD)
    let exclRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.staff.search.href()}?q=${encodeURIComponent(token)}&exclude=${encodeURIComponent(sampleStaffId)}&limit=50`,
        { headers: { Cookie: trnSession.cookie, Accept: 'application/json' } },
      ),
    )
    assert.equal(exclRes.status, 200)
    let exclPayload = (await exclRes.json()) as { items: Array<{ id: string }> }
    assert.ok(!exclPayload.items.some((i) => i.id === sampleStaffId), 'Excluded user must not appear')

    // 4. Filter by unit_id
    if (sampleUnitId) {
      let unitRes = await router.fetch(
        new Request(
          `http://localhost:3000${routes.staff.search.href()}?unit_id=${encodeURIComponent(sampleUnitId)}&limit=50`,
          { headers: { Cookie: trnSession.cookie, Accept: 'application/json' } },
        ),
      )
      assert.equal(unitRes.status, 200)
      let unitPayload = (await unitRes.json()) as { items: Array<{ id: string }> }
      assert.ok(unitPayload.items.some((i) => i.id === sampleStaffId), 'Expected staff in their unit')
    }

    // 5. HR include_inactive=1 works cleanly
    let hrRes = await router.fetch(
      new Request(`http://localhost:3000${routes.staff.search.href()}?include_inactive=1&limit=10`, {
        headers: { Cookie: hrSession.cookie, Accept: 'application/json' },
      }),
    )
    assert.equal(hrRes.status, 200)
    let hrPayload = (await hrRes.json()) as { items: Array<{ id: string }> }
    assert.ok(hrPayload.items.length > 0)
  })

  it('renders StaffPicker comboboxes (not unbounded <select> dropdowns) on /training/plans/new and /admin/positions', async () => {
    let planRes = await router.fetch(
      new Request(`http://localhost:3000${routes.training.planNew.href()}`, {
        headers: { Cookie: trnSession.cookie },
      }),
    )
    assert.equal(planRes.status, 200)
    let planHtml = await planRes.text()
    assert.ok(!/<select\b[^>]*\bname="user_id"/.test(planHtml), 'plan-new user_id must not be a native <select>')
    assert.ok(!/<select\b[^>]*\bname="assigned_tutor_id"/.test(planHtml), 'plan-new assigned_tutor_id must not be a native <select>')
    assert.ok(planHtml.includes('name="user_id"'), 'hidden user_id input must be present')
    assert.ok(planHtml.includes('role="combobox"'), 'StaffPicker combobox must render')

    let posRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.positions.href()}`, {
        headers: { Cookie: hrSession.cookie },
      }),
    )
    assert.equal(posRes.status, 200)
    let posHtml = await posRes.text()
    assert.ok(!/<select\b[^>]*\bname="user_id"/.test(posHtml), 'positions user_id must not be a native <select>')
    assert.ok(!/<select\b[^>]*\bname="line_manager_id"/.test(posHtml), 'positions line_manager_id must not be a native <select>')
    assert.ok(posHtml.includes('role="combobox"'), 'StaffPicker combobox must render on /admin/positions')
  })
})

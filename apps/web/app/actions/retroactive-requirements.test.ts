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
  csrf: string
}

async function createSession(
  userId: string,
  kind: 'internal' | 'external',
  role: string,
): Promise<TestUserSession> {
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

function postJsonForm(
  path: string,
  session: TestUserSession,
  fields: Record<string, string>,
): Request {
  let body = new URLSearchParams()
  body.set('_csrf', session.csrf)
  for (let [k, v] of Object.entries(fields)) {
    body.append(k, v)
  }
  return new Request(`http://localhost:3000${path}`, {
    method: 'POST',
    headers: {
      cookie: session.cookie,
      'content-type': 'application/x-www-form-urlencoded',
      accept: 'application/json',
    },
    body: body.toString(),
  })
}

describe('ADR-0043 Retroactive Requirements Management (/admin/retroactive-requirements & /ships/:id)', () => {
  let pool: Pool
  let complianceSession: TestUserSession
  let managerSession: TestUserSession
  let surveyorSession: TestUserSession
  let testShipId: string
  let createdReqId: string | null = null

  before(async () => {
    await ensureTestJwtKey()
    pool = new Pool({ connectionString: adminUrl })

    let users = await pool.query<{ id: string; email: string }>(
      `select id, email from iam.app_user
        where email in ('compliance.ho@test.mms.local', 'manager.shanghai@test.mms.local', 'surveyor.shanghai@test.mms.local')`,
    )
    let byEmail = new Map(users.rows.map((r) => [r.email, r.id]))
    complianceSession = await createSession(byEmail.get('compliance.ho@test.mms.local')!, 'internal', 'int_compliance')
    managerSession = await createSession(byEmail.get('manager.shanghai@test.mms.local')!, 'internal', 'int_manager')
    surveyorSession = await createSession(byEmail.get('surveyor.shanghai@test.mms.local')!, 'internal', 'int_surveyor')

    let shipRes = await pool.query<{ id: string }>(
      `select id from fleet.ship where is_active is true order by name asc limit 1`,
    )
    testShipId = shipRes.rows[0]!.id
  })

  after(async () => {
    if (createdReqId) {
      await pool.query(
        `delete from fleet.finding_comment
          where id in (select finding_comment_id from fleet.ship_retroactive_requirement where retroactive_requirement_id = $1)`,
        [createdReqId],
      )
      await pool.query(
        `delete from fleet.ship_retroactive_requirement where retroactive_requirement_id = $1`,
        [createdReqId],
      )
      await pool.query(`delete from core.retroactive_requirement where id = $1`, [createdReqId])
    }
    await pool.end()
  })

  it('enforces RBAC: int_surveyor is forbidden, int_compliance gets 200 with strict CSP HTML', async () => {
    let denied = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.retroactiveRequirements.index.href()}`, {
        headers: { cookie: surveyorSession.cookie },
      }),
    )
    assert.equal(denied.status, 403)

    let ok = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.retroactiveRequirements.index.href()}`, {
        headers: { cookie: complianceSession.cookie },
      }),
    )
    assert.equal(ok.status, 200)
    let html = await ok.text()
    assert.ok(html.includes('Retroactive Requirements Catalog'))
    assert.equal(/\sstyle=/i.test(html), false, 'Strict CSP: must contain no inline style attributes')
  })

  it('authors draft, enforces four-eyes publish, rolls out to fleet, and updates ship RR status', async () => {
    let code = `IMO-TEST-${Date.now().toString().slice(-6)}`

    // 1. Compliance saves draft
    let saveRes = await router.fetch(
      postJsonForm(routes.admin.retroactiveRequirements.save.href(), complianceSession, {
        code,
        title: 'Web Test Retroactive Requirement',
        description: 'Verify compliance with retroactive test circular.',
        verification_guidance: 'Inspect certificate and equipment onboard.',
        source_authority: 'imo',
        requirement_category: 'statutory',
        convention_code: 'SOLAS',
        regulatory_reference: 'SOLAS II-2/10, Res. MSC.532(107)',
        effective_date: '2026-01-01',
        due_rule_type: 'fixed_date',
        fixed_due_date: '2027-06-30',
        certificate_codes: 'SE',
        conditions_text: '',
      }),
    )
    assert.equal(saveRes.status, 200)
    let saved = (await saveRes.json()) as { id: string }
    assert.ok(saved.id)
    createdReqId = saved.id

    // 2. Creator cannot self-publish (four-eyes)
    let selfPub = await router.fetch(
      postJsonForm(routes.admin.retroactiveRequirements.publish.href(), complianceSession, {
        req_id: saved.id,
        reason: 'Self publish attempt',
      }),
    )
    assert.equal(selfPub.status, 403)

    // 3. Independent manager publishes
    let pubRes = await router.fetch(
      postJsonForm(routes.admin.retroactiveRequirements.publish.href(), managerSession, {
        req_id: saved.id,
        reason: 'Approved by independent HO manager',
      }),
    )
    assert.equal(pubRes.status, 200)

    // 4. Manager rolls out to matching fleet
    let rollRes = await router.fetch(
      postJsonForm(routes.admin.retroactiveRequirements.rollout.href(), managerSession, {
        req_id: saved.id,
      }),
    )
    assert.equal(rollRes.status, 200)
    let rollBody = (await rollRes.json()) as { data: { created: number } }
    assert.ok(rollBody.data.created >= 1)

    // 5. Ship detail page displays the rolled-out retroactive requirement
    let shipPage = await router.fetch(
      new Request(`http://localhost:3000${routes.ships.detail.href({ id: testShipId })}`, {
        headers: { cookie: managerSession.cookie },
      }),
    )
    assert.equal(shipPage.status, 200)
    let shipHtml = await shipPage.text()
    assert.ok(shipHtml.includes(code))
    assert.equal(/\sstyle=/i.test(shipHtml), false)

    // 6. Mark ship RR as not_applicable_verified
    let srrRow = await pool.query<{ id: string }>(
      `select id from fleet.ship_retroactive_requirement
        where ship_id = $1 and retroactive_requirement_id = $2`,
      [testShipId, saved.id],
    )
    assert.equal(srrRow.rows.length, 1)

    let statusRes = await router.fetch(
      postJsonForm(
        routes.ships.setRetroactiveRequirementStatus.href({ id: testShipId }),
        managerSession,
        {
          ship_req_id: srrRow.rows[0]!.id,
          status: 'not_applicable_verified',
          reason: 'Verified onboard vessel does not carry regulated media',
        },
      ),
    )
    assert.equal(statusRes.status, 200)
  })
})

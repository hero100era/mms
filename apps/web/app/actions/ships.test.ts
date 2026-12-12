import * as assert from 'remix/assert'
import { after, before, describe, it } from 'remix/test'
import { Pool } from 'pg'
import { ensureTestJwtKey, extractFirstCookie, getTestDbUrl } from '@mms/test-utils'

import { sessionStorage, sessionCookie } from '../auth/session-cookie.ts'
import { sessionCreate } from '../auth/service.ts'
import { router } from '../router.ts'
import { makeSignedSessionCookie } from './test-helpers.ts'
import { routes } from '../routes.ts'

const adminUrl = getTestDbUrl()


interface TestUserSession {
  userId: string
  cookie: string
}

describe('Fleet Ships List & Particular Details (/ships, /ships/:id)', () => {
  let adminPool: Pool

  // Dedicated UUIDs for ships test suite (e1000000 prefix)
  const orgAId = 'e1000000-0000-0000-0000-000000000001'
  const orgBId = 'e1000000-0000-0000-0000-000000000002'
  const shipAId = 'e1000000-0000-0000-0000-000000000010'
  const shipBId = 'e1000000-0000-0000-0000-000000000020'

  const userAId = 'e1000000-0000-0000-0000-000000000031'
  const surveyorId = 'e1000000-0000-0000-0000-000000000041'
  const fleetMgrId = 'e1000000-0000-0000-0000-000000000042'

  let userA: TestUserSession
  let surveyor: TestUserSession
  let fleetMgr: TestUserSession
  let nodeResId: string

  before(async () => {
    ensureTestJwtKey(import.meta.url)

    adminPool = new Pool({ connectionString: adminUrl })

    let testUserIds = [userAId, surveyorId, fleetMgrId]
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(
      `delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`,
      [testUserIds],
    )
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from iam.org_membership where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from fleet.survey_audit where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.certificate where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.finding_comment where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.ship_breakdown where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(
      `delete from fleet.ship_party where ship_id in (select id from fleet.ship where imo_number in ('9777099', '9777098', '9777097')) or ship_id in ($1, $2)`,
      [shipAId, shipBId],
    )
    await adminPool.query(
      `delete from fleet.ship where id in ($1, $2) or imo_number in ('9777099', '9777098', '9777097')`,
      [shipAId, shipBId],
    )
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from party.organization where id in ($1, $2)`, [orgAId, orgBId])

    await adminPool.query(`
      insert into party.organization (id, name, org_type, status, responsible_office_unit_id) values
        ('${orgAId}', 'ShipTest Maritime Ltd', 'company', 'active', (select id from core.org_unit where code = 'SHA')),
        ('${orgBId}', 'ShipTest Rival Shipping', 'company', 'active', null);

      insert into fleet.ship (
        id, imo_number, name, type_iacs, type_mms, flag_code, gross_tonnage, build_year, status,
        call_sign, port_of_registry, deadweight, length_oa, moulded_breadth, design_draft, classed_by, previous_society
      ) values
        (
          '${shipAId}', '9777001', 'MV ShipTest Alpha', 'BC', 'BC', 'PA', 42500, 2020, 'in_service',
          '3EST1', 'Panama', 75000, 225.50, 32.20, 14.10, 'MMS', 'LR'
        ),
        (
          '${shipBId}', '9777002', 'MV ShipTest Bravo', 'OT', 'OT', 'SG', 61000, 2021, 'laid_up',
          '9VST2', 'Singapore', 105000, 249.00, 44.00, 15.20, 'MMS', null
        );

      update fleet.ship
         set responsible_office_unit_id = (select id from core.org_unit where code = 'SHA')
       where id = '${shipAId}';

      insert into fleet.ship_party (ship_id, org_id, party_role, valid) values
        ('${shipAId}', '${orgAId}', 'registered_owner', tstzrange(now() - interval '1 year', null)),
        ('${shipBId}', '${orgBId}', 'registered_owner', tstzrange(now() - interval '1 year', null));
    `)

    // Breakdown + node + particulars for Ship A
    let bdRes = await adminPool.query<{ id: string }>(
      `insert into fleet.ship_breakdown (ship_id)
       values ($1)
       returning id`,
      [shipAId],
    )
    let nodeRes = await adminPool.query<{ id: string }>(
      `insert into fleet.ship_breakdown_node (ship_breakdown_id, ship_id, code, name, node_kind, depth, sort_order)
       values ($1, $2, 'ME-01', 'Main Propulsion Engine', 'equipment', 0, 1)
       returning id`,
      [bdRes.rows[0]!.id, shipAId],
    )
    nodeResId = nodeRes.rows[0]!.id
    await adminPool.query(
      `insert into fleet.ship_breakdown_node_particular (
        ship_breakdown_node_id, attr_key, attr_title, attr_value, data_type, unit, sort_order
      ) values ($1, 'MCR_KW', 'Maximum Continuous Rating', '14200', 'decimal', 'kW', 1)`,
      [nodeRes.rows[0]!.id],
    )

    // Public and private finding comments (ensure core lookup codes exist)
    await adminPool.query(`
      insert into core.finding_type (code, name) values ('CO', 'Condition of Class') on conflict (code) do nothing;
      insert into core.finding_status (code, name) values ('O', 'Open') on conflict (code) do nothing;
      insert into fleet.finding_comment (
        ship_id, finding_type, is_private, date_issued, place_issued, status, mms_reference, subject, body
      ) values
        ('${shipAId}', 'CO', false, current_date, 'Shanghai', 'O', 'CC-2026-001', 'Public Hold Note', 'Inspect hatch coaming gasket'),
        ('${shipAId}', 'CO', true, current_date, 'Shanghai', 'O', 'INT-2026-002', 'Internal Surveyor Note', 'Confidential internal observation');
    `)

    await adminPool.query(`
      insert into iam.app_user (id, kind, display_name, email, status, email_verified_at, entra_tenant_id, entra_object_id) values
        ('${userAId}', 'external', 'ShipTest External User', 'shiptest.ext@example.com', 'active', now(), null, null),
        ('${surveyorId}', 'internal', 'ShipTest Internal Surveyor', 'shiptest.surv@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${surveyorId}'),
        ('${fleetMgrId}', 'internal', 'ShipTest Global Manager', 'shiptest.mgr@mms.example.com', 'active', now(), '11111111-1111-1111-1111-111111111111', '${fleetMgrId}')
      on conflict (id) do update set status = 'active';

      insert into iam.org_membership (user_id, user_kind, org_id, member_role, granted_by) values
        ('${userAId}', 'external', '${orgAId}', 'requester', '00000000-0000-0000-0000-000000000001')
      on conflict do nothing;

      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${surveyorId}', 'internal', 'senior_surveyors', 'survey', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${fleetMgrId}', 'internal', 'managers', 'management', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${surveyorId}', 'internal', 'int_surveyor', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason) values
        ('${fleetMgrId}', 'internal', 'int_manager', 'global', 'manual', '00000000-0000-0000-0000-000000000001', 'fixture');
    `)

    async function createSession(userId: string, role: string, kind: 'internal' | 'external'): Promise<TestUserSession> {
      let created = await sessionCreate(userId, kind === 'internal' ? 'entra' : 'pwd', role, '127.0.0.1', 'test-agent')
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
      return { userId, cookie: await makeSignedSessionCookie(created.session_id) }
    }

    userA = await createSession(userAId, 'ext_user', 'external')
    surveyor = await createSession(surveyorId, 'int_surveyor', 'internal')
    fleetMgr = await createSession(fleetMgrId, 'int_manager', 'internal')
  })

  after(async () => {
    let testUserIds = [userAId, surveyorId, fleetMgrId]
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(
      `delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`,
      [testUserIds],
    )
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from iam.org_membership where user_id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from fleet.survey_audit where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.certificate where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.finding_comment where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(`delete from fleet.ship_breakdown where ship_id in ($1, $2)`, [shipAId, shipBId])
    await adminPool.query(
      `delete from fleet.ship_party where ship_id in (select id from fleet.ship where imo_number in ('9777099', '9777098', '9777097')) or ship_id in ($1, $2)`,
      [shipAId, shipBId],
    )
    await adminPool.query(
      `delete from fleet.ship where id in ($1, $2) or imo_number in ('9777099', '9777098', '9777097')`,
      [shipAId, shipBId],
    )
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [testUserIds])
    await adminPool.query(`delete from party.organization where id in ($1, $2)`, [orgAId, orgBId])
    await adminPool.end()
  })

  it('redirects unauthenticated browser requests to /login and returns 401 Problem Details for API requests', async () => {
    let htmlRes = await router.fetch(new URL(routes.ships.index.href(), 'http://localhost'), {
      headers: { Accept: 'text/html' },
    })
    assert.equal(htmlRes.status, 302)
    assert.equal(htmlRes.headers.get('location'), '/login?returnTo=%2Fships')

    let probRes = await router.fetch(new URL(routes.ships.detail.href({ id: shipAId }), 'http://localhost'), {
      headers: { Accept: 'application/problem+json' },
    })
    assert.equal(probRes.status, 401)
    assert.match(probRes.headers.get('content-type') ?? '', /application\/problem\+json/)
  })

  it('GET /ships lists only affiliated vessels for ext_user and supports search/status filters', async () => {
    let res = await router.fetch(new URL(routes.ships.index.href(), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(res.status, 200)
    let html = await res.text()
    assert.ok(html.includes('MV ShipTest Alpha'), 'External user should see affiliated vessel')
    assert.ok(!html.includes('MV ShipTest Bravo'), 'External user must not see rival organization vessel')
    assert.ok(!/\sstyle\s*=/i.test(html), 'Rendered /ships HTML must not contain inline style attributes')

    // Search filter
    let filteredRes = await router.fetch(new URL(`${routes.ships.index.href()}?q=NoMatchXYZ`, 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(filteredRes.status, 200)
    let filteredHtml = await filteredRes.text()
    assert.ok(!filteredHtml.includes('MV ShipTest Alpha'))
    assert.ok(filteredHtml.includes('No vessels found'))

    // JSON negotiation
    let jsonRes = await router.fetch(new URL(routes.ships.index.href(), 'http://localhost'), {
      headers: { cookie: userA.cookie, Accept: 'application/json' },
    })
    assert.equal(jsonRes.status, 200)
    let payload = (await jsonRes.json()) as { ships: Array<{ id: string; name: string }> }
    assert.equal(payload.ships.length, 1)
    assert.equal(payload.ships[0]?.id, shipAId)
  })

  it('GET /ships honours limit and offset instead of returning the whole fleet', async () => {
    let base = routes.ships.index.href()
    let first = await router.fetch(new URL(`${base}?limit=1&offset=0`, 'http://localhost'), {
      headers: { cookie: userA.cookie, Accept: 'application/json' },
    })
    assert.equal(first.status, 200)
    let one = (await first.json()) as { ships: Array<{ id: string }> }
    assert.equal(one.ships.length, 1)

    let second = await router.fetch(new URL(`${base}?limit=1&offset=1`, 'http://localhost'), {
      headers: { cookie: userA.cookie, Accept: 'application/json' },
    })
    assert.equal(second.status, 200)
    let next = (await second.json()) as { ships: Array<{ id: string }> }
    assert.equal(next.ships.length, 0, 'the external user only has one affiliated vessel')
  })

  it('GET /ships/:id displays vessel particulars, breakdown particulars, and public findings while hiding private findings', async () => {
    let res = await router.fetch(new URL(routes.ships.detail.href({ id: shipAId }), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(res.status, 200)
    let html = await res.text()
    assert.ok(html.includes('MV ShipTest Alpha'))
    assert.ok(html.includes('3EST1'), 'Should display call sign')
    assert.ok(html.includes('Panama'), 'Should display port of registry')
    assert.ok(html.includes('75,000 t'), 'Should display deadweight')
    assert.ok(html.includes('Technical Breakdown'), 'Should display breakdown summary card')
    assert.ok(html.includes('Open Breakdown Workspace'), 'Should link to breakdown workspace')
    assert.ok(html.includes('Public Hold Note'), 'Should display non-private finding')
    assert.ok(!html.includes('Internal Surveyor Note'), 'External user must not see private findings')
    assert.ok(!/\sstyle\s*=/i.test(html), 'Rendered /ships/:id HTML must not contain inline style attributes')

    // Breakdown workspace displays node and particular
    let bdPageRes = await router.fetch(
      new URL(`${routes.shipBreakdown.index.href({ id: shipAId })}?node=${nodeResId}`, 'http://localhost'),
      { headers: { cookie: userA.cookie } },
    )
    assert.equal(bdPageRes.status, 200)
    let bdHtml = await bdPageRes.text()
    assert.ok(bdHtml.includes('Main Propulsion Engine'), 'Should display breakdown node on breakdown workspace')
    assert.ok(bdHtml.includes('14200'), 'Should display breakdown node particular value on breakdown workspace')
    assert.ok(!/\sstyle\s*=/i.test(bdHtml), 'Rendered /ships/:id/breakdown HTML must not contain inline style attributes')

    // JSON detail negotiation
    let jsonRes = await router.fetch(new URL(routes.ships.detail.href({ id: shipAId }), 'http://localhost'), {
      headers: { cookie: userA.cookie, Accept: 'application/json' },
    })
    assert.equal(jsonRes.status, 200)
    let detail = (await jsonRes.json()) as {
      ship: { id: string; call_sign: string }
      breakdownSummary: { activeNodeCount: number } | null
      findings: Array<{ subject: string }>
    }
    assert.equal(detail.ship.id, shipAId)
    assert.equal(detail.ship.call_sign, '3EST1')
    assert.equal(detail.breakdownSummary?.activeNodeCount, 1)
    assert.equal(detail.findings.length, 1)
    assert.equal(detail.findings[0]?.subject, 'Public Hold Note')
  })

  it('GET /ships/:id enforces 404 non-disclosure for inaccessible vessels and malformed UUIDs', async () => {
    let otherShipHtml = await router.fetch(new URL(routes.ships.detail.href({ id: shipBId }), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(otherShipHtml.status, 404)

    let otherShipProblem = await router.fetch(new URL(routes.ships.detail.href({ id: shipBId }), 'http://localhost'), {
      headers: { cookie: userA.cookie, Accept: 'application/problem+json' },
    })
    assert.equal(otherShipProblem.status, 404)
    assert.match(otherShipProblem.headers.get('content-type') ?? '', /application\/problem\+json/)

    let badUuidProblem = await router.fetch(new URL('/ships/not-a-valid-uuid', 'http://localhost'), {
      headers: { cookie: userA.cookie, Accept: 'application/problem+json' },
    })
    assert.equal(badUuidProblem.status, 404)
    assert.match(badUuidProblem.headers.get('content-type') ?? '', /application\/problem\+json/)
  })

  it('internal staff sees all vessels and private findings', async () => {
    let listRes = await router.fetch(new URL(routes.ships.index.href(), 'http://localhost'), {
      headers: { cookie: surveyor.cookie },
    })
    assert.equal(listRes.status, 200)
    let listHtml = await listRes.text()
    assert.ok(listHtml.includes('MV ShipTest Alpha'))
    assert.ok(listHtml.includes('MV ShipTest Bravo'))

    let detailRes = await router.fetch(new URL(routes.ships.detail.href({ id: shipAId }), 'http://localhost'), {
      headers: { cookie: surveyor.cookie },
    })
    assert.equal(detailRes.status, 200)
    let detailHtml = await detailRes.text()
    assert.ok(detailHtml.includes('Public Hold Note'))
    assert.ok(detailHtml.includes('Internal Surveyor Note'))
  })

  it('denies certificate & schedule creation to ext_user, allows int_surveyor, and enables Request Survey when in window', async () => {
    let certTypeRes = await adminPool.query<{ code: string }>(
      `select code from core.certificate_type order by code limit 1`,
    )
    let catalogRes = await adminPool.query<{ id: number; code: string; name: string }>(
      `select id, code, name
         from core.survey_audit_catalog
        where is_active is true
          and item_kind = 'survey'
          and is_periodical is true
          and (window_before is not null or window_after is not null)
        order by id limit 1`,
    )
    let certCode = certTypeRes.rows[0]?.code
    let catalogItem = catalogRes.rows[0]
    assert.ok(certCode, 'Expected at least one core.certificate_type row')
    assert.ok(catalogItem, 'Expected at least one periodical catalog survey with window period')

    // 1. ext_user does not see add forms and gets 403 on POST
    let extDetailRes = await router.fetch(new URL(routes.ships.detail.href({ id: shipAId }), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    let extDetailHtml = await extDetailRes.text()
    assert.ok(!extDetailHtml.includes('Add Certificate'))
    assert.ok(!extDetailHtml.includes('Add Survey &amp; Audit Schedule'))

    let forbiddenCertRes = await router.fetch(
      new URL(routes.ships.addCertificate.href({ id: shipAId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: userA.cookie,
          'content-type': 'application/x-www-form-urlencoded',
          Accept: 'application/problem+json',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + userAId,
          cert_code: certCode,
          issue_date: '2026-01-15',
        }),
      },
    )
    assert.equal(forbiddenCertRes.status, 403)

    let forbiddenScheduleRes = await router.fetch(
      new URL(routes.ships.addSurveyAudit.href({ id: shipAId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: userA.cookie,
          'content-type': 'application/x-www-form-urlencoded',
          Accept: 'application/problem+json',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + userAId,
          last_held_date: '2025-11-01',
          place_held: 'Singapore',
          description: 'Unauthorized schedule attempt',
        }),
      },
    )
    assert.equal(forbiddenScheduleRes.status, 403)

    // 2. int_surveyor sees add forms and can create a Certificate + In Window & Scheduled survey items
    let survDetailRes = await router.fetch(new URL(routes.ships.detail.href({ id: shipAId }), 'http://localhost'), {
      headers: { cookie: surveyor.cookie },
    })
    let survDetailHtml = await survDetailRes.text()
    assert.ok(survDetailHtml.includes('Add Certificate'))
    assert.ok(survDetailHtml.includes('Save Certificate'))
    assert.ok(survDetailHtml.includes('Add Survey &amp; Audit Schedule'))
    assert.ok(survDetailHtml.includes('Save Schedule Item'))
    assert.ok(
      survDetailHtml.includes('Classification - Annual Survey (CL-A)'),
      'Schedule catalog includes periodical survey with window period set',
    )
    assert.ok(
      !survDetailHtml.includes('Classification - Initial Survey (CL-I)'),
      'Schedule catalog excludes non-periodical survey',
    )
    assert.ok(
      !survDetailHtml.includes('(CL-CMS)'),
      'Schedule catalog excludes periodical survey without window period set',
    )
    assert.ok(
      !survDetailHtml.includes('(B)</option>'),
      'Schedule catalog excludes unwindowed bottom survey',
    )
    assert.ok(!survDetailHtml.includes('--primary'), 'Must not reference undefined CSS token --primary')

    let addCertRes = await router.fetch(
      new URL(routes.ships.addCertificate.href({ id: shipAId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          cert_code: certCode,
          issue_date: '2026-01-15',
          expiry_date: '2031-01-14',
        }),
      },
    )
    assert.equal(addCertRes.status, 302)

    let isoDay = (offsetDays: number) => {
      let d = new Date(Date.now() + offsetDays * 86400_000)
      return d.toISOString().slice(0, 10)
    }

    // In-window schedule item (catalog-linked)
    let addInWindowRes = await router.fetch(
      new URL(routes.ships.addSurveyAudit.href({ id: shipAId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          survey_catalog_id: String(catalogItem.id),
          last_held_date: isoDay(-360),
          place_held: 'Shanghai',
          range_from_date: isoDay(-10),
          next_due_date: isoDay(20),
          range_to_date: isoDay(50),
        }),
      },
    )
    assert.equal(addInWindowRes.status, 302)

    // Future scheduled item (not in window yet)
    let addFutureRes = await router.fetch(
      new URL(routes.ships.addSurveyAudit.href({ id: shipAId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          description: 'Future Special Survey 2028',
          last_held_date: isoDay(-30),
          place_held: 'Singapore',
          range_from_date: isoDay(90),
          next_due_date: isoDay(120),
          range_to_date: isoDay(150),
        }),
      },
    )
    assert.equal(addFutureRes.status, 302)

    // 3. ext_user sees the certificate, In Window badge, Request Survey link for in-window item, and Scheduled (no Request Survey link) for future item
    let updatedExtRes = await router.fetch(new URL(routes.ships.detail.href({ id: shipAId }), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(updatedExtRes.status, 200)
    let updatedExtHtml = await updatedExtRes.text()
    assert.ok(updatedExtHtml.includes(certCode), 'Should display newly created certificate')
    assert.ok(updatedExtHtml.includes(catalogItem.name), 'Should display catalog survey name')
    assert.ok(updatedExtHtml.includes('In Window'), 'Should display In Window badge')
    assert.ok(updatedExtHtml.includes('Future Special Survey 2028'), 'Should display future scheduled item')

    let expectedHrefPrefix = `/requests/new?ship_id=${shipAId}&amp;survey_types=${encodeURIComponent(catalogItem.code)}`
    assert.ok(
      updatedExtHtml.includes(expectedHrefPrefix),
      `Expected Request Survey link starting with ${expectedHrefPrefix}`,
    )

    // 4. Following the Request Survey link pre-populates /requests/new
    let prefillUrl = new URL(
      `${routes.requests.new.href()}?ship_id=${shipAId}&survey_types=${encodeURIComponent(catalogItem.code)}&scope_description=${encodeURIComponent(catalogItem.name)}`,
      'http://localhost',
    )
    let newSurveyRes = await router.fetch(prefillUrl, {
      headers: { cookie: userA.cookie },
    })
    assert.equal(newSurveyRes.status, 200)
    let newSurveyHtml = await newSurveyRes.text()
    assert.ok(newSurveyHtml.includes(`value="${shipAId}" selected`), 'Should pre-select vessel')
    assert.ok(newSurveyHtml.includes(`value="${catalogItem.code}"`), 'Should render catalog survey_types checkbox')
    assert.ok(newSurveyHtml.includes(catalogItem.name), 'Should prefill scope_description')
  })

  it('registers a new ship (/ships/new, /ships/create) for authorized staff, denies ext_user, and links client org', async () => {
    // 1. Unauthenticated access redirects to /login
    let unauthRes = await router.fetch(new URL(routes.ships.new.href(), 'http://localhost'), {
      headers: { Accept: 'text/html' },
    })
    assert.equal(unauthRes.status, 302)
    assert.equal(unauthRes.headers.get('location'), '/login?returnTo=%2Fships%2Fnew')

    // 2. ext_user does not see + Register Ship CTA and gets 403 on GET /ships/new and POST /ships/create
    let extListRes = await router.fetch(new URL(routes.ships.index.href(), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    let extListHtml = await extListRes.text()
    assert.ok(!extListHtml.includes('+ Register Ship'), 'External user must not see Register Ship button')

    let extNewRes = await router.fetch(new URL(routes.ships.new.href(), 'http://localhost'), {
      headers: { cookie: userA.cookie },
    })
    assert.equal(extNewRes.status, 403)

    let extCreateRes = await router.fetch(new URL(routes.ships.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: userA.cookie,
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: 'csrf-' + userAId,
        name: 'MV Unauthorized Attempt',
        imo_number: '9777098',
      }),
    })
    assert.equal(extCreateRes.status, 403)

    // 3. int_surveyor sees + Register Ship on /ships and can open /ships/new
    let survListRes = await router.fetch(new URL(routes.ships.index.href(), 'http://localhost'), {
      headers: { cookie: surveyor.cookie },
    })
    let survListHtml = await survListRes.text()
    assert.ok(survListHtml.includes('+ Register Ship'), 'Authorized operational staff sees Register Ship button')

    let newRes = await router.fetch(new URL(routes.ships.new.href(), 'http://localhost'), {
      headers: { cookie: surveyor.cookie },
    })
    assert.equal(newRes.status, 200)
    let newHtml = await newRes.text()
    assert.ok(newHtml.includes('Register New Vessel'))
    assert.ok(newHtml.includes('Previous Classification Society'), 'Uses Previous Classification Society label')
    assert.ok(newHtml.includes('MMS Classification (MMS)'), 'Includes seeded MMS society option')
    assert.ok(!newHtml.includes('name="main_class"'), 'Removes main_class field from /ships/new')
    assert.ok(!newHtml.includes('name="classed_by"'), 'Omits classed_by at registration')
    assert.ok(!newHtml.includes('name="breakdown_template_id"'), 'Omits breakdown_template_id at registration')
    assert.ok(newHtml.includes('Signal Letter'), 'Includes extended registry fields expanded by default')
    assert.ok(newHtml.includes('Length Overall (LOA, m)'), 'Includes tonnage and dimensions expanded by default')
    assert.ok(newHtml.includes('ShipTest Maritime Ltd'), 'Lists active organizations for optional ship_party link')
    assert.ok(newHtml.includes('Responsible Office'), 'Renders Responsible Office dropdown')
    assert.ok(newHtml.includes('Republic of Panama'), 'Lists flag lookup options')
    assert.ok(!/\sstyle\s*=/i.test(newHtml), 'Rendered /ships/new HTML must not contain inline style attributes')

    // 4. Invalid IMO returns 422 and preserves entered fields
    let badRes = await router.fetch(new URL(routes.ships.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: surveyor.cookie,
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: 'csrf-' + surveyorId,
        name: 'MV Bad IMO Preserve',
        imo_number: '123',
        flag_code: 'SG',
      }),
    })
    assert.equal(badRes.status, 422)
    let badHtml = await badRes.text()
    assert.ok(badHtml.includes('IMO number must be exactly 7 digits.'))
    assert.ok(badHtml.includes('MV Bad IMO Preserve'), 'Preserves vessel name after validation failure')

    // 5. Valid submission registers the vessel with multiple client organization affiliations
    let unitRows = await adminPool.query<{ id: string; code: string }>(
      `select id, code from core.org_unit where code in ('SHA', 'SZX', 'CN-EAST-RO')`,
    )
    let shaUnitId = unitRows.rows.find((r) => r.code === 'SHA')?.id ?? ''
    let szxUnitId = unitRows.rows.find((r) => r.code === 'SZX')?.id ?? ''
    let eastRoUnitId = unitRows.rows.find((r) => r.code === 'CN-EAST-RO')?.id ?? ''
    assert.ok(shaUnitId && szxUnitId && eastRoUnitId, 'Expected SHA, SZX and CN-EAST-RO org units')

    let multiPartyBody = new URLSearchParams({
      _csrf: 'csrf-' + surveyorId,
      name: 'MV ShipTest Registered',
      imo_number: '9777099',
      previous_names: 'MV Former Star',
      flag_code: 'SG',
      type_iacs: 'BC',
      type_mms: 'BC',
      type_other: 'Panamax Gearless',
      status: 'in_service',
      administration_type: 'C',
      previous_society: 'CCS',
      dual_class: 'LR',
      class_status: 'V',
      class_entry_date: '2025-03-01',
      gross_tonnage: '48200',
      net_tons: '29500',
      deadweight: '82000',
      length_oa: '229.5',
      build_year: '2025',
      build_date: '2025-01-15',
      port_of_registry: 'Singapore',
      registry_number: 'REG-2025-1',
      date_of_registry: '2025-02-01',
      official_number: 'OFF-901',
      call_sign: '9VTEST',
      signal_letter: '9VXY',
      responsible_office_unit_id: shaUnitId,
    })
    multiPartyBody.append('party_org_id', orgAId)
    multiPartyBody.append('party_role', 'registered_owner')
    multiPartyBody.append('party_org_id', orgBId)
    multiPartyBody.append('party_role', 'doc_company')

    // Rejects duplicate (org_id, party_role) pair with 422 preserving selections
    let dupPartyBody = new URLSearchParams(multiPartyBody)
    dupPartyBody.append('party_org_id', orgAId)
    dupPartyBody.append('party_role', 'registered_owner')
    let dupPartyRes = await router.fetch(new URL(routes.ships.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: surveyor.cookie,
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: dupPartyBody,
    })
    assert.equal(dupPartyRes.status, 422)
    let dupPartyHtml = await dupPartyRes.text()
    assert.ok(dupPartyHtml.includes('only be added once'))

    let okRes = await router.fetch(new URL(routes.ships.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: surveyor.cookie,
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: multiPartyBody,
    })
    assert.equal(okRes.status, 302)
    let loc = okRes.headers.get('location') ?? ''
    assert.ok(loc.startsWith('/ships/'), `Expected redirect to /ships/:id, got ${loc}`)
    let createdShipId = loc.split('/ships/')[1]?.split('?')[0] ?? ''
    assert.ok(createdShipId.length > 20)

    // 6. Newly registered ship renders both affiliated parties for internal staff, and own affiliation only for ext_user
    let survCreatedDetail = await router.fetch(
      new URL(routes.ships.detail.href({ id: createdShipId }), 'http://localhost'),
      { headers: { cookie: surveyor.cookie } },
    )
    assert.equal(survCreatedDetail.status, 200)
    let survCreatedHtml = await survCreatedDetail.text()
    assert.ok(survCreatedHtml.includes('MV ShipTest Registered'))
    assert.ok(survCreatedHtml.includes('9777099'))
    assert.ok(survCreatedHtml.includes('MV Former Star'))
    assert.ok(survCreatedHtml.includes('Panamax Gearless'))
    assert.ok(survCreatedHtml.includes('Previous Classification Society'))
    assert.ok(survCreatedHtml.includes('China Classification Society (CCS)'))
    assert.ok(survCreatedHtml.includes('Register of Shipping (LR)'))
    assert.ok(survCreatedHtml.includes('Civilian'))
    assert.ok(survCreatedHtml.includes('9VXY'))
    assert.ok(survCreatedHtml.includes('OFF-901'))
    assert.ok(!survCreatedHtml.includes('<dt>Main Class</dt>'))
    assert.ok(survCreatedHtml.includes('ShipTest Maritime Ltd'))
    assert.ok(survCreatedHtml.includes('ShipTest Rival Shipping'))
    assert.ok(survCreatedHtml.includes('DOC Company'))
    assert.ok(survCreatedHtml.includes('Shanghai Station'), 'Displays vessel responsible office on detail page')
    assert.ok(survCreatedHtml.includes('Update Classed By'), 'Renders Classed By inline editor for in-scope staff')
    assert.ok(survCreatedHtml.includes('Update Previous Classification Society'), 'Renders Previous Society inline editor')
    assert.ok(survCreatedHtml.includes('Update Dual Class'), 'Renders Dual Class inline editor')

    // 6a-2. In-scope staff can edit Classed By, Previous Classification Society, and Dual Class via dialog route; ext_user is denied
    let extSocietyRes = await router.fetch(
      new URL(routes.ships.setClassificationSociety.href({ id: createdShipId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: userA.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + userAId,
          field: 'classed_by',
          society_code: 'MMS',
          reason: 'External user must be denied',
        }),
      },
    )
    assert.equal(extSocietyRes.status, 403)

    let setClassedByRes = await router.fetch(
      new URL(routes.ships.setClassificationSociety.href({ id: createdShipId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          field: 'classed_by',
          society_code: 'MMS',
          reason: 'Assigned vessel primary classification to MMS',
        }),
      },
    )
    assert.equal(setClassedByRes.status, 302)

    let setPrevSocietyRes = await router.fetch(
      new URL(routes.ships.setClassificationSociety.href({ id: createdShipId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          field: 'previous_society',
          society_code: 'ABS',
          reason: 'Corrected prior society record to ABS',
        }),
      },
    )
    assert.equal(setPrevSocietyRes.status, 302)

    let clearDualClassRes = await router.fetch(
      new URL(routes.ships.setClassificationSociety.href({ id: createdShipId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          field: 'dual_class',
          society_code: '',
          reason: 'Cleared dual class assignment',
        }),
      },
    )
    assert.equal(clearDualClassRes.status, 302)

    let editedSocietyDetail = await router.fetch(
      new URL(routes.ships.detail.href({ id: createdShipId }), 'http://localhost'),
      { headers: { cookie: surveyor.cookie } },
    )
    let editedSocietyHtml = await editedSocietyDetail.text()
    assert.ok(editedSocietyHtml.includes('MMS Classification (MMS)'), 'Updated Classed By displays on detail page')
    assert.ok(editedSocietyHtml.includes('American Bureau of Shipping (ABS)'), 'Updated Previous Society displays on detail page')

    // 6b. Out-of-scope station reassignment is denied for SHA-scoped surveyor (403);
    // global sysadmin can reassign responsible office across stations.
    let deniedOfficeRes = await router.fetch(
      new URL(routes.ships.setResponsibleOffice.href({ id: createdShipId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          responsible_office_unit_id: szxUnitId,
          reason: 'Out-of-scope station reassignment attempt',
        }),
      },
    )
    assert.equal(deniedOfficeRes.status, 403)

    let updateOfficeRes = await router.fetch(
      new URL(routes.ships.setResponsibleOffice.href({ id: createdShipId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: fleetMgr.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + fleetMgrId,
          responsible_office_unit_id: szxUnitId,
          reason: 'Reassigned responsible office to Shenzhen Station',
        }),
      },
    )
    assert.equal(updateOfficeRes.status, 302)
    let updatedDetail = await router.fetch(
      new URL(routes.ships.detail.href({ id: createdShipId }), 'http://localhost'),
      { headers: { cookie: surveyor.cookie } },
    )
    let updatedHtml = await updatedDetail.text()
    assert.ok(updatedHtml.includes('Shenzhen Station'), 'Updated responsible office displays on ship detail page')
    assert.ok(!updatedHtml.includes('+ Add Certificate'), 'Out-of-scope surveyor must not see Add Certificate form')
    assert.ok(!updatedHtml.includes('+ Add Survey &amp; Audit Schedule'), 'Out-of-scope surveyor must not see Add Survey & Audit Schedule form')
    assert.ok(!updatedHtml.includes('Update Responsible Office'), 'Out-of-scope surveyor must not see Update Responsible Office editor')
    assert.ok(!updatedHtml.includes('Update Classed By'), 'Out-of-scope surveyor must not see classification society editors')

    let outOfScopeCertRes = await router.fetch(
      new URL(routes.ships.addCertificate.href({ id: createdShipId }), 'http://localhost'),
      {
        method: 'POST',
        headers: {
          cookie: surveyor.cookie,
          'content-type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: 'csrf-' + surveyorId,
          cert_code: 'CLS',
          issue_date: '2026-01-15',
        }),
      },
    )
    assert.equal(outOfScopeCertRes.status, 403)

    let mgrDetail = await router.fetch(
      new URL(routes.ships.detail.href({ id: createdShipId }), 'http://localhost'),
      { headers: { cookie: fleetMgr.cookie } },
    )
    let mgrHtml = await mgrDetail.text()
    assert.ok(mgrHtml.includes('+ Add Certificate'), 'In-scope global manager sees Add Certificate form')
    assert.ok(mgrHtml.includes('+ Add Survey &amp; Audit Schedule'), 'In-scope global manager sees Add Survey & Audit Schedule form')

    let extCreatedDetail = await router.fetch(
      new URL(routes.ships.detail.href({ id: createdShipId }), 'http://localhost'),
      { headers: { cookie: userA.cookie } },
    )
    assert.equal(extCreatedDetail.status, 200)
    let extCreatedHtml = await extCreatedDetail.text()
    assert.ok(extCreatedHtml.includes('MV ShipTest Registered'))
    assert.ok(extCreatedHtml.includes('ShipTest Maritime Ltd'))
    assert.ok(!extCreatedHtml.includes('ShipTest Rival Shipping'), 'RLS must hide rival party row from ext_user')

    // 7. Duplicate IMO submission returns 409 conflict
    let dupRes = await router.fetch(new URL(routes.ships.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: surveyor.cookie,
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({
        _csrf: 'csrf-' + surveyorId,
        name: 'MV Duplicate IMO',
        imo_number: '9777099',
        flag_code: 'PA',
        type_iacs: 'BC',
        type_mms: 'OC',
        status: 'in_service',
        administration_type: 'C',
      }),
    })
    assert.equal(dupRes.status, 409)
    let dupHtml = await dupRes.text()
    assert.ok(dupHtml.includes('already registered'))

    // 8. Registering a vessel without selecting responsible_office_unit_id auto-assigns from the linked company and derives MTS coverage
    let autoOfficeBody = new URLSearchParams({
      _csrf: 'csrf-' + surveyorId,
      name: 'MV Auto Office ShipTest',
      imo_number: '9777097',
      flag_code: 'SG',
      type_iacs: 'BC',
      type_mms: 'BC',
      status: 'in_service',
      administration_type: 'C',
    })
    autoOfficeBody.append('party_org_id', orgAId)
    autoOfficeBody.append('party_role', 'doc_company')

    let autoOfficeRes = await router.fetch(new URL(routes.ships.create.href(), 'http://localhost'), {
      method: 'POST',
      headers: {
        cookie: surveyor.cookie,
        'content-type': 'application/x-www-form-urlencoded',
      },
      body: autoOfficeBody,
    })
    assert.equal(autoOfficeRes.status, 302)
    let autoLoc = autoOfficeRes.headers.get('location') ?? ''
    let autoShipId = autoLoc.split('/ships/')[1]?.split('?')[0] ?? ''
    assert.ok(autoShipId.length > 20)

    let autoDetailRes = await router.fetch(
      new URL(routes.ships.detail.href({ id: autoShipId }), 'http://localhost'),
      { headers: { cookie: surveyor.cookie } },
    )
    assert.equal(autoDetailRes.status, 200)
    let autoDetailHtml = await autoDetailRes.text()
    assert.ok(autoDetailHtml.includes('Shanghai Station'), 'Auto-assigns responsible office from linked company')
    assert.ok(autoDetailHtml.includes('Asia MTS Centre'), 'Derives covering MTS centre from responsible office')
  })
})

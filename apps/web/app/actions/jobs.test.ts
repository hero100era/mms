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
  csrf: string
}

async function createSession(
  userId: string,
  kind: 'internal' | 'external',
  role: string,
  _displayName: string,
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

function postForm(
  path: string,
  session: TestUserSession,
  fields: Record<string, string | string[]>,
  extraHeaders?: Record<string, string>,
): Request {
  let body = new URLSearchParams()
  body.set('_csrf', session.csrf)
  for (let [k, v] of Object.entries(fields)) {
    if (Array.isArray(v)) {
      for (let item of v) body.append(k, item)
    } else {
      body.set(k, v)
    }
  }
  return new Request(`http://localhost:3000${path}`, {
    method: 'POST',
    headers: {
      Cookie: session.cookie,
      'Content-Type': 'application/x-www-form-urlencoded',
      ...extraHeaders,
    },
    body: body.toString(),
  })
}

describe('ADR-0029 Phases 1–5: Unified Survey Request, Multi-Stream Jobs, Manual Support & Deficiency Lifecycle', () => {
  let adminPool: Pool

  // Disjoint UUID prefix f3000000
  const orgId = 'f3000000-0000-0000-0000-000000000001'
  const shipId = 'f3000000-0000-0000-0000-000000000010'
  const extUserId = 'f3000000-0000-0000-0000-000000000021'
  const coordId = 'f3000000-0000-0000-0000-000000000031'
  const mgrId = 'f3000000-0000-0000-0000-000000000032'
  const jrSurvId = 'f3000000-0000-0000-0000-000000000033'
  const srSurvId = 'f3000000-0000-0000-0000-000000000034'

  let shaUnitId: string
  let extSession: TestUserSession
  let coordSession: TestUserSession
  let mgrSession: TestUserSession
  let jrSurvSession: TestUserSession
  let srSurvSession: TestUserSession

  let requestId: string
  let surveyJobId: string
  let msJobId: string

  before(async () => {
    ensureTestJwtKey(import.meta.url)
    adminPool = new Pool({ connectionString: adminUrl })

    let shaRes = await adminPool.query<{ id: string }>(`select id from core.org_unit where code = 'SHA' limit 1`)
    shaUnitId = shaRes.rows[0]!.id

    let userIds = [extUserId, coordId, mgrId, jrSurvId, srSurvId]
    {
      let c = await adminPool.connect()
      try {
        await c.query('begin')
        await c.query("set local session_replication_role = 'replica'")
        await c.query(`delete from survey.job_report_event where job_report_id in (select id from survey.job_report where job_id in (select id from survey.job where ship_id = $1 or org_id = $2))`, [shipId, orgId])
        await c.query(`delete from survey.job_review where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
        await c.query('commit')
      } finally {
        c.release()
      }
    }
    await adminPool.query(`delete from survey.job_report where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.survey_line where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.finding_line where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.certificate_line where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.attendance_record where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.billing_milestone where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.job_participant where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.job where parent_job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.job where ship_id = $1 or org_id = $2`, [shipId, orgId])
    await adminPool.query(`delete from survey.survey_request where ship_id = $1 or org_id = $2`, [shipId, orgId])
    await adminPool.query(`delete from fleet.finding_comment where ship_id = $1 or org_id = $2`, [shipId, orgId])
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from qual.staff_matrix_entry where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from qual.staff_qualification where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[]) or set_by = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.org_membership where user_id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from fleet.ship_party where ship_id = $1`, [shipId])
    await adminPool.query(`delete from fleet.ship where id = $1`, [shipId])
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from party.organization where id = $1`, [orgId])

    await adminPool.query(
      `insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
       values ($1, 'ADR0029 Web Shipping', 'company', 'active', $2)`,
      [orgId, shaUnitId],
    )
    await adminPool.query(
      `insert into fleet.ship (id, imo_number, name, type_iacs, type_mms, flag_code, gross_tonnage, build_year, status, responsible_office_unit_id)
       values ($1, '9890030', 'MV ADR0029 Web', 'BC', 'BC', 'PA', 41000, 2021, 'in_service', $2)`,
      [shipId, shaUnitId],
    )
    await adminPool.query(
      `insert into fleet.ship_party (ship_id, org_id, party_role, valid)
       values ($1, $2, 'registered_owner', tstzrange(now() - interval '1 year', null))`,
      [shipId, orgId],
    )

    await adminPool.query(
      `insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
        ($1, 'external', 'active', 'ADR29 Web Ext', 'adr29-web-ext@example.test', null, null),
        ($2, 'internal', 'active', 'ADR29 Web Coord', 'adr29-web-coord@mms.test', 'f3000000-0000-0000-0000-0000000000ff', 'f3000000-0000-0000-0000-000000000131'),
        ($3, 'internal', 'active', 'ADR29 Web Mgr', 'adr29-web-mgr@mms.test', 'f3000000-0000-0000-0000-0000000000ff', 'f3000000-0000-0000-0000-000000000132'),
        ($4, 'internal', 'active', 'ADR29 Web JrSurv', 'adr29-web-jr@mms.test', 'f3000000-0000-0000-0000-0000000000ff', 'f3000000-0000-0000-0000-000000000133'),
        ($5, 'internal', 'active', 'ADR29 Web SrSurv', 'adr29-web-sr@mms.test', 'f3000000-0000-0000-0000-0000000000ff', 'f3000000-0000-0000-0000-000000000134')`,
      userIds,
    )

    await adminPool.query(
      `insert into iam.org_membership (user_id, org_id, member_role, valid, granted_by)
       values ($1, $2, 'requester', tstzrange(now() - interval '1 day', null), $3)`,
      [extUserId, orgId, coordId],
    )

    await adminPool.query(
      `insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
        ($1, $5, 'admins', 'office_admin', tstzrange(now() - interval '1 day', null), 'test', $2),
        ($2, $5, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'test', $1),
        ($3, $5, 'junior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test', $2),
        ($4, $5, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'test', $2)`,
      [coordId, mgrId, jrSurvId, srSurvId, shaUnitId],
    )

    await adminPool.query(
      `insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
        ($1, 'int_coordinator', 'unit', $5, tstzrange(now() - interval '1 day', null), 'manual', $2, 'test'),
        ($2, 'int_manager', 'unit', $5, tstzrange(now() - interval '1 day', null), 'manual', $1, 'test'),
        ($3, 'int_surveyor', 'unit', $5, tstzrange(now() - interval '1 day', null), 'manual', $2, 'test'),
        ($4, 'int_surveyor', 'unit', $5, tstzrange(now() - interval '1 day', null), 'manual', $2, 'test')`,
      [coordId, mgrId, jrSurvId, srSurvId, shaUnitId],
    )

    await adminPool.query(
      `insert into qual.staff_qualification (user_id, qualification_code, valid, granted_by, grant_reason) values
        ($1, 'survey.report.release', tstzrange(now() - interval '1 day', null), $2, 'test seed'),
        ($1, 'survey.report.countersign', tstzrange(now() - interval '1 day', null), $2, 'test seed')`,
      [srSurvId, mgrId],
    )

    await adminPool.query(
      `insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, valid, granted_by, grant_reason) values
        ($1, 'SC', 'INITIAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), $3, 'test seed'),
        ($2, 'SC', 'INITIAL', 'Q', 'active', tstzrange(now() - interval '1 day', null), $3, 'test seed')`,
      [jrSurvId, srSurvId, mgrId],
    )

    extSession = await createSession(extUserId, 'external', 'ext_user', 'ADR29 Web Ext')
    coordSession = await createSession(coordId, 'internal', 'int_coordinator', 'ADR29 Web Coord')
    mgrSession = await createSession(mgrId, 'internal', 'int_manager', 'ADR29 Web Mgr')
    jrSurvSession = await createSession(jrSurvId, 'internal', 'int_surveyor', 'ADR29 Web JrSurv')
    srSurvSession = await createSession(srSurvId, 'internal', 'int_surveyor', 'ADR29 Web SrSurv')
  })

  after(async () => {
    let userIds = [extUserId, coordId, mgrId, jrSurvId, srSurvId]
    {
      let c = await adminPool.connect()
      try {
        await c.query('begin')
        await c.query("set local session_replication_role = 'replica'")
        await c.query(`delete from survey.job_report_event where job_report_id in (select id from survey.job_report where job_id in (select id from survey.job where ship_id = $1 or org_id = $2))`, [shipId, orgId])
        await c.query(`delete from survey.job_review where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
        await c.query('commit')
      } finally {
        c.release()
      }
    }
    await adminPool.query(`delete from survey.job_report where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.survey_line where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.finding_line where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.certificate_line where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.attendance_record where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.billing_milestone where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.job_participant where job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.job where parent_job_id in (select id from survey.job where ship_id = $1 or org_id = $2)`, [shipId, orgId])
    await adminPool.query(`delete from survey.job where ship_id = $1 or org_id = $2`, [shipId, orgId]).catch(() => {})
    await adminPool.query(`delete from core.outbox where payload->>'recipient' = 'ops@adr29-web.test'`).catch(() => {})
    await adminPool.query(`delete from survey.survey_request where ship_id = $1 or org_id = $2`, [shipId, orgId]).catch(() => {})
    await adminPool.query(`delete from fleet.finding_comment where ship_id = $1 or org_id = $2`, [shipId, orgId]).catch(() => {})
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from qual.staff_qualification where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[]) or set_by = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from iam.org_membership where user_id = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from fleet.ship_party where ship_id = $1`, [shipId]).catch(() => {})
    await adminPool.query(`delete from fleet.ship where id = $1`, [shipId]).catch(() => {})
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [userIds]).catch(() => {})
    await adminPool.query(`delete from party.organization where id = $1`, [orgId]).catch(() => {})
    await adminPool.end().catch(() => {})
  })

  it('Phase 1: external requester edits draft, submits, updates logistics, recalls to draft, and cancels a second draft', async () => {
    let createRes = await router.fetch(
      postForm(routes.requests.create.href(), extSession, {
        request_kind: 'ship',
        ship_id: shipId,
        org_id: orgId,
        port_name: 'Shanghai',
        port_country: 'CN',
        port_code: 'CNSHA',
        estimated_arrival: '2027-02-01T08:00',
        estimated_departure: '2027-02-04T18:00',
        survey_types: ['SC-I', 'SMC-I'],
        scope_description: 'Initial scope for ADR-0029',
        additional_emails: 'ops@adr29-web.test',
        submit_action: 'draft',
      }),
    )
    assert.equal(createRes.status, 302)
    let loc = createRes.headers.get('location') || ''
    requestId = loc.split('/').pop()!
    assert.ok(requestId.length > 10)

    // GET /requests/:id/edit renders edit form
    let editPageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.requests.edit.href({ id: requestId })}`, {
        headers: { Cookie: extSession.cookie },
      }),
    )
    assert.equal(editPageRes.status, 200)
    let editHtml = await editPageRes.text()
    assert.ok(editHtml.includes('Edit Survey Request'))

    // POST /requests/:id/edit updates draft and submits
    let updateRes = await router.fetch(
      postForm(routes.requests.update.href({ id: requestId }), extSession, {
        row_version: '1',
        port_name: 'Shanghai',
        port_country: 'CN',
        port_code: 'CNSHA',
        estimated_arrival: '2027-02-01T08:00',
        estimated_departure: '2027-02-05T18:00',
        survey_types: ['SC-I', 'SMC-I'],
        scope_description: 'Amended scope before submit',
        submit_action: 'submit',
      }),
    )
    assert.equal(updateRes.status, 302)

    // Logistics-only edit on submitted request succeeds
    let logRes = await router.fetch(
      postForm(routes.requests.update.href({ id: requestId }), extSession, {
        row_version: '3',
        estimated_arrival: '2027-02-02T08:00',
        estimated_departure: '2027-02-05T18:00',
        agent_name: 'Updated Agent',
        reason: 'Vessel ETA slipped 1 day',
      }),
    )
    assert.equal(logRes.status, 302)

    // Recall to draft succeeds
    let recallRes = await router.fetch(
      postForm(routes.requests.recall.href({ id: requestId }), extSession, {
        row_version: '4',
        reason: 'Recalling to confirm scope',
      }),
    )
    assert.equal(recallRes.status, 302)

    // Re-submit for triage
    let resubmitRes = await router.fetch(
      postForm(routes.requests.submit.href({ id: requestId }), extSession, {
        reason: 'Ready for triage',
      }),
    )
    assert.equal(resubmitRes.status, 302)
  })

  it('Phase 2: triage accept spawns survey + audit jobs, enforces dual assignment & rework review loop', async () => {
    let acceptRes = await router.fetch(
      postForm(routes.triage.accept.href({ id: requestId }), coordSession, {
        reason: 'Accepted at Shanghai station',
      }),
    )
    assert.equal(acceptRes.status, 302)

    let jobsRes = await adminPool.query<{ id: string; job_type: string; row_version: number }>(
      `select id, job_type, row_version from survey.job where survey_request_id = $1 order by job_type asc`,
      [requestId],
    )
    assert.equal(jobsRes.rows.length, 2, 'mixed BOT + SMC-I spawns 2 jobs (audit + survey)')
    surveyJobId = jobsRes.rows.find((j) => j.job_type === 'survey')!.id

    // GET /jobs renders queue
    let listRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobs.index.href()}`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(listRes.status, 200)

    // GET / for coordinator includes Operational jobs navigation link
    let homeRes = await router.fetch(
      new Request(`http://localhost:3000${routes.session.home.href()}`, {
        headers: { Cookie: coordSession.cookie },
      }),
    )
    assert.equal(homeRes.status, 200)
    let homeHtml = await homeRes.text()
    assert.ok(homeHtml.includes(routes.jobs.index.href()), 'Home page links to /jobs')

    // GET /triage/:id after Accept surfaces spawned jobs & qualification-filtered pickers
    let triageDetailRes = await router.fetch(
      new Request(`http://localhost:3000${routes.triage.detail.href({ id: requestId })}`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(triageDetailRes.status, 200)
    let triageHtml = await triageDetailRes.text()
    assert.ok(triageHtml.includes('Spawned Operational Jobs'), 'Triage page renders spawned jobs panel')
    assert.ok(triageHtml.includes('ADR29 Web SrSurv'), 'Qualified senior surveyor appears in picker')
    assert.ok(triageHtml.includes('ADR29 Web JrSurv'), 'Junior surveyor appears in lead picker')
    assert.ok(!triageHtml.includes('ADR29 Web Coord'), 'Office admin coordinator is filtered out of survey pickers')

    // Reject assigning office_admin coordinator as survey lead (403 ineligible_job_family)
    let badAssignRes = await router.fetch(
      postForm(routes.jobs.assign.href({ id: surveyJobId }), mgrSession, {
        row_version: '1',
        lead_user_id: coordId,
        reviewer_user_id: srSurvId,
        reason: 'Invalid non-surveyor assignment',
      }),
    )
    assert.equal(badAssignRes.status, 403)

    // Assign dual lead (junior) + reviewer (senior) with return_to back to /triage/:id
    let triageHref = routes.triage.detail.href({ id: requestId })
    let assignRes = await router.fetch(
      postForm(routes.jobs.assign.href({ id: surveyJobId }), mgrSession, {
        row_version: '1',
        lead_user_id: jrSurvId,
        reviewer_user_id: srSurvId,
        reason: 'Dual assignment at triage',
        return_to: triageHref,
      }),
    )
    assert.equal(assignRes.status, 302)
    assert.equal(assignRes.headers.get('location'), triageHref)

    // GET /jobs/:id renders transferred survey lines and originating request context
    let jobDetailRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobs.detail.href({ id: surveyJobId })}`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(jobDetailRes.status, 200)
    let jobDetailHtml = await jobDetailRes.text()
    assert.ok(jobDetailHtml.includes('Requested Scope &amp; Survey Items'), 'Job page renders Requested Scope & Survey Items section')
    assert.ok(jobDetailHtml.includes(triageHref), 'Job page links back to originating triage request')
    assert.ok(jobDetailHtml.includes('Originating Request — Port &amp; Schedule'), 'Job page displays originating request port & schedule')

    // Lead logs onboard attendance while job is assigned (ADR-0039 R11)
    let activeAttRes = await router.fetch(
      postForm(routes.jobs.attendance.href({ id: surveyJobId }), jrSurvSession, {
        attendance_mode: 'onboard_afloat',
        utc_offset_minutes: '480',
        attended_from: '2027-02-02T09:00',
        attended_to: '2027-02-02T14:00',
        location_detail: 'Shanghai Berth 3',
      }),
    )
    assert.equal(activeAttRes.status, 302)

    // Lead submits for review
    let subRes = await router.fetch(
      postForm(routes.jobs.submitReview.href({ id: surveyJobId }), jrSurvSession, {
        row_version: '2',
        reason: 'Survey completed onboard',
      }),
    )
    assert.equal(subRes.status, 302)

    // Senior reviewer requests revision -> executing
    let revRes = await router.fetch(
      postForm(routes.jobs.review.href({ id: surveyJobId }), srSurvSession, {
        row_version: '3',
        decision: 'request_revision',
        reason: 'Need photo',
        notes: 'Please attach rudder clearance measurement',
      }),
    )
    assert.equal(revRes.status, 302)

    // Lead resubmits -> reviewer approves
    let resubRes = await router.fetch(
      postForm(routes.jobs.submitReview.href({ id: surveyJobId }), jrSurvSession, {
        row_version: '4',
        reason: 'Added measurement',
      }),
    )
    assert.equal(resubRes.status, 302)

    let appRes = await router.fetch(
      postForm(routes.jobs.review.href({ id: surveyJobId }), srSurvSession, {
        row_version: '5',
        decision: 'approve',
        reason: 'Technical review verified',
      }),
    )
    assert.equal(appRes.status, 302)
  })

  it('Phase 3: manual_support enforces clean supporting doc gate and defers fleet.ship.status change until reviewer approval', async () => {
    let createMs = await router.fetch(
      postForm(routes.jobs.create.href(), coordSession, {
        job_type: 'manual_support',
        office_unit_id: shaUnitId,
        ship_id: shipId,
        org_id: orgId,
        description: 'Lay-up vessel per owner notice',
        ms_action_kind: 'ship_status_change',
        ms_new_status: 'laid_up',
        reason: 'Owner lay-up request',
      }),
    )
    assert.equal(createMs.status, 302)
    msJobId = (createMs.headers.get('location') || '').split('/').pop()!

    // Assign coord as lead + mgr as independent reviewer
    let assignMs = await router.fetch(
      postForm(routes.jobs.assign.href({ id: msJobId }), mgrSession, {
        row_version: '1',
        lead_user_id: coordId,
        reviewer_user_id: mgrId,
        reason: 'MS dual assignment',
      }),
    )
    assert.equal(assignMs.status, 302)

    // Submitting without clean doc must fail (400/422)
    let noDocRes = await router.fetch(
      postForm(
        routes.jobs.submitReview.href({ id: msJobId }),
        coordSession,
        { row_version: '2', reason: 'Trying without doc' },
        { Accept: 'application/problem+json' },
      ),
    )
    assert.ok(noDocRes.status >= 400 && noDocRes.status < 500)

    // Attach clean document to survey_job
    let docInsert = await adminPool.query<{ id: string }>(
      `insert into core.document (entity_type, entity_id, doc_type, title, created_by)
       values ('survey_job', $1, 'supporting_evidence', 'Lay-up Notice', $2) returning id`,
      [msJobId, coordId],
    )
    await adminPool.query(
      `insert into core.document_version (
         document_id, revision_no, file_name, mime_type, byte_size, sha256,
         storage_path, scan_status, scanned_at, scanner_engine, created_by
       ) values ($1, 1, 'layup.pdf', 'application/pdf', 256, decode(repeat('cd', 32), 'hex'), $2, 'clean', now(), 'clamav', $3)`,
      [docInsert.rows[0]!.id, `documents/survey_job/${msJobId}/layup.pdf`, coordId],
    )

    // Submit for review now succeeds; ship is still in_service
    let subMs = await router.fetch(
      postForm(routes.jobs.submitReview.href({ id: msJobId }), coordSession, {
        row_version: '2',
        reason: 'Clean doc attached',
      }),
    )
    assert.equal(subMs.status, 302)

    let shipBefore = await adminPool.query<{ status: string }>(`select status from fleet.ship where id = $1`, [shipId])
    assert.equal(shipBefore.rows[0]!.status, 'in_service')

    // Manager approves -> ship atomically updates to laid_up
    let approveMs = await router.fetch(
      postForm(routes.jobs.review.href({ id: msJobId }), mgrSession, {
        row_version: '3',
        decision: 'approve',
        reason: 'Verified owner lay-up letter',
      }),
    )
    assert.equal(approveMs.status, 302)

    let shipAfter = await adminPool.query<{ status: string }>(`select status from fleet.ship where id = $1`, [shipId])
    assert.equal(shipAfter.rows[0]!.status, 'laid_up')
  })

  it('Phases 4 & 5: attendance, billing milestone, finding postpone/close, and PAC / Newbuilding / MC Testing streams', async () => {
    // ADR-0039 R11: attendance cannot be added after job is completed (without open draft report)
    let attRes = await router.fetch(
      postForm(routes.jobs.attendance.href({ id: surveyJobId }), jrSurvSession, {
        attendance_mode: 'onboard_afloat',
        utc_offset_minutes: '480',
        attended_from: '2027-02-02T09:00',
        attended_to: '2027-02-02T14:00',
        location_detail: 'Shanghai Berth 3',
      }),
    )
    assert.equal(attRes.status, 303)
    assert.ok((attRes.headers.get('location') ?? '').includes('error='))

    let attProblemRes = await router.fetch(
      postForm(
        routes.jobs.attendance.href({ id: surveyJobId }),
        jrSurvSession,
        {
          attendance_mode: 'onboard_afloat',
          utc_offset_minutes: '480',
          attended_from: '2027-02-02T09:00',
          attended_to: '2027-02-02T14:00',
          location_detail: 'Shanghai Berth 3',
        },
        { Accept: 'application/problem+json' },
      ),
    )
    assert.ok(attProblemRes.status === 400 || attProblemRes.status === 422, `Expected 400/422, got ${attProblemRes.status}`)

    let billRes = await router.fetch(
      postForm(routes.jobs.billing.href({ id: surveyJobId }), mgrSession, {
        fee_type: 'attendance_hourly',
        amount: '1500.00',
        currency: 'USD',
        description: '5h onboard attendance',
      }),
    )
    assert.equal(billRes.status, 302)

    // Seed a finding, postpone it, and close it via approved MS job
    let fcRes = await adminPool.query<{ id: string }>(
      `insert into fleet.finding_comment (ship_id, org_id, finding_type, date_issued, due_date, status, subject, body, created_by)
       values ($1, $2, 'C', current_date, current_date + 30, 'A', 'Auxiliary pump seal leak', 'Repair within 30 days', $3)
       returning id`,
      [shipId, orgId, srSurvId],
    )
    let findingId = fcRes.rows[0]!.id

    let postponeRes = await router.fetch(
      postForm(routes.jobs.findingPostpone.href({ id: findingId }), srSurvSession, {
        new_due_date: '2027-04-01',
        reason: 'Spares on order',
        risk_mitigation: 'Standby pump operational and monitored daily',
      }),
    )
    assert.equal(postponeRes.status, 200)

    let closeRes = await router.fetch(
      postForm(routes.jobs.findingClose.href({ id: findingId }), srSurvSession, {
        closing_job_id: msJobId,
        reason: 'Closed per verified evidence',
      }),
    )
    assert.equal(closeRes.status, 200)

    // Phase 5: Newbuilding parent + child sub-job, MC Testing org-scoped job
    let nbParentRes = await router.fetch(
      postForm(routes.jobs.create.href(), mgrSession, {
        job_type: 'newbuilding',
        office_unit_id: shaUnitId,
        ship_id: shipId,
        org_id: orgId,
        description: 'NB Hull 101 Master Project',
        reason: 'Open NB project',
      }),
    )
    assert.equal(nbParentRes.status, 302)
    let nbParentId = (nbParentRes.headers.get('location') || '').split('/').pop()!

    let nbChildRes = await router.fetch(
      postForm(routes.jobs.create.href(), mgrSession, {
        job_type: 'newbuilding',
        office_unit_id: shaUnitId,
        parent_job_id: nbParentId,
        description: 'NB Hull 101 Sea Trial Stage',
        reason: 'Open stage sub-job',
      }),
    )
    assert.equal(nbChildRes.status, 302)

    let mcRes = await router.fetch(
      postForm(routes.jobs.create.href(), mgrSession, {
        job_type: 'mc_testing',
        office_unit_id: shaUnitId,
        org_id: orgId,
        description: 'Steel plate ultrasonic batch test',
        reason: 'Factory testing',
      }),
    )
    assert.equal(mcRes.status, 302)
  })

  it('Station manager (int_manager) can triage and accept a submitted survey request', async () => {
    let createRes = await router.fetch(
      postForm(routes.requests.create.href(), extSession, {
        request_kind: 'ship',
        ship_id: shipId,
        org_id: orgId,
        port_name: 'Shanghai',
        port_country: 'CN',
        port_code: 'CNSHA',
        estimated_arrival: '2027-03-01T08:00',
        estimated_departure: '2027-03-03T18:00',
        survey_types: ['SC-I'],
        scope_description: 'Manager triage test',
        submit_action: 'submit',
      }),
    )
    assert.equal(createRes.status, 302)
    let mgrReqId = (createRes.headers.get('location') || '').split('/').pop()!

    let acceptRes = await router.fetch(
      postForm(routes.triage.accept.href({ id: mgrReqId }), mgrSession, {
        reason: 'Accepted by station manager',
      }),
    )
    assert.equal(acceptRes.status, 302)

    let jobRow = await adminPool.query<{ id: string }>(
      `select id from survey.job where survey_request_id = $1 and job_type = 'survey'`,
      [mgrReqId],
    )
    let jobId = jobRow.rows[0]!.id

    // Dual assign with jrSurv as Lead and srSurv as Designated Reviewer
    let assignRes = await router.fetch(
      postForm(routes.jobs.assign.href({ id: jobId }), mgrSession, {
        row_version: '1',
        lead_user_id: jrSurvId,
        reviewer_user_id: srSurvId,
        reason: 'Assign lead surveyor for participant test',
      }),
    )
    assert.equal(assignRes.status, 302)

    // Lead surveyor sees participant assignment form on ?section=participants
    let leadPage = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: jobId })}?section=participants`, {
        headers: { Cookie: jrSurvSession.cookie },
      }),
    )
    assert.equal(leadPage.status, 200)
    let leadHtml = await leadPage.text()
    assert.ok(leadHtml.includes(routes.jobs.participantSet.href({ id: jobId })), 'Lead surveyor sees participant assignment form')

    // Non-lead surveyor (srSurv) does NOT see participant form and is denied POST /jobs/:id/participants (403)
    let nonLeadPage = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: jobId })}?section=participants`, {
        headers: { Cookie: srSurvSession.cookie },
      }),
    )
    assert.equal(nonLeadPage.status, 200)
    let nonLeadHtml = await nonLeadPage.text()
    assert.ok(!nonLeadHtml.includes(routes.jobs.participantSet.href({ id: jobId })), 'Non-lead surveyor does not see participant assignment form')

    let nonLeadPost = await router.fetch(
      postForm(routes.jobs.participantSet.href({ id: jobId }), srSurvSession, {
        user_id: coordId,
        participant_role: 'participant',
        reason: 'Non-lead surveyor attempt',
      }),
    )
    assert.equal(nonLeadPost.status, 403)

    // Lead surveyor CAN assign a Survey Participant (co-surveyor)
    let leadAddRes = await router.fetch(
      postForm(routes.jobs.participantSet.href({ id: jobId }), jrSurvSession, {
        user_id: coordId,
        participant_role: 'participant',
        reason: 'Lead surveyor adding co-participant',
        return_to: `${routes.surveys.detail.href({ id: jobId })}?section=participants`,
      }),
    )
    assert.equal(leadAddRes.status, 302)

    let partCheck = await adminPool.query<{ is_trainee: boolean; is_monitor: boolean }>(
      `select is_trainee, is_monitor from survey.job_participant where job_id = $1 and user_id = $2`,
      [jobId, coordId],
    )
    assert.equal(partCheck.rows.length, 1)
    assert.equal(partCheck.rows[0]!.is_trainee, false)
    assert.equal(partCheck.rows[0]!.is_monitor, false)

    // SoD guards still hold when Lead surveyor calls participantSet:
    // 1) Reviewer cannot be participant
    let revAsPart = await router.fetch(
      postForm(routes.jobs.participantSet.href({ id: jobId }), jrSurvSession, {
        user_id: srSurvId,
        participant_role: 'participant',
        reason: 'Reviewer overlap attempt',
      }),
    )
    assert.equal(revAsPart.status, 403)

    // 2) Lead cannot assign self as monitor
    let selfMon = await router.fetch(
      postForm(routes.jobs.participantSet.href({ id: jobId }), jrSurvSession, {
        user_id: jrSurvId,
        participant_role: 'monitor',
        reason: 'Self monitoring attempt',
      }),
    )
    assert.equal(selfMon.status, 403)

    // Job info dates/location form uses row_version and POST /jobs/:id/dates updates job
    let infoRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: jobId })}?section=job_info`, {
        headers: { Cookie: jrSurvSession.cookie },
      }),
    )
    assert.equal(infoRes.status, 200)
    let infoHtml = await infoRes.text()
    assert.ok(infoHtml.includes(`action="${routes.jobs.updateDates.href({ id: jobId })}"`))
    assert.ok(!infoHtml.includes('name="expected_row_version"'), 'Dates form must submit row_version, not expected_row_version')

    let datesRes = await router.fetch(
      postForm(routes.jobs.updateDates.href({ id: jobId }), jrSurvSession, {
        row_version: '2',
        commenced_date: '2027-03-01',
        completed_date: '2027-03-03',
        location: 'Shanghai Yangshan',
        return_to: `${routes.surveys.detail.href({ id: jobId })}?section=job_info`,
      }),
    )
    assert.equal(datesRes.status, 302)

    let jobDatesRow = await adminPool.query<{
      commenced_date: string | null
      completed_date: string | null
      location: string | null
      row_version: number
    }>(
      `select commenced_date::text, completed_date::text, location, row_version from survey.job where id = $1`,
      [jobId],
    )
    assert.equal(jobDatesRow.rows[0]!.commenced_date, '2027-03-01')
    assert.equal(jobDatesRow.rows[0]!.completed_date, '2027-03-03')
    assert.equal(jobDatesRow.rows[0]!.location, 'Shanghai Yangshan')
    assert.equal(jobDatesRow.rows[0]!.row_version, 3)

    let badDatesRes = await router.fetch(
      postForm(routes.jobs.updateDates.href({ id: jobId }), jrSurvSession, {
        row_version: '3',
        commenced_date: '2027-03-05',
        completed_date: '2027-03-03',
      }),
    )
    assert.equal(badDatesRes.status, 422)
  })

  it('renders Class Admission & Regulatory Applicability summary card on /surveys/:id?section=job_info only when OCC-TOCA or OCC-COF is in scope', async () => {
    // Create a clean survey job on shipId (initially with no OCC-TOCA / OCC-COF lines)
    let createRes = await router.fetch(
      postForm(routes.jobs.create.href(), mgrSession, {
        job_type: 'survey',
        office_unit_id: shaUnitId,
        ship_id: shipId,
        description: 'Conditional TOCA/COF summary card test',
        reason: 'Test conditional card rendering',
      }),
    )
    assert.equal(createRes.status, 302)
    let loc = createRes.headers.get('location') ?? ''
    let tocaJobId = loc.split('/').pop()!
    assert.ok(tocaJobId.length === 36)

    // 1. Without OCC-TOCA / OCC-COF in surveyLines, the summary card must NOT render
    let beforeRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: tocaJobId })}?section=job_info`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(beforeRes.status, 200)
    let beforeHtml = await beforeRes.text()
    assert.ok(!beforeHtml.includes('id="job-toca-cof-heading"'), 'Card must be hidden when neither OCC-TOCA nor OCC-COF is in scope')

    // 2. Insert an OCC-TOCA survey line into the job scope
    let catRes = await adminPool.query<{ id: number }>(
      `select id from core.survey_audit_catalog where code = 'OCC-TOCA' limit 1`,
    )
    assert.equal(catRes.rows.length, 1, 'OCC-TOCA catalog entry must exist')
    let tocaCatalogId = catRes.rows[0]!.id

    await adminPool.query(
      `insert into survey.survey_line (job_id, survey_catalog_id, description, execution_status)
       values ($1, $2, 'Transfer of Class / Admission Survey', 'scheduled')`,
      [tocaJobId, tocaCatalogId],
    )

    // 3. On section=job_info, the contextual summary card MUST render with deep-links to Vessel Profile
    let afterRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: tocaJobId })}?section=job_info`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(afterRes.status, 200)
    let afterHtml = await afterRes.text()
    assert.ok(afterHtml.includes('id="job-toca-cof-heading"'), 'Card must render when OCC-TOCA is in scope')
    assert.ok(!afterHtml.includes('Source Request:'), 'Removed redundant Source Request header button')
    assert.ok(!afterHtml.includes('Draft Preview HTML'), 'Removed redundant Draft Preview HTML header button')
    assert.ok(!afterHtml.includes('&larr; Surveys'), 'Removed redundant back-to-Surveys header button')
    assert.ok(!afterHtml.includes('Manage Survey Scope'), 'Removed redundant Manage Survey Scope button from job_info')
    assert.ok(!afterHtml.includes('View Request '), 'Removed redundant View Request button from job_info')
    assert.ok(afterHtml.includes('Job Description:'), 'Job Description row is rendered inside job_info')
    assert.ok(afterHtml.includes('Update Job Description'), 'Job Description Edit dialog button is rendered inside job_info')
    assert.ok(afterHtml.includes('Update Location / Port'), 'Location / Port Edit dialog button is rendered inside job_info')
    assert.ok(afterHtml.includes('Update Start Date'), 'Start Date Edit dialog button is rendered inside job_info')
    assert.ok(afterHtml.includes('Update Completion Date'), 'Completion Date Edit dialog button is rendered inside job_info')
    assert.ok(!afterHtml.includes('Save Dates &amp; Location'), 'Inline Save Dates & Location form replaced by dialog editors')
    assert.ok(afterHtml.includes('OCC-TOCA'), 'Card must display OCC-TOCA scope badge')
    assert.ok(
      afterHtml.includes(`${routes.ships.detail.href({ id: shipId })}?view=admission#ship-admission-heading`),
      'Card must link to Vessel Profile Class Admission workspace',
    )
    assert.ok(
      afterHtml.includes(`${routes.ships.detail.href({ id: shipId })}?view=applicability#ship-applicability-heading`),
      'Card must link to Vessel Profile Regulatory Applicability panel',
    )

    // 4. On other sections (e.g. section=scope), the card must NOT render
    let scopeRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: tocaJobId })}?section=scope`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(scopeRes.status, 200)
    let scopeHtml = await scopeRes.text()
    assert.ok(!scopeHtml.includes('id="job-toca-cof-heading"'), 'Card must only render on section=job_info')
    assert.ok(!scopeHtml.includes('Update Job Description'), 'Job Description editor moved out of header into job_info only')
  })
})

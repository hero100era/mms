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

function postForm(
  path: string,
  session: TestUserSession,
  fields: Record<string, string>,
): Request {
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

describe('ADR-0039 Survey Job Reporting Workflow, Workbench, Admin & Client Portal', () => {
  let adminPool: Pool

  // Disjoint UUID prefix f3950000
  const orgId = 'f3950000-0000-0000-0000-000000000001'
  const shipId = 'f3950000-0000-0000-0000-000000000010'
  const extUserId = 'f3950000-0000-0000-0000-000000000021'
  const mgrId = 'f3950000-0000-0000-0000-000000000031'
  const jrLeadId = 'f3950000-0000-0000-0000-000000000032'
  const countersignerId = 'f3950000-0000-0000-0000-000000000033'
  const reviewerId = 'f3950000-0000-0000-0000-000000000034'
  const otherRelId = 'f3950000-0000-0000-0000-000000000035'

  let shaUnitId: string
  let extSession: TestUserSession
  let mgrSession: TestUserSession
  let jrLeadSession: TestUserSession
  let countersignerSession: TestUserSession
  let reviewerSession: TestUserSession
  let otherRelSession: TestUserSession

  let jobId: string
  let reportId: string

  const allUsers = [extUserId, mgrId, jrLeadId, countersignerId, reviewerId, otherRelId]

  async function cleanupTestData(ignoreErrors: boolean): Promise<void> {
    let run = async (sql: string, params?: unknown[]) => {
      let p = adminPool.query(sql, params)
      return ignoreErrors ? p.catch(() => {}) : p
    }
    let c = await adminPool.connect()
    try {
      await c.query('begin')
      await c.query("set local session_replication_role = 'replica'")
      await c.query(
        `delete from survey.job_report_event where job_report_id in (select id from survey.job_report where job_id in (select id from survey.job where ship_id = $1))`,
        [shipId],
      )
      await c.query(`delete from survey.job_review where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
      await c.query(`delete from fleet.survey_schedule_event where ship_id = $1`, [shipId])
      await c.query('commit')
    } finally {
      c.release()
    }
    await run(`delete from survey.checklist_entry where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.job_checklist where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.finding_line where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.certificate_line where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.survey_line where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.survey_statement where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.job_report where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.attendance_record where job_id in (select id from survey.job where ship_id = $1)`, [shipId])
    await run(`delete from survey.job where ship_id = $1`, [shipId])
    await run(`delete from fleet.certificate_endorsement where certificate_id in (select id from fleet.certificate where ship_id = $1)`, [shipId])
    await run(`delete from fleet.survey_audit where ship_id = $1`, [shipId])
    await run(`delete from fleet.survey_cycle where ship_id = $1`, [shipId])
    await run(`delete from fleet.finding_comment where ship_id = $1`, [shipId])
    await run(`delete from fleet.certificate where ship_id = $1`, [shipId])
    await run(`delete from fleet.ship_party where ship_id = $1`, [shipId])
    await run(`delete from fleet.ship where id = $1`, [shipId])
    await run(`delete from iam.session where user_id = any($1::uuid[])`, [allUsers])
    await run(`delete from qual.staff_qualification where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [allUsers])
    await run(`delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [allUsers])
    await run(`delete from iam.staff_position where user_id = any($1::uuid[]) or set_by = any($1::uuid[])`, [allUsers])
    await run(`delete from iam.org_membership where user_id = any($1::uuid[]) or org_id = $2`, [allUsers, orgId])
    await run(`delete from iam.app_user where id = any($1::uuid[])`, [allUsers])
    await run(`delete from party.organization where id = $1`, [orgId])
    await run(`delete from core.checklist_template_version where checklist_template_code = 'TST-DRF-1'`)
    await run(`delete from core.checklist_template where code = 'TST-DRF-1'`)
    await run(`delete from core.report_workflow_type where code = 'test_web_wf'`)
  }

  before(async () => {
    ensureTestJwtKey(import.meta.url)
    adminPool = new Pool({ connectionString: adminUrl })

    let uRes = await adminPool.query<{ id: string }>(`select id from core.org_unit where code = 'SHA' limit 1`)
    shaUnitId = uRes.rows[0]!.id

    await cleanupTestData(false)

    await adminPool.query(
      `insert into party.organization (id, name, org_type, status, responsible_office_unit_id)
       values ($1, 'ADR0039 Test Shipping Co', 'company', 'active', $2)`,
      [orgId, shaUnitId],
    )
    await adminPool.query(
      `insert into fleet.ship (id, imo_number, name, flag_code, type_iacs, type_mms, gross_tonnage, build_year, status, responsible_office_unit_id)
       values ($1, '9939501', 'MV Report Workflow Test', 'PA', 'BC', 'BC', 45000, 2022, 'in_service', $2)`,
      [shipId, shaUnitId],
    )
    await adminPool.query(
      `insert into fleet.ship_party (ship_id, org_id, party_role, valid)
       values ($1, $2, 'registered_owner', tstzrange(now() - interval '1 year', null))`,
      [shipId, orgId],
    )
    await adminPool.query(
      `insert into iam.app_user (id, kind, status, display_name, email, entra_tenant_id, entra_object_id) values
         ($1, 'external', 'active', 'Report Test Owner', 'adr39-ext@example.test', null, null),
         ($2, 'internal', 'active', 'Report Test Manager', 'adr39-mgr@mms.test', 'f3950000-0000-0000-0000-0000000000ff', 'f3950000-0000-0000-0000-000000000131'),
         ($3, 'internal', 'active', 'Report Test Junior Lead', 'adr39-jr@mms.test', 'f3950000-0000-0000-0000-0000000000ff', 'f3950000-0000-0000-0000-000000000132'),
         ($4, 'internal', 'active', 'Report Test Countersigner', 'adr39-cs@mms.test', 'f3950000-0000-0000-0000-0000000000ff', 'f3950000-0000-0000-0000-000000000133'),
         ($5, 'internal', 'active', 'Report Test Designated Reviewer', 'adr39-rev@mms.test', 'f3950000-0000-0000-0000-0000000000ff', 'f3950000-0000-0000-0000-000000000134'),
         ($6, 'internal', 'active', 'Report Test Other Releaser', 'adr39-oth@mms.test', 'f3950000-0000-0000-0000-0000000000ff', 'f3950000-0000-0000-0000-000000000135')`,
      allUsers,
    )
    await adminPool.query(
      `insert into iam.org_membership (user_id, org_id, member_role, valid, granted_by)
       values ($1, $2, 'requester', tstzrange(now() - interval '1 day', null), $3)`,
      [extUserId, orgId, mgrId],
    )
    await adminPool.query(
      `insert into iam.staff_position (user_id, unit_id, job_title_code, job_family, valid, reason, set_by) values
         ($1, $6, 'managers', 'management', tstzrange(now() - interval '1 day', null), 'ADR-0039 web test', $4),
         ($2, $6, 'junior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'ADR-0039 web test', $1),
         ($3, $6, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'ADR-0039 web test', $1),
         ($4, $6, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'ADR-0039 web test', $1),
         ($5, $6, 'senior_surveyors', 'survey', tstzrange(now() - interval '1 day', null), 'ADR-0039 web test', $1)`,
      [mgrId, jrLeadId, countersignerId, reviewerId, otherRelId, shaUnitId],
    )
    await adminPool.query(
      `insert into iam.role_assignment (user_id, db_role, scope_type, scope_unit_id, valid, source, granted_by, grant_reason) values
         ($1, 'int_manager', 'unit', $6, tstzrange(now() - interval '1 day', null), 'manual', $4, 'ADR-0039 web test'),
         ($2, 'int_surveyor', 'unit', $6, tstzrange(now() - interval '1 day', null), 'manual', $1, 'ADR-0039 web test'),
         ($3, 'int_surveyor', 'unit', $6, tstzrange(now() - interval '1 day', null), 'manual', $1, 'ADR-0039 web test'),
         ($4, 'int_surveyor', 'unit', $6, tstzrange(now() - interval '1 day', null), 'manual', $1, 'ADR-0039 web test'),
         ($5, 'int_surveyor', 'unit', $6, tstzrange(now() - interval '1 day', null), 'manual', $1, 'ADR-0039 web test')`,
      [mgrId, jrLeadId, countersignerId, reviewerId, otherRelId, shaUnitId],
    )
    for (let uid of [countersignerId, reviewerId, otherRelId]) {
      for (let qcode of ['survey.report.release', 'survey.report.countersign']) {
        await adminPool.query(
          `insert into qual.staff_qualification (user_id, qualification_code, status, valid, granted_by, grant_reason)
           values ($1, $2, 'active', tstzrange(now() - interval '1 day', null), $3, 'ADR-0039 web test')`,
          [uid, qcode, mgrId],
        )
      }
    }

    extSession = await createSession(extUserId, 'external', 'ext_user')
    mgrSession = await createSession(mgrId, 'internal', 'int_manager')
    jrLeadSession = await createSession(jrLeadId, 'internal', 'int_surveyor')
    countersignerSession = await createSession(countersignerId, 'internal', 'int_surveyor')
    reviewerSession = await createSession(reviewerId, 'internal', 'int_surveyor')
    otherRelSession = await createSession(otherRelId, 'internal', 'int_surveyor')
  })

  after(async () => {
    await cleanupTestData(true)
    await adminPool.end()
  })

  it('Admin can view checklist templates page and create/delete an unreferenced workflow type', async () => {
    let pageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.checklistTemplates.index.href()}`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(pageRes.status, 200)
    let html = await pageRes.text()
    assert.ok(html.includes('CLS-AS-01'))

    let createRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.workflowUpsert.href(), mgrSession, {
        code: 'test_web_wf',
        name: 'Test Web Workflow',
        job_type: 'survey',
        countersign_policy: 'never',
        review_policy: 'mandatory',
        release_action_code: 'survey.report.release',
        submit_deadline_days: '10',
      }),
    )
    assert.equal(createRes.status, 303)

    let delRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.workflowDelete.href(), mgrSession, {
        code: 'test_web_wf',
      }),
    )
    assert.equal(delRes.status, 303)
  })

  it('Legacy /admin/report-templates redirects and draft checklist templates accept sections and items', async () => {
    let legacyRes = await router.fetch(
      new Request('http://localhost:3000/admin/report-templates?template=CLS-AS-01', {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(legacyRes.status, 302)
    assert.equal(legacyRes.headers.get('location'), '/admin/checklist-templates?template=CLS-AS-01')

    let catRow = await adminPool.query<{ id: number }>(
      `select id from core.survey_audit_catalog order by id limit 1`,
    )
    let catalogId = String(catRow.rows[0]!.id)

    let tplRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.templateUpsert.href(), mgrSession, {
        code: 'tst-drf-1',
        name: 'Draft Checklist Test',
        survey_catalog_id: catalogId,
        version: '1.0',
      }),
    )
    assert.equal(tplRes.status, 303)
    assert.ok((tplRes.headers.get('location') ?? '').includes('template=TST-DRF-1'))

    let secRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.sectionUpsert.href(), mgrSession, {
        checklist_template_code: 'TST-DRF-1',
        code: 'SEC-1',
        section_number: '1',
        title: 'Test Hull Section',
      }),
    )
    assert.equal(secRes.status, 303)
    assert.ok(!(secRes.headers.get('location') ?? '').includes('error='))

    let secRow = await adminPool.query<{ id: number }>(
      `select cs.id
         from core.checklist_section cs
         join core.checklist_template_version v on v.id = cs.template_version_id
        where v.checklist_template_code = 'TST-DRF-1'
          and cs.code = 'SEC-1'`,
    )
    assert.equal(secRow.rows.length, 1)

    let secCondRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.sectionConditionUpsert.href(), mgrSession, {
        template_code: 'TST-DRF-1',
        section_id: String(secRow.rows[0]!.id),
        condition_type: 'vessel_type_iacs',
        condition_operator: 'eq',
        condition_value: 'BC',
      }),
    )
    assert.equal(secCondRes.status, 303)
    assert.ok(!(secCondRes.headers.get('location') ?? '').includes('error='))

    let spaceRow = await adminPool.query<{ code: string }>(`select code from core.space_type where is_active = true order by sort_order limit 1`)
    let sampleSpaceType = spaceRow.rows[0]?.code ?? ''

    let itemRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.itemUpsert.href(), mgrSession, {
        template_code: 'TST-DRF-1',
        section_id: String(secRow.rows[0]!.id),
        item_number: '1',
        code: 'ITM-1',
        content: 'Verify draft checklist item creation',
        completion_stage: 'before_approval',
        ...(sampleSpaceType ? { target_space_type: sampleSpaceType } : {}),
      }),
    )
    assert.equal(itemRes.status, 303)
    assert.ok(!(itemRes.headers.get('location') ?? '').includes('error='))

    let viewRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.checklistTemplates.index.href()}?template=TST-DRF-1&preview_ship_id=${encodeURIComponent(shipId)}`,
        {
          headers: { Cookie: mgrSession.cookie },
        },
      ),
    )
    assert.equal(viewRes.status, 200)
    let viewHtml = await viewRes.text()
    assert.ok(viewHtml.includes('Test Hull Section'))
    assert.ok(viewHtml.includes('Verify draft checklist item creation'))
    assert.ok(viewHtml.includes('vessel_type_iacs eq BC'))
    assert.ok(viewHtml.includes('Evaluation Reason'))

    let dupeSeedRows = await adminPool.query<{ checklist_template_code: string; norm_code: string }>(
      `select ctv.checklist_template_code, upper(btrim(ci.code)) as norm_code
         from core.checklist_item ci
         join core.checklist_section cs on cs.id = ci.section_id
         join core.checklist_template_version ctv on ctv.id = cs.template_version_id
        where cs.is_active is true
          and ci.is_active is true
          and nullif(btrim(coalesce(ci.code, '')), '') is not null
        group by ctv.id, ctv.checklist_template_code, upper(btrim(ci.code))
       having count(*) > 1`,
    )
    assert.deepEqual(dupeSeedRows.rows, [])

    let dupItemRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.itemUpsert.href(), mgrSession, {
        template_code: 'TST-DRF-1',
        section_id: String(secRow.rows[0]!.id),
        item_number: '2',
        code: 'itm-1',
        content: 'Duplicate code item to test publish validation',
        completion_stage: 'before_approval',
      }),
    )
    assert.equal(dupItemRes.status, 303)

    let verRow = await adminPool.query<{ id: string }>(
      `select id from core.checklist_template_version where checklist_template_code = 'TST-DRF-1' limit 1`,
    )
    await adminPool.query(`update core.checklist_template_version set created_by = null, updated_by = null where id = $1`, [verRow.rows[0]!.id])
    let pubDupRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.versionPublish.href(), mgrSession, {
        template_code: 'TST-DRF-1',
        version_id: verRow.rows[0]!.id,
      }),
    )
    assert.equal(pubDupRes.status, 303)
    let pubDupError = new URL(pubDupRes.headers.get('location') ?? '/', 'http://localhost:3000').searchParams.get('error') ?? ''
    assert.ok(pubDupError.includes('unique codes'), `Expected duplicate code error in redirect, got: ${pubDupError}`)

    let delTplRes = await router.fetch(
      postForm(routes.admin.checklistTemplates.templateDelete.href(), mgrSession, {
        code: 'TST-DRF-1',
      }),
    )
    assert.equal(delTplRes.status, 303)
  })

  it('End-to-end report workflow: open, edit, preview HTML, submit -> countersign -> review -> OD-1 release -> client portal', async () => {
    // 1. Manager creates survey job
    let createJobRes = await router.fetch(
      postForm(routes.jobs.create.href(), mgrSession, {
        job_type: 'survey',
        office_unit_id: shaUnitId,
        ship_id: shipId,
        org_id: orgId,
        description: 'Annual Class Survey (Web E2E)',
        reason: 'Open survey job',
      }),
    )
    assert.equal(createJobRes.status, 302)
    jobId = (createJobRes.headers.get('location') || '').split('/').pop()!

    // 2. Assign junior lead + senior reviewer
    let assignRes = await router.fetch(
      postForm(routes.jobs.assign.href({ id: jobId }), mgrSession, {
        row_version: '1',
        lead_user_id: jrLeadId,
        reviewer_user_id: reviewerId,
        reason: 'Dual assignment',
      }),
    )
    assert.equal(assignRes.status, 302)

    // 3. Lead starts job -> auto-opens rev 1 report
    let startRes = await router.fetch(
      postForm(routes.jobs.start.href({ id: jobId }), jrLeadSession, {
        row_version: '2',
        reason: 'Start survey',
      }),
    )
    assert.equal(startRes.status, 302)

    let repRow = await adminPool.query<{ id: string }>(
      `select id from survey.job_report where job_id = $1 and revision_no = 1`,
      [jobId],
    )
    reportId = repRow.rows[0]!.id
    assert.ok(reportId)

    // 4. Worklist renders open report
    let wlRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.worklist.href()}?scope=all`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(wlRes.status, 200)
    assert.ok((await wlRes.text()).includes('MV Report Workflow Test'))

    // 5. Add survey line, public + private findings, certificate line, and attendance
    let slRes = await router.fetch(
      postForm(routes.jobReports.surveyLineUpsert.href({ reportId }), jrLeadSession, {
        description: 'Annual Classification Survey',
        execution_status: 'completed',
        due_date: '2027-12-10',
      }),
    )
    assert.equal(slRes.status, 302)

    // Unlinked survey line with Default checklist surfaces a clear error back on scope instead of silent redirect
    let slRowRes = await adminPool.query<{ id: string }>(
      `select id from survey.survey_line where job_id = $1 order by created_at desc limit 1`,
      [jobId],
    )
    let unlinkedSlId = slRowRes.rows[0]!.id
    let scopeErrUrl = `${routes.surveys.detail.href({ id: jobId })}?section=scope`
    let emptyInitRes = await router.fetch(
      postForm(routes.jobReports.surveyLineInit.href({ reportId }), jrLeadSession, {
        survey_line_id: unlinkedSlId,
        checklist_template_code: '',
        return_to: `${routes.surveys.detail.href({ id: jobId })}?section=checklists`,
        error_return_to: scopeErrUrl,
      }),
    )
    assert.equal(emptyInitRes.status, 303)
    let emptyInitLoc = new URL(emptyInitRes.headers.get('location') ?? '/', 'http://localhost:3000')
    assert.equal(emptyInitLoc.pathname, routes.surveys.detail.href({ id: jobId }))
    assert.equal(emptyInitLoc.searchParams.get('section'), 'scope')
    assert.ok(emptyInitLoc.searchParams.get('error')?.includes('No published checklist template'))

    let errPageRes = await router.fetch(
      new Request(emptyInitLoc.toString(), { headers: { Cookie: jrLeadSession.cookie } }),
    )
    assert.equal(errPageRes.status, 200)
    assert.ok((await errPageRes.text()).includes('No published checklist template matches this survey item'))

    // Non-existent explicit template redirects with error for HTML form and 404 Problem Details for JSON
    let badTplRes = await router.fetch(
      postForm(routes.jobReports.surveyLineInit.href({ reportId }), jrLeadSession, {
        survey_line_id: unlinkedSlId,
        checklist_template_code: 'NO-SUCH-TEMPLATE',
        error_return_to: scopeErrUrl,
      }),
    )
    assert.equal(badTplRes.status, 303)
    let badTplLoc = new URL(badTplRes.headers.get('location') ?? '/', 'http://localhost:3000')
    assert.ok(badTplLoc.searchParams.get('error')?.includes('not found or has no published version'))

    let badTplJsonRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.surveyLineInit.href({ reportId })}`, {
        method: 'POST',
        headers: {
          Cookie: jrLeadSession.cookie,
          Accept: 'application/json',
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({
          _csrf: jrLeadSession.csrf,
          survey_line_id: unlinkedSlId,
          checklist_template_code: 'NO-SUCH-TEMPLATE',
        }),
      }),
    )
    assert.equal(badTplJsonRes.status, 404)

    // Verify CLS-AS-01 is mapped to CL-A (not B) in seeded templates
    let clsCatRes = await adminPool.query<{ code: string }>(
      `select sc.code
         from core.checklist_template ct
         join core.survey_audit_catalog sc on sc.id = ct.survey_catalog_id
        where ct.code = 'CLS-AS-01'`,
    )
    assert.equal(clsCatRes.rows[0]?.code, 'CL-A')

    let pubFindRes = await router.fetch(
      postForm(routes.jobReports.findingUpsert.href({ reportId }), jrLeadSession, {
        finding_type: 'C',
        is_private: 'false',
        subject: 'Public Hatch Coaming Wastage',
        body: 'Renew port coaming bracket',
        due_date: '2027-03-01',
        issued_onboard_at: '2026-12-10T10:00',
      }),
    )
    assert.equal(pubFindRes.status, 302)

    let privFindRes = await router.fetch(
      postForm(routes.jobReports.findingUpsert.href({ reportId }), jrLeadSession, {
        finding_type: 'M',
        is_private: 'true',
        subject: 'Secret Internal Note',
        body: 'Internal surveyor handover only',
      }),
    )
    assert.equal(privFindRes.status, 302)

    let clCertInsert = await adminPool.query<{ id: string }>(
      `insert into fleet.certificate (
         certificate_no, version, ship_id, org_id, status, issuing_society_code,
         cert_code, validity_type, category, internal_category, description, issue_date, expiry_date, is_active, created_by, updated_by
       ) values (
         900001, 1, $1, $2, 'V', 'RINA',
         'CL', 'F', 'IC', 'CL', 'Class Certificate', '2025-12-10', '2030-12-10', true, $3, $3
       ) returning id`,
      [shipId, orgId, jrLeadId],
    )
    let clCertId = clCertInsert.rows[0]!.id

    let certRes = await router.fetch(
      postForm(routes.jobReports.certificateUpsert.href({ reportId }), jrLeadSession, {
        action_code: 'EN',
        ref_certificate_id: clCertId,
        cert_code: 'CL',
        validity_type: 'F',
        category: 'IC',
        endorsement_slot: 'annual:1',
        description: 'Annual Endorsement',
        expiry_date: '2030-12-10',
        issued_onboard_at: '2026-12-10T11:00',
      }),
    )
    assert.equal(certRes.status, 302)

    let attRes = await router.fetch(
      postForm(routes.jobs.attendance.href({ id: jobId }), jrLeadSession, {
        attendance_mode: 'onboard_afloat',
        utc_offset_minutes: '480',
        attended_from: '2026-12-10T08:00',
        attended_to: '2026-12-10T16:00',
        location_detail: 'Shanghai Berth 5',
      }),
    )
    assert.equal(attRes.status, 302)

    // 6. Draft HTML preview has watermark
    let draftHtmlRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId })}?format=html`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(draftHtmlRes.status, 200)
    let draftHtml = await draftHtmlRes.text()
    assert.ok(draftHtml.includes('NOT OFFICIAL'))
    assert.ok(draftHtml.includes('Public Hatch Coaming Wastage'))

    // 7. Submit -> countersign_pending (row_version 1 -> 2)
    let subRes = await router.fetch(
      postForm(routes.jobReports.submit.href({ reportId }), jrLeadSession, {
        row_version: '1',
        reason: 'Completed onboard survey',
      }),
    )
    assert.equal(subRes.status, 302)

    // 8. Countersign -> under_review (row_version 2 -> 3)
    let csRes = await router.fetch(
      postForm(routes.jobReports.countersign.href({ reportId }), countersignerSession, {
        row_version: '2',
        decision: 'countersign',
        notes: 'Countersigned by senior surveyor',
      }),
    )
    assert.equal(csRes.status, 302)

    // 9. Reviewer approves -> approved (row_version 3 -> 4)
    let revRes = await router.fetch(
      postForm(routes.jobReports.review.href({ reportId }), reviewerSession, {
        row_version: '3',
        decision: 'approve',
        reason: 'Technical review satisfactory',
      }),
    )
    assert.equal(revRes.status, 302)

    // 10. OD-1: Another qualified releaser is rejected (403)
    let badRelRes = await router.fetch(
      postForm(routes.jobReports.release.href({ reportId }), otherRelSession, {
        row_version: '4',
        reason: 'Unauthorized release attempt',
      }),
    )
    assert.equal(badRelRes.status, 403)

    // 11. Designated reviewer releases atomically -> released (row_version 4 -> 5)
    let relRes = await router.fetch(
      postForm(routes.jobReports.release.href({ reportId }), reviewerSession, {
        row_version: '4',
        reason: 'Official release approved',
      }),
    )
    assert.equal(relRes.status, 302)

    // 12. Official HTML report has no watermark and includes Official Released Report
    let officialHtmlRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId })}?format=html`, {
        headers: { Cookie: reviewerSession.cookie },
      }),
    )
    assert.equal(officialHtmlRes.status, 200)
    let officialHtml = await officialHtmlRes.text()
    assert.ok(!officialHtml.includes('NOT OFFICIAL'))
    assert.ok(officialHtml.includes('Official Released Report'))

    // 13. Client portal shows released report with public finding, hiding private finding
    let portalRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.clientPortal.href()}`, {
        headers: { Cookie: extSession.cookie },
      }),
    )
    assert.equal(portalRes.status, 200)
    let portalHtml = await portalRes.text()
    assert.ok(portalHtml.includes('MV Report Workflow Test'))
    assert.ok(portalHtml.includes('Public Hatch Coaming Wastage'))
    assert.ok(!portalHtml.includes('Secret Internal Note'))
  })

  it('Dedicated stream routes render 2-column workspaces and redirect mismatched streams canonically', async () => {
    const streamIndexRoutes = [
      routes.surveys.index.href(),
      routes.audits.index.href(),
      routes.testing.index.href(),
      routes.approvals.index.href(),
      routes.newbuildings.index.href(),
      routes.msjobs.index.href(),
    ]
    for (let href of streamIndexRoutes) {
      let res = await router.fetch(
        new Request(`http://localhost:3000${href}`, {
          headers: { Cookie: mgrSession.cookie },
        }),
      )
      assert.equal(res.status, 200, `Stream list ${href} should return 200`)
    }

    // Unified 2-column survey workspace renders workflow stepper + report sections inline
    let surveyRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: jobId })}?section=findings`, {
        headers: { Cookie: reviewerSession.cookie },
      }),
    )
    assert.equal(surveyRes.status, 200)
    let surveyHtml = await surveyRes.text()
    assert.ok(!surveyHtml.includes('Survey Job Workflow'))
    assert.ok(!surveyHtml.includes('aria-label="Job Key Details"'))
    assert.ok(surveyHtml.includes('Workspace Sections'))
    assert.ok(surveyHtml.includes('Public Hatch Coaming Wastage'))

    // Mismatched stream route (/audits/:surveyJobId) redirects canonically to /surveys/:surveyJobId
    let mismatchRes = await router.fetch(
      new Request(`http://localhost:3000${routes.audits.detail.href({ id: jobId })}?section=findings`, {
        headers: { Cookie: reviewerSession.cookie },
      }),
    )
    assert.equal(mismatchRes.status, 302)
    assert.equal(
      mismatchRes.headers.get('location'),
      `${routes.surveys.detail.href({ id: jobId })}?section=findings`,
    )
  
    // 2-level left navigation groups & sub-sections render cleanly
    assert.ok(surveyHtml.includes('Information'))
    assert.ok(surveyHtml.includes('Survey Preparation'))
    assert.ok(surveyHtml.includes('Survey Execution'))
    assert.ok(surveyHtml.includes('Statement'))
    assert.ok(surveyHtml.includes('Job Conclusion'))
    assert.ok(surveyHtml.includes('Statement of Fees'))

    // Dedicated sub-sections: statement, ship_info, report_hours
    let stmtPageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: jobId })}?section=statement`, {
        headers: { Cookie: reviewerSession.cookie },
      }),
    )
    assert.equal(stmtPageRes.status, 200)
    let stmtPageHtml = await stmtPageRes.text()
    assert.ok(stmtPageHtml.includes('Onboard Survey Statement'))
    assert.ok(!stmtPageHtml.includes('Preview Draft Statement (Watermarked)'))
    assert.ok(stmtPageHtml.includes('Public Hatch Coaming Wastage'))
    assert.ok(!stmtPageHtml.includes('Secret Internal Note'))

    let shipInfoRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: jobId })}?section=ship_info`, {
        headers: { Cookie: reviewerSession.cookie },
      }),
    )
    assert.equal(shipInfoRes.status, 200)
    assert.ok((await shipInfoRes.text()).includes('Vessel Particulars'))

    let hoursRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: jobId })}?section=report_hours`, {
        headers: { Cookie: reviewerSession.cookie },
      }),
    )
    assert.equal(hoursRes.status, 200)
    assert.ok((await hoursRes.text()).includes('Report Hours &amp; Field Attendance'))

    // Printable Onboard Survey Statement (?format=statement) hides private findings
    let stmtHtmlRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId })}?format=statement`, {
        headers: { Cookie: reviewerSession.cookie },
      }),
    )
    assert.equal(stmtHtmlRes.status, 200)
    let stmtHtml = await stmtHtmlRes.text()
    assert.ok(stmtHtml.includes('Onboard Survey Statement'))
    assert.ok(!stmtHtml.includes('DRAFT PREVIEW — NOT ISSUED ONBOARD'))
    assert.ok(!stmtHtml.includes('Secret Internal Note'))
  })

  it('Survey Scope manages periodical (fleet.survey_audit) and non-periodical surveys on survey.survey_line before and during draft report', async () => {
    // Seed a periodical survey_audit on the test vessel
    let catRow = await adminPool.query<{ id: number }>(
      `select id from core.survey_audit_catalog where item_kind = 'survey' and is_periodical = true order by id asc limit 1`,
    )
    let npCatRow = await adminPool.query<{ id: number }>(
      `select id from core.survey_audit_catalog where item_kind = 'survey' and is_periodical = false order by id asc limit 1`,
    )
    let perCatId = catRow.rows[0]?.id ?? null
    let npCatId = npCatRow.rows[0]?.id ?? null

    let saInsert = await adminPool.query<{ id: string }>(
      `insert into fleet.survey_audit (
         ship_id, org_id, survey_catalog_id, description,
         last_held_date, place_held, due_date, window_from, window_to,
         schedule_status, is_active, created_by
       ) values (
         $1, $2, $3, 'Annual Hull Periodical Survey',
         '2025-12-10', 'Singapore', '2026-12-10', '2026-09-10', '2027-03-10',
         'D', true, $4
       ) returning id`,
      [shipId, orgId, perCatId, mgrSession.userId],
    )
    let saId = saInsert.rows[0]!.id

    // Create a fresh draft survey job (no report opened yet)
    let createRes = await router.fetch(
      postForm(routes.jobs.create.href(), mgrSession, {
        job_type: 'survey',
        office_unit_id: shaUnitId,
        ship_id: shipId,
        org_id: orgId,
        description: 'Scope Management Test Job',
        reason: 'Test survey scope management',
      }),
    )
    assert.equal(createRes.status, 302)
    let scopeJobId = (createRes.headers.get('location') || '').split('/').pop()!

    // 1. Add Periodical Survey from vessel schedule
    let addPerRes = await router.fetch(
      postForm(routes.jobs.scopeUpsert.href({ id: scopeJobId }), mgrSession, {
        survey_audit_id: saId,
        execution_status: 'scheduled',
        credit_periodical: 'true',
        return_to: `${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`,
      }),
    )
    assert.equal(addPerRes.status, 302)

    // Duplicate periodical survey_audit_id on same job is rejected (303 flash for HTML, 409 for JSON/Problem)
    let dupPerRes = await router.fetch(
      postForm(routes.jobs.scopeUpsert.href({ id: scopeJobId }), mgrSession, {
        survey_audit_id: saId,
        execution_status: 'scheduled',
        credit_periodical: 'true',
      }),
    )
    assert.equal(dupPerRes.status, 303)
    assert.ok((dupPerRes.headers.get('location') ?? '').includes('error='))

    let dupPerReq = postForm(routes.jobs.scopeUpsert.href({ id: scopeJobId }), mgrSession, {
      survey_audit_id: saId,
      execution_status: 'scheduled',
      credit_periodical: 'true',
    })
    dupPerReq.headers.set('Accept', 'application/problem+json')
    let dupPerProblemRes = await router.fetch(dupPerReq)
    assert.equal(dupPerProblemRes.status, 409)

    // 2. Add Non-Periodical Survey from catalog + custom description
    let addNpRes = await router.fetch(
      postForm(routes.jobs.scopeUpsert.href({ id: scopeJobId }), mgrSession, {
        ...(npCatId ? { survey_catalog_id: String(npCatId) } : {}),
        description: 'Damage Survey — Port Bow Shell Plating',
        execution_status: 'scheduled',
        credit_periodical: 'false',
        return_to: `${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`,
      }),
    )
    assert.equal(addNpRes.status, 302)

    // 3. Render ?section=scope and verify both periodical and non-periodical lines appear
    let scopePageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`, {
        headers: { Cookie: mgrSession.cookie },
      }),
    )
    assert.equal(scopePageRes.status, 200)
    let scopeHtml = await scopePageRes.text()
    assert.ok(scopeHtml.includes('Current Job Survey Scope'))
    assert.ok(scopeHtml.includes('Annual Hull Periodical Survey'))
    assert.ok(scopeHtml.includes('Damage Survey — Port Bow Shell Plating'))
    assert.ok(scopeHtml.includes('In Scope'))
    assert.ok(scopeHtml.includes('Add Non-Periodical / Occasional Survey'))

    // 4. Remove the non-periodical survey line
    let linesRes = await adminPool.query<{ id: string; survey_audit_id: string | null; credit_periodical: boolean }>(
      `select id, survey_audit_id, credit_periodical from survey.survey_line where job_id = $1`,
      [scopeJobId],
    )
    assert.equal(linesRes.rows.length, 2)
    let npLine = linesRes.rows.find((r) => r.survey_audit_id === null)!
    let perLine = linesRes.rows.find((r) => r.survey_audit_id === saId)!
    assert.ok(npLine && perLine)
    assert.equal(npLine.credit_periodical, false)
    assert.equal(perLine.credit_periodical, true)

    let remRes = await router.fetch(
      postForm(routes.jobs.scopeRemove.href({ id: scopeJobId }), mgrSession, {
        survey_line_id: npLine.id,
        return_to: `${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`,
      }),
    )
    assert.equal(remRes.status, 302)

    let afterRem = await adminPool.query<{ id: string }>(
      `select id from survey.survey_line where job_id = $1`,
      [scopeJobId],
    )
    assert.equal(afterRem.rows.length, 1)
    assert.equal(afterRem.rows[0]!.id, perLine.id)

    // 5. Add an unscheduled periodical survey in advance (part-held commencement) -> auto-creates & links fleet.survey_audit
    let unschedCatRes = await adminPool.query<{ id: number }>(
      `select id from core.survey_audit_catalog
        where is_periodical is true
          and item_kind = 'survey'
          and id not in (select coalesce(survey_catalog_id, -1) from fleet.survey_audit where ship_id = (select ship_id from survey.job where id = $1))
        order by id limit 1`,
      [scopeJobId],
    )
    let unschedCatId = unschedCatRes.rows[0]?.id
    if (unschedCatId) {
      let addAdvRes = await router.fetch(
        postForm(routes.jobs.scopeUpsert.href({ id: scopeJobId }), mgrSession, {
          survey_catalog_id: String(unschedCatId),
          advance_mode: 'partial',
          advance_reason: 'Owner request — aligned with dry-docking',
          return_to: `${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`,
        }),
      )
      assert.equal(addAdvRes.status, 302)

      let advRowRes = await adminPool.query<{
        survey_audit_id: string | null
        execution_status: string | null
        credit_periodical: boolean
        is_advance_survey: boolean
        advance_reason: string | null
      }>(
        `select survey_audit_id, execution_status::text, credit_periodical, is_advance_survey, advance_reason
           from survey.survey_line
          where job_id = $1 and survey_catalog_id = $2`,
        [scopeJobId, unschedCatId],
      )
      assert.equal(advRowRes.rows.length, 1)
      assert.ok(advRowRes.rows[0]!.survey_audit_id, 'Auto-created fleet.survey_audit should be linked')
      assert.equal(advRowRes.rows[0]!.execution_status, 'partial')
      assert.equal(advRowRes.rows[0]!.credit_periodical, false)
      assert.equal(advRowRes.rows[0]!.is_advance_survey, true)
      assert.equal(advRowRes.rows[0]!.advance_reason, 'Owner request — aligned with dry-docking')

      let advScopeRes = await router.fetch(
        new Request(`http://localhost:3000${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`, {
          headers: { Cookie: mgrSession.cookie },
        }),
      )
      assert.equal(advScopeRes.status, 200)
      let advScopeHtml = await advScopeRes.text()
      assert.ok(advScopeHtml.includes('Advance (Early)'))
      assert.ok(advScopeHtml.includes('Owner request — aligned with dry-docking'))
    }

    // 6. Add an unscheduled periodical survey with advance_mode = report_only -> no fleet.survey_audit created,
    //    yet Panel 1 still classifies it as Periodical with Report Only toggle
    let roCatRes = await adminPool.query<{ id: number }>(
      `select id from core.survey_audit_catalog
        where is_periodical is true
          and item_kind = 'survey'
          and id not in (select coalesce(survey_catalog_id, -1) from fleet.survey_audit where ship_id = (select ship_id from survey.job where id = $1))
          and id not in (select coalesce(survey_catalog_id, -1) from survey.survey_line where job_id = $1)
        order by id limit 1`,
      [scopeJobId],
    )
    let roCatId = roCatRes.rows[0]?.id
    if (roCatId) {
      let addRoRes = await router.fetch(
        postForm(routes.jobs.scopeUpsert.href({ id: scopeJobId }), mgrSession, {
          survey_catalog_id: String(roCatId),
          advance_mode: 'report_only',
          return_to: `${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`,
        }),
      )
      assert.equal(addRoRes.status, 302)

      let roRowRes = await adminPool.query<{
        survey_audit_id: string | null
        credit_periodical: boolean
        is_advance_survey: boolean
        advance_mode: string | null
      }>(
        `select survey_audit_id, credit_periodical, is_advance_survey, advance_mode
           from survey.survey_line
          where job_id = $1 and survey_catalog_id = $2`,
        [scopeJobId, roCatId],
      )
      assert.equal(roRowRes.rows.length, 1)
      assert.equal(roRowRes.rows[0]!.survey_audit_id, null)
      assert.equal(roRowRes.rows[0]!.credit_periodical, false)
      assert.equal(roRowRes.rows[0]!.is_advance_survey, false)
      assert.equal(roRowRes.rows[0]!.advance_mode, null)

      let roScopeRes = await router.fetch(
        new Request(`http://localhost:3000${routes.surveys.detail.href({ id: scopeJobId })}?section=scope`, {
          headers: { Cookie: mgrSession.cookie },
        }),
      )
      assert.equal(roScopeRes.status, 200)
      let roScopeHtml = await roScopeRes.text()
      assert.ok(roScopeHtml.includes('Not on vessel schedule (Report Only)'))
      assert.ok(roScopeHtml.includes('No (Report Only)'))
      assert.ok(roScopeHtml.includes('Report Only (Do Not Add to Ship Status)'))
    }
  })

  it('CL-A scope Default checklist option shows CLS-AS-01 and initializes checklist entries when published', async () => {
    let prevTpl = await adminPool.query<{ status: string }>(
      `select status::text from core.checklist_template where code = 'CLS-AS-01'`,
    )
    let prevVer = await adminPool.query<{ id: string; status: string; published_at: string | null }>(
      `select id, status::text, published_at::text from core.checklist_template_version where checklist_template_code = 'CLS-AS-01' and version_number = 1`,
    )
    let claCatRes = await adminPool.query<{ id: number }>(
      `select id from core.survey_audit_catalog where code = 'CL-A' limit 1`,
    )
    let claCatId = claCatRes.rows[0]!.id

    try {
      await adminPool.query(`update core.checklist_template set status = 'published' where code = 'CLS-AS-01'`)
      await adminPool.query(
        `update core.checklist_template_version set status = 'published', published_at = coalesce(published_at, now()) where checklist_template_code = 'CLS-AS-01' and version_number = 1`,
      )

      let createRes = await router.fetch(
        postForm(routes.jobs.create.href(), mgrSession, {
          job_type: 'survey',
          office_unit_id: shaUnitId,
          ship_id: shipId,
          org_id: orgId,
          description: 'CL-A Default Init Test Job',
          reason: 'Verify CL-A default checklist initialization',
        }),
      )
      assert.equal(createRes.status, 302)
      let claJobId = (createRes.headers.get('location') || '').split('/').pop()!

      let assignRes = await router.fetch(
        postForm(routes.jobs.assign.href({ id: claJobId }), mgrSession, {
          row_version: '1',
          lead_user_id: jrLeadId,
          reviewer_user_id: reviewerId,
          reason: 'Assign CL-A test',
        }),
      )
      assert.equal(assignRes.status, 302)

      let startRes = await router.fetch(
        postForm(routes.jobs.start.href({ id: claJobId }), jrLeadSession, {
          row_version: '2',
          reason: 'Start CL-A test',
        }),
      )
      assert.equal(startRes.status, 302)

      let repRow = await adminPool.query<{ id: string }>(
        `select id from survey.job_report where job_id = $1 and revision_no = 1`,
        [claJobId],
      )
      let claReportId = repRow.rows[0]!.id

      let addClaRes = await router.fetch(
        postForm(routes.jobs.scopeUpsert.href({ id: claJobId }), jrLeadSession, {
          survey_catalog_id: String(claCatId),
          execution_status: 'scheduled',
          return_to: `${routes.surveys.detail.href({ id: claJobId })}?section=scope`,
        }),
      )
      assert.equal(addClaRes.status, 302)

      let scopeRes = await router.fetch(
        new Request(`http://localhost:3000${routes.surveys.detail.href({ id: claJobId })}?section=scope`, {
          headers: { Cookie: jrLeadSession.cookie },
        }),
      )
      assert.equal(scopeRes.status, 200)
      let scopeHtml = await scopeRes.text()
      assert.ok(scopeHtml.includes('Default (CLS-AS-01)'), 'Scope dropdown should show Default (CLS-AS-01) for CL-A')

      let slRow = await adminPool.query<{ id: string }>(
        `select id from survey.survey_line where job_id = $1 and survey_catalog_id = $2`,
        [claJobId, claCatId],
      )
      let claSlId = slRow.rows[0]!.id

      let initRes = await router.fetch(
        postForm(routes.jobReports.surveyLineInit.href({ reportId: claReportId }), jrLeadSession, {
          survey_line_id: claSlId,
          checklist_template_code: '',
          return_to: `${routes.surveys.detail.href({ id: claJobId })}?section=checklists`,
          error_return_to: `${routes.surveys.detail.href({ id: claJobId })}?section=scope`,
        }),
      )
      assert.equal(initRes.status, 303)
      let initLoc = new URL(initRes.headers.get('location') ?? '/', 'http://localhost:3000')
      assert.equal(initLoc.searchParams.get('section'), 'checklists')
      assert.ok(initLoc.searchParams.get('message')?.includes('Initialized checklist from CLS-AS-01'))

      let jcRes = await adminPool.query<{ template_code: string }>(
        `select template_code from survey.job_checklist where survey_line_id = $1`,
        [claSlId],
      )
      assert.equal(jcRes.rows[0]?.template_code, 'CLS-AS-01')

      // Verify certificate action form UX:
      // 1. Auto-calculated Endorsement Slot on EN & no Amended Expiry Date input
      // 2. No Updated Expiry Date on EX and no Amended Expiry Date on S
      // 3. Action form card renders BELOW the Active Vessel Certificates (Register) table
      let certRow = await adminPool.query<{ id: string }>(
        `select id from fleet.certificate where ship_id = $1 and is_active is true and validity_type = 'F' limit 1`,
        [shipId],
      )
      if (certRow.rows[0]) {
        let vcId = certRow.rows[0].id
        let enPage = await router.fetch(
          new Request(
            `http://localhost:3000${routes.surveys.detail.href({ id: claJobId })}?section=certificates&vessel_cert=${vcId}&cert_action=EN`,
            { headers: { Cookie: jrLeadSession.cookie } },
          ),
        )
        assert.equal(enPage.status, 200)
        let enHtml = await enPage.text()
        assert.ok(enHtml.includes('id="vc-slot"'), 'EN form should render overridable Endorsement Slot select')
        assert.ok(
          enHtml.includes('Auto-selected from job survey scope'),
          'EN form should indicate auto-selected slot reason',
        )
        assert.ok(!enHtml.includes('Amended Expiry Date'), 'EN form should not show manual Amended Expiry Date input')

        // Mid-cycle TOCA vessel with zero prior endorsements: expiry_date ~2 years ahead should auto-select Year 3 (not Year 1)
        let tocaExpDate = new Date()
        tocaExpDate.setUTCFullYear(tocaExpDate.getUTCFullYear() + 2)
        let tocaExpIso = tocaExpDate.toISOString().slice(0, 10)
        let tocaCert = await adminPool.query<{ id: string }>(
          `insert into fleet.certificate (
             certificate_no, version, ship_id, org_id, status, issuing_society_code,
             cert_code, validity_type, category, internal_category, description, issue_date, expiry_date, is_active, created_by, updated_by
           ) values (
             900099, 1, $1, $2, 'V', 'RINA',
             'BWM', 'F', 'IC', 'ST', 'TOCA Mid-Cycle BWM Certificate', '2026-01-01', $3::date, true, $4, $4
           ) returning id`,
          [shipId, orgId, tocaExpIso, jrLeadId],
        )
        let tocaCertId = tocaCert.rows[0]!.id
        let tocaPage = await router.fetch(
          new Request(
            `http://localhost:3000${routes.surveys.detail.href({ id: claJobId })}?section=certificates&vessel_cert=${tocaCertId}&cert_action=EN`,
            { headers: { Cookie: jrLeadSession.cookie } },
          ),
        )
        assert.equal(tocaPage.status, 200)
        let tocaHtml = await tocaPage.text()
        assert.ok(
          tocaHtml.includes('value="annual:3" selected'),
          'TOCA mid-cycle certificate with no prior endorsements should auto-select Year 3 from expiry cycle',
        )
        assert.ok(
          tocaHtml.includes('value="intermediate:3"'),
          'TOCA mid-cycle certificate should still allow overriding to Year 3 Intermediate',
        )
        let registerIdx = enHtml.indexOf('Active Vessel Certificates (Register)')
        let tableEndIdx = enHtml.indexOf('</table>', registerIdx)
        let formIdx = enHtml.indexOf('id="vessel-cert-action-form"')
        assert.ok(registerIdx > -1 && tableEndIdx > registerIdx && formIdx > tableEndIdx, 'Action form should render below the Active Vessel Certificates table')

        let exPage = await router.fetch(
          new Request(
            `http://localhost:3000${routes.surveys.detail.href({ id: claJobId })}?section=certificates&vessel_cert=${vcId}&cert_action=EX`,
            { headers: { Cookie: jrLeadSession.cookie } },
          ),
        )
        assert.equal(exPage.status, 200)
        let exHtml = await exPage.text()
        assert.ok(exHtml.includes('Extended Until Date *'), 'EX form should require Extended Until Date')
        assert.ok(!exHtml.includes('Updated Expiry Date (optional)'), 'EX form should not show Updated Expiry Date input')

        let stPage = await router.fetch(
          new Request(
            `http://localhost:3000${routes.surveys.detail.href({ id: claJobId })}?section=certificates&vessel_cert=${vcId}&cert_action=S`,
            { headers: { Cookie: jrLeadSession.cookie } },
          ),
        )
        assert.equal(stPage.status, 200)
        let stHtml = await stPage.text()
        assert.ok(stHtml.includes('Statement for Endorsement Remarks'), 'S form should show statement remarks')
        assert.ok(!stHtml.includes('Amended Expiry Date'), 'S form should not show Amended Expiry Date input')
        assert.ok(!stHtml.includes('Updated Expiry Date'), 'S form should not show Updated Expiry Date input')
      }
    } finally {
      if (prevTpl.rows[0]) {
        await adminPool.query(`update core.checklist_template set status = $1 where code = 'CLS-AS-01'`, [
          prevTpl.rows[0].status,
        ])
      }
      if (prevVer.rows[0]) {
        await adminPool.query(
          `update core.checklist_template_version set status = $1, published_at = $2::timestamptz where id = $3`,
          [prevVer.rows[0].status, prevVer.rows[0].published_at, prevVer.rows[0].id],
        )
      }
    }
  })

  it('ADR-0044 Onboard Survey Statement: Stage 1 issuance, Master acknowledgment, pre-release reissue, and immutable snapshot HTML', async () => {
    let createStmtJobRes = await router.fetch(
      postForm(routes.jobs.create.href(), mgrSession, {
        job_type: 'survey',
        office_unit_id: shaUnitId,
        ship_id: shipId,
        org_id: orgId,
        description: 'ADR-0044 Statement Lifecycle Test',
        reason: 'Test onboard survey statement lifecycle',
      }),
    )
    assert.equal(createStmtJobRes.status, 302)
    let stmtJobId = (createStmtJobRes.headers.get('location') || '').split('/').pop()!

    let assignStmtRes = await router.fetch(
      postForm(routes.jobs.assign.href({ id: stmtJobId }), mgrSession, {
        row_version: '1',
        lead_user_id: jrLeadId,
        reviewer_user_id: reviewerId,
        reason: 'Assign surveyor for statement lifecycle test',
      }),
    )
    assert.equal(assignStmtRes.status, 302)

    let startStmtRes = await router.fetch(
      postForm(routes.jobs.start.href({ id: stmtJobId }), jrLeadSession, {
        row_version: '2',
        reason: 'Start survey for statement lifecycle test',
      }),
    )
    assert.equal(startStmtRes.status, 302)
    let reportRow = await adminPool.query<{ id: string }>(
      `select id from survey.job_report where job_id = $1`,
      [stmtJobId],
    )
    let stmtReportId = reportRow.rows[0]!.id

    // Add survey line + executive summary + attendance + public CoC + private memo
    let surveyLineRes = await router.fetch(
      postForm(routes.jobReports.surveyLineUpsert.href({ reportId: stmtReportId }), jrLeadSession, {
        description: 'Annual Classification Survey (Afloat)',
        execution_status: 'completed',
        credit_periodical: 'true',
      }),
    )
    assert.equal(surveyLineRes.status, 302)

    let attRes = await router.fetch(
      postForm(routes.jobs.attendance.href({ id: stmtJobId }), jrLeadSession, {
        attendance_mode: 'onboard_afloat',
        utc_offset_minutes: '480',
        attended_from: '2026-12-10T08:00',
        attended_to: '2026-12-10T16:00',
        port_code: 'SGSIN',
        location_detail: 'Singapore Anchorage A',
      }),
    )
    assert.equal(attRes.status, 302)

    let cocRes = await router.fetch(
      postForm(routes.jobReports.findingUpsert.href({ reportId: stmtReportId }), jrLeadSession, {
        finding_type: 'C',
        is_private: 'false',
        subject: 'Port Anchor Windlass Brake Lining',
        body: 'Renew brake lining before next voyage.',
        due_date: '2027-02-01',
      }),
    )
    assert.equal(cocRes.status, 302)

    let privRes = await router.fetch(
      postForm(routes.jobReports.findingUpsert.href({ reportId: stmtReportId }), jrLeadSession, {
        finding_type: 'M',
        is_private: 'true',
        subject: 'Internal Only Crew Observation',
        body: 'Do not include on onboard statement.',
      }),
    )
    assert.equal(privRes.status, 302)

    // Unissued ?format=statement HTML no longer renders a draft preview watermark or unissued findings, and hides private memo
    let draftStmtRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId: stmtReportId })}?format=statement`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(draftStmtRes.status, 200)
    let draftStmtHtml = await draftStmtRes.text()
    assert.ok(!draftStmtHtml.includes('DRAFT PREVIEW — NOT ISSUED ONBOARD'))
    assert.ok(!draftStmtHtml.includes('Port Anchor Windlass Brake Lining'))
    assert.ok(!draftStmtHtml.includes('Internal Only Crew Observation'))

    // Stage 1 Onboard Approval = Issue Official Onboard Survey Statement (-01)
    let issueRes = await router.fetch(
      postForm(routes.jobReports.onboardApprove.href({ reportId: stmtReportId }), jrLeadSession, {
        row_version: '1',
        reason: 'Issue official onboard survey statement and grant Stage 1 approval',
        issued_place: 'Singapore Anchorage A',
        class_status: 'maintained_with_conditions',
        master_name: 'Capt. Elena Rostova',
        master_rank: 'Master',
        remarks: 'Hull and machinery inspected afloat.',
      }),
    )
    assert.equal(issueRes.status, 302, await issueRes.clone().text())
    assert.ok(!(issueRes.headers.get('location') ?? '').includes('error='), `Unexpected error redirect: ${issueRes.headers.get('location')}`)

    let stmt1Rows = await adminPool.query<{
      id: string
      statement_no: string
      sequence_no: number
      statement_kind: string
      status: string
      class_status: string
      content_hash: string
    }>(
      `select id, statement_no, sequence_no, statement_kind, status, class_status, content_hash
         from survey.survey_statement
        where job_report_id = $1
        order by sequence_no asc`,
      [stmtReportId],
    )
    assert.equal(stmt1Rows.rows.length, 1)
    let stmt1 = stmt1Rows.rows[0]!
    assert.equal(stmt1.sequence_no, 1)
    assert.equal(stmt1.statement_kind, 'final_onboard')
    assert.equal(stmt1.status, 'issued')
    assert.equal(stmt1.class_status, 'maintained_with_conditions')
    assert.ok(stmt1.statement_no.endsWith('-01'))
    assert.equal(stmt1.content_hash.length, 64)

    // Statement section page displays active statement + Master acknowledgment + Reissue disclosure
    let sectionRes = await router.fetch(
      new Request(`http://localhost:3000${routes.surveys.detail.href({ id: stmtJobId })}?section=statement`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(sectionRes.status, 200)
    let sectionHtml = await sectionRes.text()
    assert.ok(sectionHtml.includes(stmt1.statement_no))
    assert.ok(sectionHtml.includes('Record Master Acknowledgment'))
    assert.ok(sectionHtml.includes('Issue Revised Onboard Statement'))

    // Official statement HTML has no DRAFT PREVIEW watermark and shows Statement No. & Class Status
    let officialHtmlRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId: stmtReportId })}?format=statement`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(officialHtmlRes.status, 200)
    let officialHtml = await officialHtmlRes.text()
    assert.ok(!officialHtml.includes('DRAFT PREVIEW'))
    assert.ok(officialHtml.includes(`OFFICIAL ONBOARD SURVEY STATEMENT (${stmt1.statement_no})`))
    assert.ok(officialHtml.includes('Class Maintained Subject to Conditions of Class'))
    assert.ok(officialHtml.includes('Singapore Anchorage A'))
    assert.ok(!officialHtml.includes('Internal Only Crew Observation'))

    // Master Acknowledgment
    let ackRes = await router.fetch(
      postForm(routes.jobReports.statementAcknowledge.href({ reportId: stmtReportId }), jrLeadSession, {
        statement_id: stmt1.id,
        master_name: 'Capt. Elena Rostova',
        master_rank: 'Master',
        notes: 'Counter-signed by Master onboard.',
      }),
    )
    assert.equal(ackRes.status, 302)
    assert.ok(!(ackRes.headers.get('location') ?? '').includes('error='), `Unexpected ack error: ${ackRes.headers.get('location')}`)

    let ackCheck = await adminPool.query<{ status: string; master_acknowledged_at: string | null }>(
      `select status, master_acknowledged_at::text from survey.survey_statement where id = $1`,
      [stmt1.id],
    )
    assert.equal(ackCheck.rows[0]!.status, 'acknowledged')
    assert.ok(Boolean(ackCheck.rows[0]!.master_acknowledged_at))

    // Pre-release Reissue supersedes -01 and creates -02
    let reissueRes = await router.fetch(
      postForm(routes.jobReports.statementReissue.href({ reportId: stmtReportId }), jrLeadSession, {
        reason: 'Updated berth location and Master remarks before sailing',
        issued_place: 'Singapore Jurong Berth 4',
        class_status: 'maintained_with_conditions',
        master_name: 'Capt. Elena Rostova',
        master_rank: 'Master',
        remarks: 'Revised statement issued prior to vessel departure.',
      }),
    )
    assert.equal(reissueRes.status, 302)
    assert.ok(!(reissueRes.headers.get('location') ?? '').includes('error='), `Unexpected reissue error: ${reissueRes.headers.get('location')}`)

    let allStmts = await adminPool.query<{
      id: string
      statement_no: string
      sequence_no: number
      statement_kind: string
      status: string
      supersedes_statement_id: string | null
    }>(
      `select id, statement_no, sequence_no, statement_kind, status, supersedes_statement_id
         from survey.survey_statement
        where job_report_id = $1
        order by sequence_no asc`,
      [stmtReportId],
    )
    assert.equal(allStmts.rows.length, 2)
    assert.equal(allStmts.rows[0]!.status, 'superseded')
    let stmt2 = allStmts.rows[1]!
    assert.equal(stmt2.sequence_no, 2)
    assert.equal(stmt2.statement_kind, 'revised')
    assert.equal(stmt2.status, 'issued')
    assert.equal(stmt2.supersedes_statement_id, stmt1.id)

    // Default ?format=statement renders revised active statement -02
    let revisedHtmlRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId: stmtReportId })}?format=statement`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(revisedHtmlRes.status, 200)
    let revisedHtml = await revisedHtmlRes.text()
    assert.ok(revisedHtml.includes(`REVISED ONBOARD SURVEY STATEMENT (${stmt2.statement_no}, SUPERSEDES ${stmt1.statement_no})`))
    assert.ok(revisedHtml.includes('Singapore Jurong Berth 4'))

    // Historical ?format=statement&statement=<stmt1.id> renders superseded statement -01
    let histHtmlRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId: stmtReportId })}?format=statement&statement=${stmt1.id}`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(histHtmlRes.status, 200)
    let histHtml = await histHtmlRes.text()
    assert.ok(histHtml.includes(`SUPERSEDED ONBOARD STATEMENT (${stmt1.statement_no})`))
    assert.ok(histHtml.includes('Singapore Anchorage A'))

    // RML2PDF PDF endpoints (?format=statement_pdf) for active revised statement and historical statement
    let activePdfRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId: stmtReportId })}?format=statement_pdf`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(activePdfRes.status, 200)
    assert.equal(activePdfRes.headers.get('content-type'), 'application/pdf')
    assert.equal(activePdfRes.headers.get('cache-control'), 'no-store')
    assert.ok((activePdfRes.headers.get('content-disposition') ?? '').includes(`onboard-statement-${stmt2.statement_no}.pdf`))
    let activePdfBytes = Buffer.from(await activePdfRes.arrayBuffer())
    assert.equal(activePdfBytes.subarray(0, 5).toString('ascii'), '%PDF-')
    assert.ok(activePdfBytes.length > 1500)

    let histPdfRes = await router.fetch(
      new Request(`http://localhost:3000${routes.jobReports.detail.href({ reportId: stmtReportId })}?format=statement_pdf&statement=${stmt1.id}&download=1`, {
        headers: { Cookie: jrLeadSession.cookie },
      }),
    )
    assert.equal(histPdfRes.status, 200)
    assert.equal(histPdfRes.headers.get('content-type'), 'application/pdf')
    assert.ok((histPdfRes.headers.get('content-disposition') ?? '').startsWith('attachment;'))
    assert.ok((histPdfRes.headers.get('content-disposition') ?? '').includes(`onboard-statement-${stmt1.statement_no}.pdf`))
    let histPdfBytes = Buffer.from(await histPdfRes.arrayBuffer())
    assert.equal(histPdfBytes.subarray(0, 5).toString('ascii'), '%PDF-')
  })
})

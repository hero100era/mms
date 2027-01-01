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
  fields: Array<[string, string]> | Record<string, string>,
): Request {
  let body = new URLSearchParams()
  body.set('_csrf', session.csrf)
  let entries = Array.isArray(fields) ? fields : Object.entries(fields)
  for (let [k, v] of entries) {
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

describe('ADR-0041 3-Grid Flag Authorization Matrix (/admin/flag-delegations)', () => {
  let pool: Pool
  let complianceSession: TestUserSession
  let managerSession: TestUserSession
  let surveyorSession: TestUserSession
  let testShipId: string
  let bwmAnnualId: number

  before(async () => {
    await ensureTestJwtKey()
    pool = new Pool({ connectionString: adminUrl })

    let users = await pool.query<{ email: string; id: string }>(
      `select email, id from iam.app_user where email in (
         'compliance.ho@test.mms.local',
         'manager.shanghai@test.mms.local',
         'surveyor.shanghai@test.mms.local'
       )`,
    )
    let byEmail = new Map(users.rows.map((r) => [r.email, r.id]))
    complianceSession = await createSession(byEmail.get('compliance.ho@test.mms.local')!, 'internal', 'int_compliance')
    managerSession = await createSession(byEmail.get('manager.shanghai@test.mms.local')!, 'internal', 'int_manager')
    surveyorSession = await createSession(byEmail.get('surveyor.shanghai@test.mms.local')!, 'internal', 'int_surveyor')

    let catRes = await pool.query<{ id: number }>(
      `select id from core.survey_audit_catalog where code = 'BWM-A' limit 1`,
    )
    bwmAnnualId = catRes.rows[0]!.id

    await pool.query(
      `insert into core.flag (code, name, fullname, is_hssc)
       values ('W1', 'WebTestFlag', 'Synthetic Web Test Flag W1', true)
       on conflict (code) do nothing`,
    )
    let shipRes = await pool.query<{ id: string }>(
      `insert into fleet.ship (imo_number, name, gross_tonnage, flag_code)
       values ('9300001', 'MV WEB FLAG TEST', 18000, 'W1')
       on conflict (imo_number) do update set flag_code = 'W1'
       returning id`,
    )
    testShipId = shipRes.rows[0]!.id
    await pool.query(
      `insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary)
       values ($1, 'BC', 'BC', true)
       on conflict (ship_id, type_iacs, type_mms) do nothing`,
      [testShipId],
    )
  })

  after(async () => {
    await pool.query(`delete from fleet.flag_case_authorization where flag_code = 'W1'`)
    await pool.query(`delete from core.ro_delegation_instrument where flag_code = 'W1'`)
    await pool.query(`delete from core.plan_approval_type where flag_code = 'W1'`)
    await pool.query(`delete from core.survey_audit_catalog where flag_code = 'W1'`)
    await pool.query(`delete from core.certificate_type where flag_code = 'W1'`)
    await pool.query(`delete from core.flag_convention_applicability where flag_code = 'W1'`)
    await pool.query(`delete from fleet.ship where imo_number = '9300001'`)
    await pool.query(`delete from core.flag where code = 'W1'`)
    await pool.end()
  })

  it('enforces RBAC: int_surveyor is forbidden, int_compliance gets 200 with strict CSP HTML', async () => {
    let denied = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.flagDelegations.index.href()}`, {
        headers: { cookie: surveyorSession.cookie },
      }),
    )
    assert.equal(denied.status, 403)

    let ok = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.flagDelegations.index.href()}`, {
        headers: { cookie: complianceSession.cookie },
      }),
    )
    assert.equal(ok.status, 200)
    let html = await ok.text()
    assert.ok(html.includes('Flag Delegations &amp; Authorization Matrix'))
    assert.ok(!html.includes('<script>'), 'strict CSP: no inline script tags')
  })

  it('saves all 3 matrices on one draft RO Agreement, approves via four-eyes, and previews AUTHORIZED across cert/survey/plan', async () => {
    // 1. Activate BWM convention applicability for W1
    let convCreate = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.conventionCreate.href(), complianceSession, {
        flag_code: 'W1',
        convention_code: 'BWM',
        party_status: 'party',
      }),
    )
    assert.equal(convCreate.status, 200)
    let convId = ((await convCreate.json()) as { id: string }).id
    assert.equal(
      (await router.fetch(postJsonForm(routes.admin.flagDelegations.conventionSubmit.href(), complianceSession, { id: convId }))).status,
      200,
    )
    assert.equal(
      (await router.fetch(postJsonForm(routes.admin.flagDelegations.conventionApprove.href(), complianceSession, { id: convId }))).status,
      403,
      'four-eyes self-approval blocked',
    )
    assert.equal(
      (await router.fetch(postJsonForm(routes.admin.flagDelegations.conventionApprove.href(), managerSession, { id: convId }))).status,
      200,
    )

    // 2. Create ONE draft RO Agreement
    let instCreate = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.instrumentCreate.href(), complianceSession, {
        flag_code: 'W1',
        instrument_type: 'ro_agreement',
        reference_no: 'RO-W1-2026',
        title: 'Web Test 3-Grid RO Agreement',
      }),
    )
    assert.equal(instCreate.status, 200)
    let instId = ((await instCreate.json()) as { id: string }).id

    // 3. Batch-save Grid 1 (Certificates), Grid 2 (Surveys), Grid 3 (Plans)
    let certSave = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.certMatrixSave.href(), complianceSession, [
        ['instrument_id', instId],
        ['flag', 'W1'],
        ['cert_code', 'BWM'],
        ['outcome__BWM', 'CONVENTION_CERT'],
        ['full_term__BWM', 'full'],
        ['short_term__BWM', 'full'],
        ['conditional__BWM', 'case_by_case'],
        ['endorse__BWM', 'full'],
        ['extend__BWM', 'none'],
        ['exemption__BWM', 'admin_only'],
        ['max_validity__BWM', '60'],
      ]),
    )
    assert.equal(certSave.status, 200)

    let surveySave = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.surveyMatrixSave.href(), complianceSession, [
        ['instrument_id', instId],
        ['flag', 'W1'],
        ['survey_catalog_id', String(bwmAnnualId)],
        [`survey_auth__${bwmAnnualId}`, 'full'],
      ]),
    )
    assert.equal(surveySave.status, 200)

    let planSave = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.planMatrixSave.href(), complianceSession, [
        ['instrument_id', instId],
        ['flag', 'W1'],
        ['plan_type_code', 'BWMP'],
        ['plan_auth__BWMP', 'full_approval'],
      ]),
    )
    assert.equal(planSave.status, 200)

    // 3b. Add flag-specific national items across all 3 grids while draft
    let natCert = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.nationalCertAdd.href(), complianceSession, {
        instrument_id: instId,
        flag: 'W1',
        cert_code: 'W1-NSC',
        description: 'W1 National Safety Certificate',
        document_outcome_code: 'NATIONAL_CERT',
        full_term_auth: 'full',
        short_term_auth: 'full',
        conditional_auth: 'case_by_case',
      }),
    )
    assert.equal(natCert.status, 200)

    let natSurvey = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.nationalSurveyAdd.href(), complianceSession, {
        instrument_id: instId,
        flag: 'W1',
        code: 'W1-NSC-I',
        name: 'W1 National Safety Initial Survey',
        item_kind: 'survey',
        certificate_type_code: 'W1-NSC',
        survey_audit_type_code: 'I',
        auth_level: 'full',
      }),
    )
    assert.equal(natSurvey.status, 200)

    let natPlan = await router.fetch(
      postJsonForm(routes.admin.flagDelegations.nationalPlanAdd.href(), complianceSession, {
        instrument_id: instId,
        flag: 'W1',
        code: 'W1-NAT-STAB',
        name: 'W1 National Stability Booklet',
        category: 'stability',
        auth_level: 'full_approval',
      }),
    )
    assert.equal(natPlan.status, 200)

    // Verify national items render in the 3 matrix grids
    let certGridRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.flagDelegations.index.href()}?tab=matrix&grid=certificates&flag=W1&instrument_id=${instId}`,
        { headers: { cookie: complianceSession.cookie } },
      ),
    )
    assert.equal(certGridRes.status, 200)
    let certGridHtml = await certGridRes.text()
    assert.ok(certGridHtml.includes('W1-NSC'))
    assert.ok(certGridHtml.includes('Add Flag-Specific National Certificate'))

    let surveyGridRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.flagDelegations.index.href()}?tab=matrix&grid=surveys&flag=W1&instrument_id=${instId}`,
        { headers: { cookie: complianceSession.cookie } },
      ),
    )
    assert.equal(surveyGridRes.status, 200)
    let surveyGridHtml = await surveyGridRes.text()
    assert.ok(surveyGridHtml.includes('W1-NSC-I'))
    assert.ok(!surveyGridHtml.includes('OCC-COF'), 'unmapped occasional surveys should be hidden from Grid 2')

    let planGridRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.flagDelegations.index.href()}?tab=matrix&grid=plans&flag=W1&instrument_id=${instId}`,
        { headers: { cookie: complianceSession.cookie } },
      ),
    )
    assert.equal(planGridRes.status, 200)
    assert.ok((await planGridRes.text()).includes('W1-NAT-STAB'))

    // 4. Single four-eyes Submit -> Approve for the entire 3-grid agreement
    assert.equal(
      (await router.fetch(postJsonForm(routes.admin.flagDelegations.instrumentSubmit.href(), complianceSession, { id: instId }))).status,
      200,
    )
    assert.equal(
      (await router.fetch(postJsonForm(routes.admin.flagDelegations.instrumentApprove.href(), managerSession, { id: instId }))).status,
      200,
    )

    // 5. Preview Certificate, Survey, and Plan
    let certPreview = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.flagDelegations.index.href()}?tab=preview&preview_scope=certificate&ship_id=${testShipId}&cert_code=BWM&operation_code=full_term`,
        { headers: { cookie: complianceSession.cookie } },
      ),
    )
    assert.equal(certPreview.status, 200)
    let certHtml = await certPreview.text()
    assert.ok(certHtml.includes('AUTHORIZED'))
    assert.ok(certHtml.includes('CONVENTION_CERT'))

    let surveyPreview = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.flagDelegations.index.href()}?tab=preview&preview_scope=survey&ship_id=${testShipId}&survey_catalog_id=${bwmAnnualId}`,
        { headers: { cookie: complianceSession.cookie } },
      ),
    )
    assert.equal(surveyPreview.status, 200)
    assert.ok((await surveyPreview.text()).includes('AUTHORIZED'))

    let planPreview = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.flagDelegations.index.href()}?tab=preview&preview_scope=plan&ship_id=${testShipId}&plan_type_code=BWMP`,
        { headers: { cookie: complianceSession.cookie } },
      ),
    )
    assert.equal(planPreview.status, 200)
    let planHtml = await planPreview.text()
    assert.ok(planHtml.includes('AUTHORIZED'))
    assert.ok(planHtml.includes('full_approval'))

    // 6. Case-by-Case workflow is served directly on /flag-operations (no legacy redirect from admin)
    let adminDirect = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.flagDelegations.index.href()}?tab=case-auth&flag=W1`,
        { headers: { cookie: complianceSession.cookie } },
      ),
    )
    assert.equal(adminDirect.status, 200)

    let flagOpsRes = await router.fetch(
      new Request(`http://localhost:3000${routes.flagOperations.index.href()}?tab=case-auth&flag=W1`, {
        headers: { cookie: complianceSession.cookie },
      }),
    )
    assert.equal(flagOpsRes.status, 200)
    assert.ok((await flagOpsRes.text()).includes('Vessel Case-by-Case Flag Authorizations'))

    let caseCreate = await router.fetch(
      postJsonForm(routes.flagOperations.caseAuthCreate.href(), complianceSession, {
        ship_id: testShipId,
        auth_scope: 'certificate',
        reference_no: 'FLAG-W1-CASE-01',
        cert_code: 'BWM',
        operation_code: 'conditional',
        flag: 'W1',
      }),
    )
    assert.equal(caseCreate.status, 200)
    let caseId = ((await caseCreate.json()) as { id: string }).id
    assert.equal(
      (await router.fetch(postJsonForm(routes.flagOperations.caseAuthSubmit.href(), complianceSession, { id: caseId }))).status,
      200,
    )
    assert.equal(
      (await router.fetch(postJsonForm(routes.flagOperations.caseAuthApprove.href(), managerSession, { id: caseId }))).status,
      200,
    )
  })
})

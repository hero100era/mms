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

function postForm(path: string, session: TestUserSession, fields: Record<string, string | string[]>): Request {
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
    },
    body: body.toString(),
  })
}

describe('RO Code Qualifications Administration (/admin/qualifications) & Theoretical Training (/training)', () => {
  let pool: Pool
  let hrId: string
  let trnId: string
  let survId: string
  let extId: string
  let hrSession: TestUserSession
  let trnSession: TestUserSession
  let survSession: TestUserSession
  let extSession: TestUserSession
  let courseId: string
  let createdCourseCode = `TRN-TEST-${Date.now().toString().slice(-6)}`
  let testJobId: string | null = null
  let testOrgId: string | null = null

  before(async () => {
    ensureTestJwtKey()
    pool = new Pool({ connectionString: adminUrl })

    let suffix = `${Date.now()}-${Math.floor(Math.random() * 10000)}`
    let hoRes = await pool.query(`select id from core.org_unit where code = 'HO' limit 1`)
    let shaRes = await pool.query(`select id from core.org_unit where code = 'SHA' limit 1`)
    let hoId = hoRes.rows[0].id as string
    let shaId = shaRes.rows[0].id as string

    let uHr = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT Test HR', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-hr-${suffix}@mms.test`],
    )
    hrId = uHr.rows[0].id

    let uTrn = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT Test HO Training', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-trn-${suffix}@mms.test`],
    )
    trnId = uTrn.rows[0].id

    let uSurv = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT Test Surveyor', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-surv-${suffix}@mms.test`],
    )
    survId = uSurv.rows[0].id

    let uExt = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status)
       values ('external', 'QT Test External', $1, 'active')
       returning id`,
      [`qt-ext-${suffix}@ship.test`],
    )
    extId = uExt.rows[0].id

    await pool.query(
      `insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
       values ($1, 'internal', 'hr_directors', 'hr', $2, tstzrange(now() - interval '1 day', null), $3, 'qt test setup'),
              ($5, 'internal', 'hr_directors', 'hr', $2, tstzrange(now() - interval '1 day', null), $1, 'qt test setup'),
              ($3, 'internal', 'senior_surveyors', 'survey', $4, tstzrange(now() - interval '1 day', null), $1, 'qt test setup')`,
      [hrId, hoId, survId, shaId, trnId],
    )

    await pool.query(
      `insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
       values ($1, 'internal', 'int_hr', 'global', 'manual', $2, 'qt test'),
              ($3, 'internal', 'int_training', 'global', 'manual', $1, 'qt test'),
              ($2, 'internal', 'int_surveyor', 'global', 'manual', $1, 'qt test')`,
      [hrId, survId, trnId],
    )

    let cRes = await pool.query(`select id from qual.training_course where code = 'TRN-RO-CORE' limit 1`)
    courseId = cRes.rows[0].id

    hrSession = await createSession(hrId, 'internal', 'int_hr')
    trnSession = await createSession(trnId, 'internal', 'int_training')
    survSession = await createSession(survId, 'internal', 'int_surveyor')
    extSession = await createSession(extId, 'external', 'ext_user')
  })

  after(async () => {
    if (pool) {
      await pool.query(`delete from core.outbox where enqueued_by in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from qual.practical_training_log where trainee_user_id in ($1, $2) or mentor_user_id in ($1, $2)`, [hrId, survId]).catch(() => {})
      await pool.query(`delete from qual.activity_monitoring_record where monitored_user_id in ($1, $2) or monitor_user_id in ($1, $2)`, [hrId, survId]).catch(() => {})
      await pool.query(`delete from qual.flag_authorization where user_id in ($1, $2)`, [hrId, survId]).catch(() => {})
      if (testJobId) await pool.query(`delete from survey.job where id = $1`, [testJobId]).catch(() => {})
      if (testOrgId) await pool.query(`delete from party.organization where id = $1`, [testOrgId]).catch(() => {})
      await pool.query(`delete from qual.staff_training_record where user_id in ($1, $2)`, [hrId, survId]).catch(() => {})
      await pool.query(`delete from qual.training_course where code = $1`, [createdCourseCode]).catch(() => {})
      await pool.query(`delete from qual.staff_qualification where user_id in ($1, $2)`, [hrId, survId]).catch(() => {})
      await pool.query(`delete from qual.remedial_requirement where case_id in (select id from qual.remedial_case where user_id in ($1, $2, $3))`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from qual.remedial_case where user_id in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from qual.staff_course_enrollment where user_id in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from qual.staff_module_enrollment where user_id in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from qual.training_plan_target where plan_id in (select id from qual.training_plan where user_id in ($1, $2, $3))`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from qual.training_plan where user_id in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from qual.staff_competency_profile where user_id in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from iam.role_assignment where user_id in ($1, $2, $3, $4)`, [hrId, survId, extId, trnId]).catch(() => {})
      await pool.query(`delete from qual.staff_matrix_entry where user_id in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from iam.staff_position where user_id in ($1, $2, $3)`, [hrId, survId, trnId]).catch(() => {})
      await pool.query(`delete from iam.session where user_id in ($1, $2, $3, $4)`, [hrId, survId, extId, trnId]).catch(() => {})
      await pool.query(`delete from iam.app_user where id in ($1, $2, $3, $4)`, [hrId, survId, extId, trnId]).catch(() => {})
      await pool.end()
    }
  })

  it('enforces RBAC on /admin/qualifications and runs grant -> suspend -> reinstate -> revoke', async () => {
    let deniedSurv = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.qualifications.index.href()}`, {
        headers: { Cookie: survSession.cookie },
      }),
    )
    assert.equal(deniedSurv.status, 403)

    let deniedExt = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.qualifications.index.href()}`, {
        headers: { Cookie: extSession.cookie },
      }),
    )
    assert.equal(deniedExt.status, 403)

    let indexRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.qualifications.index.href()}`, {
        headers: { Cookie: hrSession.cookie },
      }),
    )
    assert.equal(indexRes.status, 200)
    let html = await indexRes.text()
    assert.ok(html.includes('Staff Qualifications &amp; Authorizations'))
    assert.ok(html.includes('scope.solas_statutory'))

    // Grant qualification with vessel & flag scope
    let grantRes = await router.fetch(
      postForm(routes.admin.qualifications.grant.href(), hrSession, {
        user_id: survId,
        qualification_code: 'scope.solas_statutory',
        vessel_type_codes: 'OIL_TANKER, BULK_CARRIER',
        flag_codes: 'PA, LR',
        reason: 'Passed RO Code SOLAS board assessment',
      }),
    )
    assert.equal(grantRes.status, 302)

    let sqRow = await pool.query(
      `select id, status, vessel_type_codes, flag_codes from qual.staff_qualification
        where user_id = $1 and qualification_code = 'scope.solas_statutory'
        order by created_at desc limit 1`,
      [survId],
    )
    assert.equal(sqRow.rows.length, 1)
    assert.equal(sqRow.rows[0].status, 'active')
    assert.deepEqual(sqRow.rows[0].vessel_type_codes, ['OIL_TANKER', 'BULK_CARRIER'])
    assert.deepEqual(sqRow.rows[0].flag_codes, ['PA', 'LR'])
    let sqId = sqRow.rows[0].id as string

    // Suspend
    let suspendRes = await router.fetch(
      postForm(routes.admin.qualifications.suspend.href(), hrSession, {
        id: sqId,
        reason: 'Field monitoring overdue',
      }),
    )
    assert.equal(suspendRes.status, 302)
    let afterSuspend = await pool.query(`select status from qual.staff_qualification where id = $1`, [sqId])
    assert.equal(afterSuspend.rows[0].status, 'suspended')

    // Reinstate
    let reinstateRes = await router.fetch(
      postForm(routes.admin.qualifications.reinstate.href(), hrSession, {
        id: sqId,
        reason: 'Monitoring completed satisfactorily',
      }),
    )
    assert.equal(reinstateRes.status, 302)
    let afterReinstate = await pool.query(`select status from qual.staff_qualification where id = $1`, [sqId])
    assert.equal(afterReinstate.rows[0].status, 'active')

    // Revoke
    let revokeRes = await router.fetch(
      postForm(routes.admin.qualifications.revoke.href(), hrSession, {
        id: sqId,
        reason: 'Scope reassigned to another division',
      }),
    )
    assert.equal(revokeRes.status, 302)
    let afterRevoke = await pool.query(`select status, revoked_at from qual.staff_qualification where id = $1`, [sqId])
    assert.equal(afterRevoke.rows[0].status, 'revoked')
    assert.ok(afterRevoke.rows[0].revoked_at !== null)
  })

  it('allows internal staff to log theoretical training, enforces four-eyes verification, and lets HR upsert courses', async () => {
    let deniedExt = await router.fetch(
      new Request(`http://localhost:3000${routes.training.index.href()}`, {
        headers: { Cookie: extSession.cookie },
      }),
    )
    assert.equal(deniedExt.status, 403)

    // Surveyor submits a theoretical training record
    let submitRes = await router.fetch(
      postForm(routes.training.submit.href(), survSession, {
        course_id: courseId,
        provider_name: 'MMS Maritime Academy',
        instructor_name: 'Capt. Instructor',
        completed_on: '2026-12-01',
        duration_hours: '24',
        exam_score: '91',
        certificate_ref: 'CERT-RO-2026-88',
        notes: 'Completed classroom module',
      }),
    )
    assert.equal(submitRes.status, 302)

    let recRow = await pool.query(
      `select id, status, exam_score from qual.staff_training_record
        where user_id = $1 and course_id = $2
        order by created_at desc limit 1`,
      [survId, courseId],
    )
    assert.equal(recRow.rows.length, 1)
    assert.equal(recRow.rows[0].status, 'submitted')
    let recId = recRow.rows[0].id as string

    // Surveyor cannot verify own record (403)
    let selfVerifyRes = await router.fetch(
      postForm(routes.training.verify.href(), survSession, {
        id: recId,
        decision: 'verified',
        reason: 'Self verification attempt',
      }),
    )
    assert.equal(selfVerifyRes.status, 403)

    // HR verifies the surveyor's theoretical training record
    let hrVerifyRes = await router.fetch(
      postForm(routes.training.verify.href(), hrSession, {
        id: recId,
        decision: 'verified',
        reason: 'Verified against academy certificate',
      }),
    )
    assert.equal(hrVerifyRes.status, 302)
    let afterVerify = await pool.query(`select status, verified_by from qual.staff_training_record where id = $1`, [recId])
    assert.equal(afterVerify.rows[0].status, 'verified')
    assert.equal(afterVerify.rows[0].verified_by, hrId)

    // HR creates a new theoretical course in the catalog
    let courseRes = await router.fetch(
      postForm(routes.training.courseUpsert.href(), hrSession, {
        code: createdCourseCode,
        title: 'IGF Code & Dual-Fuel Safety Theory',
        training_kind: 'theoretical',
        delivery_mode: 'classroom',
        duration_hours: '16',
        passing_score: '80',
        validity_months: '36',
        description: 'Gas-fueled vessel statutory survey syllabus',
      }),
    )
    assert.equal(courseRes.status, 302)

    let trnPageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.training.index.href()}`, {
        headers: { Cookie: survSession.cookie },
      }),
    )
    assert.equal(trnPageRes.status, 200)
    let trnHtml = await trnPageRes.text()
    assert.ok(trnHtml.includes(createdCourseCode), 'New theoretical course appears in training selector')
    assert.ok(trnHtml.includes('CERT-RO-2026-88'), 'Verified training record appears in training table')
  })

  it('supports Phase 3 practical logbook & monitoring and Phase 4 readiness, flag auth, dossier & reminders', async () => {
    let shaRes = await pool.query(`select id from core.org_unit where code = 'SHA' limit 1`)
    let shaId = shaRes.rows[0].id as string

    let orgRes = await pool.query(
      `insert into party.organization (name, org_type) values ('QT Phase3 Test Owner', 'other') returning id`,
    )
    testOrgId = orgRes.rows[0].id as string
    let jobRes = await pool.query(
      `insert into survey.job (job_type, org_id, office_unit_id, description)
       values ('survey', $1, $2, 'QT Phase3 Practical Survey') returning id`,
      [testOrgId, shaId],
    )
    testJobId = jobRes.rows[0].id as string

    // Log supervised practical training on the job (pending mentor sign-off)
    let logRes = await router.fetch(
      postForm(routes.jobs.practicalLog.href({ id: testJobId }), hrSession, {
        trainee_user_id: survId,
        mentor_user_id: hrId,
        qualification_code: 'scope.solas_statutory',
        role_performed: 'assisted',
        competency_rating: 'satisfactory',
        remarks: 'Assisted annual SOLAS safety equipment inspection',
        sign_off: 'false',
      }),
    )
    assert.equal(logRes.status, 302)

    let ptRow = await pool.query(
      `select id, signed_off_at from qual.practical_training_log where job_id = $1 and trainee_user_id = $2 limit 1`,
      [testJobId, survId],
    )
    assert.equal(ptRow.rows.length, 1)
    assert.equal(ptRow.rows[0].signed_off_at, null)
    let ptId = ptRow.rows[0].id as string

    // Four-eyes: trainee cannot self-sign off
    let selfSign = await router.fetch(
      postForm(routes.training.practicalSignOff.href(), survSession, {
        id: ptId,
        competency_rating: 'satisfactory',
        remarks: 'Self sign-off attempt',
      }),
    )
    assert.equal(selfSign.status, 403)

    // Mentor signs off
    let mentorSign = await router.fetch(
      postForm(routes.training.practicalSignOff.href(), hrSession, {
        id: ptId,
        competency_rating: 'satisfactory',
        remarks: 'Mentor verified competence',
      }),
    )
    assert.equal(mentorSign.status, 302)
    let afterSign = await pool.query(`select signed_off_by from qual.practical_training_log where id = $1`, [ptId])
    assert.equal(afterSign.rows[0].signed_off_by, hrId)

    // Witnessed activity monitoring report on the job
    let nextDue = new Date(Date.now() + 20 * 86_400_000).toISOString().slice(0, 10)
    let monRes = await router.fetch(
      postForm(routes.jobs.monitoringRecord.href({ id: testJobId }), hrSession, {
        monitored_user_id: survId,
        monitoring_kind: 'field_survey',
        outcome: 'satisfactory',
        next_monitoring_due: nextDue,
        findings_summary: 'Satisfactory execution of statutory checklist items',
      }),
    )
    assert.equal(monRes.status, 302)

    // Phase 4: Prerequisite readiness check on /admin/qualifications
    let readyRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.qualifications.index.href()}?check_user_id=${survId}&check_qual=scope.solas_statutory`,
        { headers: { Cookie: hrSession.cookie } },
      ),
    )
    assert.equal(readyRes.status, 200)
    let readyHtml = await readyRes.text()
    assert.ok(readyHtml.includes('PREREQUISITES INCOMPLETE') || readyHtml.includes('READY FOR AUTHORIZATION'))

    // Phase 4: Flag administration authorization grant -> revoke
    let flagValidUntil = new Date(Date.now() + 30 * 86_400_000).toISOString().slice(0, 10)
    let flagGrantRes = await router.fetch(
      postForm(routes.admin.qualifications.flagGrant.href(), hrSession, {
        user_id: survId,
        flag_code: 'PA',
        scope_codes: 'scope.solas_statutory',
        valid_until: flagValidUntil,
        reason: 'Panama Maritime Authority delegation',
      }),
    )
    assert.equal(flagGrantRes.status, 302)

    let flagRow = await pool.query(
      `select id, flag_code, status from qual.flag_authorization where user_id = $1 and flag_code = 'PA' limit 1`,
      [survId],
    )
    assert.equal(flagRow.rows.length, 1)
    assert.equal(flagRow.rows[0].status, 'active')
    let flagId = flagRow.rows[0].id as string

    // Phase 4: Enqueue 60-day expiry & monitoring reminders
    let remRes = await router.fetch(
      postForm(routes.admin.qualifications.reminders.href(), hrSession, {
        within_days: '60',
      }),
    )
    assert.equal(remRes.status, 302)
    let outboxRow = await pool.query(
      `select id, kind from core.outbox where kind = 'qual_expiry_reminder' and enqueued_by = $1 order by created_at desc limit 1`,
      [hrId],
    )
    assert.equal(outboxRow.rows.length, 1)

    // Phase 4: Printable RO Code Competency Dossier
    let dossierRes = await router.fetch(
      new Request(`http://localhost:3000${routes.training.dossier.href({ userId: survId })}`, {
        headers: { Cookie: survSession.cookie },
      }),
    )
    assert.equal(dossierRes.status, 200)
    let dossierHtml = await dossierRes.text()
    assert.ok(dossierHtml.includes('RO Code Surveyor Qualification &amp; Training Dossier'))
    assert.ok(dossierHtml.includes('QT Test Surveyor'))
    assert.ok(dossierHtml.includes('PA'))

    // Revoke flag authorization
    let flagRevokeRes = await router.fetch(
      postForm(routes.admin.qualifications.flagRevoke.href(), hrSession, {
        id: flagId,
        reason: 'Delegation superseded by annual renewal',
      }),
    )
    assert.equal(flagRevokeRes.status, 302)
    let afterFlagRevoke = await pool.query(`select status from qual.flag_authorization where id = $1`, [flagId])
    assert.equal(afterFlagRevoke.rows[0].status, 'revoked')
  })

  it('renders and saves the 3-grid surveyor qualification matrix and embeds it in the printable dossier', async () => {
    let pageRes = await router.fetch(
      new Request(
        `http://localhost:3000${routes.admin.qualifications.index.href()}?matrix_user_id=${encodeURIComponent(survId)}`,
        { headers: { Cookie: hrSession.cookie } },
      ),
    )
    assert.equal(pageRes.status, 200)
    let html = await pageRes.text()
    assert.ok(html.includes('Surveyor Qualification Matrix (Class / Modules / Statutory)'))
    assert.ok(html.includes('New Building'))
    assert.ok(html.includes('Fleet In Service'))
    assert.ok(html.includes('Class Specific Modules'))
    assert.ok(html.includes('IOPP-Tanker'))
    assert.ok(html.includes('Refrigerated Cargo System'))

    let saveRes = await router.fetch(
      postForm(routes.admin.qualifications.saveMatrix.href(), hrSession, {
        user_id: survId,
        basis_type: 'training_and_practical',
        evidence_note: 'Verified against RO Code logbook',
        reason: 'Initial surveyor matrix authorization',
        cell__BULK__FIS_ANNUAL: 'L',
        cell__DD__MODULE: 'Q',
        cell__SC__ANNUAL: 'Q',
        cell__TON__INITIAL: 'T',
      }),
    )
    assert.equal(saveRes.status, 302)

    let rows = await pool.query(
      `select row_code, col_code, level, basis_type
         from qual.staff_matrix_entry
        where user_id = $1 and status = 'active' and revoked_at is null
        order by row_code, col_code`,
      [survId],
    )
    assert.equal(rows.rows.length, 4)
    assert.deepEqual(
      rows.rows.map((r) => `${r.row_code}:${r.col_code}=${r.level}`),
      ['BULK:FIS_ANNUAL=L', 'DD:MODULE=Q', 'SC:ANNUAL=Q', 'TON:INITIAL=T'],
    )

    // Printable dossier renders the embedded read-only qualification matrix
    let dossierRes = await router.fetch(
      new Request(`http://localhost:3000${routes.training.dossier.href({ userId: survId })}`, {
        headers: { Cookie: survSession.cookie },
      }),
    )
    assert.equal(dossierRes.status, 200)
    let dossierHtml = await dossierRes.text()
    assert.ok(dossierHtml.includes('Surveyor Qualification Matrix (Class / Modules / Statutory)'))
    assert.ok(dossierHtml.includes('4 active cells'))
  })

  it('supports Phase 5 int_training onboarding plans, T/P sign-offs, remedial suspension holds, and compliance sweep', async () => {
    // 1. int_training accesses /admin/qualifications & saves RO Code surveyor profile (24m monitoring / 3m grace)
    let adminRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.qualifications.index.href()}`, {
        headers: { Cookie: trnSession.cookie },
      }),
    )
    assert.equal(adminRes.status, 200)
    let adminHtml = await adminRes.text()
    assert.ok(adminHtml.includes('Surveyor RO Code Profile'))
    assert.ok(adminHtml.includes('Corrective Remedial Cases'))

    let profRes = await router.fetch(
      postForm(routes.admin.qualifications.profileSave.href(), trnSession, {
        user_id: survId,
        is_exclusive: 'true',
        academic_qualification: 'B.Eng Marine Engineering',
        prior_maritime_years: '6',
        verify_entry: 'true',
        monitoring_interval_months: '24',
        grace_period_months: '3',
        reason: 'Onboarding RO Code entry verification',
      }),
    )
    assert.equal(profRes.status, 302)

    let savedProf = await pool.query(
      `select monitoring_interval_months, grace_period_months from qual.staff_competency_profile where user_id = $1`,
      [survId],
    )
    assert.equal(savedProf.rows[0]?.monitoring_interval_months, 24)
    assert.equal(savedProf.rows[0]?.grace_period_months, 3)

    // 2. int_training creates Onboarding Training Plan with BULK qualification selection (multi-row + columns + exact matrix cell)
    let trnPageRes = await router.fetch(
      new Request(`http://localhost:3000${routes.training.index.href()}`, {
        headers: { Cookie: trnSession.cookie },
      }),
    )
    assert.equal(trnPageRes.status, 200)
    let trnPageHtml = await trnPageRes.text()
    assert.ok(trnPageHtml.includes('Bulk Select Target Qualifications'))
    assert.ok(trnPageHtml.includes('name="bulk_row_codes"'))
    assert.ok(trnPageHtml.includes('Select Exact Matrix Cells'))

    // Simulate real browser submitting all ~150+ empty matrix cell selects alongside bulk selections
    let browserMatrixFields: Record<string, string | string[]> = {
      user_id: survId,
      title: 'Onboarding MARPOL Annex I Plan',
      plan_kind: 'onboarding',
      bulk_row_codes: ['IOPP', 'SC'],
      bulk_col_codes: ['ANNUAL', 'RENEWAL'],
      bulk_target_level: 'Q',
      cell__DD__MODULE: 'Q',
      assigned_tutor_id: hrId,
      target_completion_date: '2027-06-30',
    }
    for (let i = 0; i < 160; i++) {
      browserMatrixFields[`cell__EMPTY_${i}__ANNUAL`] = ''
    }

    let planRes = await router.fetch(
      postForm(routes.training.planCreate.href(), trnSession, browserMatrixFields),
    )
    assert.equal(planRes.status, 302)

    let planRow = await pool.query(
      `select id from qual.training_plan where user_id = $1 and title = 'Onboarding MARPOL Annex I Plan' limit 1`,
      [survId],
    )
    assert.equal(planRow.rows.length, 1)
    let planId = planRow.rows[0].id as string

    let bulkTargets = await pool.query(
      `select row_code, col_code, target_level from qual.training_plan_target where plan_id = $1 order by row_code, col_code`,
      [planId],
    )
    assert.deepEqual(
      bulkTargets.rows.map((r) => `${r.row_code}:${r.col_code}=${r.target_level}`),
      ['DD:MODULE=Q', 'IOPP:ANNUAL=Q', 'IOPP:RENEWAL=Q', 'SC:ANNUAL=Q', 'SC:RENEWAL=Q'],
    )

    // PR 7 §5.5: HO Training credits a module via documented prior RO experience
    let creditCandidate = await pool.query(
      `select e.id
         from qual.staff_module_enrollment e
        where e.plan_id = $1 and e.module_code = 'TM-MOD-DD-IWS'`,
      [planId],
    )
    assert.equal(creditCandidate.rows.length, 1)
    let creditRes = await router.fetch(
      postForm(routes.training.moduleCreditPrior.href(), trnSession, {
        plan_id: planId,
        enrollment_id: creditCandidate.rows[0].id,
        exemption_reason: 'Verified 6 years dry-dock survey authorization at IACS member RO',
      }),
    )
    assert.equal(creditRes.status, 302)
    let creditedRow = await pool.query(
      `select status, exemption_reason from qual.staff_module_enrollment where id = $1`,
      [creditCandidate.rows[0].id],
    )
    assert.equal(creditedRow.rows[0].status, 'exempted_prior_ro')

    // Complete auto-enrolled training_plan courses (simulating verified theoretical records)
    await pool.query(
      `update qual.staff_course_enrollment
          set status = 'completed', completed_at = now()
        where plan_id = $1`,
      [planId],
    )

    // 3. Trainer examines T-modules (TM-GEN-RO & TM-STAT-MARPOL) via HTTP action
    let tMods = await pool.query(
      `select e.id, e.module_code
         from qual.staff_module_enrollment e
         join qual.training_module m on m.code = e.module_code
        where e.plan_id = $1 and m.module_type = 'T' and e.status not in ('examined_passed', 'exempted_prior_ro')
        order by m.is_general desc, m.code`,
      [planId],
    )
    assert.ok(tMods.rows.length >= 2)
    for (let tm of tMods.rows) {
      let exRes = await router.fetch(
        postForm(routes.training.moduleExamine.href(), trnSession, {
          plan_id: planId,
          enrollment_id: tm.id,
          exam_score: '90',
          exam_method: 'written',
          passed: 'true',
          remarks: `Passed ${tm.module_code} examination`,
        }),
      )
      assert.equal(exRes.status, 302)
    }

    // Link a signed-off practical training log to IOPP / PM-STAT-MARPOL so Tutor can confirm P-module
    let pMod = await pool.query(
      `select e.id, e.module_code
         from qual.staff_module_enrollment e
         join qual.training_module m on m.code = e.module_code
        where e.plan_id = $1 and e.module_code = 'PM-STAT-MARPOL'
        limit 1`,
      [planId],
    )
    assert.equal(pMod.rows.length, 1)
    await pool.query(
      `update qual.practical_training_log
          set matrix_row_code = 'IOPP', module_code = $2
        where trainee_user_id = $1 and signed_off_at is not null`,
      [survId, pMod.rows[0].module_code],
    )

    // 4. Tutor confirms P-module -> target flips to ready_for_grant -> HO Training grants IOPP:ANNUAL
    let tutorRes = await router.fetch(
      postForm(routes.training.moduleTutorConfirm.href(), trnSession, {
        plan_id: planId,
        enrollment_id: pMod.rows[0].id,
        remarks: 'Witnessed IOPP survey competently performed',
      }),
    )
    assert.equal(tutorRes.status, 302)

    let targetRow = await pool.query(
      `select id, status from qual.training_plan_target where plan_id = $1 and row_code = 'IOPP' and col_code = 'ANNUAL'`,
      [planId],
    )
    assert.equal(targetRow.rows[0].status, 'ready_for_grant')

    let grantTargetRes = await router.fetch(
      postForm(routes.training.planGrantTarget.href(), trnSession, {
        plan_id: planId,
        target_id: targetRow.rows[0].id,
        reason: 'All T and P modules passed and confirmed',
      }),
    )
    assert.equal(grantTargetRes.status, 302)

    let ioppCell = await pool.query(
      `select status, level from qual.staff_matrix_entry where user_id = $1 and row_code = 'IOPP' and col_code = 'ANNUAL' and revoked_at is null`,
      [survId],
    )
    assert.equal(ioppCell.rows[0]?.status, 'active')
    assert.equal(ioppCell.rows[0]?.level, 'Q')

    // 5. HO Training opens Corrective Remedial Case -> immediately suspends IOPP -> completes requirement -> reinstates
    let remOpenRes = await router.fetch(
      postForm(routes.admin.qualifications.remedialOpen.href(), trnSession, {
        user_id: survId,
        source_type: 'unqualified_survey',
        affected_row_codes: 'IOPP',
        suspend_immediately: 'true',
        remedial_course_code: 'TRN-RO-CORE',
        remedial_requirement_desc: 'Complete remedial MARPOL review',
        reason: 'Unqualified IOPP deficiency identified during internal review',
      }),
    )
    assert.equal(remOpenRes.status, 302)

    let suspCell = await pool.query(
      `select status, suspension_reason_code from qual.staff_matrix_entry where user_id = $1 and row_code = 'IOPP' and col_code = 'ANNUAL' and revoked_at is null`,
      [survId],
    )
    assert.equal(suspCell.rows[0]?.status, 'suspended')
    assert.equal(suspCell.rows[0]?.suspension_reason_code, 'corrective_action')

    let remReq = await pool.query(
      `select rr.id, rr.case_id from qual.remedial_requirement rr join qual.remedial_case rc on rc.id = rr.case_id where rc.user_id = $1 limit 1`,
      [survId],
    )
    let remCompRes = await router.fetch(
      postForm(routes.admin.qualifications.remedialRequirementComplete.href(), trnSession, {
        requirement_id: remReq.rows[0].id,
        notes: 'Remedial refresher completed',
      }),
    )
    assert.equal(remCompRes.status, 302)

    let remReinstateRes = await router.fetch(
      postForm(routes.admin.qualifications.remedialReinstate.href(), trnSession, {
        case_id: remReq.rows[0].case_id,
        closure_notes: 'Verified remedial completion; reinstated with 6-month probation',
      }),
    )
    assert.equal(remReinstateRes.status, 302)

    let restoredCell = await pool.query(
      `select status from qual.staff_matrix_entry where user_id = $1 and row_code = 'IOPP' and col_code = 'ANNUAL' and revoked_at is null`,
      [survId],
    )
    assert.equal(restoredCell.rows[0]?.status, 'active')

    // 6. Batch refresher enrollment + Automated Compliance Sweep via HTTP action
    let batchRes = await router.fetch(
      postForm(routes.admin.qualifications.batchEnroll.href(), trnSession, {
        course_code: 'TRN-ANNUAL-REFRESHER',
        enrollment_reason: 'refresher',
        affected_row_codes: 'IOPP',
        due_date: '2026-01-01',
        user_id: survId,
      }),
    )
    assert.equal(batchRes.status, 302)

    let sweepRes = await router.fetch(
      postForm(routes.admin.qualifications.complianceSweep.href(), trnSession, {}),
    )
    assert.equal(sweepRes.status, 302)

    let sweptCell = await pool.query(
      `select status, suspension_reason_code from qual.staff_matrix_entry where user_id = $1 and row_code = 'IOPP' and col_code = 'ANNUAL' and revoked_at is null`,
      [survId],
    )
    assert.equal(sweptCell.rows[0]?.status, 'suspended')
    assert.equal(sweptCell.rows[0]?.suspension_reason_code, 'refresher_overdue')

    // 7. Enriched Competency Dossier renders RO Code policy, training plans & remedial history
    let dossierRes = await router.fetch(
      new Request(`http://localhost:3000${routes.training.dossier.href({ userId: survId })}`, {
        headers: { Cookie: trnSession.cookie },
      }),
    )
    assert.equal(dossierRes.status, 200)
    let dossierHtml = await dossierRes.text()
    // Reinstatement from remedial case schedules 6-month probationary monitoring (overriding 24m)
    assert.ok(dossierHtml.includes('Monitoring: 6m'))
    assert.ok(dossierHtml.includes('Grace: 3m'))
    assert.ok(dossierHtml.includes('Onboarding MARPOL Annex I Plan'))
    assert.ok(dossierHtml.includes('Corrective Remedial Cases'))
  })
})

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
    assert.ok(html.includes('Qualification Matrix'))

    let authTabRes = await router.fetch(
      new Request(`http://localhost:3000${routes.admin.qualifications.index.href()}?tab=authorizations`, {
        headers: { Cookie: hrSession.cookie },
      }),
    )
    assert.equal(authTabRes.status, 200)
    let authTabHtml = await authTabRes.text()
    assert.ok(authTabHtml.includes('Flag Administration &amp; Notified Body Authorizations'))

    // Grant qualification cell via single-source-of-truth matrix save
    let saveRes = await router.fetch(
      postForm(routes.admin.qualifications.saveMatrix.href(), hrSession, {
        user_id: survId,
        cell__SC__ANNUAL: 'Q',
        basis_type: 'training_and_practical',
        reason: 'Passed RO Code SOLAS board assessment',
      }),
    )
    assert.equal(saveRes.status, 302)

    let smeRow = await pool.query(
      `select id, status, level from qual.staff_matrix_entry
        where user_id = $1 and row_code = 'SC' and col_code = 'ANNUAL' and revoked_at is null
        order by created_at desc limit 1`,
      [survId],
    )
    assert.equal(smeRow.rows.length, 1)
    assert.equal(smeRow.rows[0].status, 'active')
    assert.equal(smeRow.rows[0].level, 'Q')

    // Revoke via matrix save with level=null
    let revokeRes = await router.fetch(
      postForm(routes.admin.qualifications.saveMatrix.href(), hrSession, {
        user_id: survId,
        cell__SC__ANNUAL: '',
        basis_type: 'training_and_practical',
        reason: 'Scope reassigned to another division',
      }),
    )
    assert.equal(revokeRes.status, 302)
    let afterRevoke = await pool.query(`select status, revoked_at from qual.staff_matrix_entry where id = $1`, [smeRow.rows[0].id])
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

    // HR creates a new theoretical course in the RO Code Curriculum Admin (/admin/training-catalog)
    let courseRes = await router.fetch(
      postForm(routes.admin.trainingCatalog.courseUpsert.href(), hrSession, {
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
    assert.ok(trnHtml.includes('CERT-RO-2026-88'), 'Own verified training record appears in My Recent Training Submissions')
    assert.ok(!trnHtml.includes('Mandatory Course Enrollments'), 'Org-wide mandatory course enrollments table removed from /training')
    assert.ok(!trnHtml.includes('Witnessed Activity Monitoring'), 'Duplicate org-wide monitoring table removed from /training')
    assert.ok(!trnHtml.includes('Staff Member (Defaults to Self)'), 'Unbounded staff dropdown removed from /training')
    assert.ok(!trnHtml.includes('Training Course Catalog'), 'Legacy course catalog form removed from /training')
    assert.ok(!trnHtml.includes('Prepare Training Plan &amp; Auto-Enroll Modules'), 'Legacy inline plan form removed from /training')
    assert.ok(!trnHtml.includes('Open Progress Board'), 'Legacy inline progress board removed from /training')

    // For HR verifier, already-verified record should NOT appear in Pending Course Verifications queue
    let hrInboxRes = await router.fetch(
      new Request(`http://localhost:3000${routes.training.index.href()}`, {
        headers: { Cookie: hrSession.cookie },
      }),
    )
    assert.equal(hrInboxRes.status, 200)
    let hrInboxHtml = await hrInboxRes.text()
    assert.ok(hrInboxHtml.includes('Pending Course Verifications'), 'HR sees action-only Pending Course Verifications queue')
    assert.ok(!hrInboxHtml.includes('CERT-RO-2026-88'), 'Already-verified record leaves HR Pending Course Verifications queue')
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

    // S-2: Qualified technical mentor (int_surveyor) assigned alongside trainee on the job
    let uMentor = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT Test Mentor Surveyor', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-mentor-${Date.now()}-${Math.floor(Math.random() * 10000)}@mms.test`],
    )
    let mentorId = uMentor.rows[0].id as string
    await pool.query(
      `insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
       values ($1, 'internal', 'int_surveyor', 'global', 'manual', $2, 'QT Phase3 mentor surveyor')`,
      [mentorId, hrId],
    )
    await pool.query(
      `insert into survey.job_participant (job_id, user_id, is_trainee, is_monitor)
       values ($1, $2, true, false), ($1, $3, false, true)
       on conflict (job_id, user_id) do nothing`,
      [testJobId, survId, mentorId],
    )
    await pool.query(
      `insert into qual.staff_matrix_entry (user_id, row_code, col_code, level, status, granted_by, grant_reason)
       values ($1, 'SC', 'ANNUAL', 'Q', 'active', $2, 'Mentor qualification for QT Phase3 test')`,
      [mentorId, hrId],
    )
    let mentorSession = await createSession(mentorId, 'internal', 'int_surveyor')

    // Log supervised practical training on the job (pending mentor sign-off)
    let logRes = await router.fetch(
      postForm(routes.jobs.practicalLog.href({ id: testJobId }), hrSession, {
        trainee_user_id: survId,
        mentor_user_id: mentorId,
        qualification_code: 'SC',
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

    // S-2: Non-technical HR role cannot sign off technical practical competence
    let hrSign = await router.fetch(
      postForm(routes.training.practicalSignOff.href(), hrSession, {
        id: ptId,
        competency_rating: 'satisfactory',
        remarks: 'HR sign-off attempt',
      }),
    )
    assert.equal(hrSign.status, 403)

    // Qualified technical mentor signs off
    let mentorSign = await router.fetch(
      postForm(routes.training.practicalSignOff.href(), mentorSession, {
        id: ptId,
        competency_rating: 'satisfactory',
        remarks: 'Mentor verified competence',
      }),
    )
    assert.equal(mentorSign.status, 302)
    let afterSign = await pool.query(`select signed_off_by from qual.practical_training_log where id = $1`, [ptId])
    assert.equal(afterSign.rows[0].signed_off_by, mentorId)

    // Designate hrId as authorized monitor per RO Code Appendix 1 A1.9.2.1
    await pool.query(
      `insert into qual.staff_competency_profile (user_id, is_authorized_monitor)
       values ($1, true)
       on conflict (user_id) do update set is_authorized_monitor = true`,
      [hrId],
    )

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

    // Phase 4: Flag administration authorization grant -> suspend -> reinstate -> revoke
    let flagValidUntil = new Date(Date.now() + 30 * 86_400_000).toISOString().slice(0, 10)
    let flagGrantRes = await router.fetch(
      postForm(routes.admin.qualifications.flagGrant.href(), hrSession, {
        user_id: survId,
        authority_kind: 'flag_state',
        flag_code: 'PA',
        scope_code: ['SC', 'SE', 'YACHT_COM'],
        valid_until: flagValidUntil,
        reason: 'Panama Maritime Authority delegation',
      }),
    )
    assert.equal(flagGrantRes.status, 302)

    let flagRow = await pool.query(
      `select id, authority_kind, flag_code, scope_codes, status from qual.flag_authorization where user_id = $1 and flag_code = 'PA' limit 1`,
      [survId],
    )
    assert.equal(flagRow.rows.length, 1)
    assert.equal(flagRow.rows[0].authority_kind, 'flag_state')
    assert.equal(flagRow.rows[0].status, 'active')
    assert.deepEqual(flagRow.rows[0].scope_codes, ['SC', 'SE', 'YACHT_COM'])
    let flagId = flagRow.rows[0].id as string

    // Grant EU MED Notified Body authorization
    let medGrantRes = await router.fetch(
      postForm(routes.admin.qualifications.flagGrant.href(), hrSession, {
        user_id: survId,
        authority_kind: 'notified_body',
        flag_code: 'EU_MED',
        scope_code: ['MED_LSA', 'MED_FFE'],
        reason: 'EU MED Notified Body appointment',
      }),
    )
    assert.equal(medGrantRes.status, 302)

    // Suspend & reinstate PA authorization
    let flagSuspendRes = await router.fetch(
      postForm(routes.admin.qualifications.flagSuspend.href(), hrSession, {
        id: flagId,
        reason: 'Pending annual flag audit review',
      }),
    )
    assert.equal(flagSuspendRes.status, 302)
    let afterSuspend = await pool.query(`select status from qual.flag_authorization where id = $1`, [flagId])
    assert.equal(afterSuspend.rows[0].status, 'suspended')

    let flagReinstateRes = await router.fetch(
      postForm(routes.admin.qualifications.flagReinstate.href(), hrSession, {
        id: flagId,
        reason: 'Annual flag audit cleared',
      }),
    )
    assert.equal(flagReinstateRes.status, 302)
    let afterReinstate = await pool.query(`select status from qual.flag_authorization where id = $1`, [flagId])
    assert.equal(afterReinstate.rows[0].status, 'active')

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

  it('supports onboarding bulk training plans, T/P sign-offs, remedial suspension holds, and compliance sweep', async () => {
    let suffix = `p5-${Date.now()}`
    let hoRes = await pool.query(`select id from core.org_unit where code = 'HO' limit 1`)
    let hoId = hoRes.rows[0].id as string
    let uApprover = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT Test Approver', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-appr-${suffix}@mms.test`],
    )
    let approverId = uApprover.rows[0].id as string
    await pool.query(
      `insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
       values ($1, 'internal', 'hr_directors', 'compliance', $2, tstzrange(now() - interval '1 day', null), $3, 'test setup')`,
      [approverId, hoId, trnId],
    )
    await pool.query(
      `insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
       values ($1, 'internal', 'int_compliance', 'global', 'manual', $2, 'test setup')`,
      [approverId, trnId],
    )
    let approverSession = await createSession(approverId, 'internal', 'int_compliance')

    try {
      // 1. int_training accesses /admin/qualifications?tab=profiles & saves RO Code surveyor profile (24m monitoring / 3m grace)
      let adminRes = await router.fetch(
        new Request(`http://localhost:3000${routes.admin.qualifications.index.href()}?tab=profiles&profile_user_id=${encodeURIComponent(survId)}`, {
          headers: { Cookie: trnSession.cookie },
        }),
      )
      assert.equal(adminRes.status, 200)
      let adminHtml = await adminRes.text()
      assert.ok(adminHtml.includes('Surveyor RO Code Profile'))
      assert.ok(adminHtml.includes('Suspensions &amp; Reinstatement'))
      assert.ok(!adminHtml.includes('Training Operations Workflows'))

      let profRes = await router.fetch(
        postForm(routes.admin.qualifications.profileSave.href(), trnSession, {
          user_id: survId,
          is_exclusive: 'true',
          academic_qualification: 'B.Eng Marine Engineering',
          prior_maritime_years: '6',
          verify_entry: 'true',
          english_proficiency_verified: 'true',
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

      // 2. int_training creates Onboarding Training Plan via /training/plans/new with BULK qualification selection
      let planNewRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.planNew.href()}`, {
          headers: { Cookie: trnSession.cookie },
        }),
      )
      assert.equal(planNewRes.status, 200)
      let planNewHtml = await planNewRes.text()
      assert.ok(planNewHtml.includes('Selected Competencies'))
      assert.ok(planNewHtml.includes('Classification Ship-Type Surveys'))
      assert.ok(planNewHtml.includes('Classification Specialized Modules'))
      assert.ok(planNewHtml.includes('Statutory Convention Surveys'))
      assert.ok(planNewHtml.includes('Auditor Qualification'))
      assert.ok(planNewHtml.includes('Plan Approval Qualification'))
      assert.ok(!planNewHtml.includes('MTS Review'))
      assert.ok(planNewHtml.includes('Intermediate / Periodical'))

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
      assert.ok((planRes.headers.get('location') ?? '').includes('/training/plans/'))

      let planRow = await pool.query(
        `select id, status from qual.training_plan where user_id = $1 and title = 'Onboarding MARPOL Annex I Plan' limit 1`,
        [survId],
      )
      assert.equal(planRow.rows.length, 1)
      assert.equal(planRow.rows[0].status, 'pending_approval')
      let planId = planRow.rows[0].id as string

      // Independent four-eyes approval activates the plan
      let approveRes = await router.fetch(
        postForm(routes.training.planApprove.href(), approverSession, {
          plan_id: planId,
          notes: 'Approved onboarding plan under four-eyes control',
        }),
      )
      assert.equal(approveRes.status, 302)

      let bulkTargets = await pool.query(
        `select row_code, col_code, target_level from qual.training_plan_target where plan_id = $1 order by row_code, col_code`,
        [planId],
      )
      assert.deepEqual(
        bulkTargets.rows.map((r) => `${r.row_code}:${r.col_code}=${r.target_level}`),
        ['DD:MODULE=Q', 'IOPP:ANNUAL=Q', 'IOPP:RENEWAL=Q', 'SC:ANNUAL=Q', 'SC:RENEWAL=Q'],
      )

      // Step 2A inline workflow: log a pending mandatory course exam directly from /training/plans/:planId and verify it inline
      let pendingCourseRow = await pool.query(
        `select sce.course_code, sce.module_code, tc.id as course_id
           from qual.staff_course_enrollment sce
           join qual.training_course tc on tc.code = sce.course_code
           left join qual.training_module m on m.code = sce.module_code
          where sce.plan_id = $1 and sce.status <> 'completed'
          order by coalesce(m.is_general, false) desc, sce.module_code
          limit 1`,
        [planId],
      )
      if (pendingCourseRow.rows.length > 0) {
        let logCourseRes = await router.fetch(
          postForm(routes.training.submit.href(), trnSession, {
            plan_id: planId,
            user_id: survId,
            course_id: pendingCourseRow.rows[0].course_id,
            provider_name: 'MMS Maritime Academy',
            completed_on: '2026-12-05',
            duration_hours: '16',
            exam_score: '90',
          }),
        )
        assert.equal(logCourseRes.status, 302)
        assert.ok((logCourseRes.headers.get('location') ?? '').includes(`/training/plans/${planId}`))

        let subRecRow = await pool.query(
          `select id from qual.staff_training_record where user_id = $1 and course_id = $2 and status = 'submitted' order by created_at desc limit 1`,
          [survId, pendingCourseRow.rows[0].course_id],
        )
        assert.equal(subRecRow.rows.length, 1)

        let verifyCourseRes = await router.fetch(
          postForm(routes.training.verify.href(), trnSession, {
            plan_id: planId,
            id: subRecRow.rows[0].id,
            decision: 'verified',
            reason: 'Verified course examination inline from training plan',
          }),
        )
        assert.equal(verifyCourseRes.status, 302)
        assert.ok((verifyCourseRes.headers.get('location') ?? '').includes(`/training/plans/${planId}`))

        // Course exam verification automatically passes the linked RO Code T-module (e.g. TM-GEN-RO)
        if (pendingCourseRow.rows[0].module_code) {
          let autoPassedMod = await pool.query(
            `select status, exam_score from qual.staff_module_enrollment
              where plan_id = $1 and module_code = $2`,
            [planId, pendingCourseRow.rows[0].module_code],
          )
          assert.equal(autoPassedMod.rows[0]?.status, 'examined_passed')
          assert.equal(Number(autoPassedMod.rows[0]?.exam_score), 90)
        }
      }

      // Complete any remaining auto-enrolled training_plan courses so all T-modules unlock
      await pool.query(
        `update qual.staff_course_enrollment
            set status = 'completed', completed_at = now()
          where plan_id = $1`,
        [planId],
      )

      // Non-trainer station manager (int_manager without is_authorized_trainer) sees clear authority notice instead of Record Exam form
      await pool.query(
        `insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
         values ($1, 'internal', 'int_manager', 'global', 'manual', $2, 'manager exam check')
         on conflict do nothing`,
        [approverId, trnId],
      )
      let mgrSession = await createSession(approverId, 'internal', 'int_manager')
      let mgrDetailRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.planDetail.href({ planId })}`, {
          headers: { Cookie: mgrSession.cookie },
        }),
      )
      assert.equal(mgrDetailRes.status, 200)
      let mgrDetailHtml = await mgrDetailRes.text()
      assert.ok(mgrDetailHtml.includes('Step 2A — Mandatory Course Examinations'))
      assert.ok(mgrDetailHtml.includes('Step 2B — Theoretical (T) Module Progress'))
      assert.ok(!mgrDetailHtml.includes('>Record Exam<'))

      // Direct POST to moduleExamine by non-trainer int_manager returns 403 with clear inline reason
      let firstUnexaminedT = await pool.query(
        `select e.id from qual.staff_module_enrollment e
           join qual.training_module m on m.code = e.module_code
          where e.plan_id = $1 and m.module_type = 'T' and e.status not in ('examined_passed', 'exempted_prior_ro')
          limit 1`,
        [planId],
      )
      assert.equal(firstUnexaminedT.rows.length, 1)
      let nonTrainerExamRes = await router.fetch(
        postForm(routes.training.moduleExamine.href(), mgrSession, {
          plan_id: planId,
          enrollment_id: firstUnexaminedT.rows[0].id,
          exam_score: '85',
          exam_method: 'written',
          remarks: 'Unauthorized trainer attempt',
        }),
      )
      assert.equal(nonTrainerExamRes.status, 403)
      assert.ok((await nonTrainerExamRes.text()).includes('Authorized Trainer authority is required'))

      // 3. Trainer examines T-modules (TM-GEN-RO & TM-STAT-MARPOL) via HTTP action
      let tMods = await pool.query(
        `select e.id, e.module_code
           from qual.staff_module_enrollment e
           join qual.training_module m on m.code = e.module_code
          where e.plan_id = $1 and m.module_type = 'T' and e.status not in ('examined_passed', 'exempted_prior_ro')
          order by m.is_general desc, m.code`,
        [planId],
      )
      assert.ok(tMods.rows.length >= 1)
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

      // 4. Tutor confirms P-module -> target flips to ready_for_grant -> HO Training recommends -> Independent approver grants IOPP:ANNUAL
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

      let recTargetRes = await router.fetch(
        postForm(routes.training.planRecommendTarget.href(), trnSession, {
          plan_id: planId,
          target_id: targetRow.rows[0].id,
          notes: 'All T and P modules passed and confirmed; recommended for Q grant',
        }),
      )
      assert.equal(recTargetRes.status, 302)

      let grantTargetRes = await router.fetch(
        postForm(routes.training.planGrantTarget.href(), approverSession, {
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

      // 5. HO Training opens Corrective Remedial Case -> immediately suspends IOPP -> completes requirement -> proposes -> independent reinstates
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

      let remPropRes = await router.fetch(
        postForm(routes.training.remedialProposeReinstatement.href(), trnSession, {
          case_id: remReq.rows[0].case_id,
          proposal_notes: 'Remedial refresher verified; proposing reinstatement',
        }),
      )
      assert.equal(remPropRes.status, 302)

      let remReinstateRes = await router.fetch(
        postForm(routes.admin.qualifications.remedialReinstate.href(), approverSession, {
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
      assert.ok(dossierHtml.includes(`href="${routes.training.planDetail.href({ planId })}"`))
      assert.ok(dossierHtml.includes('Corrective Remedial Cases'))
    } finally {
      await pool.query(`delete from iam.role_assignment where user_id = $1`, [approverId]).catch(() => {})
      await pool.query(`delete from iam.staff_position where user_id = $1`, [approverId]).catch(() => {})
      await pool.query(`delete from iam.session where user_id = $1`, [approverId]).catch(() => {})
      await pool.query(`delete from iam.app_user where id = $1`, [approverId]).catch(() => {})
    }
  })

  it('supports Phase 6 RO Code curriculum admin (/admin/training-catalog) and four-eyes workflows (/training/plans, /monitoring, /compliance)', async () => {
    // Create an independent Compliance Officer for strict four-eyes approvals
    let suffix = `p6-${Date.now()}`
    let hoRes = await pool.query(`select id from core.org_unit where code = 'HO' limit 1`)
    let hoId = hoRes.rows[0].id as string
    let uComp = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT Test Compliance', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-comp-${suffix}@mms.test`],
    )
    let compId = uComp.rows[0].id as string
    await pool.query(
      `insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
       values ($1, 'internal', 'hr_directors', 'compliance', $2, tstzrange(now() - interval '1 day', null), $3, 'phase 6 test setup')`,
      [compId, hoId, trnId],
    )
    await pool.query(
      `insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
       values ($1, 'internal', 'int_compliance', 'global', 'manual', $2, 'phase 6 test')`,
      [compId, trnId],
    )
    let compSession = await createSession(compId, 'internal', 'int_compliance')

    try {
      // 1. RBAC & 3-tab Curriculum Admin (/admin/training-catalog)
      let survCatalogRes = await router.fetch(
        new Request(`http://localhost:3000${routes.admin.trainingCatalog.index.href()}`, {
          headers: { Cookie: survSession.cookie },
        }),
      )
      assert.equal(survCatalogRes.status, 403)

      for (let tab of ['courses', 'modules', 'dependencies']) {
        let tabRes = await router.fetch(
          new Request(
            `http://localhost:3000${routes.admin.trainingCatalog.index.href()}?tab=${tab}&preview_row=IOPP&preview_col=ANNUAL`,
            { headers: { Cookie: trnSession.cookie } },
          ),
        )
        assert.equal(tabRes.status, 200)
        let html = await tabRes.text()
        assert.ok(html.includes('RO Code Appendix 2 Curriculum'))
        if (tab === 'modules') {
          assert.ok(!html.includes('Min Exam Score (%)'), 'Removed module-level Min Exam Score input')
          assert.ok(!html.includes('Quick Wildcard Matrix Row Mappings'), 'Removed redundant wildcard mapping grid')
        }
        if (tab === 'dependencies') {
          assert.ok(html.includes('Resolved Path for IOPP'))
        }
      }

      // Upsert RO Code module first, then create/edit/link/delete mandatory course from Tab 1
      let catCourseCode = `TRN-P6-${Date.now().toString().slice(-5)}`
      let catModCode = `TM-P6-${Date.now().toString().slice(-5)}`
      let catModRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.moduleUpsert.href(), trnSession, {
          code: catModCode,
          module_type: 'T',
          title: 'Phase 6 Test T-Module',
          ro_code_ref: 'RO Code App.2 §2.1',
        }),
      )
      assert.equal(catModRes.status, 302)

      let catCourseRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.courseUpsert.href(), trnSession, {
          code: catCourseCode,
          title: 'Phase 6 Mandatory Hull Course',
          training_kind: 'theoretical',
          delivery_mode: 'classroom',
          duration_hours: '12',
          passing_score: '75',
          sync_modules: '1',
          module_codes: [catModCode],
        }),
      )
      assert.equal(catCourseRes.status, 302)

      // Verify course-to-module link saved in qual.module_course_map and Edit page pre-populates
      let linkCheck = await pool.query(
        `select module_code from qual.module_course_map where course_code = $1`,
        [catCourseCode],
      )
      assert.deepEqual(
        linkCheck.rows.map((r) => r.module_code),
        [catModCode],
      )
      let editCourseRes = await router.fetch(
        new Request(
          `http://localhost:3000${routes.admin.trainingCatalog.index.href()}?tab=courses&edit_course=${catCourseCode}`,
          { headers: { Cookie: trnSession.cookie } },
        ),
      )
      assert.equal(editCourseRes.status, 200)
      let editCourseHtml = await editCourseRes.text()
      assert.ok(editCourseHtml.includes(`Edit Mandatory Course: ${catCourseCode}`))
      assert.ok(editCourseHtml.includes('Update Mandatory Course'))
      assert.ok(editCourseHtml.includes('id="course-editor"'))

      let editModRes = await router.fetch(
        new Request(
          `http://localhost:3000${routes.admin.trainingCatalog.index.href()}?tab=modules&edit_module=PM-CLS-ESP`,
          { headers: { Cookie: trnSession.cookie } },
        ),
      )
      assert.equal(editModRes.status, 200)
      let editModHtml = await editModRes.text()
      assert.ok(editModHtml.includes('Edit RO Code Module: PM-CLS-ESP'))
      assert.ok(editModHtml.includes('Update RO Code Module'))
      assert.ok(editModHtml.includes('id="module-editor"'))
      assert.ok(editModHtml.includes('#module-editor'))

      // Delete an unused temporary course via courseDelete -> hard deleted
      let tempCourseCode = `TRN-DEL-${Date.now().toString().slice(-5)}`
      let tempCreateRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.courseUpsert.href(), trnSession, {
          code: tempCourseCode,
          title: 'Temporary Deletable Course',
          training_kind: 'theoretical',
          delivery_mode: 'elearning',
          duration_hours: '4',
          passing_score: '70',
          sync_modules: '1',
          module_codes: [catModCode],
        }),
      )
      assert.equal(tempCreateRes.status, 302)
      let tempDelRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.courseDelete.href(), trnSession, {
          code: tempCourseCode,
        }),
      )
      assert.equal(tempDelRes.status, 302)
      let afterTempDel = await pool.query(`select id from qual.training_course where code = $1`, [tempCourseCode])
      assert.equal(afterTempDel.rows.length, 0)

      let mapAddRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.mapUpsert.href(), trnSession, {
          row_code: 'DD',
          col_code: 'MODULE',
          module_code: catModCode,
        }),
      )
      assert.equal(mapAddRes.status, 302)

      let depAddRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.depUpsert.href(), trnSession, {
          module_code: catModCode,
          prerequisite_module_code: 'TM-GEN-RO',
          dependency_kind: 'strict',
        }),
      )
      assert.equal(depAddRes.status, 302)

      let depDelRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.depDelete.href(), trnSession, {
          module_code: catModCode,
          prerequisite_module_code: 'TM-GEN-RO',
        }),
      )
      assert.equal(depDelRes.status, 302)

      let mapDelRes = await router.fetch(
        postForm(routes.admin.trainingCatalog.mapDelete.href(), trnSession, {
          row_code: 'DD',
          col_code: 'MODULE',
          module_code: catModCode,
        }),
      )
      assert.equal(mapDelRes.status, 302)

      // 2. Four-Eyes Training Plan Preparation Wizard & 5-Stage Lifecycle
      let newPlanPageRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.planNew.href()}`, {
          headers: { Cookie: trnSession.cookie },
        }),
      )
      assert.equal(newPlanPageRes.status, 200)
      assert.ok((await newPlanPageRes.text()).includes('Training Plan Preparation'))

      let p6CreateRes = await router.fetch(
        postForm(routes.training.planCreate.href(), trnSession, {
          user_id: survId,
          title: 'Phase 6 Four-Eyes Plan',
          plan_kind: 'scope_expansion',
          row_code: 'DD',
          col_code: 'MODULE',
          target_level: 'Q',
        }),
      )
      assert.equal(p6CreateRes.status, 302)
      let p6PlanRow = await pool.query(
        `select id, status from qual.training_plan where user_id = $1 and title = 'Phase 6 Four-Eyes Plan' limit 1`,
        [survId],
      )
      assert.equal(p6PlanRow.rows[0]?.status, 'pending_approval')
      let p6PlanId = p6PlanRow.rows[0].id as string

      // Preparer cannot self-approve (4-eyes violation)
      let selfApproveRes = await router.fetch(
        postForm(routes.training.planApprove.href(), trnSession, {
          plan_id: p6PlanId,
          notes: 'Attempting self-approval',
        }),
      )
      assert.notEqual(selfApproveRes.status, 302)

      // Independent Compliance Officer approves plan -> active
      let compApproveRes = await router.fetch(
        postForm(routes.training.planApprove.href(), compSession, {
          plan_id: p6PlanId,
          notes: 'Independent four-eyes approval granted',
        }),
      )
      assert.equal(compApproveRes.status, 302)

      let detailRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.planDetail.href({ planId: p6PlanId })}`, {
          headers: { Cookie: compSession.cookie },
        }),
      )
      assert.equal(detailRes.status, 200)
      assert.ok((await detailRes.text()).includes('Step 2B — Theoretical (T) Module Progress'))

      // Two-step Prior-RO credit on a module: trnSession requests -> trnSession cannot self-approve -> compSession approves
      let p6Mods = await pool.query(
        `select id, module_code from qual.staff_module_enrollment where plan_id = $1 order by module_code`,
        [p6PlanId],
      )
      assert.ok(p6Mods.rows.length >= 1)
      let firstModId = p6Mods.rows[0].id as string

      let credReqRes = await router.fetch(
        postForm(routes.training.moduleCreditRequest.href(), trnSession, {
          plan_id: p6PlanId,
          enrollment_id: firstModId,
          exemption_reason: 'Verified prior IACS RO dry-dock authorization dossier',
        }),
      )
      assert.equal(credReqRes.status, 302)

      let selfCredApprove = await router.fetch(
        postForm(routes.training.moduleCreditApprove.href(), trnSession, {
          plan_id: p6PlanId,
          enrollment_id: firstModId,
          approval_notes: 'Self-approval attempt',
        }),
      )
      assert.notEqual(selfCredApprove.status, 302)

      let compCredApprove = await router.fetch(
        postForm(routes.training.moduleCreditApprove.href(), compSession, {
          plan_id: p6PlanId,
          enrollment_id: firstModId,
          approval_notes: 'Independently verified prior RO certificate',
        }),
      )
      assert.equal(compCredApprove.status, 302)

      // Mark any remaining modules on this plan as completed so target becomes ready_for_grant
      await pool.query(
        `update qual.staff_module_enrollment set status = 'exempted_prior_ro', exempted_by = $2, exemption_reason = 'Verified'
          where plan_id = $1 and status not in ('examined_passed', 'tutor_confirmed', 'exempted_prior_ro')`,
        [p6PlanId, compId],
      )
      await pool.query(
        `update qual.training_plan_target set status = 'ready_for_grant' where plan_id = $1`,
        [p6PlanId],
      )

      // Four-eyes Qualification Recommendation -> Independent Grant
      let p6Target = await pool.query(
        `select id from qual.training_plan_target where plan_id = $1 limit 1`,
        [p6PlanId],
      )
      let p6TargetId = p6Target.rows[0].id as string

      let recRes = await router.fetch(
        postForm(routes.training.planRecommendTarget.href(), trnSession, {
          plan_id: p6PlanId,
          target_id: p6TargetId,
          notes: 'All T and P criteria met; recommended for Q grant',
        }),
      )
      assert.equal(recRes.status, 302)

      // Recommender cannot self-grant
      let selfGrantRes = await router.fetch(
        postForm(routes.training.planGrantTarget.href(), trnSession, {
          plan_id: p6PlanId,
          target_id: p6TargetId,
          reason: 'Attempting self-grant',
        }),
      )
      assert.notEqual(selfGrantRes.status, 302)

      // Independent officer (compSession) grants qualification
      let compGrantRes = await router.fetch(
        postForm(routes.training.planGrantTarget.href(), compSession, {
          plan_id: p6PlanId,
          target_id: p6TargetId,
          reason: 'Independent four-eyes qualification grant approved',
        }),
      )
      assert.equal(compGrantRes.status, 302)

      // 3. Four-Eyes Activity Monitoring Workflow (/training/monitoring)
      let monPageRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.monitoringIndex.href()}`, {
          headers: { Cookie: compSession.cookie },
        }),
      )
      assert.equal(monPageRes.status, 200)

      let monSubmitRes = await router.fetch(
        postForm(routes.training.monitoringCreate.href(), compSession, {
          monitored_user_id: survId,
          monitoring_date: '2026-12-01',
          monitoring_kind: 'field_survey',
          outcome: 'satisfactory',
          next_monitoring_due: '2028-12-01',
          findings_summary: 'Satisfactory 2-year field survey witnessing for Phase 6',
        }),
      )
      assert.equal(monSubmitRes.status, 302)

      let monRow = await pool.query(
        `select id, review_status from qual.activity_monitoring_record
          where monitored_user_id = $1 and findings_summary like '%Phase 6%'
          order by created_at desc limit 1`,
        [survId],
      )
      assert.equal(monRow.rows[0]?.review_status, 'submitted')
      let monId = monRow.rows[0].id as string

      // Monitor cannot self-review
      let selfMonReview = await router.fetch(
        postForm(routes.training.monitoringReview.href(), compSession, {
          record_id: monId,
          review_status: 'verified',
          review_notes: 'Self-review attempt',
        }),
      )
      assert.notEqual(selfMonReview.status, 302)

      // Independent HO Training verifies monitoring record
      let indepMonReview = await router.fetch(
        postForm(routes.training.monitoringReview.href(), trnSession, {
          record_id: monId,
          review_status: 'verified',
          review_notes: 'Independently reviewed and closed 2-year monitoring cycle',
        }),
      )
      assert.equal(indepMonReview.status, 302)

      // 4. Four-Eyes Suspension, Remedial & Reinstatement Workflow (/training/compliance)
      let compPageRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.complianceIndex.href()}`, {
          headers: { Cookie: trnSession.cookie },
        }),
      )
      assert.equal(compPageRes.status, 200)

      let openRemRes = await router.fetch(
        postForm(routes.admin.qualifications.remedialOpen.href(), trnSession, {
          user_id: survId,
          source_type: 'psc_detention',
          affected_row_codes: 'DD',
          suspend_immediately: 'true',
          reason: 'Phase 6 PSC detention follow-up suspension',
          return_to: 'compliance',
        }),
      )
      assert.equal(openRemRes.status, 302)
      assert.ok((openRemRes.headers.get('location') ?? '').includes('/training/compliance'))

      let p6RemCase = await pool.query(
        `select id from qual.remedial_case where user_id = $1 and reason like '%Phase 6 PSC%' order by created_at desc limit 1`,
        [survId],
      )
      let p6CaseId = p6RemCase.rows[0].id as string

      // HO Training proposes reinstatement
      let proposeRes = await router.fetch(
        postForm(routes.training.remedialProposeReinstatement.href(), trnSession, {
          case_id: p6CaseId,
          proposal_notes: 'All remedial actions verified; proposing reinstatement',
        }),
      )
      assert.equal(proposeRes.status, 302)

      // Proposer cannot self-reinstate
      let selfReinstateRes = await router.fetch(
        postForm(routes.admin.qualifications.remedialReinstate.href(), trnSession, {
          case_id: p6CaseId,
          closure_notes: 'Attempting self-reinstatement',
          return_to: 'compliance',
        }),
      )
      assert.notEqual(selfReinstateRes.status, 302)

      // Independent Compliance Officer approves reinstatement
      let indepReinstateRes = await router.fetch(
        postForm(routes.admin.qualifications.remedialReinstate.href(), compSession, {
          case_id: p6CaseId,
          closure_notes: 'Independent four-eyes reinstatement approved with probation',
          return_to: 'compliance',
        }),
      )
      assert.equal(indepReinstateRes.status, 302)
      assert.ok((indepReinstateRes.headers.get('location') ?? '').includes('/training/compliance'))
    } finally {
      await pool.query(`delete from qual.training_module where code like 'TM-P6-%'`)
      await pool.query(`delete from qual.training_course where code like 'TRN-P6-%'`)
      await pool.query(`delete from iam.app_user where id = $1`, [compId]).catch(() => {})
    }
  })

  it('implements RO Code two-stage progression: T-only plan skips P modules, Q plan auto-grants Stage 1 Trainee (T) then upgrades to Q without downgrading Q->L', async () => {
    let suffix = `2stg-${Date.now()}-${Math.floor(Math.random() * 10000)}`
    let hoRes = await pool.query(`select id from core.org_unit where code = 'HO' limit 1`)
    let shaRes = await pool.query(`select id from core.org_unit where code = 'SHA' limit 1`)
    let hoId = hoRes.rows[0].id as string
    let shaId = shaRes.rows[0].id as string

    let uComp = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT TwoStage Compliance', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-2stg-comp-${suffix}@mms.test`],
    )
    let compId = uComp.rows[0].id as string

    let uTrainee = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT TwoStage TraineeOnly', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-2stg-t-${suffix}@mms.test`],
    )
    let traineeOnlyId = uTrainee.rows[0].id as string

    let uTwoStage = await pool.query(
      `insert into iam.app_user (kind, display_name, email, status, entra_tenant_id, entra_object_id)
       values ('internal', 'QT TwoStage Surveyor', $1, 'active', '11111111-1111-1111-1111-111111111111', gen_random_uuid())
       returning id`,
      [`qt-2stg-q-${suffix}@mms.test`],
    )
    let twoStageId = uTwoStage.rows[0].id as string

    await pool.query(
      `insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
       values ($1, 'internal', 'hr_directors', 'compliance', $2, tstzrange(now() - interval '1 day', null), $4, '2stg test'),
              ($3, 'internal', 'senior_surveyors', 'survey', $5, tstzrange(now() - interval '1 day', null), $4, '2stg test'),
              ($6, 'internal', 'senior_surveyors', 'survey', $5, tstzrange(now() - interval '1 day', null), $4, '2stg test')`,
      [compId, hoId, traineeOnlyId, hrId, shaId, twoStageId],
    )
    await pool.query(
      `insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason)
       values ($1, 'internal', 'int_compliance', 'global', 'manual', $4, '2stg test'),
              ($2, 'internal', 'int_surveyor', 'global', 'manual', $4, '2stg test'),
              ($3, 'internal', 'int_surveyor', 'global', 'manual', $4, '2stg test')`,
      [compId, traineeOnlyId, twoStageId, hrId],
    )
    await pool.query(
      `insert into qual.staff_competency_profile (user_id, is_exclusive, entry_verified_at, english_proficiency_verified)
       values ($1, true, now(), true)
       on conflict (user_id) do update set entry_verified_at = now(), english_proficiency_verified = true`,
      [twoStageId],
    )
    let compSession = await createSession(compId, 'internal', 'int_compliance')

    try {
      // --- Case A: T-only plan enrolls only T modules (no P modules) and grants T once T modules pass ---
      let tPlanCreateRes = await router.fetch(
        postForm(routes.training.planCreate.href(), trnSession, {
          user_id: traineeOnlyId,
          title: `Trainee-Only DD Plan ${suffix}`,
          plan_kind: 'scope_expansion',
          row_code: 'DD',
          col_code: 'MODULE',
          target_level: 'T',
        }),
      )
      assert.equal(tPlanCreateRes.status, 302)

      let tPlanRow = await pool.query(
        `select id from qual.training_plan where user_id = $1 and title = $2`,
        [traineeOnlyId, `Trainee-Only DD Plan ${suffix}`],
      )
      let tPlanId = tPlanRow.rows[0].id as string

      let tPlanMods = await pool.query(
        `select e.id, e.module_code, m.module_type
           from qual.staff_module_enrollment e
           join qual.training_module m on m.code = e.module_code
          where e.plan_id = $1`,
        [tPlanId],
      )
      assert.ok(tPlanMods.rows.length >= 1, 'T-only plan should enroll at least one T module')
      assert.equal(
        tPlanMods.rows.filter((r) => r.module_type === 'P').length,
        0,
        'T-only plan must not enroll Practical (P) modules',
      )

      // 4-eyes approve T-only plan
      let tApproveRes = await router.fetch(
        postForm(routes.training.planApprove.href(), compSession, {
          plan_id: tPlanId,
          notes: 'Approved T-only plan',
        }),
      )
      assert.equal(tApproveRes.status, 302)

      // Complete all T modules via 4-eyes Prior-RO credit
      for (let mod of tPlanMods.rows) {
        let reqRes = await router.fetch(
          postForm(routes.training.moduleCreditRequest.href(), trnSession, {
            plan_id: tPlanId,
            enrollment_id: mod.id,
            exemption_reason: 'Verified prior RO theoretical qualification record',
          }),
        )
        assert.equal(reqRes.status, 302)
        let appRes = await router.fetch(
          postForm(routes.training.moduleCreditApprove.href(), compSession, {
            plan_id: tPlanId,
            enrollment_id: mod.id,
            approval_notes: 'Confirmed theoretical credit',
          }),
        )
        assert.equal(appRes.status, 302)
      }

      let tTargetAfter = await pool.query(
        `select id, status from qual.training_plan_target where plan_id = $1`,
        [tPlanId],
      )
      assert.equal(tTargetAfter.rows[0].status, 'ready_for_grant')

      let tDetailRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.planDetail.href({ planId: tPlanId })}`, {
          headers: { Cookie: compSession.cookie },
        }),
      )
      assert.equal(tDetailRes.status, 200)
      assert.ok((await tDetailRes.text()).includes('Not required (T target)'))

      // Recommend -> Grant T
      let tTargetId = tTargetAfter.rows[0].id as string
      let tRecRes = await router.fetch(
        postForm(routes.training.planRecommendTarget.href(), trnSession, {
          plan_id: tPlanId,
          target_id: tTargetId,
          notes: 'Theoretical complete; recommend Trainee (T)',
        }),
      )
      assert.equal(tRecRes.status, 302)
      let tGrantRes = await router.fetch(
        postForm(routes.training.planGrantTarget.href(), compSession, {
          plan_id: tPlanId,
          target_id: tTargetId,
          reason: 'Granted Trainee (T) authorization',
        }),
      )
      assert.equal(tGrantRes.status, 302)

      let tMatrix = await pool.query(
        `select level, status from qual.staff_matrix_entry
          where user_id = $1 and row_code = 'DD' and col_code = 'MODULE' and revoked_at is null`,
        [traineeOnlyId],
      )
      assert.equal(tMatrix.rows.length, 1)
      assert.equal(tMatrix.rows[0].level, 'T')

      // --- Case B: Q-target plan auto-grants Stage 1 Trainee (T) when T modules finish, then upgrades T -> Q ---
      let qPlanCreateRes = await router.fetch(
        postForm(routes.training.planCreate.href(), trnSession, {
          user_id: twoStageId,
          title: `Two-Stage DD Q Plan ${suffix}`,
          plan_kind: 'scope_expansion',
          row_code: 'DD',
          col_code: 'MODULE',
          target_level: 'Q',
        }),
      )
      assert.equal(qPlanCreateRes.status, 302)

      let qPlanRow = await pool.query(
        `select id from qual.training_plan where user_id = $1 and title = $2`,
        [twoStageId, `Two-Stage DD Q Plan ${suffix}`],
      )
      let qPlanId = qPlanRow.rows[0].id as string

      let qPlanMods = await pool.query(
        `select e.id, e.module_code, m.module_type
           from qual.staff_module_enrollment e
           join qual.training_module m on m.code = e.module_code
          where e.plan_id = $1`,
        [qPlanId],
      )
      let qTMods = qPlanMods.rows.filter((r) => r.module_type === 'T')
      let qPMods = qPlanMods.rows.filter((r) => r.module_type === 'P')
      assert.ok(qTMods.length >= 1, 'Q plan should enroll T module(s)')
      assert.ok(qPMods.length >= 1, 'Q plan should enroll P module(s)')

      let qApproveRes = await router.fetch(
        postForm(routes.training.planApprove.href(), compSession, {
          plan_id: qPlanId,
          notes: 'Approved Q plan',
        }),
      )
      assert.equal(qApproveRes.status, 302)

      // Before T modules finish, no matrix entry yet
      let beforeTMatrix = await pool.query(
        `select level from qual.staff_matrix_entry
          where user_id = $1 and row_code = 'DD' and col_code = 'MODULE' and revoked_at is null`,
        [twoStageId],
      )
      assert.equal(beforeTMatrix.rows.length, 0)

      // Complete all T modules (leaving P modules incomplete)
      for (let mod of qTMods) {
        let reqRes = await router.fetch(
          postForm(routes.training.moduleCreditRequest.href(), trnSession, {
            plan_id: qPlanId,
            enrollment_id: mod.id,
            exemption_reason: 'Verified theoretical training completion',
          }),
        )
        assert.equal(reqRes.status, 302)
        let appRes = await router.fetch(
          postForm(routes.training.moduleCreditApprove.href(), compSession, {
            plan_id: qPlanId,
            enrollment_id: mod.id,
            approval_notes: 'Theoretical verified for Stage 1',
          }),
        )
        assert.equal(appRes.status, 302)
      }

      // Stage 1 check: Trainee ('T') is automatically granted on the matrix while target is still in_progress!
      let stage1Matrix = await pool.query(
        `select level, status, training_plan_id from qual.staff_matrix_entry
          where user_id = $1 and row_code = 'DD' and col_code = 'MODULE' and revoked_at is null`,
        [twoStageId],
      )
      assert.equal(stage1Matrix.rows.length, 1, 'Stage 1 Trainee (T) should be auto-granted after T modules complete')
      assert.equal(stage1Matrix.rows[0].level, 'T')
      assert.equal(stage1Matrix.rows[0].status, 'active')
      assert.equal(stage1Matrix.rows[0].training_plan_id, qPlanId)

      let stage1Target = await pool.query(
        `select id, status from qual.training_plan_target where plan_id = $1`,
        [qPlanId],
      )
      assert.equal(stage1Target.rows[0].status, 'in_progress', 'Q target remains in_progress until P modules finish')

      let stage1DetailRes = await router.fetch(
        new Request(`http://localhost:3000${routes.training.planDetail.href({ planId: qPlanId })}`, {
          headers: { Cookie: compSession.cookie },
        }),
      )
      assert.equal(stage1DetailRes.status, 200)
      assert.ok((await stage1DetailRes.text()).includes('T (Trainee — Stage 1)'))

      // Stage 2: complete P modules -> ready_for_grant -> 4-eyes Recommend -> Grant Q
      for (let mod of qPMods) {
        let reqRes = await router.fetch(
          postForm(routes.training.moduleCreditRequest.href(), trnSession, {
            plan_id: qPlanId,
            enrollment_id: mod.id,
            exemption_reason: 'Verified practical dry-dock attendances under supervision',
          }),
        )
        assert.equal(reqRes.status, 302)
        let appRes = await router.fetch(
          postForm(routes.training.moduleCreditApprove.href(), compSession, {
            plan_id: qPlanId,
            enrollment_id: mod.id,
            approval_notes: 'Practical verified for Stage 2',
          }),
        )
        assert.equal(appRes.status, 302)
      }

      let stage2Target = await pool.query(
        `select id, status from qual.training_plan_target where plan_id = $1`,
        [qPlanId],
      )
      assert.equal(stage2Target.rows[0].status, 'ready_for_grant')
      let qTargetId = stage2Target.rows[0].id as string

      let qRecRes = await router.fetch(
        postForm(routes.training.planRecommendTarget.href(), trnSession, {
          plan_id: qPlanId,
          target_id: qTargetId,
          notes: 'Stage 2 complete; recommend Q',
        }),
      )
      assert.equal(qRecRes.status, 302)

      let qGrantRes = await router.fetch(
        postForm(routes.training.planGrantTarget.href(), compSession, {
          plan_id: qPlanId,
          target_id: qTargetId,
          reason: 'Upgraded T -> Q upon completing P modules',
        }),
      )
      assert.equal(qGrantRes.status, 302)

      let stage2Matrix = await pool.query(
        `select level, status from qual.staff_matrix_entry
          where user_id = $1 and row_code = 'DD' and col_code = 'MODULE' and revoked_at is null`,
        [twoStageId],
      )
      assert.equal(stage2Matrix.rows.length, 1)
      assert.equal(stage2Matrix.rows[0].level, 'Q')

      // --- Case C: Upgrading Q -> L must NEVER downgrade existing active Q to T ---
      let lPlanCreateRes = await router.fetch(
        postForm(routes.training.planCreate.href(), trnSession, {
          user_id: twoStageId,
          title: `Upgrade DD L Plan ${suffix}`,
          plan_kind: 'scope_expansion',
          row_code: 'DD',
          col_code: 'MODULE',
          target_level: 'L',
        }),
      )
      assert.equal(lPlanCreateRes.status, 302)
      let lPlanRow = await pool.query(
        `select id from qual.training_plan where user_id = $1 and title = $2`,
        [twoStageId, `Upgrade DD L Plan ${suffix}`],
      )
      let lPlanId = lPlanRow.rows[0].id as string

      let lApproveRes = await router.fetch(
        postForm(routes.training.planApprove.href(), compSession, {
          plan_id: lPlanId,
          notes: 'Approved L upgrade plan',
        }),
      )
      assert.equal(lApproveRes.status, 302)

      let afterLApproveMatrix = await pool.query(
        `select level from qual.staff_matrix_entry
          where user_id = $1 and row_code = 'DD' and col_code = 'MODULE' and revoked_at is null`,
        [twoStageId],
      )
      assert.equal(afterLApproveMatrix.rows.length, 1)
      assert.equal(afterLApproveMatrix.rows[0].level, 'Q', 'Existing active Q must never be downgraded to T')
    } finally {
      let ids = [compId, traineeOnlyId, twoStageId]
      await pool.query(`delete from core.outbox where enqueued_by = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from qual.staff_course_enrollment where user_id = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from qual.staff_module_enrollment where user_id = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from qual.training_plan_target where plan_id in (select id from qual.training_plan where user_id = any($1))`, [ids]).catch(() => {})
      await pool.query(`delete from qual.training_plan where user_id = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from qual.staff_matrix_entry where user_id = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from iam.role_assignment where user_id = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from iam.staff_position where user_id = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from iam.session where user_id = any($1)`, [ids]).catch(() => {})
      await pool.query(`delete from iam.app_user where id = any($1)`, [ids]).catch(() => {})
    }
  })
})

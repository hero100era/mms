import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { PracticalTrainingLogRow, StaffTrainingRecordRow, TrainingCourseRow, TrainingPlanDetail } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { TrainingWorkflowNav } from '../../../components/training-workflow-nav.tsx'
import { routes } from '../../../routes.ts'
import {
  alertBannerStyle,
  badgeToneStyles,
  breadcrumbNavStyle,
  countPillStyle,
  dataTableStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

const stepperStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(10.5rem, 1fr))',
  gap: '0.6rem',
  marginBottom: '1.25rem',
})

const stageBoxBase = {
  padding: '0.7rem 0.85rem',
  borderRadius: '8px',
  borderStyle: 'solid',
  borderWidth: '1px',
  fontSize: '0.82rem',
}

const stageDoneStyle = css({
  ...stageBoxBase,
  backgroundColor: 'var(--success-bg)',
  borderColor: 'var(--success-line)',
  color: 'var(--success-ink)',
})

const stageActiveStyle = css({
  ...stageBoxBase,
  backgroundColor: 'var(--panel)',
  borderColor: 'var(--accent)',
  color: 'var(--ink)',
  fontWeight: 600,
})

const stagePendingStyle = css({
  ...stageBoxBase,
  backgroundColor: 'var(--panel-subtle)',
  borderColor: 'var(--line)',
  color: 'var(--muted)',
})

const inlineFormStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.4rem',
  alignItems: 'center',
  marginBottom: '0.35rem',
})

const compactInputStyle = css({
  padding: '0.3rem 0.5rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.8rem',
  minWidth: '8rem',
})

const scoreInputStyle = css({
  padding: '0.3rem 0.45rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.8rem',
  width: '5.5rem',
})

const btnBase = {
  padding: '0.3rem 0.65rem',
  borderRadius: '6px',
  fontSize: '0.8rem',
  fontWeight: 600,
  cursor: 'pointer',
  borderStyle: 'solid',
  borderWidth: '1px',
}

const approveBtnStyle = css({
  ...btnBase,
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
  borderColor: 'var(--success-line)',
})

const rejectBtnStyle = css({
  ...btnBase,
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  borderColor: 'var(--danger-line)',
})

const neutralBtnStyle = css({
  ...btnBase,
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  borderColor: 'var(--line-strong)',
})

const metaGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(12rem, 1fr))',
  gap: '0.75rem',
  marginBottom: '1rem',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  fontSize: '0.84rem',
})

const fourEyesNoteStyle = css({
  fontSize: '0.8rem',
  color: 'var(--muted)',
  fontStyle: 'italic',
})

const subSectionHeadingStyle = css({
  fontSize: '0.9rem',
  fontWeight: 700,
  margin: '0.9rem 0 0.35rem 0',
})

const lockNoteStyle = css({
  fontSize: '0.8rem',
  color: 'var(--warn-ink, var(--muted))',
  fontWeight: 600,
  marginBottom: '0.35rem',
})

export interface TrainingPlanDetailPageProps {
  csrf: string
  role: string
  userId: string
  detail: TrainingPlanDetail
  practicalLogs: PracticalTrainingLogRow[]
  coursesCatalog?: TrainingCourseRow[]
  traineeTrainingRecords?: StaffTrainingRecordRow[]
  callerCanExamine?: boolean
  callerCanTutor?: boolean
  message?: string
  error?: string
}

function moduleStatusBadge(status: string) {
  if (status === 'examined_passed' || status === 'tutor_confirmed' || status === 'exempted_prior_ro') {
    return badgeToneStyles.success
  }
  if (status === 'examined_failed' || status === 'failed') {
    return badgeToneStyles.danger
  }
  if (status === 'credit_requested') {
    return badgeToneStyles.warn
  }
  return badgeToneStyles.neutral
}

function targetStatusBadge(status: string) {
  if (status === 'granted') return badgeToneStyles.success
  if (status === 'recommended') return badgeToneStyles.info
  if (status === 'ready_for_grant') return badgeToneStyles.warn
  return badgeToneStyles.neutral
}

export function TrainingPlanDetailPage(handle: Handle<TrainingPlanDetailPageProps>) {
  return () => {
    let {
      csrf,
      role,
      userId,
      detail,
      practicalLogs,
      coursesCatalog = [],
      traineeTrainingRecords = [],
      callerCanExamine,
      callerCanTutor,
      message,
      error,
    } = handle.props
    let { plan, targets, modules, courses } = detail

    let courseByCode = new Map(coursesCatalog.map((c) => [c.code, c]))
    let submittedRecordByCourseCode = new Map<string, StaffTrainingRecordRow>()
    for (let rec of traineeTrainingRecords) {
      if (rec.status === 'submitted' && !submittedRecordByCourseCode.has(rec.course_code)) {
        submittedRecordByCourseCode.set(rec.course_code, rec)
      }
    }
    let completedModuleCodes = new Set(
      modules
        .filter((m) => m.status === 'examined_passed' || m.status === 'tutor_confirmed' || m.status === 'exempted_prior_ro')
        .map((m) => m.module_code),
    )
    let todayIso = new Date().toISOString().slice(0, 10)
    let canVerifyCourse =
      (role === 'int_hr' || role === 'int_training' || role === 'int_compliance' || role === 'int_manager') &&
      plan.user_id !== userId
    let canSubmitCourse =
      plan.user_id === userId ||
      role === 'int_hr' ||
      role === 'int_training' ||
      role === 'int_compliance' ||
      role === 'int_manager'
    let completedCourseCount = courses.filter((c) => c.status === 'completed' || c.status === 'waived').length

    let tModules = modules.filter((m) => m.module_type === 'T')
    let pModules = modules.filter((m) => m.module_type === 'P')

    let hasPModules = pModules.length > 0
    let tDone = tModules.length > 0 && tModules.every((m) => m.status === 'examined_passed' || m.status === 'exempted_prior_ro')
    let pDone = !hasPModules || pModules.every((m) => m.status === 'tutor_confirmed' || m.status === 'exempted_prior_ro')
    let allTargetsGranted = targets.length > 0 && targets.every((t) => t.status === 'granted')
    let traineeGrantedCount = targets.filter((t) => t.current_matrix_level === 'T').length

    let isPendingApproval = plan.status === 'pending_approval' || plan.status === 'draft'
    let isActive = plan.status === 'active' || plan.status === 'completed'

    let canApprovePlanRole = role === 'int_training' || role === 'int_compliance' || role === 'int_manager'
    let canApprovePlanUser = canApprovePlanRole && plan.user_id !== userId && plan.prepared_by !== userId

    let canExamineRole = ['int_surveyor', 'int_auditor', 'int_manager', 'int_training', 'int_compliance'].includes(role)
    let canExamine = callerCanExamine ?? (role === 'int_training' || role === 'int_compliance')
    let canTutor = callerCanTutor ?? (role === 'int_training' || role === 'int_compliance' || role === 'int_manager')
    let canCreditRole = role === 'int_training' || role === 'int_compliance' || role === 'int_manager'
    let canRecommendRole = role === 'int_training' || role === 'int_compliance' || role === 'int_manager' || role === 'int_hr'
    let canGrantRole = role === 'int_training' || role === 'int_compliance' || role === 'int_hr'

    let stage1Style = isPendingApproval ? stageActiveStyle : plan.status === 'rejected' ? stagePendingStyle : stageDoneStyle
    let stage2Style = !isActive ? stagePendingStyle : tDone ? stageDoneStyle : stageActiveStyle
    let stage3Style = !isActive ? stagePendingStyle : pDone ? stageDoneStyle : tDone ? stageActiveStyle : stagePendingStyle
    let stage4Style = !isActive ? stagePendingStyle : allTargetsGranted ? stageDoneStyle : tDone && pDone ? stageActiveStyle : stagePendingStyle
    let stage5Style = allTargetsGranted || plan.status === 'completed' ? stageDoneStyle : stagePendingStyle

    return (
      <Document title={`Training Plan: ${plan.title}`}>
        <div mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a> /{' '}
            <a href={routes.training.index.href()}>Training &amp; Qualifications</a> /{' '}
            <span>{plan.title}</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>{plan.title}</h1>
            <p mix={heroSubtitleStyle}>
              Trainee: <strong>{plan.staff_name ?? plan.user_id}</strong> &bull; Type: {plan.plan_kind} &bull; Status:{' '}
              <strong>{plan.status}</strong>
            </p>
          </header>

          <TrainingWorkflowNav active="plan-detail" role={role} />

          {message ? <div mix={successBannerStyle}>{message}</div> : null}
          {error ? <div role="alert" mix={alertBannerStyle}>{error}</div> : null}

          <div mix={stepperStyle} aria-label="Training Plan 5-Stage Lifecycle">
            <div mix={stage1Style}>
              <div><strong>Stage 1: Plan Approval</strong></div>
              <div>{isPendingApproval ? 'Awaiting 4-Eyes Approval' : plan.status === 'rejected' ? 'Rejected' : 'Approved'}</div>
            </div>
            <div mix={stage2Style}>
              <div><strong>Stage 2: Theoretical (T) &rarr; Trainee (T)</strong></div>
              <div>
                {tModules.filter((m) => m.status === 'examined_passed' || m.status === 'exempted_prior_ro').length} / {tModules.length} complete
                {traineeGrantedCount > 0 ? ` · ${traineeGrantedCount} T active` : ''}
              </div>
            </div>
            <div mix={stage3Style}>
              <div><strong>Stage 3: Practical (P)</strong></div>
              <div>
                {hasPModules
                  ? `${pModules.filter((m) => m.status === 'tutor_confirmed' || m.status === 'exempted_prior_ro').length} / ${pModules.length} complete`
                  : 'Not required (T target)'}
              </div>
            </div>
            <div mix={stage4Style}>
              <div><strong>Stage 4: Recommend &amp; Grant</strong></div>
              <div>
                {targets.filter((t) => t.status === 'granted').length} / {targets.length} granted
              </div>
            </div>
            <div mix={stage5Style}>
              <div><strong>Stage 5: Dossier</strong></div>
              <div>
                <a href={routes.training.dossier.href({ userId: plan.user_id })}>View Competency Dossier</a>
              </div>
            </div>
          </div>

          <section mix={panelCardStyle}>
            <div mix={metaGridStyle}>
              <div><strong>Prepared By:</strong> {plan.prepared_by_name ?? '—'}</div>
              <div><strong>Approved By:</strong> {plan.approved_by_name ?? (isPendingApproval ? 'Pending independent approval' : '—')}</div>
              <div><strong>Assigned Tutor:</strong> {plan.assigned_tutor_name ?? 'Any authorized tutor'}</div>
              <div><strong>Target Completion:</strong> {plan.target_completion_date ?? 'Open'}</div>
              {plan.rejection_reason ? <div><strong>Rejection Reason:</strong> {plan.rejection_reason}</div> : null}
            </div>

            {isPendingApproval ? (
              <div>
                <div mix={sectionHeaderRowStyle}>
                  <h2 mix={sectionTitleStyle}>Stage 1 — Four-Eyes Training Plan Approval</h2>
                  <span mix={badgeToneStyles.warn}>Pending Approval</span>
                </div>
                {canApprovePlanUser ? (
                  <div>
                    <form method="post" action={routes.training.planApprove.href()} mix={inlineFormStyle}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="plan_id" value={plan.id} />
                      <input name="notes" type="text" placeholder="Approval remarks (optional)" mix={compactInputStyle} />
                      <button type="submit" mix={approveBtnStyle}>Approve Training Plan (4-Eyes)</button>
                    </form>
                    <form method="post" action={routes.training.planReject.href()} mix={inlineFormStyle}>
                      <input type="hidden" name="_csrf" value={csrf} />
                      <input type="hidden" name="plan_id" value={plan.id} />
                      <input name="reason" type="text" required placeholder="Rejection reason (min 5 chars)" mix={compactInputStyle} />
                      <button type="submit" mix={rejectBtnStyle}>Reject Plan</button>
                    </form>
                  </div>
                ) : (
                  <p mix={fourEyesNoteStyle}>
                    Four-eyes separation of duties: this plan must be approved by an authorized officer who is neither
                    the trainee nor the preparer ({plan.prepared_by_name ?? 'preparer'}).
                  </p>
                )}
              </div>
            ) : null}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Stage 2 — Theoretical (T) Courses, Examinations &amp; Prior-RO Credit</h2>
              <span mix={countPillStyle}>
                {completedCourseCount}/{courses.length} course(s) &bull; {tModules.filter((m) => m.status === 'examined_passed' || m.status === 'exempted_prior_ro').length}/{tModules.length} T-module(s)
              </span>
            </div>
            <p mix={mutedNoteStyle}>
              Two-stage RO Code progression: once all required Theoretical (T) modules for a Q/L target are completed, Trainee (T) authorization is automatically assigned on the Qualification Matrix so the surveyor may attend surveys under supervision to log Practical (P) experience.
            </p>

            {courses.length > 0 ? (
              <div>
                <h3 mix={subSectionHeadingStyle}>
                  Step 2A — Mandatory Course Examinations ({completedCourseCount} / {courses.length} completed)
                </h3>
                <p mix={mutedNoteStyle}>
                  Record each mandatory course examination score and verify under four-eyes control below. Once all courses linked to a theoretical module are verified with a passing score, that RO Code Appendix 2 module automatically passes in Step 2B.
                </p>
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Course</th>
                        <th mix={tableThStyle}>Linked T-Module</th>
                        <th mix={tableThStyle}>Status</th>
                        <th mix={tableThStyle}>Course Exam Action (Log Score / 4-Eyes Verify)</th>
                      </tr>
                    </thead>
                    <tbody>
                      {courses.map((ce) => {
                        let courseDone = ce.status === 'completed' || ce.status === 'waived'
                        let subRec = !courseDone ? submittedRecordByCourseCode.get(ce.course_code) : undefined
                        let catalogCourse = courseByCode.get(ce.course_code)
                        let statusTone = courseDone
                          ? badgeToneStyles.success
                          : subRec
                            ? badgeToneStyles.warn
                            : ce.status === 'overdue'
                              ? badgeToneStyles.danger
                              : badgeToneStyles.neutral
                        let statusLabel = courseDone
                          ? ce.status
                          : subRec
                            ? `submitted${subRec.exam_score != null ? ` (${subRec.exam_score}%)` : ''} — awaiting verify`
                            : ce.status

                        return (
                          <tr key={ce.id} mix={tableTrStyle}>
                            <td mix={tableTdBoldStyle}>
                              <div><code>{ce.course_code}</code> — {ce.course_title}</div>
                              <div mix={mutedNoteStyle}>
                                {catalogCourse?.passing_score != null ? `Pass >= ${catalogCourse.passing_score}%` : 'No exam threshold'}
                                {ce.due_date ? ` · Due: ${ce.due_date}` : ''}
                              </div>
                            </td>
                            <td mix={tableTdStyle}>{ce.module_code ?? '—'}</td>
                            <td mix={tableTdStyle}>
                              <span mix={statusTone}>{statusLabel}</span>
                            </td>
                            <td mix={tableTdStyle}>
                              {!isActive ? (
                                <span mix={fourEyesNoteStyle}>Requires plan approval first</span>
                              ) : courseDone ? (
                                <span mix={fourEyesNoteStyle}>Course exam verified</span>
                              ) : subRec ? (
                                canVerifyCourse ? (
                                  <form method="post" action={routes.training.verify.href()} mix={inlineFormStyle}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="plan_id" value={plan.id} />
                                    <input type="hidden" name="id" value={subRec.id} />
                                    <input
                                      name="reason"
                                      type="text"
                                      required
                                      placeholder="Verification reason"
                                      mix={compactInputStyle}
                                    />
                                    <button type="submit" name="decision" value="verified" mix={approveBtnStyle}>
                                      Verify Course Exam
                                    </button>
                                    <button type="submit" name="decision" value="rejected" mix={rejectBtnStyle}>
                                      Reject
                                    </button>
                                  </form>
                                ) : (
                                  <span mix={fourEyesNoteStyle}>Submitted — awaiting independent 4-eyes verification</span>
                                )
                              ) : canSubmitCourse && catalogCourse ? (
                                <form method="post" action={routes.training.submit.href()} mix={inlineFormStyle}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="plan_id" value={plan.id} />
                                  <input type="hidden" name="user_id" value={plan.user_id} />
                                  <input type="hidden" name="course_id" value={catalogCourse.id} />
                                  <input type="hidden" name="duration_hours" value={String(catalogCourse.duration_hours)} />
                                  <input
                                    name="provider_name"
                                    type="text"
                                    required
                                    placeholder="Training provider"
                                    mix={compactInputStyle}
                                  />
                                  <input
                                    name="exam_score"
                                    type="number"
                                    step="0.1"
                                    min="0"
                                    max="100"
                                    required={catalogCourse.passing_score != null}
                                    aria-label="Course exam score percentage"
                                    placeholder={catalogCourse.passing_score != null ? `Score % (>=${catalogCourse.passing_score})` : 'Score %'}
                                    mix={scoreInputStyle}
                                  />
                                  <input
                                    name="completed_on"
                                    type="date"
                                    required
                                    value={todayIso}
                                    aria-label="Course completion date"
                                    mix={compactInputStyle}
                                  />
                                  <input
                                    name="certificate_ref"
                                    type="text"
                                    placeholder="Cert ref (optional)"
                                    mix={compactInputStyle}
                                  />
                                  <button type="submit" mix={neutralBtnStyle}>Log Course Exam</button>
                                </form>
                              ) : (
                                <span mix={fourEyesNoteStyle}>Pending course completion</span>
                              )}
                            </td>
                          </tr>
                        )
                      })}
                    </tbody>
                  </table>
                </div>
              </div>
            ) : null}

            <h3 mix={subSectionHeadingStyle}>
              Step 2B — Theoretical (T) Module Progress &amp; Prior-RO Credit
            </h3>
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>Module</th>
                    <th mix={tableThStyle}>Prerequisites</th>
                    <th mix={tableThStyle}>Status</th>
                    <th mix={tableThStyle}>Course Exam / Credit Record</th>
                    <th mix={tableThStyle}>Status Note / 4-Eyes Prior-RO Credit</th>
                  </tr>
                </thead>
                <tbody>
                  {tModules.map((m) => {
                    let isDone = m.status === 'examined_passed' || m.status === 'exempted_prior_ro'
                    let missingPrereqs = (m.prerequisite_codes ?? []).filter((code) => !completedModuleCodes.has(code))
                    let moduleCourses = courses.filter((c) => c.module_code === m.module_code)
                    let pendingCourses = moduleCourses.filter(
                      (c) => c.status !== 'completed' && c.status !== 'waived',
                    )
                    let canApproveCredit =
                      m.status === 'credit_requested' &&
                      (role === 'int_training' || role === 'int_compliance') &&
                      m.exemption_requested_by !== userId &&
                      plan.user_id !== userId

                    return (
                      <tr key={m.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <div><code>{m.module_code}</code> — {m.title}</div>
                          {m.ro_code_ref ? <div mix={mutedNoteStyle}>{m.ro_code_ref}</div> : null}
                        </td>
                        <td mix={tableTdStyle}>
                          {m.prerequisite_codes && m.prerequisite_codes.length > 0 ? m.prerequisite_codes.join(', ') : '—'}
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={moduleStatusBadge(m.status)}>{m.status}</span>
                        </td>
                        <td mix={tableTdStyle}>
                          {m.exam_score != null ? (
                            <div>Course exam: {m.exam_score}% verified by {m.examined_by_name ?? 'Verifier'}</div>
                          ) : m.exemption_reason ? (
                            <div>
                              Prior-RO: {m.exemption_reason}
                              {m.exemption_requested_by_name ? ` (Req: ${m.exemption_requested_by_name})` : ''}
                              {m.exempted_by_name ? ` (Approved: ${m.exempted_by_name})` : ''}
                            </div>
                          ) : (
                            'Pending course exam(s)'
                          )}
                        </td>
                        <td mix={tableTdStyle}>
                          {!isActive ? (
                            <span mix={fourEyesNoteStyle}>Requires plan approval first</span>
                          ) : isDone ? (
                            <span mix={fourEyesNoteStyle}>Completed</span>
                          ) : (
                            <div>
                              {missingPrereqs.length > 0 ? (
                                <div mix={lockNoteStyle}>
                                  Locked — complete prerequisite module(s) first: {missingPrereqs.join(', ')}
                                </div>
                              ) : moduleCourses.length > 0 ? (
                                <div mix={lockNoteStyle}>
                                  {pendingCourses.length > 0
                                    ? `Examined via Step 2A course(s): ${pendingCourses.map((c) => c.course_code).join(', ')} (auto-passes once verified)`
                                    : 'Linked course(s) verified'}
                                </div>
                              ) : canExamine && plan.user_id !== userId ? (
                                <form method="post" action={routes.training.moduleExamine.href()} mix={inlineFormStyle}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="plan_id" value={plan.id} />
                                  <input type="hidden" name="enrollment_id" value={m.id} />
                                  <input
                                    name="exam_score"
                                    type="number"
                                    min="0"
                                    max="100"
                                    required
                                    aria-label="Exam score percentage"
                                    placeholder="Score %"
                                    mix={scoreInputStyle}
                                  />
                                  <select name="exam_method" mix={compactInputStyle}>
                                    <option value="written">Written</option>
                                    <option value="oral">Oral</option>
                                    <option value="online">Online</option>
                                    <option value="combined">Combined</option>
                                  </select>
                                  <input name="remarks" type="text" placeholder="Exam remarks" mix={compactInputStyle} />
                                  <button type="submit" mix={approveBtnStyle}>Record Exam</button>
                                </form>
                              ) : canExamineRole && plan.user_id !== userId ? (
                                <div mix={fourEyesNoteStyle}>
                                  Requires HO Training, HO Compliance, or Authorized Trainer profile
                                </div>
                              ) : null}

                              {m.status === 'credit_requested' ? (
                                canApproveCredit ? (
                                  <form method="post" action={routes.training.moduleCreditApprove.href()} mix={inlineFormStyle}>
                                    <input type="hidden" name="_csrf" value={csrf} />
                                    <input type="hidden" name="plan_id" value={plan.id} />
                                    <input type="hidden" name="enrollment_id" value={m.id} />
                                    <input name="approval_notes" type="text" placeholder="Independent verification note" mix={compactInputStyle} />
                                    <button type="submit" mix={approveBtnStyle}>Approve Prior-RO Credit (4-Eyes)</button>
                                  </form>
                                ) : (
                                  <span mix={fourEyesNoteStyle}>Awaiting independent 4-eyes credit approval</span>
                                )
                              ) : canCreditRole && plan.user_id !== userId ? (
                                <form method="post" action={routes.training.moduleCreditRequest.href()} mix={inlineFormStyle}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="plan_id" value={plan.id} />
                                  <input type="hidden" name="enrollment_id" value={m.id} />
                                  <input name="exemption_reason" type="text" required placeholder="Prior RO evidence / transfer ref" mix={compactInputStyle} />
                                  <button type="submit" mix={neutralBtnStyle}>Request Prior-RO Credit</button>
                                </form>
                              ) : null}
                            </div>
                          )}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Stage 3 — Practical (P) Modules &amp; Tutor Confirmation</h2>
              <span mix={countPillStyle}>{pModules.length} P-module(s)</span>
            </div>

            {!hasPModules ? (
              <p mix={mutedNoteStyle}>
                No Practical (P) modules required — this plan targets Trainee (T) level only. Complete Theoretical (T) modules in Stage 2, then proceed to Stage 4.
              </p>
            ) : null}

            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>Module</th>
                    <th mix={tableThStyle}>Prerequisites</th>
                    <th mix={tableThStyle}>Status</th>
                    <th mix={tableThStyle}>Practical Logbook / Tutor</th>
                    <th mix={tableThStyle}>Tutor Action</th>
                  </tr>
                </thead>
                <tbody>
                  {pModules.map((m) => {
                    let isDone = m.status === 'tutor_confirmed' || m.status === 'exempted_prior_ro'
                    return (
                      <tr key={m.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>
                          <div>{m.module_code} — {m.title}</div>
                          {m.ro_code_ref ? <div mix={mutedNoteStyle}>{m.ro_code_ref} (Min {m.min_practical_count} practical)</div> : null}
                        </td>
                        <td mix={tableTdStyle}>
                          {m.prerequisite_codes && m.prerequisite_codes.length > 0 ? m.prerequisite_codes.join(', ') : '—'}
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={moduleStatusBadge(m.status)}>{m.status}</span>
                        </td>
                        <td mix={tableTdStyle}>
                          <div>Signed-off logs: {m.signed_off_practical_count} / {m.min_practical_count}</div>
                          {m.tutor_confirmed_by_name ? <div mix={mutedNoteStyle}>Confirmed by {m.tutor_confirmed_by_name}</div> : null}
                        </td>
                        <td mix={tableTdStyle}>
                          {!isActive ? (
                            <span mix={fourEyesNoteStyle}>Requires plan approval first</span>
                          ) : isDone ? (
                            <span mix={fourEyesNoteStyle}>Confirmed</span>
                          ) : canTutor && plan.user_id !== userId ? (
                            <form method="post" action={routes.training.moduleTutorConfirm.href()} mix={inlineFormStyle}>
                              <input type="hidden" name="_csrf" value={csrf} />
                              <input type="hidden" name="plan_id" value={plan.id} />
                              <input type="hidden" name="enrollment_id" value={m.id} />
                              <input name="remarks" type="text" placeholder="Tutor competency remarks" mix={compactInputStyle} />
                              <button type="submit" mix={approveBtnStyle}>Tutor Confirm</button>
                            </form>
                          ) : (
                            <span mix={fourEyesNoteStyle}>Awaiting authorized tutor</span>
                          )}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>

            {practicalLogs.length > 0 ? (
              <div>
                <h3 mix={mutedNoteStyle}>Recent Field Practical Training Logs for {plan.staff_name ?? 'Trainee'} ({practicalLogs.length})</h3>
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr>
                        <th mix={tableThStyle}>Date</th>
                        <th mix={tableThStyle}>Job</th>
                        <th mix={tableThStyle}>Qualification</th>
                        <th mix={tableThStyle}>Role</th>
                        <th mix={tableThStyle}>Mentor Sign-Off</th>
                      </tr>
                    </thead>
                    <tbody>
                      {practicalLogs.slice(0, 10).map((log) => (
                        <tr key={log.id} mix={tableTrStyle}>
                          <td mix={tableTdStyle}>{log.activity_date}</td>
                          <td mix={tableTdStyle}>
                            {log.job_id ? <a href={routes.jobs.detail.href({ id: log.job_id })}>{log.job_description ?? log.job_type}</a> : <span>{log.activity_ref ?? log.activity_kind}</span>}
                          </td>
                          <td mix={tableTdBoldStyle}>{log.qualification_code}</td>
                          <td mix={tableTdStyle}>{log.role_performed}</td>
                          <td mix={tableTdStyle}>
                            {log.signed_off_at ? `Signed (${log.competency_rating})` : 'Pending sign-off'}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            ) : null}
          </section>

          <section mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Stage 4 — Four-Eyes Qualification Recommendation &amp; Independent Grant</h2>
              <span mix={countPillStyle}>{targets.length} target cell(s)</span>
            </div>
            <p mix={mutedNoteStyle}>
              For Q/L targets, completing Theoretical (T) modules assigns Stage 1 Trainee (T) on the Qualification Matrix; once Practical (P) modules are also tutor-confirmed, Officer 1 recommends (`ready_for_grant` &rarr; `recommended`) and a different Officer 2 grants the final Q/L authorization (`recommended` &rarr; `granted`). For T-only targets, only Theoretical (T) modules are required.
            </p>

            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr>
                    <th mix={tableThStyle}>Matrix Cell</th>
                    <th mix={tableThStyle}>Target</th>
                    <th mix={tableThStyle}>Current Matrix</th>
                    <th mix={tableThStyle}>Status</th>
                    <th mix={tableThStyle}>Four-Eyes Sign-Off Trail</th>
                    <th mix={tableThStyle}>Workflow Action</th>
                  </tr>
                </thead>
                <tbody>
                  {targets.map((t) => {
                    let canRecommend = t.status === 'ready_for_grant' && canRecommendRole && plan.user_id !== userId
                    let canGrant =
                      (t.status === 'recommended' || t.status === 'ready_for_grant') &&
                      canGrantRole &&
                      plan.user_id !== userId &&
                      t.recommended_by !== userId

                    return (
                      <tr key={t.id} mix={tableTrStyle}>
                        <td mix={tableTdBoldStyle}>{t.row_code} ({t.row_label}) &bull; Col {t.col_code}</td>
                        <td mix={tableTdStyle}>{t.target_level}</td>
                        <td mix={tableTdStyle}>
                          {t.current_matrix_level === 'T' ? (
                            <span mix={badgeToneStyles.info}>T (Trainee — Stage 1)</span>
                          ) : t.current_matrix_level ? (
                            <span mix={badgeToneStyles.success}>{t.current_matrix_level}</span>
                          ) : (
                            <span mix={badgeToneStyles.neutral}>None</span>
                          )}
                        </td>
                        <td mix={tableTdStyle}>
                          <span mix={targetStatusBadge(t.status)}>{t.status}</span>
                        </td>
                        <td mix={tableTdStyle}>
                          {t.current_matrix_level === 'T' && t.target_level !== 'T' ? (
                            <div>Stage 1 Trainee (T) active</div>
                          ) : null}
                          {t.recommended_by_name ? <div>Recommended by: {t.recommended_by_name}</div> : null}
                          {t.granted_by_name ? <div>Granted by: {t.granted_by_name}</div> : null}
                          {!t.recommended_by_name && !t.granted_by_name && !(t.current_matrix_level === 'T' && t.target_level !== 'T')
                            ? 'Pending module completion'
                            : null}
                        </td>
                        <td mix={tableTdStyle}>
                          {t.status === 'granted' ? (
                            <span mix={fourEyesNoteStyle}>Granted on Qualification Matrix</span>
                          ) : t.status === 'ready_for_grant' ? (
                            canRecommend ? (
                              <form method="post" action={routes.training.planRecommendTarget.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="plan_id" value={plan.id} />
                                <input type="hidden" name="target_id" value={t.id} />
                                <input name="notes" type="text" placeholder="Recommendation rationale" mix={compactInputStyle} />
                                <button type="submit" mix={neutralBtnStyle}>Recommend Qualification</button>
                              </form>
                            ) : (
                              <span mix={fourEyesNoteStyle}>Awaiting recommendation</span>
                            )
                          ) : t.status === 'recommended' ? (
                            canGrant ? (
                              <form method="post" action={routes.training.planGrantTarget.href()} mix={inlineFormStyle}>
                                <input type="hidden" name="_csrf" value={csrf} />
                                <input type="hidden" name="plan_id" value={plan.id} />
                                <input type="hidden" name="target_id" value={t.id} />
                                  <input name="reason" type="text" placeholder="Independent grant reason" mix={compactInputStyle} />
                                <button type="submit" mix={approveBtnStyle}>Grant Qualification (4-Eyes)</button>
                              </form>
                            ) : (
                              <span mix={fourEyesNoteStyle}>
                                Recommended by {t.recommended_by_name ?? 'officer'} — requires independent approver to grant
                              </span>
                            )
                          ) : (
                            <span mix={fourEyesNoteStyle}>
                              {t.target_level === 'T'
                                ? 'Complete required T modules first'
                                : t.current_matrix_level === 'T'
                                  ? 'Stage 1 Trainee (T) active — complete P modules to unlock Q/L grant'
                                  : 'Complete required T & P modules first'}
                            </span>
                          )}
                        </td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          </section>

          <div>
            <a href={routes.training.dossier.href({ userId: plan.user_id })} mix={primaryLinkButtonStyle}>
              Open Printable Competency Dossier
            </a>{' '}
            <a href={routes.training.index.href()} mix={secondaryLinkButtonStyle}>
              Back to Action Inbox
            </a>
          </div>
        </div>
      </Document>
    )
  }
}

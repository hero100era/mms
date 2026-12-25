import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTypeRow,
  ClassAdmissionAssessmentRow,
  ClassAdmissionDecisionRow,
  ClassAdmissionRequirementRow,
  ShipFlagHistoryRow,
  ClassificationSocietyRow,
  ShipApplicabilityAssessmentRow,
  ShipApplicabilityDecisionRow,
  ShipRow,
  SurveyAuditCatalogRow,
  SurveyRequestRow,
} from '@mms/pgrst-client'
import { routes } from '../../../routes.ts'
import { TocaProgressStrip } from './toca-progress-strip.tsx'
import { AdmissionBlockersGroups } from './admission-blockers-groups.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactSecondaryButtonStyle,
  dataTableStyle,
  monoTextStyle,
  mutedNoteStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

const formGridStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '12px',
  alignItems: 'flex-end',
  marginBottom: '12px',
})

const fieldLabelStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '4px',
  fontSize: '12px',
  fontWeight: 600,
})

const fieldInputStyle = css({
  padding: '0.45rem 0.6rem',
  border: '1px solid var(--line-strong, var(--line))',
  borderRadius: '7px',
  background: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
  fontFamily: 'inherit',
  minWidth: '130px',
})

export interface ApplicabilityAndAdmissionPanelsProps {
  ship: ShipRow
  csrf: string
  currentUserId: string
  applicabilityAssessments: ShipApplicabilityAssessmentRow[]
  applicabilityDecisions: ShipApplicabilityDecisionRow[]
  classAdmissionAssessments: ClassAdmissionAssessmentRow[]
  classAdmissionRequirements: ClassAdmissionRequirementRow[]
  classAdmissionDecisions: ClassAdmissionDecisionRow[]
  finalEntryMsJob?: { id: string; job_status: string; review_status: string | null } | null
  admissionCertificateTypes?: CertificateTypeRow[]
  admissionSurveyCatalog?: SurveyAuditCatalogRow[]
  shipFlagHistory?: ShipFlagHistoryRow | null
  linkedAdmissionJob?: { id: string; job_no: string | null; job_status: string } | null
  interimExpiryDate?: string | null
  classificationSocieties: ClassificationSocietyRow[]
  surveyRequests: SurveyRequestRow[]
  canManageApplicability: boolean
  canApproveApplicability: boolean
  canManageAdmission: boolean
  canDecideAdmission: boolean
  mode: 'applicability' | 'admission'
}

export function ApplicabilityAndAdmissionPanels(handle: Handle<ApplicabilityAndAdmissionPanelsProps>) {
  return () => {
    let props = handle.props
    let {
      ship,
      csrf,
      currentUserId,
      applicabilityAssessments,
      applicabilityDecisions,
      classAdmissionAssessments,
      classAdmissionRequirements,
      classAdmissionDecisions,
      finalEntryMsJob = null,
      admissionCertificateTypes = [],
      admissionSurveyCatalog = [],
      shipFlagHistory = null,
      linkedAdmissionJob = null,
      interimExpiryDate = null,
      classificationSocieties,
      surveyRequests,
      canManageApplicability,
      canApproveApplicability,
      canManageAdmission,
      canDecideAdmission,
      mode,
    } = props

    let latestApp = applicabilityAssessments[0] ?? null
    let latestAdm = classAdmissionAssessments[0] ?? null
    let openRequests = surveyRequests.filter(
      (r) => r.status === 'draft' || r.status === 'submitted' || r.status === 'clarification_requested',
    )
    let undeterminedCount = applicabilityDecisions.filter((d) => d.decision === 'UNDETERMINED').length

    let showApplicability = mode === 'applicability'
    let showAdmission = mode === 'admission'

    return (
      <div>
        {showApplicability ? (
        <section aria-labelledby="ship-applicability-heading" mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 id="ship-applicability-heading" mix={sectionTitleStyle}>
              Regulatory Applicability Assessment
            </h2>
            {latestApp ? (
              <span mix={monoTextStyle}>
                Rev {latestApp.revision_no} · {latestApp.status} · Effective {latestApp.effective_date}
              </span>
            ) : (
              <span mix={mutedNoteStyle}>No applicability assessment recorded</span>
            )}
          </div>

          {canManageApplicability ? (
            <div mix={actionGroupStyle}>
              <form method="post" action={routes.ships.applicabilityCreate.href({ id: ship.id })}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="context" value="registration" />
                <button type="submit" mix={primaryLinkButtonStyle}>
                  {latestApp ? 'Run New Applicability Evaluation' : 'Evaluate Regulatory Applicability'}
                </button>
              </form>

              {latestApp && (latestApp.status === 'evaluated' || latestApp.status === 'draft') && undeterminedCount === 0 ? (
                <form method="post" action={routes.ships.applicabilitySubmit.href({ id: ship.id, assessmentId: latestApp.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="expected_version" value={String(latestApp.row_version)} />
                  <button type="submit" mix={compactSecondaryButtonStyle}>Submit for Approval</button>
                </form>
              ) : null}

              {latestApp && latestApp.status === 'submitted' && canApproveApplicability && latestApp.submitted_by !== currentUserId ? (
                <form method="post" action={routes.ships.applicabilityApprove.href({ id: ship.id, assessmentId: latestApp.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="expected_version" value={String(latestApp.row_version)} />
                  <button type="submit" mix={primaryLinkButtonStyle}>Approve Applicability</button>
                </form>
              ) : null}

              {latestApp && latestApp.status === 'approved' ? (
                <form method="post" action={routes.ships.applicabilityActivate.href({ id: ship.id, assessmentId: latestApp.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="idempotency_key" value={`activate-${latestApp.id}-v${latestApp.row_version}`} />
                  <button type="submit" mix={primaryLinkButtonStyle}>Activate Regulatory Profile &amp; Sync Obligations</button>
                </form>
              ) : null}
            </div>
          ) : null}

          {applicabilityDecisions.length > 0 ? (
            <div mix={tableRegionStyle}>
              <table mix={dataTableStyle}>
                <thead mix={tableHeadStyle}>
                  <tr mix={tableTrStyle}>
                    <th mix={tableThStyle}>Certificate</th>
                    <th mix={tableThStyle}>Applicability</th>
                    <th mix={tableThStyle}>RO Delegation Route</th>
                    <th mix={tableThStyle}>Clause</th>
                    <th mix={tableThStyle}>Missing Inputs / Explanation</th>
                  </tr>
                </thead>
                <tbody>
                  {applicabilityDecisions.map((d) => (
                    <tr key={d.id} mix={tableTrStyle}>
                      <td mix={tableTdBoldStyle}><span mix={monoTextStyle}>{d.target_code}</span></td>
                      <td mix={tableTdStyle}>{d.decision}</td>
                      <td mix={tableTdStyle}>{d.delegation_route ?? '—'}</td>
                      <td mix={tableTdStyle}>{d.clause_reference ?? '—'}</td>
                      <td mix={tableTdStyle}>
                        {d.missing_inputs && d.missing_inputs.length > 0
                          ? `Missing: ${d.missing_inputs.join(', ')}`
                          : d.explanation ?? '—'}
                        {d.reason_code === 'no_statutory_rule' && canApproveApplicability ? (
                          <>
                            {' '}
                            <a href={`${routes.admin.applicabilityRules.index.href()}?cert=${encodeURIComponent(d.target_code)}`}>
                              Configure rule
                            </a>
                          </>
                        ) : null}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          ) : null}
        </section>
        ) : null}

        {showAdmission ? (
        <section aria-labelledby="ship-admission-heading" mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 id="ship-admission-heading" mix={sectionTitleStyle}>
              Class Admission, Transfer &amp; Readmission (IACS PR1A / PR1C / PR1D / PR12 / PR28)
            </h2>
            <div mix={actionGroupStyle}>
              {latestAdm ? (
                <span mix={monoTextStyle}>
                  Rev {latestAdm.assessment_revision} · {latestAdm.entry_route.toUpperCase()} / {latestAdm.statutory_route.toUpperCase()} · {latestAdm.status}
                </span>
              ) : (
                <span mix={mutedNoteStyle}>No class admission assessment recorded</span>
              )}
              {latestAdm?.survey_request_id ? (
                <a href={routes.requests.detail.href({ id: latestAdm.survey_request_id })} mix={compactSecondaryButtonStyle}>
                  Linked Survey Request
                </a>
              ) : null}
              {canDecideAdmission ? (
                <a href={routes.admin.admissionRules.index.href()} mix={compactSecondaryButtonStyle}>
                  Standing Rules (Admin)
                </a>
              ) : null}
            </div>
          </div>

          {canManageAdmission ? (
            <form method="post" action={routes.ships.admissionCreate.href({ id: ship.id })}>
              <input type="hidden" name="_csrf" value={csrf} />
              <div mix={formGridStyle}>
                <label mix={fieldLabelStyle}>
                  Losing Society
                  <select name="previous_society" defaultValue={ship.classed_by ?? ship.previous_society ?? ''} mix={fieldInputStyle}>
                    <option value="">None / Unclassed</option>
                    {classificationSocieties.map((cs) => (
                      <option key={cs.code} value={cs.code}>{cs.code} — {cs.name}</option>
                    ))}
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Status Source
                  <select name="status_source" defaultValue="losing_society" mix={fieldInputStyle}>
                    <option value="losing_society">Losing Society (Form L)</option>
                    <option value="owner">Owner Only (blocks Final Entry)</option>
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Overdue Surveys / CoCs
                  <select name="has_overdue_surveys_or_cocs" defaultValue="false" mix={fieldInputStyle}>
                    <option value="false">None</option>
                    <option value="true">Yes (Age 15 Gate Applies)</option>
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Previous Class Status
                  <select name="previous_class_status" defaultValue={ship.class_status === 'W' ? 'withdrawn' : 'active'} mix={fieldInputStyle}>
                    <option value="active">Active</option>
                    <option value="suspended">Suspended</option>
                    <option value="withdrawn">Withdrawn (PR1C / PR1D)</option>
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Class Withdrawn Date
                  <input type="date" name="previous_class_withdrawn_date" mix={fieldInputStyle} />
                </label>
                <label mix={fieldLabelStyle}>
                  Altered Since Withdrawal
                  <select name="altered_since_withdrawal" defaultValue="false" mix={fieldInputStyle}>
                    <option value="false">No</option>
                    <option value="true">Yes (Alteration Plan Appraisal)</option>
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Proposed Flag (PR28)
                  <input type="text" name="proposed_flag_code" maxLength={3} placeholder={ship.flag_code ?? 'e.g. PA'} mix={fieldInputStyle} />
                </label>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  {latestAdm ? 'New Class Admission Revision' : 'Start Class Admission Assessment'}
                </button>
              </div>
            </form>
          ) : null}

          {latestAdm ? (
            <div>
              <TocaProgressStrip
                shipId={ship.id}
                latestApp={latestApp}
                latestAdm={latestAdm}
                linkedJob={linkedAdmissionJob}
                interimExpiryDate={interimExpiryDate}
                flagHistory={shipFlagHistory}
              />

              {canManageAdmission && (latestAdm.status === 'scope_approved' || latestAdm.status === 'interim_issued') && !latestAdm.survey_request_id ? (
                <form method="post" action={routes.ships.admissionCreateRequest.href({ id: ship.id, assessmentId: latestAdm.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="idempotency_key" value={`adm-req-${latestAdm.id}-v${latestAdm.row_version}`} />
                  <div mix={formGridStyle}>
                    <label mix={fieldLabelStyle}>
                      Survey Port
                      <input type="text" name="port_name" required placeholder="e.g. Shanghai" mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      Target Date
                      <input type="date" name="requested_date" mix={fieldInputStyle} />
                    </label>
                    <label mix={fieldLabelStyle}>
                      <span>
                        <input type="checkbox" name="auto_accept" value="true" /> Accept immediately &amp; open Survey Job (local office)
                      </span>
                    </label>
                    <button type="submit" mix={primaryLinkButtonStyle}>Create TOCA Survey Request</button>
                  </div>
                </form>
              ) : null}

              <div mix={actionGroupStyle}>
                {canManageAdmission && latestAdm.status === 'draft' ? (
                  <form method="post" action={routes.ships.admissionSubmit.href({ id: ship.id, assessmentId: latestAdm.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="expected_version" value={String(latestAdm.row_version)} />
                    <button type="submit" mix={compactSecondaryButtonStyle}>Submit Scope to HO</button>
                  </form>
                ) : null}

                {canDecideAdmission && latestAdm.status === 'submitted' && latestAdm.submitted_by !== currentUserId ? (
                  <form method="post" action={routes.ships.admissionApproveScope.href({ id: ship.id, assessmentId: latestAdm.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="expected_version" value={String(latestAdm.row_version)} />
                    <button type="submit" mix={primaryLinkButtonStyle}>Approve Scope (HO)</button>
                  </form>
                ) : null}

                {latestAdm.status === 'interim_issued' && finalEntryMsJob && finalEntryMsJob.job_status !== 'cancelled' ? (
                  <a href={routes.msjobs.detail.href({ id: finalEntryMsJob.id })} mix={primaryLinkButtonStyle}>
                    Open Final Class Entry MS Job ({finalEntryMsJob.id.slice(0, 8)} · {finalEntryMsJob.job_status})
                  </a>
                ) : null}

                {(canManageAdmission || canDecideAdmission) && latestAdm.status === 'interim_issued' && (!finalEntryMsJob || finalEntryMsJob.job_status === 'cancelled') ? (
                  <form method="post" action={routes.ships.admissionCreateFinalEntryMsJob.href({ id: ship.id, assessmentId: latestAdm.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={formGridStyle}>
                      <label mix={fieldLabelStyle}>
                        Full-Term CL Expiry Date
                        <input type="date" name="full_term_expiry_date" mix={fieldInputStyle} />
                      </label>
                      <label mix={fieldLabelStyle}>
                        Post-Survey Technical Scope / Notes
                        <input type="text" name="description" placeholder="e.g. ESP structural review & Full-Term issuance" mix={fieldInputStyle} />
                      </label>
                      <label mix={fieldLabelStyle}>
                        <span>
                          <input type="checkbox" name="upgrade_interim_statutory" value="true" defaultChecked={true} /> Upgrade active Interim statutory certificates to Full-Term
                        </span>
                      </label>
                      <button type="submit" mix={primaryLinkButtonStyle}>Register Final Class Entry MS Job</button>
                    </div>
                  </form>
                ) : null}
              </div>

              <AdmissionBlockersGroups
                shipId={ship.id}
                csrf={csrf}
                canManageAdmission={canManageAdmission || canDecideAdmission}
                requirements={classAdmissionRequirements}
              />

              {(canDecideAdmission || canManageAdmission) &&
              (latestAdm.status === 'draft' ||
                latestAdm.status === 'submitted' ||
                latestAdm.status === 'scope_approved' ||
                latestAdm.status === 'interim_issued') ? (
                <details>
                  <summary mix={compactSecondaryButtonStyle}>+ Add Custom Blocker / Flag or HO Instruction</summary>
                  <form method="post" action={routes.ships.admissionAddRequirement.href({ id: ship.id, assessmentId: latestAdm.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <div mix={formGridStyle}>
                      <label mix={fieldLabelStyle}>
                        Procedure / Source
                        <input type="text" name="procedure_code" required maxLength={20} defaultValue="FLAG" mix={fieldInputStyle} />
                      </label>
                      <label mix={fieldLabelStyle}>
                        Clause / Circular Ref
                        <input type="text" name="clause_reference" required maxLength={60} placeholder="e.g. Flag Circular / HO Memo" mix={fieldInputStyle} />
                      </label>
                      <label mix={fieldLabelStyle}>
                        Kind
                        <select name="kind" defaultValue="flag_notification" mix={fieldInputStyle}>
                          <option value="flag_notification">Flag Instruction</option>
                          <option value="document_review">Document Review</option>
                          <option value="plan_appraisal">Plan Appraisal</option>
                          <option value="class_survey">Class Survey</option>
                          <option value="statutory_survey">Statutory Survey</option>
                          <option value="record_review">Record Review</option>
                          <option value="overdue_clearance">Overdue Clearance</option>
                        </select>
                      </label>
                      <label mix={fieldLabelStyle}>
                        Blocks Stage
                        <select name="blocks_stage" defaultValue={latestAdm.status === 'interim_issued' ? 'full_term' : 'interim'} mix={fieldInputStyle}>
                          {latestAdm.status !== 'interim_issued' ? <option value="interim">Interim Class</option> : null}
                          <option value="full_term">Full-Term Class</option>
                          <option value="statutory_certificate">Statutory Certificate</option>
                          <option value="none">Informational (No Block)</option>
                        </select>
                      </label>
                      <label mix={fieldLabelStyle}>
                        Owner Department
                        <select name="owner_department_type" defaultValue="ho_toca" mix={fieldInputStyle}>
                          <option value="ho_toca">HO TOCA</option>
                          <option value="plan_approval_centre">Plan Approval Centre</option>
                          <option value="local_office">Local Office</option>
                        </select>
                      </label>
                      <label mix={fieldLabelStyle}>
                        Responsible Party
                        <select name="responsible_society" defaultValue="gaining" mix={fieldInputStyle}>
                          <option value="gaining">Gaining Society</option>
                          <option value="losing">Losing Society</option>
                          <option value="flag">Flag Administration</option>
                          <option value="owner">Owner</option>
                        </select>
                      </label>
                      <label mix={fieldLabelStyle}>
                        Requirement Description
                        <input type="text" name="description" required maxLength={1000} placeholder="Describe the custom blocker requirement" mix={fieldInputStyle} />
                      </label>
                      <label mix={fieldLabelStyle}>
                        Evidence Required (optional)
                        <input type="text" name="evidence_required" maxLength={500} placeholder="e.g. Flag confirmation / report" mix={fieldInputStyle} />
                      </label>
                      <label mix={fieldLabelStyle}>
                        Reason (Audit)
                        <input type="text" name="reason" required maxLength={500} placeholder="e.g. Flag Admin 3-day notice instruction" mix={fieldInputStyle} />
                      </label>
                      <button type="submit" mix={primaryLinkButtonStyle}>Add Custom Blocker</button>
                    </div>
                  </form>
                </details>
              ) : null}

              {classAdmissionDecisions.length > 0 ? (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr mix={tableTrStyle}>
                        <th mix={tableThStyle}>Decision</th>
                        <th mix={tableThStyle}>Effective Date</th>
                        <th mix={tableThStyle}>Decision Basis</th>
                      </tr>
                    </thead>
                    <tbody>
                      {classAdmissionDecisions.map((dec) => (
                        <tr key={dec.id} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}><span mix={monoTextStyle}>{dec.decision}</span></td>
                          <td mix={tableTdStyle}>{dec.effective_date}</td>
                          <td mix={tableTdStyle}>{dec.decision_basis}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              ) : null}
            </div>
          ) : null}
        </section>
        ) : null}
      </div>
    )
  }
}

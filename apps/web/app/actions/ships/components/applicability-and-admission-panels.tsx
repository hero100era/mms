import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ClassAdmissionAssessmentRow,
  ClassAdmissionDecisionRow,
  ClassAdmissionRequirementRow,
  ClassificationSocietyRow,
  ShipApplicabilityAssessmentRow,
  ShipApplicabilityDecisionRow,
  ShipRow,
  SurveyRequestRow,
} from '@mms/pgrst-client'
import { routes } from '../../../routes.ts'
import {
  actionGroupStyle,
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
  padding: '6px 8px',
  border: '1px solid #cbd5e1',
  borderRadius: '6px',
  fontSize: '13px',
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
  classificationSocieties: ClassificationSocietyRow[]
  surveyRequests: SurveyRequestRow[]
  canManageApplicability: boolean
  canApproveApplicability: boolean
  canManageAdmission: boolean
  canDecideAdmission: boolean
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
      classificationSocieties,
      surveyRequests,
      canManageApplicability,
      canApproveApplicability,
      canManageAdmission,
      canDecideAdmission,
    } = props

    let latestApp = applicabilityAssessments[0] ?? null
    let latestAdm = classAdmissionAssessments[0] ?? null
    let openRequests = surveyRequests.filter(
      (r) => r.status === 'draft' || r.status === 'submitted' || r.status === 'clarification_requested',
    )
    let undeterminedCount = applicabilityDecisions.filter((d) => d.decision === 'UNDETERMINED').length

    return (
      <div>
        {canManageApplicability ? (
          <section aria-labelledby="ship-particulars-update-heading" mix={panelCardStyle}>
            <div mix={sectionHeaderRowStyle}>
              <h2 id="ship-particulars-update-heading" mix={sectionTitleStyle}>
                Statutory Particulars &amp; Delivery Date
              </h2>
              <span mix={mutedNoteStyle}>Used for IMO Applicability &amp; PR1A/PR1D Age Bands</span>
            </div>
            <form method="post" action={routes.ships.updateParticulars.href({ id: ship.id })}>
              <input type="hidden" name="_csrf" value={csrf} />
              <input type="hidden" name="expected_row_version" value={String(ship.row_version ?? 1)} />
              <div mix={formGridStyle}>
                <label mix={fieldLabelStyle}>
                  Delivery Date
                  <input type="date" name="delivery_date" defaultValue={ship.delivery_date ?? ''} mix={fieldInputStyle} />
                </label>
                <label mix={fieldLabelStyle}>
                  Gross Tonnage (GT)
                  <input type="number" step="0.01" name="gross_tonnage" defaultValue={ship.gross_tonnage != null ? String(ship.gross_tonnage) : ''} mix={fieldInputStyle} />
                </label>
                <label mix={fieldLabelStyle}>
                  Length (m)
                  <input type="number" step="0.01" name="length" defaultValue={ship.length != null ? String(ship.length) : ''} mix={fieldInputStyle} />
                </label>
                <label mix={fieldLabelStyle}>
                  Max Passengers
                  <input type="number" name="max_passengers" defaultValue={ship.max_passengers != null ? String(ship.max_passengers) : ''} mix={fieldInputStyle} />
                </label>
                <label mix={fieldLabelStyle}>
                  Certified Persons
                  <input type="number" name="certified_persons_count" defaultValue={ship.certified_persons_count != null ? String(ship.certified_persons_count) : ''} mix={fieldInputStyle} />
                </label>
                <label mix={fieldLabelStyle}>
                  Propulsion Power (kW)
                  <input type="number" step="0.01" name="propulsion_power_kw" defaultValue={ship.propulsion_power_kw != null ? String(ship.propulsion_power_kw) : ''} mix={fieldInputStyle} />
                </label>
                <label mix={fieldLabelStyle}>
                  International Voyage
                  <select name="is_international_voyage" defaultValue={ship.is_international_voyage == null ? '' : String(ship.is_international_voyage)} mix={fieldInputStyle}>
                    <option value="">Unknown</option>
                    <option value="true">Yes</option>
                    <option value="false">No</option>
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Commercial Service
                  <select name="is_commercial" defaultValue={ship.is_commercial == null ? '' : String(ship.is_commercial)} mix={fieldInputStyle}>
                    <option value="">Unknown</option>
                    <option value="true">Yes</option>
                    <option value="false">No</option>
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Ballast Water Tanks
                  <select name="has_ballast_water_tanks" defaultValue={ship.has_ballast_water_tanks == null ? '' : String(ship.has_ballast_water_tanks)} mix={fieldInputStyle}>
                    <option value="">Unknown</option>
                    <option value="true">Yes</option>
                    <option value="false">No</option>
                  </select>
                </label>
                <label mix={fieldLabelStyle}>
                  Audit Reason
                  <input type="text" name="reason" required placeholder="e.g. Verified from Builder Certificate" mix={fieldInputStyle} />
                </label>
                <button type="submit" mix={compactSecondaryButtonStyle}>Save Particulars</button>
              </div>
            </form>
          </section>
        ) : null}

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
                  <button type="submit" mix={compactSecondaryButtonStyle}>Submit for HO Approval</button>
                </form>
              ) : null}

              {latestApp && latestApp.status === 'submitted' && canApproveApplicability && latestApp.submitted_by !== currentUserId ? (
                <form method="post" action={routes.ships.applicabilityApprove.href({ id: ship.id, assessmentId: latestApp.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="expected_version" value={String(latestApp.row_version)} />
                  <button type="submit" mix={primaryLinkButtonStyle}>Approve Applicability (HO)</button>
                </form>
              ) : null}

              {latestApp && latestApp.status === 'approved' ? (
                <form method="post" action={routes.ships.applicabilityActivate.href({ id: ship.id, assessmentId: latestApp.id })}>
                  <input type="hidden" name="_csrf" value={csrf} />
                  <input type="hidden" name="idempotency_key" value={`activate-${latestApp.id}-v${latestApp.row_version}`} />
                  <button type="submit" mix={primaryLinkButtonStyle}>Activate Survey Cycles &amp; Schedule</button>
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

        <section aria-labelledby="ship-admission-heading" mix={panelCardStyle}>
          <div mix={sectionHeaderRowStyle}>
            <h2 id="ship-admission-heading" mix={sectionTitleStyle}>
              Class Admission, Transfer &amp; Readmission (IACS PR1A / PR1C / PR1D / PR12 / PR28)
            </h2>
            {latestAdm ? (
              <span mix={monoTextStyle}>
                Rev {latestAdm.assessment_revision} · {latestAdm.entry_route.toUpperCase()} / {latestAdm.statutory_route.toUpperCase()} · {latestAdm.status}
              </span>
            ) : (
              <span mix={mutedNoteStyle}>No class admission assessment recorded</span>
            )}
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

                {canManageAdmission && latestAdm.status === 'scope_approved' && openRequests.length > 0 ? (
                  <form method="post" action={routes.ships.admissionAddToRequest.href({ id: ship.id, assessmentId: latestAdm.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <select name="request_id" mix={fieldInputStyle}>
                      {openRequests.map((r) => (
                        <option key={r.id} value={r.id}>{r.request_no} ({r.port_name})</option>
                      ))}
                    </select>
                    <button type="submit" mix={compactSecondaryButtonStyle}>Push Scope to Survey Request</button>
                  </form>
                ) : null}

                {canDecideAdmission && latestAdm.status === 'scope_approved' ? (
                  <form method="post" action={routes.ships.admissionDecide.href({ id: ship.id, assessmentId: latestAdm.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="decision" value="issue_interim" />
                    <input type="hidden" name="expected_version" value={String(latestAdm.row_version)} />
                    <input type="text" name="decision_basis" required placeholder="Basis for Interim Certificate of Class" mix={fieldInputStyle} />
                    <button type="submit" mix={primaryLinkButtonStyle}>Issue Interim Class (5m)</button>
                  </form>
                ) : null}

                {canDecideAdmission && latestAdm.status === 'interim_issued' ? (
                  <form method="post" action={routes.ships.admissionDecide.href({ id: ship.id, assessmentId: latestAdm.id })}>
                    <input type="hidden" name="_csrf" value={csrf} />
                    <input type="hidden" name="decision" value="final_entry" />
                    <input type="hidden" name="expected_version" value={String(latestAdm.row_version)} />
                    <input type="text" name="decision_basis" required placeholder="Basis for Final Class Entry & Full Term" mix={fieldInputStyle} />
                    <button type="submit" mix={primaryLinkButtonStyle}>Grant Final Class Entry (RINA)</button>
                  </form>
                ) : null}
              </div>

              {classAdmissionRequirements.length > 0 ? (
                <div mix={tableRegionStyle}>
                  <table mix={dataTableStyle}>
                    <thead mix={tableHeadStyle}>
                      <tr mix={tableTrStyle}>
                        <th mix={tableThStyle}>Procedure</th>
                        <th mix={tableThStyle}>Blocks</th>
                        <th mix={tableThStyle}>Responsible</th>
                        <th mix={tableThStyle}>Requirement</th>
                        <th mix={tableThStyle}>Status</th>
                        {canManageAdmission ? <th mix={tableThStyle}>Action</th> : null}
                      </tr>
                    </thead>
                    <tbody>
                      {classAdmissionRequirements.map((req) => (
                        <tr key={req.id} mix={tableTrStyle}>
                          <td mix={tableTdBoldStyle}>
                            <span mix={monoTextStyle}>{req.procedure_code} {req.clause_reference}</span>
                          </td>
                          <td mix={tableTdStyle}>{req.blocks_stage}</td>
                          <td mix={tableTdStyle}>{req.responsible_society}</td>
                          <td mix={tableTdStyle}>{req.description}</td>
                          <td mix={tableTdStyle}>{req.status}</td>
                          {canManageAdmission ? (
                            <td mix={tableTdStyle}>
                              {req.status === 'open' || req.status === 'in_progress' ? (
                                <form method="post" action={routes.ships.admissionUpdateRequirement.href({ id: ship.id, requirementId: req.id })}>
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <input type="hidden" name="status" value="satisfied" />
                                  <input type="hidden" name="reason" value="Verified and satisfied" />
                                  <button type="submit" mix={compactSecondaryButtonStyle}>Mark Satisfied</button>
                                </form>
                              ) : (
                                <span mix={mutedNoteStyle}>{req.resolution_remarks ?? '—'}</span>
                              )}
                            </td>
                          ) : null}
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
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
      </div>
    )
  }
}

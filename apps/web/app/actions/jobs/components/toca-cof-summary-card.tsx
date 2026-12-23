import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  ShipApplicabilityAssessmentRow,
  SurveyAuditCatalogRow,
  SurveyLineRow,
} from '@mms/pgrst-client'

import { routes } from '../../../routes.ts'
import type { LinkedClassAdmissionSummary } from '../../requests/types.ts'
import {
  actionGroupStyle,
  badgeToneStyles,
  monoTextStyle,
  panelCardStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
} from '../../theme.ts'

export type TocaCofScopeCode = 'OCC-TOCA' | 'OCC-COF'

export interface JobApplicabilitySummary {
  assessment: ShipApplicabilityAssessmentRow
  counts: {
    required: number
    conditional: number
    undetermined: number
    notApplicable: number
  }
}

export interface TocaCofSummaryCardProps {
  shipId: string
  scopeCodes: TocaCofScopeCode[]
  applicabilitySummary: JobApplicabilitySummary | null
  classAdmission: LinkedClassAdmissionSummary | null
}

export function detectTocaCofScopeCodes(
  surveyLines: SurveyLineRow[],
  surveyCatalog: SurveyAuditCatalogRow[],
): TocaCofScopeCode[] {
  if (surveyLines.length === 0 || surveyCatalog.length === 0) return []
  let codeById = new Map<number, TocaCofScopeCode>()
  for (let item of surveyCatalog) {
    if (item.code === 'OCC-TOCA' || item.code === 'OCC-COF') {
      codeById.set(item.id, item.code)
    }
  }
  if (codeById.size === 0) return []
  let found = new Set<TocaCofScopeCode>()
  for (let line of surveyLines) {
    if (line.survey_catalog_id === null) continue
    let code = codeById.get(line.survey_catalog_id)
    if (code) found.add(code)
  }
  let ordered: TocaCofScopeCode[] = []
  if (found.has('OCC-TOCA')) ordered.push('OCC-TOCA')
  if (found.has('OCC-COF')) ordered.push('OCC-COF')
  return ordered
}

function applicabilityStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'approved' || status === 'activated') return 'success'
  if (status === 'needs_information' || status === 'rejected') return 'warn'
  return 'info'
}

function admissionStatusTone(status: string): keyof typeof badgeToneStyles {
  if (status === 'interim_issued' || status === 'final_entered') return 'success'
  if (status === 'rejected' || status === 'withdrawn') return 'danger'
  if (status === 'draft' || status === 'submitted') return 'warn'
  return 'info'
}

export function TocaCofSummaryCard(handle: Handle<TocaCofSummaryCardProps>) {
  return () => {
    let { shipId, scopeCodes, applicabilitySummary, classAdmission } = handle.props
    let shipBaseHref = routes.ships.detail.href({ id: shipId })
    let admissionHref = `${shipBaseHref}?view=admission#ship-admission-heading`
    let applicabilityHref = `${shipBaseHref}?view=applicability#ship-applicability-heading`

    let requirements = classAdmission?.requirements ?? []
    let interimBlocking = requirements.filter((r) => r.blocks_stage === 'interim')
    let openInterimBlocking = interimBlocking.filter(
      (r) => r.status !== 'satisfied' && r.status !== 'waived',
    )

    return (
      <section aria-labelledby="job-toca-cof-heading" mix={[panelCardStyle]}>
        <div mix={[sectionHeaderRowStyle]}>
          <div mix={[titleClusterStyle]}>
            <h2 id="job-toca-cof-heading" mix={[sectionTitleStyle]}>
              Class Admission &amp; Regulatory Applicability
            </h2>
            {scopeCodes.map((code) => (
              <span key={code} mix={[badgeToneStyles.info, monoTextStyle]}>
                {code}
              </span>
            ))}
          </div>
          <div mix={[actionGroupStyle]}>
            <a href={applicabilityHref} mix={[secondaryLinkButtonStyle]}>
              Regulatory Applicability &rarr;
            </a>
            <a href={admissionHref} mix={[secondaryLinkButtonStyle]}>
              Class Admission Workspace &rarr;
            </a>
          </div>
        </div>

        <p mix={[introTextStyle]}>
          Contextual summary for this {scopeCodes.join(' / ')} survey job. Full regulatory applicability
          approvals, PR1A / PR12 / PR28 department gates, and Interim / Full-Term classification decisions
          are managed on the Vessel Profile.
        </p>

        {/* Sub-block 1: Regulatory Applicability */}
        <div mix={[subBlockStyle]}>
          <div mix={[subBlockHeaderStyle]}>
            <strong mix={[subBlockTitleStyle]}>Regulatory Applicability</strong>
            {applicabilitySummary ? (
              <span mix={[badgeToneStyles[applicabilityStatusTone(applicabilitySummary.assessment.status)]]}>
                Rev #{applicabilitySummary.assessment.revision_no} · {applicabilitySummary.assessment.status}
              </span>
            ) : (
              <span mix={[badgeToneStyles.neutral]}>Not evaluated</span>
            )}
          </div>
          {applicabilitySummary ? (
            <>
              <div mix={[countsRowStyle]}>
                <span>
                  <strong>{applicabilitySummary.counts.required}</strong> Required
                </span>
                <span>
                  <strong>{applicabilitySummary.counts.conditional}</strong> Conditional
                </span>
                <span>
                  <strong>{applicabilitySummary.counts.undetermined}</strong> Undetermined
                </span>
                <span>
                  <strong>{applicabilitySummary.counts.notApplicable}</strong> Not Applicable
                </span>
              </div>
              {applicabilitySummary.counts.undetermined > 0 ? (
                <div mix={[warnCalloutStyle]}>
                  {applicabilitySummary.counts.undetermined} certificate row(s) are still{' '}
                  <strong>UNDETERMINED</strong>. Complete missing vessel particulars (such as{' '}
                  <code mix={[monoTextStyle]}>max_passengers</code>) on the{' '}
                  <a href={applicabilityHref}>Vessel Profile</a> before submitting applicability.
                </div>
              ) : null}
            </>
          ) : (
            <p mix={[mutedLineStyle]}>
              No regulatory applicability assessment recorded yet for this vessel.{' '}
              <a href={applicabilityHref}>Evaluate Regulatory Applicability &rarr;</a>
            </p>
          )}
        </div>

        {/* Sub-block 2: Class Admission / TOCA / COF Gates */}
        <div mix={[subBlockStyle]}>
          <div mix={[subBlockHeaderStyle]}>
            <strong mix={[subBlockTitleStyle]}>
              Class Admission &amp; Department Gates
              {classAdmission
                ? ` (${classAdmission.assessment.entry_route.toUpperCase()} / ${classAdmission.assessment.statutory_route.toUpperCase()})`
                : ''}
            </strong>
            {classAdmission ? (
              <span mix={[badgeToneStyles[admissionStatusTone(classAdmission.assessment.status)]]}>
                {classAdmission.assessment.status}
              </span>
            ) : (
              <span mix={[badgeToneStyles.neutral]}>Not started</span>
            )}
          </div>

          {classAdmission ? (
            <>
              <p mix={[mutedLineStyle]}>
                {interimBlocking.length === 0
                  ? 'No interim-blocking department gates configured.'
                  : openInterimBlocking.length > 0
                    ? `${openInterimBlocking.length} of ${interimBlocking.length} interim-blocking gate(s) open — HO TOCA / Plan Approval gates block report release until satisfied.`
                    : `All ${interimBlocking.length} interim-blocking gate(s) satisfied.`}
              </p>
              {requirements.length > 0 ? (
                <ul mix={[gateListStyle]}>
                  {requirements.map((reqItem) => {
                    let deptLabel =
                      reqItem.owner_department_type === 'ho_toca'
                        ? 'HO TOCA'
                        : reqItem.owner_department_type === 'plan_approval_centre'
                          ? 'Plan Approval Centre'
                          : 'Local Office'
                    let statusTone =
                      reqItem.status === 'satisfied' || reqItem.status === 'waived'
                        ? badgeToneStyles.success
                        : reqItem.blocks_stage === 'interim'
                          ? badgeToneStyles.warn
                          : badgeToneStyles.neutral
                    return (
                      <li key={reqItem.id} mix={[gateItemStyle]}>
                        <div mix={[gateHeaderStyle]}>
                          <span>
                            <strong mix={[monoTextStyle]}>
                              {reqItem.procedure_code} {reqItem.clause_reference}
                            </strong>{' '}
                            <span mix={[badgeToneStyles.info]}>{deptLabel}</span>{' '}
                            <span mix={[badgeToneStyles.neutral]}>blocks: {reqItem.blocks_stage}</span>
                          </span>
                          <span mix={[statusTone]}>{reqItem.status}</span>
                        </div>
                        <div mix={[gateDescStyle]}>{reqItem.description}</div>
                      </li>
                    )
                  })}
                </ul>
              ) : null}
            </>
          ) : (
            <p mix={[mutedLineStyle]}>
              No Class Admission / TOCA / COF assessment started yet for this vessel.{' '}
              <a href={admissionHref}>Start Class Admission on Vessel Profile &rarr;</a>
            </p>
          )}
        </div>
      </section>
    )
  }
}

let titleClusterStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '8px',
})

let introTextStyle = css({
  margin: '0 0 12px',
  fontSize: '13px',
  color: '#475569',
  lineHeight: 1.5,
})

let subBlockStyle = css({
  borderTop: '1px solid #e2e8f0',
  paddingTop: '12px',
  marginTop: '12px',
})

let subBlockHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '8px',
  flexWrap: 'wrap',
  marginBottom: '6px',
})

let subBlockTitleStyle = css({
  fontSize: '13px',
  color: '#0f172a',
})

let countsRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '14px',
  fontSize: '13px',
  color: '#334155',
})

let warnCalloutStyle = css({
  marginTop: '8px',
  padding: '8px 10px',
  borderRadius: '6px',
  backgroundColor: '#fffbeb',
  border: '1px solid #fde68a',
  fontSize: '12px',
  color: '#92400e',
  lineHeight: 1.45,
})

let mutedLineStyle = css({
  margin: '0',
  fontSize: '13px',
  color: '#64748b',
  lineHeight: 1.45,
})

let gateListStyle = css({
  listStyle: 'none',
  margin: '8px 0 0',
  padding: 0,
  display: 'grid',
  gap: '6px',
})

let gateItemStyle = css({
  padding: '8px 10px',
  borderRadius: '6px',
  border: '1px solid #e2e8f0',
  backgroundColor: '#f8fafc',
})

let gateHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '8px',
  flexWrap: 'wrap',
  fontSize: '12px',
})

let gateDescStyle = css({
  marginTop: '4px',
  fontSize: '12px',
  color: '#475569',
})

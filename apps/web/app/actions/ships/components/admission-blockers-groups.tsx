import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { ClassAdmissionRequirementRow } from '@mms/pgrst-client'
import { routes } from '../../../routes.ts'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactSecondaryButtonStyle,
  dataTableStyle,
  monoTextStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

const groupHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  marginTop: '0.85rem',
  marginBottom: '0.4rem',
  fontSize: '0.82rem',
  fontWeight: 700,
  color: '#0f172a',
})

const mutedNoteStyle = css({
  fontSize: '0.78rem',
  color: '#64748b',
})

export interface AdmissionBlockersGroupsProps {
  shipId: string
  csrf: string
  canManageAdmission: boolean
  requirements: ClassAdmissionRequirementRow[]
}

function isSurveyRequirement(req: ClassAdmissionRequirementRow): boolean {
  return req.survey_catalog_id !== null || req.kind === 'class_survey' || req.kind === 'statutory_survey'
}

function renderBlockerRows(
  shipId: string,
  csrf: string,
  canManageAdmission: boolean,
  rows: ClassAdmissionRequirementRow[],
) {
  return (
    <div mix={tableRegionStyle}>
      <table mix={dataTableStyle}>
        <thead mix={tableHeadStyle}>
          <tr mix={tableTrStyle}>
            <th mix={tableThStyle}>Procedure</th>
            <th mix={tableThStyle}>Department</th>
            <th mix={tableThStyle}>Blocks</th>
            <th mix={tableThStyle}>Responsible</th>
            <th mix={tableThStyle}>Requirement</th>
            <th mix={tableThStyle}>Status</th>
            {canManageAdmission ? <th mix={tableThStyle}>Action</th> : null}
          </tr>
        </thead>
        <tbody>
          {rows.map((req) => (
            <tr key={req.id} mix={tableTrStyle}>
              <td mix={tableTdBoldStyle}>
                <span mix={monoTextStyle}>{req.procedure_code} {req.clause_reference}</span>
              </td>
              <td mix={tableTdStyle}><span mix={monoTextStyle}>{req.owner_department_type}</span></td>
              <td mix={tableTdStyle}><span mix={monoTextStyle}>{req.blocks_stage}</span></td>
              <td mix={tableTdStyle}>{req.responsible_society}</td>
              <td mix={tableTdStyle}>
                <div>{req.description}</div>
              </td>
              <td mix={tableTdStyle}>
                <span mix={badgeToneStyles[req.status === 'satisfied' || req.status === 'waived' ? 'success' : req.mandatory ? 'warn' : 'neutral']}>
                  {req.status}
                </span>
              </td>
              {canManageAdmission ? (
                <td mix={tableTdStyle}>
                  {req.status === 'open' || req.status === 'in_progress' ? (
                    <div mix={actionGroupStyle}>
                      {isSurveyRequirement(req) ? (
                        <span mix={mutedNoteStyle}>Cleared by released Job Report</span>
                      ) : (
                        <form method="post" action={routes.ships.admissionUpdateRequirement.href({ id: shipId, requirementId: req.id })}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="status" value="satisfied" />
                          <input type="hidden" name="reason" value="Verified and satisfied" />
                          <button type="submit" mix={compactSecondaryButtonStyle}>Mark Satisfied</button>
                        </form>
                      )}
                      {req.source === 'custom' ? (
                        <form method="post" action={routes.ships.admissionRemoveRequirement.href({ id: shipId, requirementId: req.id })}>
                          <input type="hidden" name="_csrf" value={csrf} />
                          <input type="hidden" name="reason" value="Removed custom blocker no longer required" />
                          <button type="submit" mix={compactSecondaryButtonStyle}>Remove</button>
                        </form>
                      ) : null}
                    </div>
                  ) : null}
                </td>
              ) : null}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

export function AdmissionBlockersGroups(handle: Handle<AdmissionBlockersGroupsProps>) {
  return () => {
    let {
      shipId,
      csrf,
      canManageAdmission,
      requirements,
    } = handle.props

    let hoPrereqs = requirements.filter(
      (r) => r.blocks_stage === 'interim' && (r.owner_department_type === 'ho_toca' || r.owner_department_type === 'plan_approval_centre'),
    )
    let surveyScope = requirements.filter(
      (r) =>
        !hoPrereqs.includes(r) &&
        (r.linked_survey_line_id !== null || r.survey_catalog_id !== null) &&
        r.blocks_stage !== 'full_term',
    )
    let fullTermAndOther = requirements.filter(
      (r) => !hoPrereqs.includes(r) && !surveyScope.includes(r),
    )

    return (
      <div>
        {hoPrereqs.length > 0 ? (
          <div>
            <div mix={groupHeaderStyle}>
              <span>HO TOCA &amp; Plan Approval Prerequisites ({hoPrereqs.length})</span>
              <span mix={badgeToneStyles.warn}>Must satisfy before job report approval</span>
            </div>
            {renderBlockerRows(shipId, csrf, canManageAdmission, hoPrereqs)}
          </div>
        ) : null}

        {surveyScope.length > 0 ? (
          <div>
            <div mix={groupHeaderStyle}>
              <span>Onboard Survey Scope ({surveyScope.length})</span>
              <span mix={badgeToneStyles.info}>Auto-satisfied when job report releases</span>
            </div>
            {renderBlockerRows(shipId, csrf, canManageAdmission, surveyScope)}
          </div>
        ) : null}

        {fullTermAndOther.length > 0 ? (
          <div>
            <div mix={groupHeaderStyle}>
              <span>Full-Term, Form L &amp; Other Requirements ({fullTermAndOther.length})</span>
              <span mix={badgeToneStyles.neutral}>Must clear before Final Class Entry MS Job approval</span>
            </div>
            {renderBlockerRows(shipId, csrf, canManageAdmission, fullTermAndOther)}
          </div>
        ) : null}
      </div>
    )
  }
}

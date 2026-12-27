import { daysBetween } from '../../../../../lib/format/date.ts'
import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  CertificateTemplateRow,
  CertificateTypeRow,
  ReportAmendmentReasonRow,
  ChecklistTemplateRow,
  ShipCertificateDataRow,
  ShipCertificateRow,
  ShipFindingCommentRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import type { CertificateFieldDef } from '../../../../../certificates/rml-template-binder.ts'

import { routes } from '../../../../../routes.ts'
import { ChecklistItemEditor } from '../../../../public/checklist-item-editor.tsx'
import { ChecklistParticularEditor } from '../../../../public/checklist-particular-editor.tsx'
import {
  actionGroupStyle,
  badgeToneStyles,
  compactDangerButtonStyle,
  compactSecondaryButtonStyle,
  countPillStyle,
  dataTableStyle,
  emptyStateStyle,
  kpiCardStyle,
  kpiGridStyle,
  kpiLabelStyle,
  kpiValueStyle,
  monoTextStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../../../theme.ts'
import {
  railCardHeaderStyle,
  railCardHighlightStyle,
  railCardStyle,
  railCardTitleStyle,
  type WorkflowStep,
} from '../../../../components/two-column-workspace.tsx'
import type { JobReportContent, JobReportDetailPayload } from '../../types.ts'

import { formGridStyle, labelStyle, inputStyle, metaTextStyle, findingFullRowFieldStyle } from './shared.ts'

export const certTemplateFieldsCardStyle = css({
  marginTop: '0.75rem',
  marginBottom: '0.75rem',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

export const certTemplateFieldsHeaderStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  marginBottom: '0.65rem',
})

export const certTemplateSectionHeadingStyle = css({
  margin: '0.75rem 0 0.45rem',
  fontSize: '0.8rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
})

export function parseTemplateFieldSchema(raw: unknown): CertificateFieldDef[] {
  if (!Array.isArray(raw)) return []
  let fields: CertificateFieldDef[] = []
  for (let item of raw) {
    if (!item || typeof item !== 'object') continue
    let rec = item as Record<string, unknown>
    let key = typeof rec.key === 'string' ? rec.key.trim() : ''
    if (!key) continue
    let rawType = typeof rec.type === 'string' ? rec.type.trim().toLowerCase() : 'text'
    let type: CertificateFieldDef['type'] =
      rawType === 'date' ||
      rawType === 'number' ||
      rawType === 'textarea' ||
      rawType === 'checkbox' ||
      rawType === 'select' ||
      rawType === 'table'
        ? rawType
        : 'text'
    let options = Array.isArray(rec.options)
      ? rec.options.map((o) => String(o ?? '').trim()).filter(Boolean)
      : undefined
    let columns = Array.isArray(rec.columns)
      ? rec.columns
          .filter((c): c is Record<string, unknown> => Boolean(c && typeof c === 'object'))
          .map((colRec) => {
            let colKey = typeof colRec.key === 'string' ? colRec.key.trim() : ''
            let rawColType = typeof colRec.type === 'string' ? colRec.type.trim().toLowerCase() : 'text'
            let colType: 'text' | 'number' | 'date' | 'select' =
              rawColType === 'number' || rawColType === 'date' || rawColType === 'select'
                ? rawColType
                : 'text'
            let colOptions = Array.isArray(colRec.options)
              ? colRec.options.map((o) => String(o ?? '').trim()).filter(Boolean)
              : undefined
            return {
              key: colKey,
              label: typeof colRec.label === 'string' && colRec.label.trim() ? colRec.label.trim() : colKey,
              type: colType,
              ...(colOptions && colOptions.length > 0 ? { options: colOptions } : {}),
            }
          })
          .filter((c) => c.key.length > 0)
      : undefined
    fields.push({
      key,
      label: typeof rec.label === 'string' && rec.label.trim() ? rec.label.trim() : key,
      type,
      section: typeof rec.section === 'string' && rec.section.trim() ? rec.section.trim() : undefined,
      required: Boolean(rec.required),
      defaultValue: typeof rec.defaultValue === 'string' ? rec.defaultValue : undefined,
      ...(options && options.length > 0 ? { options } : {}),
      ...(columns && columns.length > 0 ? { columns } : {}),
    })
  }
  return fields
}

export function resolveBestCertificateTemplate(
  templates: CertificateTemplateRow[],
  certCode: string,
  flagCode?: string | null,
  validityType?: string | null,
  preferredCode?: string | null,
  documentOutcomeCode?: string | null,
): CertificateTemplateRow | null {
  if (preferredCode) {
    let exact = templates.find((t) => t.code === preferredCode)
    if (exact) return exact
  }
  let candidates = templates.filter((t) => t.cert_code === certCode)
  if (candidates.length === 0) return null
  let normFlag = flagCode?.trim().toUpperCase() || null
  let normVal = validityType?.trim().toUpperCase() || null
  let normOutcome = documentOutcomeCode?.trim().toUpperCase() || null
  let best: CertificateTemplateRow | null = null
  let bestScore = -1
  for (let t of candidates) {
    let tFlag = t.flag_code?.trim().toUpperCase() || null
    let tVal = t.validity_type?.trim().toUpperCase() || null
    let tOutcome = t.document_outcome_code?.trim().toUpperCase() || null
    if (tFlag && tFlag !== normFlag) continue
    if (tVal && tVal !== normVal) continue
    if (tOutcome && tOutcome !== normOutcome) continue
    let score =
      (tFlag && normFlag && tFlag === normFlag ? 8 : 2) +
      (tVal && normVal && tVal === normVal ? 4 : 1) +
      (tOutcome && normOutcome && tOutcome === normOutcome ? 2 : 1)
    if (score > bestScore) {
      bestScore = score
      best = t
    }
  }
  return best
}

export function formatFormFieldStringValue(val: unknown): string {
  if (val === null || val === undefined) return ''
  if (typeof val === 'boolean') return val ? 'Yes' : 'No'
  return String(val)
}

export interface CertificateTemplateFieldsSectionProps {
  idPrefix: string
  certCode: string
  validityType?: string | null
  flagCode?: string | null
  documentOutcomeCode?: string | null
  selectedTemplateCode?: string | null
  placeOfIssue?: string | null
  currentFormData?: Record<string, unknown> | null
  savedProfileData?: Record<string, unknown> | null
  templates: CertificateTemplateRow[]
}

export function CertificateTemplateFieldsSection(handle: Handle<CertificateTemplateFieldsSectionProps>) {
  return () => {
    let {
      idPrefix,
      certCode,
      validityType = null,
      flagCode = null,
      documentOutcomeCode = null,
      selectedTemplateCode = null,
      placeOfIssue = null,
      currentFormData = null,
      savedProfileData = null,
      templates,
    } = handle.props

    let matchingTemplates = templates.filter((t) => t.cert_code === certCode)
    let otherTemplates = templates.filter((t) => t.cert_code !== certCode)
    let resolvedTemplate = resolveBestCertificateTemplate(
      templates,
      certCode,
      flagCode,
      validityType,
      selectedTemplateCode,
      documentOutcomeCode,
    )
    let fields = resolvedTemplate ? parseTemplateFieldSchema(resolvedTemplate.field_schema) : []
    let hasCurrentData = Boolean(currentFormData && Object.keys(currentFormData).length > 0)
    let hasSavedProfile = Boolean(savedProfileData && Object.keys(savedProfileData).length > 0)
    let isPrefilledFromProfile = !hasCurrentData && hasSavedProfile && fields.length > 0

    // Group fields by optional section while preserving order
    let sectionOrder: string[] = []
    let fieldsBySection = new Map<string, CertificateFieldDef[]>()
    for (let f of fields) {
      let sec = f.section ?? ''
      if (!fieldsBySection.has(sec)) {
        sectionOrder.push(sec)
        fieldsBySection.set(sec, [])
      }
      fieldsBySection.get(sec)!.push(f)
    }

    return (
      <div mix={[certTemplateFieldsCardStyle]}>
        <div mix={[certTemplateFieldsHeaderStyle]}>
          <div>
            <strong>RML Certificate Template &amp; Form Data</strong>
            {resolvedTemplate ? (
              <span mix={[metaTextStyle]}>
                {' · '}
                {resolvedTemplate.code} ({resolvedTemplate.version})
              </span>
            ) : null}
          </div>
          {isPrefilledFromProfile ? (
            <span mix={[badgeToneStyles.info]}>Pre-filled from ship certificate profile</span>
          ) : null}
        </div>

        <div mix={[formGridStyle]}>
          <div>
            <label htmlFor={`${idPrefix}-tpl`} mix={[labelStyle]}>Certificate Template</label>
            <select
              id={`${idPrefix}-tpl`}
              name="certificate_template_code"
              defaultValue={selectedTemplateCode ?? resolvedTemplate?.code ?? ''}
              mix={[inputStyle]}
            >
              <option value="">Auto-resolve best published template</option>
              {matchingTemplates.map((t) => (
                <option key={t.code} value={t.code}>
                  {t.code} ({t.version}) — {t.name}
                  {t.flag_code ? ` [${t.flag_code}]` : ''}
                </option>
              ))}
              {otherTemplates.length > 0 ? (
                <optgroup label="Other Published Templates">
                  {otherTemplates.map((t) => (
                    <option key={t.code} value={t.code}>
                      {t.code} ({t.version}) — {t.name}
                      {t.cert_code ? ` (${t.cert_code})` : ''}
                    </option>
                  ))}
                </optgroup>
              ) : null}
            </select>
          </div>
          <div>
            <label htmlFor={`${idPrefix}-place`} mix={[labelStyle]}>Place of Issue</label>
            <input
              id={`${idPrefix}-place`}
              name="place_of_issue"
              type="text"
              defaultValue={placeOfIssue ?? ''}
              placeholder="e.g. Singapore"
              mix={[inputStyle]}
            />
          </div>
        </div>

        {fields.length > 0 ? (
          <>
            {sectionOrder.map((secName) => {
              let secFields = fieldsBySection.get(secName) ?? []
              return (
                <div key={secName || '_default'}>
                  {secName ? <div mix={[certTemplateSectionHeadingStyle]}>{secName}</div> : null}
                  <div mix={[formGridStyle]}>
                    {secFields.map((field) => {
                      let rawVal =
                        currentFormData && Object.prototype.hasOwnProperty.call(currentFormData, field.key)
                          ? currentFormData[field.key]
                          : savedProfileData && Object.prototype.hasOwnProperty.call(savedProfileData, field.key)
                            ? savedProfileData[field.key]
                            : field.defaultValue ?? ''
                      let strVal = formatFormFieldStringValue(rawVal)
                      let inputId = `${idPrefix}-ff-${field.key}`
                      let inputName = `form_field__${field.key}`

                      if (field.type === 'textarea') {
                        return (
                          <div key={field.key} mix={[findingFullRowFieldStyle]}>
                            <label htmlFor={inputId} mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <textarea
                              id={inputId}
                              name={inputName}
                              rows={3}
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            />
                          </div>
                        )
                      }

                      if (field.type === 'checkbox') {
                        let normBool =
                          strVal === 'true' || strVal.toLowerCase() === 'yes'
                            ? 'Yes'
                            : strVal === 'false' || strVal.toLowerCase() === 'no'
                              ? 'No'
                              : ''
                        return (
                          <div key={field.key}>
                            <label htmlFor={inputId} mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <select
                              id={inputId}
                              name={inputName}
                              required={Boolean(field.required)}
                              defaultValue={normBool}
                              mix={[inputStyle]}
                            >
                              <option value="">— Select —</option>
                              <option value="Yes">Yes</option>
                              <option value="No">No</option>
                            </select>
                          </div>
                        )
                      }

                      if (field.type === 'select') {
                        let opts = field.options ?? []
                        let hasSelectedInOpts = strVal !== '' && opts.includes(strVal)
                        return (
                          <div key={field.key}>
                            <label htmlFor={inputId} mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <select
                              id={inputId}
                              name={inputName}
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            >
                              <option value="">— Select —</option>
                              {strVal && !hasSelectedInOpts ? (
                                <option value={strVal}>{strVal}</option>
                              ) : null}
                              {opts.map((opt) => (
                                <option key={opt} value={opt}>
                                  {opt}
                                </option>
                              ))}
                            </select>
                          </div>
                        )
                      }

                      if (field.type === 'table') {
                        let cols =
                          field.columns && field.columns.length > 0
                            ? field.columns
                            : [{ key: 'value', label: 'Value', type: 'text' as const }]
                        let existingRows: Record<string, unknown>[] = Array.isArray(rawVal)
                          ? rawVal.filter(
                              (r): r is Record<string, unknown> =>
                                Boolean(r && typeof r === 'object' && !Array.isArray(r)),
                            )
                          : []
                        // Always show existing rows plus 2 blank rows for adding new items (strict-CSP, no inline JS)
                        let displayRows: Record<string, unknown>[] = [...existingRows, {}, {}]
                        return (
                          <div key={field.key} mix={[findingFullRowFieldStyle]}>
                            <label mix={[labelStyle]}>
                              {field.label}
                              {field.required ? ' *' : ''}
                            </label>
                            <div mix={[tableRegionStyle]}>
                              <table mix={[dataTableStyle]}>
                                <thead mix={[tableHeadStyle]}>
                                  <tr>
                                    <th mix={[tableThStyle]}>#</th>
                                    {cols.map((col) => (
                                      <th key={col.key} mix={[tableThStyle]}>
                                        {col.label}
                                      </th>
                                    ))}
                                  </tr>
                                </thead>
                                <tbody>
                                  {displayRows.map((rowObj, rowIdx) => (
                                    <tr key={`${field.key}-${rowIdx}`} mix={[tableTrStyle]}>
                                      <td mix={[tableTdStyle, metaTextStyle]}>{rowIdx + 1}</td>
                                      {cols.map((col) => {
                                        let cellName = `form_table__${field.key}__${rowIdx}__${col.key}`
                                        let cellVal = formatFormFieldStringValue(rowObj[col.key])
                                        return (
                                          <td key={col.key} mix={[tableTdStyle]}>
                                            {col.type === 'select' && col.options && col.options.length > 0 ? (
                                              <select name={cellName} defaultValue={cellVal} mix={[inputStyle]}>
                                                <option value="">—</option>
                                                {cellVal && !col.options.includes(cellVal) ? (
                                                  <option value={cellVal}>{cellVal}</option>
                                                ) : null}
                                                {col.options.map((opt) => (
                                                  <option key={opt} value={opt}>
                                                    {opt}
                                                  </option>
                                                ))}
                                              </select>
                                            ) : col.type === 'date' ? (
                                              <input
                                                name={cellName}
                                                type="date"
                                                defaultValue={cellVal.slice(0, 10)}
                                                mix={[inputStyle]}
                                              />
                                            ) : col.type === 'number' ? (
                                              <input
                                                name={cellName}
                                                type="number"
                                                step="any"
                                                defaultValue={cellVal}
                                                mix={[inputStyle]}
                                              />
                                            ) : (
                                              <input
                                                name={cellName}
                                                type="text"
                                                defaultValue={cellVal}
                                                mix={[inputStyle]}
                                              />
                                            )}
                                          </td>
                                        )
                                      })}
                                    </tr>
                                  ))}
                                </tbody>
                              </table>
                            </div>
                            <div mix={[metaTextStyle]}>
                              Blank rows are ignored on save. Save to add more rows; clear all cells in a row to remove it.
                            </div>
                          </div>
                        )
                      }

                      return (
                        <div key={field.key}>
                          <label htmlFor={inputId} mix={[labelStyle]}>
                            {field.label}
                            {field.required ? ' *' : ''}
                          </label>
                          {field.type === 'date' ? (
                            <input
                              id={inputId}
                              name={inputName}
                              type="date"
                              required={Boolean(field.required)}
                              defaultValue={strVal.slice(0, 10)}
                              mix={[inputStyle]}
                            />
                          ) : field.type === 'number' ? (
                            <input
                              id={inputId}
                              name={inputName}
                              type="number"
                              step="any"
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            />
                          ) : (
                            <input
                              id={inputId}
                              name={inputName}
                              type="text"
                              required={Boolean(field.required)}
                              defaultValue={strVal}
                              mix={[inputStyle]}
                            />
                          )}
                        </div>
                      )
                    })}
                  </div>
                </div>
              )
            })}
          </>
        ) : (
          <div mix={[metaTextStyle]}>
            {resolvedTemplate
              ? 'This template uses only vessel master particulars (Layer 1) and certificate dates — no extra form fields required.'
              : 'No published RML template matches this certificate type yet. Publish one in Admin → Certificate Templates to enable custom form fields.'}
          </div>
        )}
      </div>
    )
  }
}

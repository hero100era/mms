import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  QualMatrixCellRule,
  QualMatrixColumn,
  QualMatrixRow,
  QualMatrixSection,
  UserDirectoryRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { TrainingWorkflowNav } from '../../../components/training-workflow-nav.tsx'
import { routes } from '../../../routes.ts'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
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
} from '../../theme.ts'

const stepCardStyle = css({
  padding: '1rem 1.15rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  marginBottom: '1rem',
})

const stepHeaderStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.6rem',
  marginBottom: '0.75rem',
})

const stepNumberStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  width: '1.65rem',
  height: '1.65rem',
  borderRadius: '999px',
  backgroundColor: 'var(--accent)',
  color: '#fff',
  fontSize: '0.82rem',
  fontWeight: 700,
})

const stepTitleStyle = css({
  fontSize: '0.96rem',
  fontWeight: 700,
  margin: 0,
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.85rem',
})

const labelStyle = css({
  display: 'block',
  fontSize: '0.82rem',
  fontWeight: 600,
  marginBottom: '0.25rem',
})

const inputStyle = css({
  width: '100%',
  padding: '0.45rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
})

const sectionSubheadStyle = css({
  fontSize: '0.78rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
  margin: '0.75rem 0 0.35rem 0',
})

const checkboxGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fill, minmax(13rem, 1fr))',
  gap: '0.35rem 0.75rem',
})

const checkboxLabelStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  fontSize: '0.82rem',
  cursor: 'pointer',
})

const colGroupGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(17rem, 1fr))',
  gap: '0.75rem',
  marginTop: '0.5rem',
})

const colGroupCardStyle = css({
  padding: '0.7rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel)',
})

const colGroupTitleStyle = css({
  fontSize: '0.76rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
  color: 'var(--muted)',
  marginBottom: '0.45rem',
})

const colGroupListStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
})

const codeHintStyle = css({
  fontSize: '0.75rem',
  color: 'var(--muted)',
})

const fourEyesCalloutStyle = css({
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--panel)',
  marginBottom: '1rem',
  fontSize: '0.86rem',
})

const actionsRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.75rem',
  alignItems: 'center',
})

export interface TrainingPlanNewPageProps {
  csrf: string
  role: string
  staffDirectory: UserDirectoryRow[]
  matrixRows: QualMatrixRow[]
  matrixColumns: QualMatrixColumn[]
  matrixCellRules: QualMatrixCellRule[]
  error?: string
}

const SECTION_LABELS: Record<QualMatrixSection, string> = {
  class: 'Classification Ship-Type Surveys',
  class_module: 'Classification Specialized Modules',
  statutory: 'Statutory Convention Surveys & Audits',
}

export function TrainingPlanNewPage(handle: Handle<TrainingPlanNewPageProps>) {
  return () => {
    let { csrf, role, staffDirectory, matrixRows, matrixColumns, error } = handle.props
    let sections: QualMatrixSection[] = ['class', 'class_module', 'statutory']

    return (
      <Document title="Prepare Training Plan — 4-Step Wizard">
        <div mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a> /{' '}
            <a href={routes.training.index.href()}>Training &amp; Qualifications</a> /{' '}
            <span>New Training Plan</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>Prepare Surveyor Training Plan (Four-Eyes Workflow)</h1>
            <p mix={heroSubtitleStyle}>
              Select target qualification matrix rows/columns; the system automatically expands all RO Code Appendix 2
              Theoretical (T) and Practical (P) modules, transitive prerequisites, and mandatory courses, then routes
              the plan for independent approval.
            </p>
          </header>

          <TrainingWorkflowNav active="plan-new" role={role} />

          {error ? <div mix={alertBannerStyle}>{error}</div> : null}

          <form method="post" action={routes.training.planCreate.href()} mix={panelCardStyle}>
            <input type="hidden" name="_csrf" value={csrf} />

            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>4-Step Training Plan Preparation</h2>
            </div>

            <div mix={stepCardStyle}>
              <div mix={stepHeaderStyle}>
                <span mix={stepNumberStyle}>1</span>
                <h3 mix={stepTitleStyle}>Trainee &amp; Plan Metadata</h3>
              </div>
              <div mix={formGridStyle}>
                <div>
                  <label for="plan-user" mix={labelStyle}>Trainee / Surveyor</label>
                  <select id="plan-user" name="user_id" required mix={inputStyle}>
                    <option value="">Select staff member...</option>
                    {staffDirectory.map((u) => (
                      <option key={u.id} value={u.id}>
                        {u.display_name} ({u.email ?? u.id.slice(0, 8)})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label for="plan-title" mix={labelStyle}>Plan Title</label>
                  <input
                    id="plan-title"
                    name="title"
                    type="text"
                    required
                    placeholder="e.g. Bulk Carrier & SOLAS Initial Onboarding 2026"
                    mix={inputStyle}
                  />
                </div>
                <div>
                  <label for="plan-kind" mix={labelStyle}>Plan Type</label>
                  <select id="plan-kind" name="plan_kind" mix={inputStyle}>
                    <option value="onboarding">Onboarding (includes General T/P modules)</option>
                    <option value="scope_expansion">Scope Expansion / Additional Scope</option>
                    <option value="prior_ro_transfer">Prior RO Transfer</option>
                    <option value="remedial">Remedial / Re-qualification</option>
                  </select>
                </div>
                <div>
                  <label for="plan-tutor" mix={labelStyle}>Assigned Practical Tutor (optional)</label>
                  <select id="plan-tutor" name="assigned_tutor_id" mix={inputStyle}>
                    <option value="">Unassigned (any authorized tutor may confirm)</option>
                    {staffDirectory.map((u) => (
                      <option key={u.id} value={u.id}>{u.display_name}</option>
                    ))}
                  </select>
                </div>
                <div>
                  <label for="plan-target-date" mix={labelStyle}>Target Completion Date</label>
                  <input id="plan-target-date" name="target_completion_date" type="date" mix={inputStyle} />
                </div>
                <div>
                  <label for="plan-notes" mix={labelStyle}>Preparation Notes / Prior RO Background</label>
                  <input id="plan-notes" name="notes" type="text" placeholder="Optional scope or entry verification notes..." mix={inputStyle} />
                </div>
              </div>
            </div>

            <div mix={stepCardStyle}>
              <div mix={stepHeaderStyle}>
                <span mix={stepNumberStyle}>2</span>
                <h3 mix={stepTitleStyle}>Target Competency Level &amp; Survey Columns</h3>
              </div>
              <div mix={formGridStyle}>
                <div>
                  <label for="bulk-level" mix={labelStyle}>Target Competency Level</label>
                  <select id="bulk-level" name="bulk_target_level" mix={inputStyle}>
                    <option value="Q">Q — Qualified (Independent Surveyor / Auditor)</option>
                    <option value="L">L — Lead / Senior Surveyor</option>
                    <option value="T">T — Trainee (Supervised Participation)</option>
                  </select>
                </div>
              </div>
              <div mix={sectionSubheadStyle}>Optional Column Filter (leave unchecked for all applicable columns)</div>
              <p mix={mutedNoteStyle}>
                Leave all unchecked to include every applicable survey column for the rows you choose in Step 3.
                If filtering while mixing grids, check at least one column in each grid you select rows from.
              </p>
              <div mix={colGroupGridStyle}>
                {sections.map((sec) => {
                  let cols = matrixColumns
                    .filter((c) => c.section === sec)
                    .sort((a, b) => a.sort_order - b.sort_order)
                  if (cols.length === 0) return null
                  return (
                    <div key={sec} mix={colGroupCardStyle}>
                      <div mix={colGroupTitleStyle}>{SECTION_LABELS[sec]}</div>
                      <div mix={colGroupListStyle}>
                        {cols.map((col) => (
                          <label key={`${sec}:${col.code}`} mix={checkboxLabelStyle}>
                            <input type="checkbox" name="bulk_col_codes" value={col.code} />
                            <span>
                              {col.group_label ? `${col.group_label}: ${col.label}` : col.label}{' '}
                              <span mix={codeHintStyle}>({col.code})</span>
                            </span>
                          </label>
                        ))}
                      </div>
                    </div>
                  )
                })}
              </div>
            </div>

            <div mix={stepCardStyle}>
              <div mix={stepHeaderStyle}>
                <span mix={stepNumberStyle}>3</span>
                <h3 mix={stepTitleStyle}>Select Target Qualification Matrix Rows</h3>
              </div>
              <p mix={mutedNoteStyle}>
                Every applicable survey cell on checked rows is added as a target, and its mapped RO Code Appendix 2
                Theoretical (T) and Practical (P) modules + prerequisite chain are automatically enrolled.
              </p>
              {sections.map((sec) => {
                let rows = matrixRows.filter((r) => r.section === sec)
                if (rows.length === 0) return null
                return (
                  <div key={sec}>
                    <div mix={sectionSubheadStyle}>{SECTION_LABELS[sec]}</div>
                    <div mix={checkboxGridStyle}>
                      {rows.map((r) => (
                        <label key={r.code} mix={checkboxLabelStyle}>
                          <input type="checkbox" name="bulk_row_codes" value={r.code} />
                          <span>{r.code} — {r.label}</span>
                        </label>
                      ))}
                    </div>
                  </div>
                )
              })}
            </div>

            <div mix={stepCardStyle}>
              <div mix={stepHeaderStyle}>
                <span mix={stepNumberStyle}>4</span>
                <h3 mix={stepTitleStyle}>Submit for Four-Eyes Plan Approval</h3>
              </div>
              <div mix={fourEyesCalloutStyle}>
                <strong>Four-Eyes Control (RO Code &amp; IACS PR 7):</strong> Submitting this plan creates it in{' '}
                <strong>Pending Approval</strong> status. A second authorized officer (not the trainee and not you as
                preparer) must approve the plan before Theoretical examinations or Practical tutor sign-offs can begin.
              </div>
              <div mix={actionsRowStyle}>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  Submit Training Plan for Approval
                </button>
                <a href={routes.training.index.href()} mix={secondaryLinkButtonStyle}>
                  Cancel &amp; Back to Inbox
                </a>
              </div>
            </div>
          </form>
        </div>
      </Document>
    )
  }
}

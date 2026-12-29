import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type {
  QualMatrixCellRule,
  QualMatrixColumn,
  QualMatrixRow,
  UserDirectoryRow,
} from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import { TrainingWorkflowNav } from '../../../components/training-workflow-nav.tsx'
import { routes } from '../../../routes.ts'
import { TargetCompetencyPicker } from '../public/target-competency-picker.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  mutedNoteStyle,
  pageShellStyle,
  panelCardStyle,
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

export interface TrainingPlanNewPageProps {
  csrf: string
  role: string
  staffDirectory: UserDirectoryRow[]
  matrixRows: QualMatrixRow[]
  matrixColumns: QualMatrixColumn[]
  matrixCellRules: QualMatrixCellRule[]
  error?: string
}

export function TrainingPlanNewPage(handle: Handle<TrainingPlanNewPageProps>) {
  return () => {
    let { csrf, role, staffDirectory, matrixRows, matrixColumns, matrixCellRules, error } = handle.props

    return (
      <Document title="Prepare Training Plan | MMS">
        <div mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a> /{' '}
            <a href={routes.training.index.href()}>Training &amp; Qualifications</a> /{' '}
            <span>New Training Plan</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <h1 mix={heroTitleStyle}>Prepare Surveyor Training Plan (Four-Eyes Workflow)</h1>
            <p mix={heroSubtitleStyle}>
              Click applicable competency cells in the tables below to build the target list on the right; the system
              automatically expands all RO Code Appendix 2 Theoretical (T) and Practical (P) modules, transitive
              prerequisites, and mandatory courses, then routes the plan for independent approval.
            </p>
          </header>

          <TrainingWorkflowNav active="plan-new" role={role} />

          {error ? <div mix={alertBannerStyle}>{error}</div> : null}

          <form method="post" action={routes.training.planCreate.href()} mix={panelCardStyle}>
            <input type="hidden" name="_csrf" value={csrf} />

            <div mix={sectionHeaderRowStyle}>
              <h2 mix={sectionTitleStyle}>Training Plan Preparation</h2>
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
                <h3 mix={stepTitleStyle}>Select Target Competencies &amp; Submit</h3>
              </div>
              <p mix={mutedNoteStyle}>
                Click any applicable cell in the left tables to add it to the right column (or use <strong>All</strong>{' '}
                on a row to toggle every applicable column in that row). Adjust individual target levels on the right and
                submit for four-eyes approval.
              </p>

              <TargetCompetencyPicker
                matrixRows={matrixRows}
                matrixColumns={matrixColumns}
                matrixCellRules={matrixCellRules}
                cancelHref={routes.training.index.href()}
              />
            </div>
          </form>
        </div>
      </Document>
    )
  }
}

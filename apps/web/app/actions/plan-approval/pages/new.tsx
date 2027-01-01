import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import { routes } from '../../../routes.ts'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  pageShellStyle,
  panelCardStyle,
  secondaryLinkButtonStyle,
} from '../../theme.ts'

export interface PlanApprovalNewProps {
  csrfToken: string
  pacUnits: Array<{ id: string; code: string; name: string }>
  officeUnits: Array<{ id: string; code: string; name: string }>
  organizations: Array<{ id: string; name: string }>
  errorMessage?: string | null
}

const formStyle = css({
  display: 'grid',
  gap: '1rem',
  maxWidth: '40rem',
})

const fieldStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
})

const inputStyle = css({
  minBlockSize: '38px',
  padding: '0.5rem 0.65rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '7px',
  fontSize: '0.94rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
})

const submitBtnStyle = css({
  minBlockSize: '40px',
  padding: '0.55rem 1.25rem',
  backgroundColor: 'var(--ink)',
  color: 'var(--panel)',
  border: '1px solid transparent',
  borderRadius: '7px',
  fontWeight: 600,
  cursor: 'pointer',
})

const actionRowStyle = css({
  display: 'flex',
  gap: '0.75rem',
  alignItems: 'center',
})

export function PlanApprovalNewPage(handle: Handle<PlanApprovalNewProps>) {
  return () => {
    let { csrfToken, pacUnits, officeUnits, organizations, errorMessage } = handle.props

    return (
      <Document title="New Plan Approval Project | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.planApproval.index.href()}>Plan Approval</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">New Project</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>New Plan Approval Project</h1>
              <p mix={heroSubtitleStyle}>
                Register a newbuilding, conversion, TOCA, or statutory standalone plan appraisal project.
              </p>
            </div>
          </header>

          {errorMessage ? (
            <p role="alert" mix={alertBannerStyle}>
              {errorMessage}
            </p>
          ) : null}

          <section mix={panelCardStyle}>
            <form method="post" action={routes.planApproval.create.href()} mix={formStyle}>
              <input type="hidden" name="_csrf" value={csrfToken} />

              <label mix={fieldStyle}>
                <span>Project Kind</span>
                <select name="project_kind" required mix={inputStyle}>
                  <option value="newbuilding">Newbuilding</option>
                  <option value="conversion_modification">Conversion / Modification</option>
                  <option value="transfer_of_class">Transfer of Class (TOCA)</option>
                  <option value="statutory_standalone">Statutory Standalone</option>
                  <option value="type_approval_project">Type Approval Project</option>
                </select>
              </label>

              <label mix={fieldStyle}>
                <span>Project Title</span>
                <input
                  type="text"
                  name="title"
                  required
                  placeholder="e.g. 64,000 DWT Ultramax Series (Hulls NB-101..104)"
                  mix={inputStyle}
                />
              </label>

              <label mix={fieldStyle}>
                <span>Handling Plan Approval Centre (PAC)</span>
                <select name="handling_unit_id" required mix={inputStyle}>
                  <option value="">Select PAC unit...</option>
                  {pacUnits.map((u) => (
                    <option key={u.id} value={u.id}>
                      {u.code} — {u.name}
                    </option>
                  ))}
                </select>
              </label>

              <label mix={fieldStyle}>
                <span>Controlling Office / Station</span>
                <select name="office_unit_id" required mix={inputStyle}>
                  <option value="">Select office unit...</option>
                  {officeUnits.map((u) => (
                    <option key={u.id} value={u.id}>
                      {u.code} — {u.name}
                    </option>
                  ))}
                </select>
              </label>

              <label mix={fieldStyle}>
                <span>Primary Applicant Organization</span>
                <select name="applicant_org_id" required mix={inputStyle}>
                  <option value="">Select applicant organization...</option>
                  {organizations.map((o) => (
                    <option key={o.id} value={o.id}>
                      {o.name}
                    </option>
                  ))}
                </select>
              </label>

              <label mix={fieldStyle}>
                <span>Notes / Reason (optional)</span>
                <textarea name="reason" rows={3} mix={inputStyle} />
              </label>

              <div mix={actionRowStyle}>
                <button type="submit" mix={submitBtnStyle}>
                  Create Plan Approval Project
                </button>
                <a href={routes.planApproval.index.href()} mix={secondaryLinkButtonStyle}>
                  Cancel
                </a>
              </div>
            </form>
          </section>
        </main>
      </Document>
    )
  }
}

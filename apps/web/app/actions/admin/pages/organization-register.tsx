import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { OrgUnitRow } from '@mms/pgrst-client'

import { AdminShell } from '../components/admin-shell.tsx'
import {
  alertBannerStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  hintTextStyle,
  inputFieldStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
  sectionTitleStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type OrganizationRegisterValues = {
  name?: string
  org_type?: string
  responsible_office_unit_id?: string
  reason?: string
}

export type OrganizationRegisterProps = {
  role?: string
  officeUnits: OrgUnitRow[]
  csrf: string
  error?: string
  values?: OrganizationRegisterValues
}

const layoutGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(0, 1fr)',
  gap: '1.25rem',
  alignItems: 'start',
  '@media (min-width: 56rem)': {
    gridTemplateColumns: 'minmax(0, 1fr) 20rem',
  },
})

const formCardHeaderStyle = css({
  display: 'flex',
  alignItems: 'baseline',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.5rem 1rem',
  paddingBlockEnd: '0.9rem',
  marginBlockEnd: '1.35rem',
  borderBlockEnd: '1px solid var(--line)',
})

const requiredLegendStyle = css({
  margin: 0,
  fontSize: '0.82rem',
  color: 'var(--muted)',
})

const requiredMarkStyle = css({
  color: 'var(--danger-ink)',
  fontWeight: 700,
})

const fieldStackStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
  marginBlockEnd: '1.35rem',
})

const fieldHeaderRowStyle = css({
  display: 'flex',
  alignItems: 'baseline',
  justifyContent: 'space-between',
  gap: '0.5rem',
})

const optionalTagStyle = css({
  fontSize: '0.78rem',
  fontWeight: 500,
  color: 'var(--muted)',
})

const hintAboveStyle = css({
  margin: '0 0 0.15rem',
  fontSize: '0.84rem',
  color: 'var(--muted)',
  lineHeight: 1.45,
})

const polishedInputStyle = css({
  minBlockSize: '48px',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line-strong)',
  borderRadius: '8px',
  padding: '0.6rem 0.85rem',
  transition: 'border-color 120ms ease, box-shadow 120ms ease, background-color 120ms ease',
  '&:hover:not(:focus):not(:user-invalid)': {
    borderColor: 'var(--accent)',
  },
  '&:focus-visible': {
    borderColor: 'var(--accent)',
    boxShadow: '0 0 0 3px var(--accent-soft)',
    outline: '2px solid transparent',
  },
  '&:user-invalid': {
    borderColor: 'var(--danger-line)',
    backgroundColor: 'var(--danger-bg)',
  },
  '&:user-invalid + [data-client-error]': {
    display: 'flex',
  },
})

const clientErrorStyle = css({
  display: 'none',
  alignItems: 'center',
  gap: '0.4rem',
  margin: '0.1rem 0 0',
  fontSize: '0.84rem',
  fontWeight: 500,
  color: 'var(--danger-ink)',
})

const errorGlyphStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '1.1rem',
  blockSize: '1.1rem',
  borderRadius: '999px',
  backgroundColor: 'var(--danger-line)',
  color: 'var(--danger-ink)',
  fontSize: '0.75rem',
  fontWeight: 700,
  flexShrink: 0,
})

const radioFieldsetStyle = css({
  border: 0,
  padding: 0,
  margin: '0 0 1.35rem',
  minInlineSize: 0,
})

const radioLegendStyle = css({
  padding: 0,
  marginBlockEnd: '0.45rem',
  fontSize: '0.88rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const radioGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.75rem',
})

const radioCardStyle = css({
  position: 'relative',
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.7rem',
  minBlockSize: '48px',
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  cursor: 'pointer',
  transition: 'border-color 120ms ease, background-color 120ms ease, box-shadow 120ms ease',
  '&:hover': {
    borderColor: 'var(--accent)',
    backgroundColor: 'var(--panel-subtle)',
  },
  '&:has(:checked)': {
    borderColor: 'var(--accent)',
    backgroundColor: 'var(--accent-soft)',
    boxShadow: 'inset 0 0 0 1px var(--accent)',
  },
  '&:has(:focus-visible)': {
    outline: '3px solid var(--accent)',
    outlineOffset: '2px',
  },
})

const radioInputStyle = css({
  inlineSize: '1.15rem',
  blockSize: '1.15rem',
  margin: '0.15rem 0 0',
  accentColor: 'var(--accent)',
  flexShrink: 0,
  cursor: 'pointer',
})

const radioContentStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.15rem',
  minWidth: 0,
})

const radioTitleStyle = css({
  fontSize: '0.92rem',
  fontWeight: 600,
  color: 'var(--ink)',
  lineHeight: 1.3,
})

const radioDescriptionStyle = css({
  fontSize: '0.82rem',
  color: 'var(--muted)',
  lineHeight: 1.4,
})

const actionsFooterStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.75rem',
  paddingBlockStart: '1.15rem',
  marginBlockStart: '1.5rem',
  borderBlockStart: '1px solid var(--line)',
})

const buttonsGroupStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.75rem',
  flexWrap: 'wrap',
})

const submitButtonStyle = css({
  minBlockSize: '44px',
  paddingInline: '1.25rem',
  fontFamily: 'inherit',
})

const cancelButtonStyle = css({
  minBlockSize: '44px',
})

const auditBadgeNoteStyle = css({
  margin: 0,
  fontSize: '0.82rem',
  color: 'var(--muted)',
})

const asideCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  borderRadius: '10px',
  padding: '1.25rem',
  '@media (min-width: 56rem)': {
    position: 'sticky',
    top: '1.25rem',
  },
})

const asideTitleStyle = css({
  margin: '0 0 0.75rem',
  fontSize: '0.95rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const stepsListStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
})

const stepItemStyle = css({
  display: 'grid',
  gridTemplateColumns: '1.6rem minmax(0, 1fr)',
  gap: '0.65rem',
  alignItems: 'start',
})

const stepNumberStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '1.6rem',
  blockSize: '1.6rem',
  borderRadius: '999px',
  backgroundColor: 'var(--accent-soft)',
  color: 'var(--accent)',
  fontSize: '0.78rem',
  fontWeight: 700,
})

const stepTitleStyle = css({
  display: 'block',
  fontSize: '0.86rem',
  fontWeight: 600,
  color: 'var(--ink)',
  lineHeight: 1.35,
})

const stepDescStyle = css({
  margin: '0.15rem 0 0',
  fontSize: '0.82rem',
  color: 'var(--muted)',
  lineHeight: 1.45,
})

const asideDividerStyle = css({
  border: 0,
  borderBlockStart: '1px solid var(--line)',
  margin: '1.1rem 0',
})

const asideNoteStyle = css({
  margin: 0,
  fontSize: '0.82rem',
  color: 'var(--muted)',
  lineHeight: 1.5,
})

export function OrganizationRegisterPage(handle: Handle<OrganizationRegisterProps>) {
  return () => {
    let { officeUnits, csrf, error, values } = handle.props
    let selectedType = values?.org_type === 'other' ? 'other' : 'company'
    let selectedOfficeId = values?.responsible_office_unit_id ?? ''

    return (
      <AdminShell
        title="Register Company | MMS"
        role={handle.props.role ?? 'int_coordinator'}
        activeKey="organizations"
        breadcrumbs={[
          { label: 'Companies', href: routes.admin.organizations.index.href() },
          { label: 'Register Company' },
        ]}
      >
        <header mix={heroHeaderStyle}>
          <div>
            <h1 mix={heroTitleStyle}>Register New Company</h1>
            <p mix={heroSubtitleStyle}>
              Add a client, registered owner, or DOC company to the party directory so vessels and external requests can reference it.
            </p>
          </div>
          <a href={routes.admin.organizations.index.href()} mix={secondaryLinkButtonStyle}>
            Back to Companies
          </a>
        </header>

        {error ? (
          <p role="alert" mix={alertBannerStyle}>
            {error}
          </p>
        ) : null}

        <div mix={layoutGridStyle}>
          <section mix={panelCardStyle}>
            <form
              method="post"
              action={routes.admin.organizations.create.href()}
              aria-labelledby="register-company-heading"
            >
              <input type="hidden" name="_csrf" value={csrf} />

              <div mix={formCardHeaderStyle}>
                <h2 id="register-company-heading" mix={sectionTitleStyle}>
                  Company Details
                </h2>
                <p mix={requiredLegendStyle}>
                  <span aria-hidden="true" mix={requiredMarkStyle}>*</span> Required field
                </p>
              </div>

              <div mix={fieldStackStyle}>
                <label htmlFor="org-name" mix={fieldLabelStyle}>
                  Company Name <span aria-hidden="true" mix={requiredMarkStyle}>*</span>
                </label>
                <span id="org-name-hint" mix={hintAboveStyle}>
                  Official legal or trading name (up to 200 characters).
                </span>
                <input
                  id="org-name"
                  type="text"
                  name="name"
                  required
                  maxLength={200}
                  autoComplete="organization"
                  enterKeyHint="next"
                  placeholder="e.g. Pacific Maritime Shipping Ltd"
                  defaultValue={values?.name ?? ''}
                  aria-describedby="org-name-hint org-name-error"
                  mix={[inputFieldStyle, polishedInputStyle]}
                />
                <span id="org-name-error" data-client-error="" mix={clientErrorStyle}>
                  <span role="img" aria-label="Error" mix={errorGlyphStyle}>!</span>
                  Please enter the company name.
                </span>
              </div>

              <fieldset mix={radioFieldsetStyle}>
                <legend mix={radioLegendStyle}>
                  Organization Type <span aria-hidden="true" mix={requiredMarkStyle}>*</span>
                </legend>
                <div mix={radioGridStyle}>
                  <label htmlFor="org-type-company" mix={radioCardStyle}>
                    <input
                      id="org-type-company"
                      type="radio"
                      name="org_type"
                      value="company"
                      checked={selectedType === 'company'}
                      required
                      mix={radioInputStyle}
                    />
                    <span mix={radioContentStyle}>
                      <span mix={radioTitleStyle}>Company</span>
                      <span mix={radioDescriptionStyle}>
                        Client, registered owner, or DOC company managing vessels.
                      </span>
                    </span>
                  </label>
                  <label htmlFor="org-type-other" mix={radioCardStyle}>
                    <input
                      id="org-type-other"
                      type="radio"
                      name="org_type"
                      value="other"
                      checked={selectedType === 'other'}
                      mix={radioInputStyle}
                    />
                    <span mix={radioContentStyle}>
                      <span mix={radioTitleStyle}>Other Organization</span>
                      <span mix={radioDescriptionStyle}>
                        Non-shipowning partner, vendor, or external stakeholder.
                      </span>
                    </span>
                  </label>
                </div>
              </fieldset>

              <div mix={fieldStackStyle}>
                <div mix={fieldHeaderRowStyle}>
                  <label htmlFor="org-responsible-office" mix={fieldLabelStyle}>
                    Responsible Office
                  </label>
                  <span mix={optionalTagStyle}>Station / Regional Office</span>
                </div>
                <span id="org-office-hint" mix={hintAboveStyle}>
                  Default station or regional office for DOC audits and fallback vessel routing. Unit-scoped staff must select an office in their scope.
                </span>
                <select
                  id="org-responsible-office"
                  name="responsible_office_unit_id"
                  aria-describedby="org-office-hint"
                  mix={[inputFieldStyle, polishedInputStyle]}
                >
                  <option value="" selected={selectedOfficeId === ''}>
                    — Unassigned (Global / Sysadmin only) —
                  </option>
                  {officeUnits.map((unit) => (
                    <option key={unit.id} value={unit.id} selected={selectedOfficeId === unit.id}>
                      {unit.code} &mdash; {unit.name} ({unit.unit_type})
                    </option>
                  ))}
                </select>
              </div>

              <div mix={fieldStackStyle}>
                <div mix={fieldHeaderRowStyle}>
                  <label htmlFor="org-reason" mix={fieldLabelStyle}>
                    Registration Notes
                  </label>
                  <span mix={optionalTagStyle}>Optional</span>
                </div>
                <input
                  id="org-reason"
                  type="text"
                  name="reason"
                  maxLength={200}
                  autoComplete="off"
                  enterKeyHint="done"
                  placeholder="e.g. Onboarding new DOC client company"
                  defaultValue={values?.reason ?? ''}
                  aria-describedby="org-reason-hint"
                  mix={[inputFieldStyle, polishedInputStyle]}
                />
                <span id="org-reason-hint" mix={hintTextStyle}>
                  Recorded in the audit trail; defaults to &ldquo;Registered company&rdquo; if left blank.
                </span>
              </div>

              <div mix={actionsFooterStyle}>
                <div mix={buttonsGroupStyle}>
                  <button type="submit" mix={[primaryLinkButtonStyle, submitButtonStyle]}>
                    Register Company
                  </button>
                  <a href={routes.admin.organizations.index.href()} mix={[secondaryLinkButtonStyle, cancelButtonStyle]}>
                    Cancel
                  </a>
                </div>
                <p mix={auditBadgeNoteStyle}>
                  Changes are logged to the audit trail.
                </p>
              </div>
            </form>
          </section>

          <aside aria-labelledby="registration-guide-heading" mix={asideCardStyle}>
            <h2 id="registration-guide-heading" mix={asideTitleStyle}>
              After Registration
            </h2>
            <ol mix={stepsListStyle}>
              <li mix={stepItemStyle}>
                <span aria-hidden="true" mix={stepNumberStyle}>1</span>
                <div>
                  <span mix={stepTitleStyle}>Complete profile &amp; addresses</span>
                  <p mix={stepDescStyle}>
                    Open the company detail page to add IMO company number, contacts, and billing or postal addresses.
                  </p>
                </div>
              </li>
              <li mix={stepItemStyle}>
                <span aria-hidden="true" mix={stepNumberStyle}>2</span>
                <div>
                  <span mix={stepTitleStyle}>Invite external users</span>
                  <p mix={stepDescStyle}>
                    Add company staff and designate an <code>org_admin</code> so they can manage portal access.
                  </p>
                </div>
              </li>
              <li mix={stepItemStyle}>
                <span aria-hidden="true" mix={stepNumberStyle}>3</span>
                <div>
                  <span mix={stepTitleStyle}>Link vessels &amp; requests</span>
                  <p mix={stepDescStyle}>
                    DOC audits and unmatched port requests automatically route to the assigned responsible office.
                  </p>
                </div>
              </li>
            </ol>
            <hr mix={asideDividerStyle} />
            <p mix={asideNoteStyle}>
              Duplicate active company names are rejected automatically to keep the party directory clean.
            </p>
          </aside>
        </div>
      </AdminShell>
    )
  }
}

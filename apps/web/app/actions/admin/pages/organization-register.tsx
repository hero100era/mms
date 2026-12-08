import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import type { OrgUnitRow } from '@mms/pgrst-client'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  hintTextStyle,
  inputFieldStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'

export type OrganizationRegisterValues = {
  name?: string
  org_type?: string
  responsible_office_unit_id?: string
  reason?: string
}

export type OrganizationRegisterProps = {
  officeUnits: OrgUnitRow[]
  csrf: string
  error?: string
  values?: OrganizationRegisterValues
}

const formStyle = css({
  maxWidth: '42rem',
})

const hintAboveStyle = css({
  margin: 0,
  fontSize: '0.84rem',
  color: 'var(--muted)',
})

const validatedInputStyle = css({
  minBlockSize: '48px',
  '&:user-invalid': {
    borderColor: 'var(--danger-line)',
    backgroundColor: 'var(--danger-bg)',
  },
  '&:user-invalid + [data-client-error]': {
    display: 'block',
  },
})

const clientErrorStyle = css({
  display: 'none',
  margin: 0,
  fontSize: '0.84rem',
  fontWeight: 500,
  color: 'var(--danger-ink)',
})

const radioFieldsetStyle = css({
  border: '1px solid var(--line)',
  borderRadius: '8px',
  padding: '0.85rem 1rem',
  margin: '0 0 1rem',
  backgroundColor: 'var(--panel-subtle)',
})

const radioLegendStyle = css({
  paddingInline: '0.35rem',
  fontSize: '0.88rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const radioGroupStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.75rem 1.5rem',
  marginTop: '0.35rem',
})

const radioOptionStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.5rem',
  minBlockSize: '44px',
  cursor: 'pointer',
})

const radioInputStyle = css({
  inlineSize: '1.1rem',
  blockSize: '1.1rem',
  margin: 0,
  accentColor: 'var(--accent)',
})

const radioLabelStyle = css({
  fontSize: '0.92rem',
  fontWeight: 500,
  color: 'var(--ink)',
  cursor: 'pointer',
})

const buttonsRowStyle = css({
  display: 'flex',
  gap: '0.85rem',
  flexWrap: 'wrap',
  marginTop: '1.25rem',
})

const submitButtonStyle = css({
  minBlockSize: '44px',
})

export function OrganizationRegisterPage(handle: Handle<OrganizationRegisterProps>) {
  return () => {
    let { officeUnits, csrf, error, values } = handle.props
    let selectedType = values?.org_type === 'other' ? 'other' : 'company'
    let selectedOfficeId = values?.responsible_office_unit_id ?? ''

    return (
      <Document title="Register Company | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.admin.organizations.index.href()}>Companies &amp; Responsible Offices</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Register Company</span>
          </nav>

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

          <section mix={panelCardStyle}>
            <form
              method="post"
              action={routes.admin.organizations.create.href()}
              aria-labelledby="register-company-heading"
              mix={formStyle}
            >
              <input type="hidden" name="_csrf" value={csrf} />
              <h2 id="register-company-heading" mix={fieldLabelStyle}>
                Company Details
              </h2>

              <div mix={fieldGroupStyle}>
                <label htmlFor="org-name" mix={fieldLabelStyle}>
                  Company Name <span aria-hidden="true">*</span>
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
                  placeholder="e.g. Pacific Maritime Shipping Ltd"
                  defaultValue={values?.name ?? ''}
                  aria-describedby="org-name-hint"
                  mix={[inputFieldStyle, validatedInputStyle]}
                />
                <span data-client-error="" mix={clientErrorStyle}>
                  <span role="img" aria-label="Error">!</span> Please enter the company name.
                </span>
              </div>

              <fieldset mix={radioFieldsetStyle}>
                <legend mix={radioLegendStyle}>
                  Organization Type <span aria-hidden="true">*</span>
                </legend>
                <div mix={radioGroupStyle}>
                  <div mix={radioOptionStyle}>
                    <input
                      id="org-type-company"
                      type="radio"
                      name="org_type"
                      value="company"
                      checked={selectedType === 'company'}
                      required
                      mix={radioInputStyle}
                    />
                    <label htmlFor="org-type-company" mix={radioLabelStyle}>
                      Company (Client / DOC Company)
                    </label>
                  </div>
                  <div mix={radioOptionStyle}>
                    <input
                      id="org-type-other"
                      type="radio"
                      name="org_type"
                      value="other"
                      checked={selectedType === 'other'}
                      mix={radioInputStyle}
                    />
                    <label htmlFor="org-type-other" mix={radioLabelStyle}>
                      Other Organization
                    </label>
                  </div>
                </div>
              </fieldset>

              <div mix={fieldGroupStyle}>
                <label htmlFor="org-responsible-office" mix={fieldLabelStyle}>
                  Responsible Office (Station / Regional Office)
                </label>
                <span id="org-office-hint" mix={hintAboveStyle}>
                  Default station or regional office for DOC audits and fallback vessel routing. Unit-scoped staff must select an office in their scope.
                </span>
                <select
                  id="org-responsible-office"
                  name="responsible_office_unit_id"
                  aria-describedby="org-office-hint"
                  mix={[inputFieldStyle, validatedInputStyle]}
                >
                  <option value="" selected={selectedOfficeId === ''}>
                    -- Unassigned (Global / Sysadmin only) --
                  </option>
                  {officeUnits.map((unit) => (
                    <option key={unit.id} value={unit.id} selected={selectedOfficeId === unit.id}>
                      {unit.code} &mdash; {unit.name} ({unit.unit_type})
                    </option>
                  ))}
                </select>
              </div>

              <div mix={fieldGroupStyle}>
                <label htmlFor="org-reason" mix={fieldLabelStyle}>
                  Registration Notes (Optional)
                </label>
                <input
                  id="org-reason"
                  type="text"
                  name="reason"
                  maxLength={200}
                  autoComplete="off"
                  placeholder="e.g. Onboarding new DOC client company"
                  defaultValue={values?.reason ?? ''}
                  aria-describedby="org-reason-hint"
                  mix={[inputFieldStyle, validatedInputStyle]}
                />
                <span id="org-reason-hint" mix={hintTextStyle}>
                  Recorded in the audit trail; defaults to &ldquo;Registered company&rdquo; if left blank.
                </span>
              </div>

              <div mix={buttonsRowStyle}>
                <button type="submit" mix={[primaryLinkButtonStyle, submitButtonStyle]}>
                  Register Company
                </button>
                <a href={routes.admin.organizations.index.href()} mix={secondaryLinkButtonStyle}>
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

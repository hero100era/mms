import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  breadcrumbNavStyle,
  heroHeaderStyle,
  heroSubtitleStyle,
  heroTitleStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  secondaryLinkButtonStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { ShipSurveySelector } from '../public/ship-survey-selector.tsx'
import type { NewSurveyProps } from '../types.ts'

const warningBannerStyle = css({
  padding: '1rem',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  border: '1px solid var(--warn-line)',
  borderRadius: '8px',
})
const formContainerStyle = css({ marginTop: '0.5rem' })
const formGroupStyle = css({ marginBottom: '1.25rem' })
const fieldLabelStyle = css({ display: 'block', fontWeight: 600, marginBottom: '0.35rem', color: 'var(--ink)' })
const inputChrome = {
  width: '100%',
  padding: '0.5rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
}
const selectFieldStyle = css({ ...inputChrome, fontSize: '0.95rem' })
const hintTextStyle = css({ color: 'var(--muted)', display: 'block', marginTop: '0.25rem', fontSize: '0.84rem' })
const portGridStyle = css({ display: 'grid', gridTemplateColumns: '2fr 1fr 1fr', gap: '0.75rem', marginBottom: '1.25rem' })
const textInputStyle = css(inputChrome)
const datesGridStyle = css({ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '0.75rem', marginBottom: '1.25rem' })
const agentSectionStyle = css({
  marginBottom: '1.5rem',
  padding: '1rem',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  borderRadius: '8px',
})
const agentHeadingStyle = css({ margin: '0 0 0.65rem' })
const agentGridStyle = css({ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(12rem, 1fr))', gap: '0.65rem' })
const agentLabelStyle = css({ display: 'block', fontSize: '0.85rem', color: 'var(--muted)', marginBottom: '0.25rem' })
const agentInputStyle = css(inputChrome)
const buttonsContainerStyle = css({ display: 'flex', gap: '0.85rem', flexWrap: 'wrap' })
const draftButtonStyle = secondaryLinkButtonStyle
const submitButtonStyle = primaryLinkButtonStyle

export function NewSurveyRequestPage(handle: Handle<NewSurveyProps>) {
  return () => {
    let {
      csrf,
      ships,
      stations,
      orgs,
      periodicalByShip,
      nonPeriodicalSurveys,
      error,
      values,
    } = handle.props

    return (
      <Document title="Create Survey Request">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.requests.index.href()}>Survey Requests</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">New Request</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Create Survey Request</h1>
              <p mix={heroSubtitleStyle}>
                Submit notice of upcoming port call for classification attendance.
              </p>
            </div>
          </header>

          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section mix={panelCardStyle}>

          {ships.length === 0 ? (
            <div mix={warningBannerStyle}>
              <strong>No eligible vessels found:</strong> You must have an active affiliation with at least one classed vessel to submit a request.
            </div>
          ) : (
            <form method="post" action={routes.requests.create.href()} mix={formContainerStyle}>
              <input type="hidden" name="_csrf" value={csrf} />

              {/* Vessel selection & dynamic Requested Survey Types */}
              <ShipSurveySelector
                ships={ships}
                initialShipId={values?.ship_id}
                initialSurveyTypes={values?.survey_types}
                periodicalByShip={periodicalByShip}
                nonPeriodicalSurveys={nonPeriodicalSurveys}
              />

              {/* Organization (if multiple) */}
              {orgs.length > 1 ? (
                <div mix={formGroupStyle}>
                  <label mix={fieldLabelStyle}>
                    Requesting Organization *
                  </label>
                  <select name="org_id" required mix={selectFieldStyle}>
                    {orgs.map((o) => (
                      <option key={o.id} value={o.id} selected={values?.org_id === o.id}>{o.name}</option>
                    ))}
                  </select>
                </div>
              ) : orgs.length === 1 ? (
                <input type="hidden" name="org_id" value={values?.org_id ?? orgs[0].id} />
              ) : null}

              {/* Attending Station */}
              <div mix={formGroupStyle}>
                <label mix={fieldLabelStyle}>
                  Attending Station *
                </label>
                <select name="office_unit_id" required mix={selectFieldStyle}>
                  <option value="">-- Select Attending Station --</option>
                  {stations.map((st) => (
                    <option key={st.id} value={st.id} selected={values?.office_unit_id === st.id}>
                      {st.name} ({st.code})
                    </option>
                  ))}
                </select>
                <small mix={hintTextStyle}>
                  Select the society office responsible for survey attendance at the port of call.
                </small>
              </div>

              {/* Port details */}
              <div mix={portGridStyle}>
                <div>
                  <label mix={fieldLabelStyle}>
                    Port Name *
                  </label>
                  <input
                    type="text"
                    name="port_name"
                    placeholder="e.g. Port of Shanghai"
                    defaultValue={values?.port_name ?? ''}
                    required
                    mix={textInputStyle}
                  />
                </div>
                <div>
                  <label mix={fieldLabelStyle}>
                    Country Code *
                  </label>
                  <input
                    type="text"
                    name="port_country"
                    defaultValue={values?.port_country ?? 'CN'}
                    maxLength={2}
                    required
                    mix={textInputStyle}
                  />
                </div>
                <div>
                  <label mix={fieldLabelStyle}>
                    UN/LOCODE
                  </label>
                  <input
                    type="text"
                    name="port_code"
                    placeholder="e.g. CNSHA"
                    defaultValue={values?.port_code ?? ''}
                    maxLength={5}
                    mix={textInputStyle}
                  />
                </div>
              </div>

              {/* Port schedule */}
              <div mix={datesGridStyle}>
                <div>
                  <label mix={fieldLabelStyle}>
                    Estimated Arrival (ETA) *
                  </label>
                  <input
                    type="datetime-local"
                    name="estimated_arrival"
                    defaultValue={values?.estimated_arrival ?? ''}
                    required
                    mix={textInputStyle}
                  />
                </div>
                <div>
                  <label mix={fieldLabelStyle}>
                    Estimated Departure (ETD) *
                  </label>
                  <input
                    type="datetime-local"
                    name="estimated_departure"
                    defaultValue={values?.estimated_departure ?? ''}
                    required
                    mix={textInputStyle}
                  />
                </div>
              </div>

              {/* Scope description */}
              <div mix={formGroupStyle}>
                <label mix={fieldLabelStyle}>
                  Scope Description / Special Instructions
                </label>
                <textarea
                  name="scope_description"
                  rows={3}
                  placeholder="Detail any specific items, holds, machinery, or class conditions to be addressed..."
                  defaultValue={values?.scope_description ?? ''}
                  mix={textInputStyle}
                />
              </div>

              {/* Agent contact */}
              <div mix={agentSectionStyle}>
                <h4 mix={agentHeadingStyle}>Local Port Agent Information</h4>
                <div mix={agentGridStyle}>
                  <div>
                    <label mix={agentLabelStyle}>Agent Name</label>
                    <input
                      type="text"
                      name="agent_name"
                      placeholder="Contact person"
                      defaultValue={values?.agent_name ?? ''}
                      mix={agentInputStyle}
                    />
                  </div>
                  <div>
                    <label mix={agentLabelStyle}>Agent Email</label>
                    <input
                      type="email"
                      name="agent_email"
                      placeholder="agent@agency.com"
                      defaultValue={values?.agent_email ?? ''}
                      mix={agentInputStyle}
                    />
                  </div>
                  <div>
                    <label mix={agentLabelStyle}>Agent Phone</label>
                    <input
                      type="tel"
                      name="agent_phone"
                      placeholder="+86 21 ..."
                      defaultValue={values?.agent_phone ?? ''}
                      mix={agentInputStyle}
                    />
                  </div>
                </div>
              </div>

              {/* Submission buttons */}
              <div mix={buttonsContainerStyle}>
                <button
                  type="submit"
                  name="submit_action"
                  value="draft"
                  mix={draftButtonStyle}
                >
                  Save as Draft
                </button>
                <button
                  type="submit"
                  name="submit_action"
                  value="submit"
                  mix={submitButtonStyle}
                >
                  Save & Submit for Triage
                </button>
              </div>
            </form>
          )}
          </section>
        </main>
      </Document>
    )
  }
}

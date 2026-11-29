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
const surveyTypesContainerStyle = css({
  marginBottom: '1.25rem',
  padding: '1rem',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  borderRadius: '8px',
})
const surveyTypesLabelStyle = css({ display: 'block', fontWeight: 600, marginBottom: '0.5rem' })
const surveyTypesGridStyle = css({ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))', gap: '0.5rem' })
const checkboxLabelStyle = css({ display: 'flex', alignItems: 'center', gap: '0.45rem' })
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
    let { csrf, ships, stations, orgs, error, values } = handle.props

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

              {/* Vessel selection */}
              <div mix={formGroupStyle}>
                <label mix={fieldLabelStyle}>
                  Vessel *
                </label>
                <select name="ship_id" required mix={selectFieldStyle}>
                  <option value="">-- Select Vessel --</option>
                  {ships.map((s) => (
                    <option key={s.id} value={s.id} selected={values?.ship_id === s.id}>
                      {s.name} (IMO {s.imo_number}) &mdash; {s.type_iacs_name ?? s.type_iacs}
                    </option>
                  ))}
                </select>
              </div>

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

              {/* Survey types checkboxes */}
              <div mix={surveyTypesContainerStyle}>
                <label mix={surveyTypesLabelStyle}>
                  Requested Survey Types *
                </label>
                <div mix={surveyTypesGridStyle}>
                  <label mix={checkboxLabelStyle}>
                    <input
                      type="checkbox"
                      name="survey_types"
                      value="annual_hull"
                      defaultChecked={values?.survey_types ? values.survey_types.includes('annual_hull') : true}
                    />
                    Annual Hull Survey
                  </label>
                  <label mix={checkboxLabelStyle}>
                    <input
                      type="checkbox"
                      name="survey_types"
                      value="annual_machinery"
                      defaultChecked={values?.survey_types ? values.survey_types.includes('annual_machinery') : true}
                    />
                    Annual Machinery Survey
                  </label>
                  <label mix={checkboxLabelStyle}>
                    <input
                      type="checkbox"
                      name="survey_types"
                      value="docking"
                      defaultChecked={values?.survey_types ? values.survey_types.includes('docking') : false}
                    />
                    Docking Survey / Drydock
                  </label>
                  <label mix={checkboxLabelStyle}>
                    <input
                      type="checkbox"
                      name="survey_types"
                      value="intermediate"
                      defaultChecked={values?.survey_types ? values.survey_types.includes('intermediate') : false}
                    />
                    Intermediate Class Survey
                  </label>
                  <label mix={checkboxLabelStyle}>
                    <input
                      type="checkbox"
                      name="survey_types"
                      value="special_survey"
                      defaultChecked={values?.survey_types ? values.survey_types.includes('special_survey') : false}
                    />
                    Special Class Renewal
                  </label>
                  <label mix={checkboxLabelStyle}>
                    <input
                      type="checkbox"
                      name="survey_types"
                      value="ism_renewal"
                      defaultChecked={values?.survey_types ? values.survey_types.includes('ism_renewal') : false}
                    />
                    ISM Code Verification / Renewal
                  </label>
                  <label mix={checkboxLabelStyle}>
                    <input
                      type="checkbox"
                      name="survey_types"
                      value="damage_survey"
                      defaultChecked={values?.survey_types ? values.survey_types.includes('damage_survey') : false}
                    />
                    Damage / Occasional Inspection
                  </label>
                  {(values?.survey_types ?? [])
                    .filter(
                      (code) =>
                        ![
                          'annual_hull',
                          'annual_machinery',
                          'docking',
                          'intermediate',
                          'special_survey',
                          'ism_renewal',
                          'damage_survey',
                        ].includes(code),
                    )
                    .map((code) => (
                      <label key={code} mix={checkboxLabelStyle}>
                        <input
                          type="checkbox"
                          name="survey_types"
                          value={code}
                          defaultChecked={true}
                        />
                        {code}
                      </label>
                    ))}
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

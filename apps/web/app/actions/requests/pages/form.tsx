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
const portGridStyle = css({ display: 'grid', gridTemplateColumns: '2fr 1fr 1fr', gap: '0.75rem' })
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
      mode = 'create',
      requestId,
      requestNo,
      requestStatus,
      rowVersion,
      ships,
      orgs,
      orgContacts = [],
      periodicalByShip,
      nonPeriodicalSurveys,
      docSurveys,
      error,
      values,
    } = handle.props

    let isEdit = mode === 'edit' && Boolean(requestId)
    let isSubmittedLogisticsOnly = isEdit && requestStatus === 'submitted'
    let formAction = isEdit
      ? routes.requests.update.href({ id: requestId! })
      : routes.requests.create.href()
    let pageTitle = isEdit ? `Edit Survey Request ${requestNo ?? ''}`.trim() : 'Create Survey Request'

    return (
      <Document title={pageTitle}>
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.requests.index.href()}>Survey Requests</a>
            <span aria-hidden="true">/</span>
            {isEdit ? (
              <>
                <a href={routes.requests.detail.href({ id: requestId! })}>{requestNo ?? 'Request'}</a>
                <span aria-hidden="true">/</span>
                <span aria-current="page">Edit</span>
              </>
            ) : (
              <span aria-current="page">New Request</span>
            )}
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>{pageTitle}</h1>
              <p mix={heroSubtitleStyle}>
                {isSubmittedLogisticsOnly
                  ? 'Request is submitted for triage: only ETA/ETD, local agent, and notification emails may be updated in-place. Recall to draft for scope or port changes.'
                  : isEdit
                    ? 'Amend port call details, survey scope, or contacts before submitting for station triage.'
                    : 'Submit notice of upcoming port call for classification attendance.'}
              </p>
            </div>
          </header>

          {error ? <p role="alert" mix={alertBannerStyle}>{error}</p> : null}

          <section mix={panelCardStyle}>

          {ships.length === 0 && orgs.length === 0 ? (
            <div mix={warningBannerStyle}>
              <strong>No eligible vessels or organizations found:</strong> You must have an active affiliation with at least one classed vessel or company to submit a request.
            </div>
          ) : (
            <form method="post" action={formAction} mix={formContainerStyle}>
              <input type="hidden" name="_csrf" value={csrf} />
              {isEdit && rowVersion !== undefined ? (
                <input type="hidden" name="row_version" value={String(rowVersion)} />
              ) : null}
              {orgContacts.length > 0 ? (
                <div mix={agentSectionStyle}>
                  <h4 mix={agentHeadingStyle}>Company Directory Contacts (ADR-0036)</h4>
                  <small mix={hintTextStyle}>
                    {orgContacts
                      .map((c) => `${c.displayName} (${c.designation}${c.email ? `: ${c.email}` : ''}${c.phone ? `, ${c.phone}` : ''})`)
                      .join(' · ')}
                  </small>
                </div>
              ) : null}

              {/* Vessel / DOC request selection & dynamic Requested Survey Types */}
              <ShipSurveySelector
                ships={ships}
                initialRequestKind={values?.request_kind}
                initialShipId={values?.ship_id}
                initialSurveyTypes={values?.survey_types}
                periodicalByShip={periodicalByShip}
                nonPeriodicalSurveys={nonPeriodicalSurveys}
                docSurveys={docSurveys}
              />

              {/* Organization (if multiple) */}
              {orgs.length > 1 ? (
                <div mix={formGroupStyle}>
                  <label htmlFor="request-org" mix={fieldLabelStyle}>Requesting Organization *</label>
                  <select id="request-org" name="org_id" required mix={selectFieldStyle}>
                    {orgs.map((o) => (
                      <option key={o.id} value={o.id} selected={values?.org_id === o.id}>{o.name}</option>
                    ))}
                  </select>
                </div>
              ) : orgs.length === 1 ? (
                <input type="hidden" name="org_id" value={values?.org_id ?? orgs[0].id} />
              ) : null}

              {/* Port details */}
              <div mix={formGroupStyle}>
                <div mix={portGridStyle}>
                <div>
                  <label htmlFor="request-port-name" mix={fieldLabelStyle}>Port Name (or Audit Location)</label>
                  <input
                    type="text"
                    id="request-port-name" name="port_name"
                    placeholder="e.g. Port of Shanghai"
                    defaultValue={values?.port_name ?? ''}
                    mix={textInputStyle}
                  />
                </div>
                <div>
                  <label htmlFor="request-port-country" mix={fieldLabelStyle}>Country Code *</label>
                  <input
                    type="text"
                    id="request-port-country" name="port_country"
                    defaultValue={values?.port_country ?? 'CN'}
                    maxLength={2}
                    required
                    mix={textInputStyle}
                  />
                </div>
                <div>
                  <label htmlFor="request-port-code" mix={fieldLabelStyle}>UN/LOCODE</label>
                  <input
                    type="text"
                    id="request-port-code" name="port_code"
                    placeholder="e.g. CNSHA"
                    defaultValue={values?.port_code ?? ''}
                    maxLength={5}
                    mix={textInputStyle}
                  />
                </div>
                </div>
                <small mix={hintTextStyle}>
                  Attending station is automatically assigned by port; if the port cannot be matched, the request routes to the vessel&apos;s (or DOC company&apos;s) responsible office. Company DOC audits route directly to the company&apos;s responsible office.
                </small>
              </div>

              {/* Port schedule */}
              <div mix={datesGridStyle}>
                <div>
                  <label htmlFor="request-eta" mix={fieldLabelStyle}>Estimated Arrival (ETA, UTC) *</label>
                  <input
                    type="datetime-local"
                    id="request-eta" name="estimated_arrival"
                    defaultValue={values?.estimated_arrival ?? ''}
                    required
                    mix={textInputStyle}
                  />
                </div>
                <div>
                  <label htmlFor="request-etd" mix={fieldLabelStyle}>Estimated Departure (ETD, UTC) *</label>
                  <input
                    type="datetime-local"
                    id="request-etd" name="estimated_departure"
                    defaultValue={values?.estimated_departure ?? ''}
                    required
                    mix={textInputStyle}
                  />
                </div>
              </div>

              {/* Scope description */}
              <div mix={formGroupStyle}>
                <label htmlFor="request-scope" mix={fieldLabelStyle}>Scope Description / Special Instructions</label>
                <textarea
                  id="request-scope" name="scope_description"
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
                    <label htmlFor="request-agent-name" mix={agentLabelStyle}>Agent Name</label>
                    <input
                      type="text"
                      id="request-agent-name" name="agent_name"
                      placeholder="Contact person"
                      defaultValue={values?.agent_name ?? ''}
                      mix={agentInputStyle}
                    />
                  </div>
                  <div>
                    <label htmlFor="request-agent-email" mix={agentLabelStyle}>Agent Email</label>
                    <input
                      type="email"
                      id="request-agent-email" name="agent_email"
                      placeholder="agent@agency.com"
                      defaultValue={values?.agent_email ?? ''}
                      mix={agentInputStyle}
                    />
                  </div>
                  <div>
                    <label htmlFor="request-agent-phone" mix={agentLabelStyle}>Agent Phone</label>
                    <input
                      type="tel"
                      id="request-agent-phone" name="agent_phone"
                      placeholder="+86 21 ..."
                      defaultValue={values?.agent_phone ?? ''}
                      mix={agentInputStyle}
                    />
                  </div>
                </div>
              </div>

              {/* Optional TOCA / Change-of-Flag admission inputs (auto-scoped when OCC-TOCA or OCC-COF is selected) */}
              {!isEdit ? (
                <div mix={formGroupStyle}>
                  <details>
                    <summary mix={fieldLabelStyle}>
                      Class Admission / TOCA / Change-of-Flag Details (optional — auto-applied for OCC-TOCA / OCC-COF)
                    </summary>
                    <div mix={agentGridStyle}>
                      <div>
                        <label htmlFor="request-toca-prev-soc" mix={agentLabelStyle}>Losing Society Code</label>
                        <input
                          type="text"
                          id="request-toca-prev-soc"
                          name="toca_previous_society"
                          maxLength={20}
                          placeholder="e.g. DNV, LR, ABS, RINA"
                          mix={agentInputStyle}
                        />
                      </div>
                      <div>
                        <label htmlFor="request-toca-prev-status" mix={agentLabelStyle}>Previous Class Status</label>
                        <select id="request-toca-prev-status" name="toca_previous_class_status" defaultValue="active" mix={agentInputStyle}>
                          <option value="active">Active</option>
                          <option value="suspended">Suspended</option>
                          <option value="withdrawn">Withdrawn (PR1C / PR1D)</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor="request-toca-proposed-flag" mix={agentLabelStyle}>Proposed Flag (PR28 — required for OCC-COF)</label>
                        <input
                          type="text"
                          id="request-toca-proposed-flag"
                          name="toca_proposed_flag_code"
                          maxLength={3}
                          placeholder="e.g. PA, LR, IT"
                          mix={agentInputStyle}
                        />
                      </div>
                      <div>
                        <label htmlFor="request-toca-status-source" mix={agentLabelStyle}>Survey Status Source</label>
                        <select id="request-toca-status-source" name="toca_status_source" defaultValue="losing_society" mix={agentInputStyle}>
                          <option value="losing_society">Losing Society (Form L)</option>
                          <option value="owner">Owner Supplied (Interim only)</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor="request-toca-ls-due-date" mix={agentLabelStyle}>LS Due Date</label>
                        <input
                          type="date"
                          id="request-toca-ls-due-date"
                          name="toca_ls_due_date"
                          mix={agentInputStyle}
                        />
                      </div>
                      <div>
                        <label htmlFor="request-toca-overdue-cocs" mix={agentLabelStyle}>Overdue CoC(s)</label>
                        <select id="request-toca-overdue-cocs" name="toca_has_overdue_cocs" defaultValue="false" mix={agentInputStyle}>
                          <option value="false">None</option>
                          <option value="true">Yes (Age-15 Gate Applies)</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor="request-toca-altered" mix={agentLabelStyle}>Altered Since Withdrawal</label>
                        <select id="request-toca-altered" name="toca_altered_since_withdrawal" defaultValue="false" mix={agentInputStyle}>
                          <option value="false">No</option>
                          <option value="true">Yes (PAC Plan Appraisal)</option>
                        </select>
                      </div>
                    </div>
                  </details>
                </div>
              ) : null}

              {/* Additional notification emails */}
              <div mix={formGroupStyle}>
                <label htmlFor="request-additional-emails" mix={fieldLabelStyle}>
                  Additional Notification Emails
                </label>
                <input
                  type="text"
                  id="request-additional-emails"
                  name="additional_emails"
                  inputMode="email"
                  autoCapitalize="none"
                  spellCheck={false}
                  aria-describedby="request-additional-emails-help"
                  placeholder="e.g. ops@company.com; superintendent@fleet.com"
                  defaultValue={values?.additional_emails ?? ''}
                  mix={textInputStyle}
                />
                <small id="request-additional-emails-help" mix={hintTextStyle}>
                  Optional. Separate multiple email addresses with &quot;;&quot; or &quot;,&quot;. Each address will receive an email with the requested survey scope attached when the request is submitted.
                </small>
              </div>

              {/* Submission buttons */}
              {isEdit ? (
                <div mix={formGroupStyle}>
                  <label htmlFor="request-edit-reason" mix={fieldLabelStyle}>
                    Amendment Reason {requestStatus === 'clarification_requested' || requestStatus === 'submitted' ? '*' : '(optional)'}
                  </label>
                  <input
                    id="request-edit-reason"
                    name="reason"
                    type="text"
                    required={requestStatus === 'clarification_requested' || requestStatus === 'submitted'}
                    defaultValue={values?.reason ?? ''}
                    placeholder="e.g., Updated ETA and local agent contact"
                    mix={textInputStyle}
                  />
                </div>
              ) : null}
              <div mix={buttonsContainerStyle}>
                <button
                  type="submit"
                  name="submit_action"
                  value="draft"
                  mix={draftButtonStyle}
                >
                  {isEdit ? 'Save Changes' : 'Save as Draft'}
                </button>
                {!isSubmittedLogisticsOnly ? (
                  <button
                    type="submit"
                    name="submit_action"
                    value="submit"
                    mix={submitButtonStyle}
                  >
                    {isEdit && requestStatus === 'clarification_requested'
                      ? 'Save & Resubmit for Triage'
                      : 'Save & Submit for Triage'}
                  </button>
                ) : null}
              </div>
            </form>
          )}
          </section>
        </main>
      </Document>
    )
  }
}

export const SurveyRequestForm = NewSurveyRequestPage

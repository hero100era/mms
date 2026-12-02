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
import { PARTY_ROLE_LABELS } from '../presenters.ts'
import { ShipPartySelector } from '../public/ship-party-selector.tsx'
import type { ShipRegisterProps } from '../types.ts'

const formContainerStyle = css({ marginTop: '0.5rem' })
const sectionHeadingStyle = css({
  margin: '1.5rem 0 0.75rem',
  paddingBottom: '0.4rem',
  borderBottom: '1px solid var(--line)',
  fontSize: '1.05rem',
  color: 'var(--ink)',
})
const firstSectionHeadingStyle = css({
  margin: '0 0 0.75rem',
  paddingBottom: '0.4rem',
  borderBottom: '1px solid var(--line)',
  fontSize: '1.05rem',
  color: 'var(--ink)',
})
const grid2Style = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(15rem, 1fr))',
  gap: '1rem',
  marginBottom: '1rem',
})
const fieldLabelStyle = css({
  display: 'block',
  fontWeight: 600,
  marginBottom: '0.35rem',
  fontSize: '0.9rem',
  color: 'var(--ink)',
})
const inputChrome = {
  width: '100%',
  padding: '0.5rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.95rem',
}
const inputFieldStyle = css(inputChrome)
const hintTextStyle = css({
  color: 'var(--muted)',
  display: 'block',
  marginTop: '0.25rem',
  fontSize: '0.84rem',
})
const buttonsRowStyle = css({
  display: 'flex',
  gap: '0.85rem',
  flexWrap: 'wrap',
  marginTop: '1.25rem',
})
const submitButtonStyle = css({ border: 'none', cursor: 'pointer' })

export function ShipRegisterPage(handle: Handle<ShipRegisterProps>) {
  return () => {
    let { csrf, lookups, error, values } = handle.props
    let selectedFlag = values?.flag_code ?? 'PA'
    let selectedIacs = values?.type_iacs ?? 'BC'
    let selectedMms = values?.type_mms ?? 'OC'
    let selectedStatus = values?.status ?? 'in_service'
    let selectedAdminType = values?.administration_type ?? 'C'

    return (
      <Document title="Register Vessel | MMS">
        <main mix={pageShellStyle}>
          <nav aria-label="Breadcrumb" mix={breadcrumbNavStyle}>
            <a href={routes.session.home.href()}>Home</a>
            <span aria-hidden="true">/</span>
            <a href={routes.ships.index.href()}>Fleet Vessels</a>
            <span aria-hidden="true">/</span>
            <span aria-current="page">Register Vessel</span>
          </nav>

          <header mix={heroHeaderStyle}>
            <div>
              <h1 mix={heroTitleStyle}>Register New Vessel</h1>
              <p mix={heroSubtitleStyle}>
                Add a commercial vessel to the fleet register and optionally link an external client organization.
              </p>
            </div>
            <a href={routes.ships.index.href()} mix={secondaryLinkButtonStyle}>
              Back to Fleet Register
            </a>
          </header>

          {error ? (
            <p role="alert" mix={alertBannerStyle}>
              {error}
            </p>
          ) : null}

          <section mix={panelCardStyle}>
            <form method="post" action={routes.ships.create.href()} mix={formContainerStyle}>
              <input type="hidden" name="_csrf" value={csrf} />

              <h2 mix={firstSectionHeadingStyle}>Vessel Identity</h2>
              <div mix={grid2Style}>
                <div>
                  <label htmlFor="ship-name" mix={fieldLabelStyle}>
                    Vessel Name *
                  </label>
                  <input
                    id="ship-name"
                    type="text"
                    name="name"
                    required
                    maxLength={200}
                    placeholder="e.g. MV Pacific Star"
                    defaultValue={values?.name ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div>
                  <label htmlFor="ship-imo" mix={fieldLabelStyle}>
                    IMO Number (7 digits) *
                  </label>
                  <input
                    id="ship-imo"
                    type="text"
                    name="imo_number"
                    required
                    pattern="[0-9]{7}"
                    maxLength={7}
                    inputMode="numeric"
                    placeholder="e.g. 9876543"
                    defaultValue={values?.imo_number ?? ''}
                    mix={inputFieldStyle}
                  />
                  <small mix={hintTextStyle}>
                    Unique 7-digit IMO ship identification number; class number is assigned automatically.
                  </small>
                </div>
              </div>

              <div mix={grid2Style}>
                <div>
                  <label htmlFor="ship-flag" mix={fieldLabelStyle}>
                    Flag State *
                  </label>
                  <select id="ship-flag" name="flag_code" required mix={inputFieldStyle}>
                    {lookups.flags.map((flag) => (
                      <option key={flag.code} value={flag.code} selected={selectedFlag === flag.code}>
                        {flag.fullname} ({flag.code})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ship-status" mix={fieldLabelStyle}>
                    Operating Status *
                  </label>
                  <select id="ship-status" name="status" required mix={inputFieldStyle}>
                    {lookups.shipStatuses.map((st) => (
                      <option key={st.code} value={st.code} selected={selectedStatus === st.code}>
                        {st.name}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ship-admin-type" mix={fieldLabelStyle}>
                    Administration Type *
                  </label>
                  <select id="ship-admin-type" name="administration_type" required mix={inputFieldStyle}>
                    {lookups.administrationTypes.map((at) => (
                      <option key={at.code} value={at.code} selected={selectedAdminType === at.code}>
                        {at.name} ({at.code})
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div mix={grid2Style}>
                <div>
                  <label htmlFor="ship-type-iacs" mix={fieldLabelStyle}>
                    IACS Vessel Type *
                  </label>
                  <select id="ship-type-iacs" name="type_iacs" required mix={inputFieldStyle}>
                    {lookups.vesselTypesIacs.map((vt) => (
                      <option key={vt.code} value={vt.code} selected={selectedIacs === vt.code}>
                        {vt.code} — {vt.name}
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ship-type-mms" mix={fieldLabelStyle}>
                    MMS Vessel Type *
                  </label>
                  <select id="ship-type-mms" name="type_mms" required mix={inputFieldStyle}>
                    {lookups.vesselTypesMms.map((vt) => (
                      <option key={vt.code} value={vt.code} selected={selectedMms === vt.code}>
                        {vt.code} — {vt.name}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <h2 mix={sectionHeadingStyle}>Particulars &amp; Classification (Optional)</h2>
              <div mix={grid2Style}>
                <div>
                  <label htmlFor="ship-gt" mix={fieldLabelStyle}>
                    Gross Tonnage (GT)
                  </label>
                  <input
                    id="ship-gt"
                    type="number"
                    name="gross_tonnage"
                    step="0.01"
                    min="0.01"
                    placeholder="e.g. 42500"
                    defaultValue={values?.gross_tonnage ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div>
                  <label htmlFor="ship-dwt" mix={fieldLabelStyle}>
                    Deadweight (DWT)
                  </label>
                  <input
                    id="ship-dwt"
                    type="number"
                    name="deadweight"
                    step="1"
                    min="1"
                    placeholder="e.g. 76000"
                    defaultValue={values?.deadweight ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div>
                  <label htmlFor="ship-build-year" mix={fieldLabelStyle}>
                    Build Year
                  </label>
                  <input
                    id="ship-build-year"
                    type="number"
                    name="build_year"
                    step="1"
                    min="1900"
                    max="2100"
                    placeholder="e.g. 2024"
                    defaultValue={values?.build_year ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
              </div>

              <div mix={grid2Style}>
                <div>
                  <label htmlFor="ship-port-registry" mix={fieldLabelStyle}>
                    Port of Registry
                  </label>
                  <input
                    id="ship-port-registry"
                    type="text"
                    name="port_of_registry"
                    maxLength={50}
                    placeholder="e.g. Panama"
                    defaultValue={values?.port_of_registry ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div>
                  <label htmlFor="ship-call-sign" mix={fieldLabelStyle}>
                    Call Sign
                  </label>
                  <input
                    id="ship-call-sign"
                    type="text"
                    name="call_sign"
                    maxLength={10}
                    placeholder="e.g. 3FXY9"
                    defaultValue={values?.call_sign ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div>
                  <label htmlFor="ship-mmsi" mix={fieldLabelStyle}>
                    MMSI Number
                  </label>
                  <input
                    id="ship-mmsi"
                    type="text"
                    name="mmsi_number"
                    maxLength={10}
                    placeholder="e.g. 351234000"
                    defaultValue={values?.mmsi_number ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
              </div>

              <div mix={grid2Style}>
                <div>
                  <label htmlFor="ship-classed-by" mix={fieldLabelStyle}>
                    Classification Society
                  </label>
                  <select id="ship-classed-by" name="classed_by" mix={inputFieldStyle}>
                    <option value="">-- Select Classification Society --</option>
                    {lookups.classificationSocieties.map((cs) => (
                      <option key={cs.code} value={cs.code} selected={values?.classed_by === cs.code}>
                        {cs.name} ({cs.code})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ship-class-status" mix={fieldLabelStyle}>
                    Class Status
                  </label>
                  <select id="ship-class-status" name="class_status" mix={inputFieldStyle}>
                    <option value="">-- Select Class Status --</option>
                    {lookups.classStatuses.map((cs) => (
                      <option key={cs.code} value={cs.code} selected={values?.class_status === cs.code}>
                        {cs.name} ({cs.code})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ship-main-class" mix={fieldLabelStyle}>
                    Main Class Notation
                  </label>
                  <input
                    id="ship-main-class"
                    type="text"
                    name="main_class"
                    maxLength={30}
                    placeholder="e.g. ★CSA Bulk Carrier"
                    defaultValue={values?.main_class ?? ''}
                    mix={inputFieldStyle}
                  />
                </div>
                <div>
                  <label htmlFor="ship-mts-unit" mix={fieldLabelStyle}>
                    Responsible MTS Unit
                  </label>
                  <select id="ship-mts-unit" name="responsible_mts_unit_id" mix={inputFieldStyle}>
                    <option value="">-- Unassigned --</option>
                    {lookups.mtsUnits.map((unit) => (
                      <option
                        key={unit.id}
                        value={unit.id}
                        selected={values?.responsible_mts_unit_id === unit.id}
                      >
                        {unit.name} ({unit.code})
                      </option>
                    ))}
                  </select>
                </div>
                <div>
                  <label htmlFor="ship-office-unit" mix={fieldLabelStyle}>
                    Responsible Office (Station / Regional Office)
                  </label>
                  <select id="ship-office-unit" name="responsible_office_unit_id" mix={inputFieldStyle}>
                    <option value="">-- Unassigned --</option>
                    {lookups.officeUnits.map((unit) => (
                      <option
                        key={unit.id}
                        value={unit.id}
                        selected={values?.responsible_office_unit_id === unit.id}
                      >
                        {unit.code} &mdash; {unit.name} ({unit.unit_type})
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <ShipPartySelector
                organizations={lookups.organizations}
                partyRoles={Object.entries(PARTY_ROLE_LABELS).map(([code, label]) => ({ code, label }))}
                initialParties={values?.parties}
              />

              <div mix={buttonsRowStyle}>
                <button type="submit" mix={[primaryLinkButtonStyle, submitButtonStyle]}>
                  Register Vessel
                </button>
                <a href={routes.ships.index.href()} mix={secondaryLinkButtonStyle}>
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

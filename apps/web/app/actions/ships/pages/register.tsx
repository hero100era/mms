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
import type { ShipRegisterFormValues, ShipRegisterProps } from '../types.ts'

const formContainerStyle = css({ marginTop: '0.5rem' })
const fieldsetStyle = css({
  border: 'none',
  margin: '1.5rem 0 0',
  padding: 0,
})
const firstFieldsetStyle = css({
  border: 'none',
  margin: 0,
  padding: 0,
})
const sectionLegendStyle = css({
  width: '100%',
  margin: '0 0 0.75rem',
  paddingBottom: '0.4rem',
  borderBottom: '1px solid var(--line)',
  fontSize: '1.05rem',
  fontWeight: 700,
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
  font: 'inherit',
  fontSize: 'max(1rem, 1em)',
  '&:user-invalid': {
    borderColor: 'var(--danger, #b91c1c)',
  },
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

type FieldConfig = {
  id: string
  name: keyof ShipRegisterFormValues
  label: string
  type: 'text' | 'number' | 'date'
  maxLength?: number
  step?: string
  min?: string
  max?: string
  inputMode?: 'numeric' | 'decimal' | 'text'
  placeholder?: string
  isCode?: boolean
}

const REGISTRY_FIELDS: FieldConfig[] = [
  { id: 'ship-port-registry', name: 'port_of_registry', label: 'Port of Registry', type: 'text', maxLength: 50, placeholder: 'e.g. Panama' },
  { id: 'ship-registry-no', name: 'registry_number', label: 'Registry Number', type: 'text', maxLength: 20, placeholder: 'e.g. REG-2026-01', isCode: true },
  { id: 'ship-registry-date', name: 'date_of_registry', label: 'Date of Registry', type: 'date' },
  { id: 'ship-official-no', name: 'official_number', label: 'Official Number', type: 'text', maxLength: 10, placeholder: 'e.g. 54321-A', isCode: true },
  { id: 'ship-call-sign', name: 'call_sign', label: 'Call Sign', type: 'text', maxLength: 10, placeholder: 'e.g. 3FXY9', isCode: true },
  { id: 'ship-signal-letter', name: 'signal_letter', label: 'Signal Letter', type: 'text', maxLength: 10, placeholder: 'e.g. 3FXY', isCode: true },
  { id: 'ship-mmsi', name: 'mmsi_number', label: 'MMSI Number', type: 'text', maxLength: 10, inputMode: 'numeric', placeholder: 'e.g. 351234000', isCode: true },
]

const DATE_FIELDS: FieldConfig[] = [
  { id: 'ship-build-year', name: 'build_year', label: 'Build Year', type: 'number', step: '1', min: '1900', max: '2100', placeholder: 'e.g. 2024' },
  { id: 'ship-contract-date', name: 'contract_date', label: 'Contract Date', type: 'date' },
  { id: 'ship-keel-laid-date', name: 'keel_laid_date', label: 'Keel Laid Date', type: 'date' },
  { id: 'ship-build-date', name: 'build_date', label: 'Build Date', type: 'date' },
  { id: 'ship-commissioning-date', name: 'commissioning_date', label: 'Commissioning Date', type: 'date' },
  { id: 'ship-delivery-date', name: 'delivery_date', label: 'Delivery Date (PR1A / MARPOL Age)', type: 'date' },
]

const TONNAGE_FIELDS: FieldConfig[] = [
  { id: 'ship-gt', name: 'gross_tonnage', label: 'Gross Tonnage (GT)', type: 'number', step: '0.01', min: '0.01', placeholder: 'e.g. 42500' },
  { id: 'ship-net-tons', name: 'net_tons', label: 'Net Tons (NT)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 25600' },
  { id: 'ship-national-tons', name: 'national_tons', label: 'National Tons', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 42100' },
  { id: 'ship-dwt', name: 'deadweight', label: 'Deadweight (DWT)', type: 'number', step: '1', min: '1', placeholder: 'e.g. 76000' },
  { id: 'ship-light-ship', name: 'light_ship', label: 'Light Ship (t)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 12500' },
  { id: 'ship-ballast-capacity', name: 'ballast_capacity', label: 'Ballast Capacity (m³)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 32000' },
  { id: 'ship-equipment-number', name: 'equipment_number', label: 'Equipment Number', type: 'number', step: '1', min: '0', placeholder: 'e.g. 2850' },
]

const DIMENSION_FIELDS: FieldConfig[] = [
  { id: 'ship-length', name: 'length', label: 'Rule Length (L, m)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 215.00' },
  { id: 'ship-length-oa', name: 'length_oa', label: 'Length Overall (LOA, m)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 225.50' },
  { id: 'ship-length-bp', name: 'length_bp', label: 'Length Between Perpendiculars (LBP, m)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 218.00' },
  { id: 'ship-moulded-breadth', name: 'moulded_breadth', label: 'Moulded Breadth (m)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 32.20' },
  { id: 'ship-moulded-depth', name: 'moulded_depth', label: 'Moulded Depth (m)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 20.10' },
  { id: 'ship-moulded-draft', name: 'moulded_draft', label: 'Moulded Draft (m)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 13.80' },
  { id: 'ship-design-draft', name: 'design_draft', label: 'Design Draft (m)', type: 'number', step: '0.01', min: '0', placeholder: 'e.g. 14.10' },
]

function renderOptionalField(field: FieldConfig, values?: ShipRegisterFormValues) {
  let rawVal = values?.[field.name]
  let defaultValue = typeof rawVal === 'string' ? rawVal : ''
  return (
    <div key={field.id}>
      <label htmlFor={field.id} mix={fieldLabelStyle}>
        {field.label}
      </label>
      {field.type === 'date' ? (
        <input
          id={field.id}
          type="date"
          name={field.name}
          min={field.min}
          max={field.max}
          autoComplete="off"
          defaultValue={defaultValue}
          mix={inputFieldStyle}
        />
      ) : field.type === 'number' ? (
        <input
          id={field.id}
          type="number"
          name={field.name}
          step={field.step}
          min={field.min}
          max={field.max}
          placeholder={field.placeholder}
          autoComplete="off"
          defaultValue={defaultValue}
          mix={inputFieldStyle}
        />
      ) : (
        <input
          id={field.id}
          type="text"
          name={field.name}
          maxLength={field.maxLength}
          inputMode={field.inputMode}
          placeholder={field.placeholder}
          autoComplete="off"
          autoCorrect={field.isCode ? 'off' : undefined}
          autoCapitalize={field.isCode ? 'none' : undefined}
          spellCheck={field.isCode ? false : undefined}
          defaultValue={defaultValue}
          mix={inputFieldStyle}
        />
      )}
    </div>
  )
}

export function ShipRegisterPage(handle: Handle<ShipRegisterProps>) {
  return () => {
    let { csrf, lookups, error, values } = handle.props
    let selectedFlag = values?.flag_code ?? ''
    let selectedIacs = values?.type_iacs ?? ''
    let selectedMms = values?.type_mms ?? ''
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
                Add a commercial vessel to the fleet register. Class notations and breakdown templates are managed
                after registration.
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

              <fieldset mix={firstFieldsetStyle}>
                <legend mix={sectionLegendStyle}>Vessel Identity &amp; Registry</legend>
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
                      autoComplete="off"
                      placeholder="e.g. MV Pacific Star"
                      defaultValue={values?.name ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                  <div>
                    <label htmlFor="ship-imo" mix={fieldLabelStyle}>
                      IMO Number (7 digits, optional for newbuilding/exempt)
                    </label>
                    <input
                      id="ship-imo"
                      type="text"
                      name="imo_number"
                      pattern="[0-9]{7}"
                      maxLength={7}
                      inputMode="numeric"
                      autoComplete="off"
                      autoCorrect="off"
                      autoCapitalize="none"
                      spellCheck={false}
                      placeholder="e.g. 9876543"
                      defaultValue={values?.imo_number ?? ''}
                      aria-describedby="ship-imo-hint"
                      mix={inputFieldStyle}
                    />
                    <small id="ship-imo-hint" mix={hintTextStyle}>
                      Unique 7-digit IMO ship identification number; class number is assigned automatically.
                    </small>
                  </div>
                  <div>
                    <label htmlFor="ship-previous-names" mix={fieldLabelStyle}>
                      Previous Names
                    </label>
                    <input
                      id="ship-previous-names"
                      type="text"
                      name="previous_names"
                      maxLength={500}
                      autoComplete="off"
                      placeholder="e.g. MV Former Name"
                      defaultValue={values?.previous_names ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                </div>

                <div mix={grid2Style}>
                  <div>
                    <label htmlFor="ship-flag" mix={fieldLabelStyle}>
                      Flag State (optional for newbuilding)
                    </label>
                    <select id="ship-flag" name="flag_code" mix={inputFieldStyle}>
                      <option value="">-- Not yet declared --</option>
                      {lookups.flags.map((flag) => (
                        <option key={flag.code} value={flag.code} selected={selectedFlag === flag.code}>
                          {flag.fullname} ({flag.code})
                        </option>
                      ))}
                    </select>
                  </div>
                  {REGISTRY_FIELDS.map((field) => renderOptionalField(field, values))}
                </div>
              </fieldset>

              <fieldset mix={fieldsetStyle}>
                <legend mix={sectionLegendStyle}>Classification, Types &amp; Dates</legend>
                <div mix={grid2Style}>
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
                  <div>
                    <label htmlFor="ship-type-other" mix={fieldLabelStyle}>
                      Other Vessel Type
                    </label>
                    <input
                      id="ship-type-other"
                      type="text"
                      name="type_other"
                      maxLength={50}
                      autoComplete="off"
                      placeholder="Specify if applicable"
                      defaultValue={values?.type_other ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                </div>

                <div mix={grid2Style}>
                  <div>
                    <label htmlFor="ship-previous-society" mix={fieldLabelStyle}>
                      Previous Classification Society
                    </label>
                    <select id="ship-previous-society" name="previous_society" mix={inputFieldStyle}>
                      <option value="">-- Select Previous Classification Society --</option>
                      {lookups.classificationSocieties.map((cs) => (
                        <option key={cs.code} value={cs.code} selected={values?.previous_society === cs.code}>
                          {cs.name} ({cs.code})
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label htmlFor="ship-dual-class" mix={fieldLabelStyle}>
                      Dual Class Society
                    </label>
                    <select id="ship-dual-class" name="dual_class" mix={inputFieldStyle}>
                      <option value="">-- Select Dual Class Society --</option>
                      {lookups.classificationSocieties.map((cs) => (
                        <option key={cs.code} value={cs.code} selected={values?.dual_class === cs.code}>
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
                    <label htmlFor="ship-class-entry-date" mix={fieldLabelStyle}>
                      Class Entry Date
                    </label>
                    <input
                      id="ship-class-entry-date"
                      type="date"
                      name="class_entry_date"
                      defaultValue={values?.class_entry_date ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                  {DATE_FIELDS.map((field) => renderOptionalField(field, values))}
                </div>
              </fieldset>

              <fieldset mix={fieldsetStyle}>
                <legend mix={sectionLegendStyle}>Tonnage &amp; Dimensions (Optional)</legend>
                <div mix={grid2Style}>
                  {TONNAGE_FIELDS.map((field) => renderOptionalField(field, values))}
                </div>
                <div mix={grid2Style}>
                  {DIMENSION_FIELDS.map((field) => renderOptionalField(field, values))}
                </div>
              </fieldset>

              <fieldset mix={fieldsetStyle}>
                <legend mix={sectionLegendStyle}>Statutory Particulars (Optional — IMO Applicability &amp; PR1A/PR1D)</legend>
                <div mix={grid2Style}>
                  <div>
                    <label htmlFor="ship-propulsion-kw" mix={fieldLabelStyle}>
                      Propulsion Power (kW)
                    </label>
                    <input
                      id="ship-propulsion-kw"
                      type="number"
                      step="0.01"
                      min="0"
                      name="propulsion_power_kw"
                      placeholder="e.g. 9500"
                      defaultValue={values?.propulsion_power_kw ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                  <div>
                    <label htmlFor="ship-max-passengers" mix={fieldLabelStyle}>
                      Max Passengers
                    </label>
                    <input
                      id="ship-max-passengers"
                      type="number"
                      step="1"
                      min="0"
                      name="max_passengers"
                      placeholder="e.g. 0"
                      defaultValue={values?.max_passengers ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                  <div>
                    <label htmlFor="ship-certified-persons" mix={fieldLabelStyle}>
                      Certified Persons Onboard
                    </label>
                    <input
                      id="ship-certified-persons"
                      type="number"
                      step="1"
                      min="0"
                      name="certified_persons_count"
                      placeholder="e.g. 24"
                      defaultValue={values?.certified_persons_count ?? ''}
                      mix={inputFieldStyle}
                    />
                  </div>
                  <div>
                    <label htmlFor="ship-intl-voyage" mix={fieldLabelStyle}>
                      International Voyage
                    </label>
                    <select id="ship-intl-voyage" name="is_international_voyage" defaultValue={values?.is_international_voyage ?? ''} mix={inputFieldStyle}>
                      <option value="">Unknown</option>
                      <option value="true">Yes</option>
                      <option value="false">No</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="ship-commercial" mix={fieldLabelStyle}>
                      Commercial Service
                    </label>
                    <select id="ship-commercial" name="is_commercial" defaultValue={values?.is_commercial ?? ''} mix={inputFieldStyle}>
                      <option value="">Unknown</option>
                      <option value="true">Yes</option>
                      <option value="false">No</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="ship-ballast-tanks" mix={fieldLabelStyle}>
                      Ballast Water Tanks (BWM)
                    </label>
                    <select id="ship-ballast-tanks" name="has_ballast_water_tanks" defaultValue={values?.has_ballast_water_tanks ?? ''} mix={inputFieldStyle}>
                      <option value="">Unknown</option>
                      <option value="true">Yes</option>
                      <option value="false">No</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="ship-inland-waterway" mix={fieldLabelStyle}>
                      Inland Waterway Only
                    </label>
                    <select id="ship-inland-waterway" name="is_inland_waterway" defaultValue={values?.is_inland_waterway ?? ''} mix={inputFieldStyle}>
                      <option value="">Unknown</option>
                      <option value="true">Yes</option>
                      <option value="false">No</option>
                    </select>
                  </div>
                  <div>
                    <label htmlFor="ship-self-propelled" mix={fieldLabelStyle}>
                      Self-Propelled Vessel
                    </label>
                    <select id="ship-self-propelled" name="is_self_propelled" defaultValue={values?.is_self_propelled ?? ''} mix={inputFieldStyle}>
                      <option value="">Default (Yes)</option>
                      <option value="true">Yes (Self-Propelled)</option>
                      <option value="false">No (Non-Self-Propelled)</option>
                    </select>
                  </div>
                </div>
              </fieldset>

              <fieldset mix={fieldsetStyle}>
                <legend mix={sectionLegendStyle}>Office &amp; Affiliated Parties (Optional)</legend>
                <div mix={grid2Style}>
                  <div>
                    <label htmlFor="ship-office-unit" mix={fieldLabelStyle}>
                      Responsible Office (Station / Regional Office)
                    </label>
                    <select id="ship-office-unit" name="responsible_office_unit_id" mix={inputFieldStyle}>
                      <option value="">-- Auto from Company / Unassigned --</option>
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
              </fieldset>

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

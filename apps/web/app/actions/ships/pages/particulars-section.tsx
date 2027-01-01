import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import {
  badgeToneStyles,
  monoTextStyle,
  panelCardStyle,
} from '../../theme.ts'
import { routes } from '../../../routes.ts'
import { InlineSelectDialogEditor } from '../../public/inline-select-dialog-editor.tsx'
import { ResponsibleOfficeEditor } from '../../public/responsible-office-editor.tsx'
import {
  formatDate,
  formatNumber,
  formatShipStatus,
  formatSociety,
  formatText,
} from '../presenters.ts'
import type { ShipDetailProps } from '../types.ts'

export const sectionAccordionPanelStyle = css({
  padding: 0,
  overflow: 'hidden',
})
export const sectionAccordionSummaryStyle = css({
  cursor: 'pointer',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  flexWrap: 'wrap',
  padding: '0.95rem 1.25rem',
  userSelect: 'none',
  listStyle: 'none',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})
export const sectionAccordionHeadingStyle = css({
  margin: 0,
  fontSize: '1.05rem',
  fontWeight: 700,
  color: 'var(--ink)',
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.5rem',
  flexWrap: 'wrap',
})
const additionalTypesCellStyle = css({
  alignItems: 'flex-start',
})
const additionalTypesValueStyle = css({
  flex: 1,
  minWidth: 0,
  maxWidth: '100%',
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'flex-end',
  gap: '0.35rem',
})
const additionalTypesListStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.35rem',
  alignItems: 'flex-end',
  width: '100%',
  maxWidth: '100%',
})
const additionalTypeRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.4rem',
  flexWrap: 'wrap',
  justifyContent: 'flex-end',
  maxWidth: '100%',
})
const additionalTypeTextStyle = css({
  textAlign: 'right',
  lineHeight: 1.35,
  overflowWrap: 'anywhere',
})
const additionalTypeRemoveFormStyle = css({
  display: 'inline-flex',
  gap: '0.25rem',
  alignItems: 'center',
  flexShrink: 0,
})
const additionalTypeRemoveButtonStyle = css({
  fontSize: '0.72rem',
  padding: '0.15rem 0.45rem',
  borderRadius: '4px',
  border: '1px solid var(--line)',
  background: 'transparent',
  color: 'var(--muted)',
  cursor: 'pointer',
  flexShrink: 0,
})
const addAdditionalTypeDetailsStyle = css({
  marginTop: '0.2rem',
  width: '100%',
  maxWidth: '100%',
  minWidth: 0,
  textAlign: 'right',
})
const addAdditionalTypeSummaryStyle = css({
  cursor: 'pointer',
  fontSize: '0.76rem',
  color: 'var(--accent)',
  fontWeight: 600,
})
const addAdditionalTypeFormStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.4rem',
  marginTop: '0.45rem',
  textAlign: 'left',
  width: '100%',
  maxWidth: '100%',
  boxSizing: 'border-box',
})
const addAdditionalTypeFieldStyle = css({
  fontSize: '0.78rem',
  padding: '0.3rem 0.45rem',
  width: '100%',
  maxWidth: '100%',
  minWidth: 0,
  boxSizing: 'border-box',
})
const addAdditionalTypeSubmitStyle = css({
  fontSize: '0.78rem',
  padding: '0.3rem 0.7rem',
  cursor: 'pointer',
  alignSelf: 'flex-end',
})
export const sectionAccordionRightStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.75rem',
  marginLeft: 'auto',
})
export const sectionAccordionMetaStyle = css({
  fontWeight: 500,
  fontSize: '0.82rem',
  color: 'var(--muted)',
  fontVariantNumeric: 'tabular-nums',
})
export const sectionAccordionChevronStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
})
export const sectionAccordionBodyStyle = css({
  padding: '0.75rem 1.25rem 1rem',
  borderTop: '1px solid var(--line)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.85rem',
})
export const propertyGroupStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.3rem',
})
export const propertyGroupTitleStyle = css({
  margin: 0,
  paddingBottom: '0.2rem',
  borderBottom: '1px solid var(--line)',
  fontSize: '0.72rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.05em',
  color: 'var(--muted)',
})
export const propertyGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(2, minmax(0, 1fr))',
  gap: '0 2rem',
  margin: 0,
  '@media (max-width: 640px)': {
    gridTemplateColumns: '1fr',
  },
})
export const propertyCellStyle = css({
  display: 'flex',
  alignItems: 'baseline',
  justifyContent: 'space-between',
  gap: '0.5rem',
  minWidth: 0,
  padding: '0.3rem 0',
  borderBottom: '1px solid var(--line)',
})
export const propertyLabelStyle = css({
  fontSize: '0.8rem',
  fontWeight: 600,
  color: 'var(--muted)',
  whiteSpace: 'nowrap',
  flexShrink: 0,
})
export const propertyValueStyle = css({
  margin: 0,
  fontSize: '0.84rem',
  color: 'var(--ink)',
  fontVariantNumeric: 'tabular-nums',
  textAlign: 'right',
  wordBreak: 'break-word',
})

export interface SocietyFieldConfig {
  field: 'classed_by' | 'previous_society' | 'dual_class'
  dtLabel: string
  dialogTitle: string
  defaultReason: string
  code: string | null | undefined
  name: string | null | undefined
}

export interface ShipParticularsSectionProps {
  ship: ShipDetailProps['ship']
  additionalTypes?: NonNullable<ShipDetailProps['additionalTypes']>
  vesselTypesIacs?: NonNullable<ShipDetailProps['vesselTypesIacs']>
  vesselTypesMms?: NonNullable<ShipDetailProps['vesselTypesMms']>
  csrf: string
  composedClassString: string | null
  canSetResponsibleOffice: boolean
  canSetClassificationSociety: boolean
  officeUnits: NonNullable<ShipDetailProps['officeUnits']>
  societyOptions: Array<{ value: string; label: string }>
  societyFieldConfigs: SocietyFieldConfig[]
  particularsAction: string
  particularsHidden: Record<string, string>
  triBoolOptions: Array<{ value: string; label: string }>
  undeterminedCount: number
  canManageApplicability: boolean
}

function formatTriBool(v: boolean | null | undefined): string | null {
  return v == null ? null : v ? 'Yes' : 'No'
}

function formatTriBoolStatic(v: boolean | null | undefined): string {
  return v == null ? '—' : v ? 'Yes' : 'No'
}

export function ShipParticularsSection(handle: Handle<ShipParticularsSectionProps>) {
  return () => {
    let {
      ship,
      additionalTypes = [],
      vesselTypesIacs = [],
      vesselTypesMms = [],
      csrf,
      composedClassString,
      canSetResponsibleOffice,
      canSetClassificationSociety,
      officeUnits,
      societyOptions,
      societyFieldConfigs,
      particularsAction,
      particularsHidden,
      triBoolOptions,
      undeterminedCount,
      canManageApplicability,
    } = handle.props

    return (
              <section id="ship-particulars-heading" aria-labelledby="ship-particulars-title" mix={[panelCardStyle, sectionAccordionPanelStyle]}>
                <details open>
                  <summary mix={sectionAccordionSummaryStyle}>
                    <h2 id="ship-particulars-title" mix={sectionAccordionHeadingStyle}>
                      Vessel Particulars
                      {undeterminedCount > 0 ? (
                        <span mix={badgeToneStyles.warn}>{undeterminedCount} undetermined</span>
                      ) : null}
                    </h2>
                    <span mix={sectionAccordionRightStyle}>
                      <span mix={sectionAccordionMetaStyle}>
                        GT {formatNumber(ship.gross_tonnage)} &middot; DWT {formatNumber(ship.deadweight, 't')} &middot; LOA{' '}
                        {formatNumber(ship.length_oa ?? ship.length, 'm')} &middot; Built {formatText(ship.build_year)}
                      </span>
                      <span aria-hidden="true" mix={sectionAccordionChevronStyle}>&#9662;</span>
                    </span>
                  </summary>

                  <div mix={sectionAccordionBodyStyle}>
                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Identification &amp; Registry</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>IMO Number</dt>
                          <dd mix={propertyValueStyle}>
                            <span mix={monoTextStyle}>{ship.imo_number}</span>
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Class Number</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.class_number)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Call Sign</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-call-sign-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="call_sign"
                                fieldLabel="Call Sign"
                                inputType="text"
                                maxLength={10}
                                monoDisplay
                                currentValue={ship.call_sign}
                                currentDisplayName={ship.call_sign}
                                dialogTitle="Update Call Sign"
                                defaultReason="Updated vessel call sign"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              <span mix={monoTextStyle}>{formatText(ship.call_sign)}</span>
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Signal Letter</dt>
                          <dd mix={propertyValueStyle}>
                            <span mix={monoTextStyle}>{formatText(ship.signal_letter)}</span>
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>MMSI Number</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-mmsi-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="mmsi_number"
                                fieldLabel="MMSI Number"
                                inputType="text"
                                maxLength={10}
                                monoDisplay
                                currentValue={ship.mmsi_number}
                                currentDisplayName={ship.mmsi_number}
                                dialogTitle="Update MMSI Number"
                                defaultReason="Updated vessel MMSI number"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              <span mix={monoTextStyle}>{formatText(ship.mmsi_number)}</span>
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Official Number</dt>
                          <dd mix={propertyValueStyle}>
                            <span mix={monoTextStyle}>{formatText(ship.official_number)}</span>
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Port of Registry</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-port-registry-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="port_of_registry"
                                fieldLabel="Port of Registry"
                                inputType="text"
                                maxLength={50}
                                currentValue={ship.port_of_registry}
                                currentDisplayName={ship.port_of_registry}
                                dialogTitle="Update Port of Registry"
                                defaultReason="Updated vessel port of registry"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatText(ship.port_of_registry)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Registry No. / Date</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.registry_number)} / {formatDate(ship.date_of_registry)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Previous Names</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.previous_names)}</dd>
                        </div>
                      </dl>
                    </div>

                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Classification &amp; Dates</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Primary Vessel Type</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.type_iacs_name ?? ship.type_iacs)} ({ship.type_iacs})
                            {ship.type_mms_name ? ` / MMS: ${ship.type_mms_name} (${ship.type_mms})` : ''}
                          </dd>
                        </div>
                        <div mix={[propertyCellStyle, additionalTypesCellStyle]}>
                          <dt mix={propertyLabelStyle}>Additional Types</dt>
                          <dd mix={[propertyValueStyle, additionalTypesValueStyle]}>
                            {additionalTypes.length > 0 ? (
                              <div mix={additionalTypesListStyle}>
                                {additionalTypes.map((at) => (
                                  <div key={at.id} mix={additionalTypeRowStyle}>
                                    <span mix={additionalTypeTextStyle}>
                                      {at.type_iacs_name} ({at.type_iacs}) / MMS: {at.type_mms_name} ({at.type_mms})
                                    </span>
                                    {canManageApplicability ? (
                                      <form
                                        method="post"
                                        action={routes.ships.additionalTypeRemove.href({ id: ship.id, additionalTypeId: at.id })}
                                        mix={additionalTypeRemoveFormStyle}
                                      >
                                        <input type="hidden" name="_csrf" value={csrf} />
                                        <input type="hidden" name="reason" value={`Removed additional vessel type ${at.type_iacs}/${at.type_mms}`} />
                                        <button
                                          type="submit"
                                          mix={additionalTypeRemoveButtonStyle}
                                        >
                                          Remove
                                        </button>
                                      </form>
                                    ) : null}
                                  </div>
                                ))}
                              </div>
                            ) : (
                              <span>None</span>
                            )}
                            {canManageApplicability && vesselTypesIacs.length > 0 && vesselTypesMms.length > 0 ? (
                              <details mix={addAdditionalTypeDetailsStyle}>
                                <summary mix={addAdditionalTypeSummaryStyle}>
                                  + Add Additional Type
                                </summary>
                                <form
                                  method="post"
                                  action={routes.ships.additionalTypeAdd.href({ id: ship.id })}
                                  mix={addAdditionalTypeFormStyle}
                                >
                                  <input type="hidden" name="_csrf" value={csrf} />
                                  <select name="type_iacs" required mix={addAdditionalTypeFieldStyle}>
                                    <option value="">-- Select IACS Type --</option>
                                    {vesselTypesIacs.map((t) => (
                                      <option key={t.code} value={t.code}>{t.code} — {t.name}</option>
                                    ))}
                                  </select>
                                  <select name="type_mms" required mix={addAdditionalTypeFieldStyle}>
                                    <option value="">-- Select MMS Type --</option>
                                    {vesselTypesMms.map((t) => (
                                      <option key={t.code} value={t.code}>{t.code} — {t.name}</option>
                                    ))}
                                  </select>
                                  <input
                                    type="text"
                                    name="reason"
                                    placeholder="Reason (e.g. Dual Oil/Chemical Tanker certification)"
                                    maxLength={300}
                                    mix={addAdditionalTypeFieldStyle}
                                  />
                                  <button type="submit" mix={addAdditionalTypeSubmitStyle}>
                                    Add Type
                                  </button>
                                </form>
                              </details>
                            ) : null}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Other Type</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.type_other)}</dd>
                        </div>
                        {societyFieldConfigs.map((cfg) => {
                          let formatted = formatSociety(cfg.code, cfg.name)
                          return (
                            <div key={cfg.field} mix={propertyCellStyle}>
                              <dt mix={propertyLabelStyle}>{cfg.dtLabel}</dt>
                              <dd mix={propertyValueStyle}>
                                {canSetClassificationSociety && societyOptions.length > 0 ? (
                                  <InlineSelectDialogEditor
                                    dialogId={`ship-${cfg.field}-${ship.id}`}
                                    action={routes.ships.setClassificationSociety.href({ id: ship.id })}
                                    csrf={csrf}
                                    fieldName="society_code"
                                    fieldLabel={cfg.dtLabel}
                                    currentValue={cfg.code}
                                    currentDisplayName={cfg.code || cfg.name ? formatted : null}
                                    emptyOptionLabel="-- Unassigned --"
                                    dialogTitle={cfg.dialogTitle}
                                    defaultReason={cfg.defaultReason}
                                    options={societyOptions}
                                    hiddenFields={{ field: cfg.field }}
                                  />
                                ) : (
                                  formatted
                                )}
                              </dd>
                            </div>
                          )
                        })}
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Class / Ship Status</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.class_status_name ?? ship.class_status)} /{' '}
                            {formatText(ship.ship_status_name ?? formatShipStatus(ship.status))}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Administration</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.administration_type_name ?? ship.administration_type)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Responsible Office</dt>
                          <dd mix={propertyValueStyle}>
                            {canSetResponsibleOffice && officeUnits && officeUnits.length > 0 ? (
                              <ResponsibleOfficeEditor
                                dialogId={`ship-office-${ship.id}`}
                                action={routes.ships.setResponsibleOffice.href({ id: ship.id })}
                                csrf={csrf}
                                currentOfficeId={ship.responsible_office_unit_id}
                                currentOfficeName={ship.responsible_office_unit_name}
                                dialogTitle="Update Responsible Office"
                                defaultReason="Updated vessel responsible office"
                                officeUnits={officeUnits.map((unit) => ({
                                  id: unit.id,
                                  code: unit.code,
                                  name: unit.name,
                                  unit_type: unit.unit_type,
                                }))}
                              />
                            ) : (
                              formatText(ship.responsible_office_unit_name)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>MTS Unit</dt>
                          <dd mix={propertyValueStyle}>{formatText(ship.responsible_mts_unit_name)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Build Year / Date</dt>
                          <dd mix={propertyValueStyle}>
                            {formatText(ship.build_year)} ({formatDate(ship.build_date)})
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Keel Laid / Class Entry</dt>
                          <dd mix={propertyValueStyle}>
                            {formatDate(ship.keel_laid_date)} / {formatDate(ship.class_entry_date)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Contract / Commission</dt>
                          <dd mix={propertyValueStyle}>
                            {formatDate(ship.contract_date)} / {formatDate(ship.commissioning_date)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Delivery Date</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-delivery-date-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="delivery_date"
                                fieldLabel="Delivery Date"
                                inputType="date"
                                currentValue={ship.delivery_date}
                                currentDisplayName={ship.delivery_date ? formatDate(ship.delivery_date) : null}
                                dialogTitle="Update Delivery Date"
                                defaultReason="Verified delivery date from Builder Certificate"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatDate(ship.delivery_date)
                            )}
                          </dd>
                        </div>
                      </dl>
                    </div>

                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Tonnage, Dimensions &amp; Capacity</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Gross Tonnage (GT)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-gt-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="gross_tonnage"
                                fieldLabel="Gross Tonnage (GT)"
                                inputType="number"
                                step="0.01"
                                min={0}
                                currentValue={ship.gross_tonnage != null ? String(ship.gross_tonnage) : ''}
                                currentDisplayName={ship.gross_tonnage != null ? formatNumber(ship.gross_tonnage) : null}
                                dialogTitle="Update Gross Tonnage"
                                defaultReason="Verified gross tonnage from ITC-69"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.gross_tonnage)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Deadweight (DWT)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-dwt-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="deadweight"
                                fieldLabel="Deadweight (t)"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.deadweight != null ? String(ship.deadweight) : ''}
                                currentDisplayName={ship.deadweight != null ? formatNumber(ship.deadweight, 't') : null}
                                dialogTitle="Update Deadweight"
                                defaultReason="Updated vessel deadweight"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.deadweight, 't')
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Net / National Tons</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.net_tons)} / {formatNumber(ship.national_tons)}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Light Ship / Ballast</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.light_ship, 't')} / {formatNumber(ship.ballast_capacity, 'm³')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Equipment Number</dt>
                          <dd mix={propertyValueStyle}>{formatNumber(ship.equipment_number)}</dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Rule Length (L)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-length-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="length"
                                fieldLabel="Rule Length (m)"
                                inputType="number"
                                step="0.01"
                                min={0}
                                currentValue={ship.length != null ? String(ship.length) : ''}
                                currentDisplayName={ship.length != null ? formatNumber(ship.length, 'm') : null}
                                dialogTitle="Update Rule Length"
                                defaultReason="Verified vessel length"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.length, 'm')
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Length OA / LBP</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.length_oa, 'm')} / {formatNumber(ship.length_bp, 'm')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Moulded Breadth / Depth</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.moulded_breadth, 'm')} / {formatNumber(ship.moulded_depth, 'm')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Moulded / Design Draft</dt>
                          <dd mix={propertyValueStyle}>
                            {formatNumber(ship.moulded_draft, 'm')} / {formatNumber(ship.design_draft, 'm')}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Propulsion Power (kW)</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-power-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="propulsion_power_kw"
                                fieldLabel="Propulsion Power (kW)"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.propulsion_power_kw != null ? String(ship.propulsion_power_kw) : ''}
                                currentDisplayName={
                                  ship.propulsion_power_kw != null ? formatNumber(ship.propulsion_power_kw, 'kW') : null
                                }
                                dialogTitle="Update Propulsion Power"
                                defaultReason="Updated vessel propulsion power"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.propulsion_power_kw, 'kW')
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Max Passengers</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-max-pax-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="max_passengers"
                                fieldLabel="Max Passengers"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.max_passengers != null ? String(ship.max_passengers) : ''}
                                currentDisplayName={ship.max_passengers != null ? formatNumber(ship.max_passengers) : null}
                                dialogTitle="Update Max Passengers"
                                defaultReason="Updated maximum passenger capacity"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.max_passengers)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Certified Persons</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-cert-persons-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="certified_persons_count"
                                fieldLabel="Certified Persons"
                                inputType="number"
                                step="1"
                                min={0}
                                currentValue={ship.certified_persons_count != null ? String(ship.certified_persons_count) : ''}
                                currentDisplayName={
                                  ship.certified_persons_count != null ? formatNumber(ship.certified_persons_count) : null
                                }
                                dialogTitle="Update Certified Persons"
                                defaultReason="Updated certified persons count"
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatNumber(ship.certified_persons_count)
                            )}
                          </dd>
                        </div>
                      </dl>
                    </div>

                    <div mix={propertyGroupStyle}>
                      <h3 mix={propertyGroupTitleStyle}>Statutory &amp; Service Particulars</h3>
                      <dl mix={propertyGridStyle}>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>International Voyage</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-intl-voyage-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="is_international_voyage"
                                fieldLabel="International Voyage"
                                currentValue={ship.is_international_voyage == null ? '' : String(ship.is_international_voyage)}
                                currentDisplayName={formatTriBool(ship.is_international_voyage)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update International Voyage Flag"
                                defaultReason="Updated international voyage status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.is_international_voyage)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Commercial Service</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-commercial-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="is_commercial"
                                fieldLabel="Commercial Service"
                                currentValue={ship.is_commercial == null ? '' : String(ship.is_commercial)}
                                currentDisplayName={formatTriBool(ship.is_commercial)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update Commercial Service Flag"
                                defaultReason="Updated commercial service status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.is_commercial)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Inland Waterway</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-inland-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="is_inland_waterway"
                                fieldLabel="Inland Waterway"
                                currentValue={ship.is_inland_waterway == null ? '' : String(ship.is_inland_waterway)}
                                currentDisplayName={formatTriBool(ship.is_inland_waterway)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update Inland Waterway Flag"
                                defaultReason="Updated inland waterway status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.is_inland_waterway)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Ballast Water Tanks</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-bwm-tanks-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="has_ballast_water_tanks"
                                fieldLabel="Ballast Water Tanks"
                                currentValue={ship.has_ballast_water_tanks == null ? '' : String(ship.has_ballast_water_tanks)}
                                currentDisplayName={formatTriBool(ship.has_ballast_water_tanks)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update Ballast Water Tanks Flag"
                                defaultReason="Updated ballast water tanks status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.has_ballast_water_tanks)
                            )}
                          </dd>
                        </div>
                        <div mix={propertyCellStyle}>
                          <dt mix={propertyLabelStyle}>Self-Propelled</dt>
                          <dd mix={propertyValueStyle}>
                            {canManageApplicability ? (
                              <InlineSelectDialogEditor
                                dialogId={`ship-self-propelled-${ship.id}`}
                                action={particularsAction}
                                csrf={csrf}
                                fieldName="is_self_propelled"
                                fieldLabel="Self-Propelled"
                                currentValue={ship.is_self_propelled == null ? '' : String(ship.is_self_propelled)}
                                currentDisplayName={formatTriBool(ship.is_self_propelled)}
                                emptyOptionLabel="-- Unknown --"
                                dialogTitle="Update Self-Propelled Status"
                                defaultReason="Updated self-propelled propulsion status"
                                options={triBoolOptions}
                                hiddenFields={particularsHidden}
                              />
                            ) : (
                              formatTriBoolStatic(ship.is_self_propelled)
                            )}
                          </dd>
                        </div>
                      </dl>
                    </div>
                  </div>
                </details>
              </section>
    )
  }
}

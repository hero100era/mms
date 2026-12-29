export interface ShipConditionTypeOption {
  value: string
  label: string
  example: string
  group: 'Vessel & Flag' | 'Tonnage & Length' | 'Dates & Age' | 'Class & Breakdown' | 'Statutory & Operations'
}

export const SHIP_CONDITION_OPERATORS = ['eq', 'neq', 'in', 'not_in'] as const

/**
 * Canonical 32-type ship applicability condition catalog shared across:
 * - Certificate Applicability Rules (/admin/applicability-rules)
 * - Checklist Section & Item Conditions (/admin/checklist-templates)
 * - Retroactive Requirement Conditions (/admin/retroactive-requirements)
 * - Class Admission Standing Rules (/admin/admission-rules)
 *
 * Mirrors private.validate_condition_definition & private.evaluate_ship_condition.
 */
export const SHIP_CONDITION_TYPE_OPTIONS: ReadonlyArray<ShipConditionTypeOption> = [
  // Vessel & Flag
  { value: 'vessel_type_iacs', label: 'IACS vessel type', example: 'OT, CT, BC, GT', group: 'Vessel & Flag' },
  { value: 'vessel_type_mms', label: 'MMS vessel type', example: 'OC, BC, OT', group: 'Vessel & Flag' },
  { value: 'flag_code', label: 'Flag code', example: 'PA, LR, SG', group: 'Vessel & Flag' },

  // Tonnage & Length
  { value: 'gt_gte', label: 'Gross Tonnage >=', example: '400 or 500', group: 'Tonnage & Length' },
  { value: 'gt_lt', label: 'Gross Tonnage <', example: '500', group: 'Tonnage & Length' },
  { value: 'dwt_gte', label: 'Deadweight >= (t)', example: '5000', group: 'Tonnage & Length' },
  { value: 'dwt_lt', label: 'Deadweight < (t)', example: '5000', group: 'Tonnage & Length' },
  { value: 'length_gte', label: 'Length >= (m)', example: '24', group: 'Tonnage & Length' },
  { value: 'length_lt', label: 'Length < (m)', example: '24', group: 'Tonnage & Length' },
  { value: 'length_oa_gte', label: 'Length OA >= (m)', example: '100', group: 'Tonnage & Length' },
  { value: 'length_oa_lt', label: 'Length OA < (m)', example: '100', group: 'Tonnage & Length' },

  // Dates & Age
  { value: 'keel_laid_on_or_after', label: 'Keel laid on or after (date)', example: '2017-09-08', group: 'Dates & Age' },
  { value: 'keel_laid_before', label: 'Keel laid before (date)', example: '2017-09-08', group: 'Dates & Age' },
  { value: 'contract_date_on_or_after', label: 'Contract date on or after (date)', example: '2020-01-01', group: 'Dates & Age' },
  { value: 'contract_date_before', label: 'Contract date before (date)', example: '2020-01-01', group: 'Dates & Age' },
  { value: 'build_date_on_or_after', label: 'Build date on or after (date)', example: '2015-01-01', group: 'Dates & Age' },
  { value: 'build_date_before', label: 'Build date before (date)', example: '2015-01-01', group: 'Dates & Age' },
  { value: 'ship_age_gte', label: 'Ship age >= (years)', example: '15', group: 'Dates & Age' },
  { value: 'ship_age_lt', label: 'Ship age < (years)', example: '15', group: 'Dates & Age' },

  // Class & Breakdown
  { value: 'certificate_code', label: 'Active certificate code', example: 'CL, IOPP, SAFCON', group: 'Class & Breakdown' },
  { value: 'notation_code', label: 'Class notation code', example: 'HSC, ESP, AUT_UMS', group: 'Class & Breakdown' },
  { value: 'space_type', label: 'Ship breakdown space type', example: 'CARGO_HOLD, BALLAST_TANK', group: 'Class & Breakdown' },
  { value: 'equipment_type', label: 'Ship breakdown equipment type', example: 'BWMS, EGCS, OWS', group: 'Class & Breakdown' },

  // Statutory & Operations
  { value: 'is_international_voyage', label: 'International voyage (boolean)', example: 'true / false', group: 'Statutory & Operations' },
  { value: 'is_commercial', label: 'Commercial service (boolean)', example: 'true / false', group: 'Statutory & Operations' },
  { value: 'is_inland_waterway', label: 'Inland waterway (boolean)', example: 'true / false', group: 'Statutory & Operations' },
  { value: 'max_passengers_gt', label: 'Max passengers >', example: '12', group: 'Statutory & Operations' },
  { value: 'max_passengers_lte', label: 'Max passengers <=', example: '12', group: 'Statutory & Operations' },
  { value: 'certified_persons_gt', label: 'Certified persons >', example: '15', group: 'Statutory & Operations' },
  { value: 'has_ballast_water_tanks', label: 'Has ballast water tanks (boolean)', example: 'true / false', group: 'Statutory & Operations' },
  { value: 'is_self_propelled', label: 'Self-propelled vessel (boolean)', example: 'true / false', group: 'Statutory & Operations' },
  { value: 'propulsion_power_kw_gt', label: 'Propulsion power > (kW)', example: '130', group: 'Statutory & Operations' },
]

export const SHIP_CONDITION_TYPE_VALUES: ReadonlyArray<string> = SHIP_CONDITION_TYPE_OPTIONS.map((o) => o.value)

export const SHIP_CONDITION_TYPE_GROUPS: ReadonlyArray<{
  group: ShipConditionTypeOption['group']
  options: ReadonlyArray<ShipConditionTypeOption>
}> = (
  [
    'Vessel & Flag',
    'Tonnage & Length',
    'Dates & Age',
    'Class & Breakdown',
    'Statutory & Operations',
  ] as const
).map((group) => ({
  group,
  options: SHIP_CONDITION_TYPE_OPTIONS.filter((opt) => opt.group === group),
}))

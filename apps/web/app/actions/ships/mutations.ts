import type { PgrstClient } from '@mms/pgrst-client'
import type { ShipPartyAffiliationInput } from './types.ts'

export async function createShip(
  client: PgrstClient,
  input: {
    imoNumber: string
    name: string
    previousNames: string
    flagCode: string
    typeIacs: string
    typeMms: string
    typeOther: string
    status: string
    administrationType: string
    previousSociety: string
    dualClass: string
    classStatus: string
    classEntryDate: string | null
    grossTonnage: number | null
    netTons: number | null
    nationalTons: number | null
    deadweight: number | null
    lightShip: number | null
    ballastCapacity: number | null
    equipmentNumber: number | null
    length: number | null
    lengthOa: number | null
    lengthBp: number | null
    mouldedBreadth: number | null
    mouldedDepth: number | null
    mouldedDraft: number | null
    designDraft: number | null
    buildYear: number | null
    buildDate: string | null
    contractDate: string | null
    keelLaidDate: string | null
    commissioningDate: string | null
    portOfRegistry: string
    dateOfRegistry: string | null
    registryNumber: string
    officialNumber: string
    callSign: string
    signalLetter: string
    mmsiNumber: string
    parties: ShipPartyAffiliationInput[]
    responsibleOfficeUnitId: string | null
  },
): Promise<string> {
  return client.rpc('ship_create', {
    p_imo_number: input.imoNumber,
    p_name: input.name,
    p_previous_names: input.previousNames || null,
    p_flag_code: input.flagCode,
    p_type_iacs: input.typeIacs,
    p_type_mms: input.typeMms,
    p_type_other: input.typeOther || null,
    p_status: input.status,
    p_administration_type: input.administrationType,
    p_previous_society: input.previousSociety || null,
    p_dual_class: input.dualClass || null,
    p_class_status: input.classStatus || null,
    p_class_entry_date: input.classEntryDate,
    p_gross_tonnage: input.grossTonnage,
    p_net_tons: input.netTons,
    p_national_tons: input.nationalTons,
    p_deadweight: input.deadweight,
    p_light_ship: input.lightShip,
    p_ballast_capacity: input.ballastCapacity,
    p_equipment_number: input.equipmentNumber,
    p_length: input.length,
    p_length_oa: input.lengthOa,
    p_length_bp: input.lengthBp,
    p_moulded_breadth: input.mouldedBreadth,
    p_moulded_depth: input.mouldedDepth,
    p_moulded_draft: input.mouldedDraft,
    p_design_draft: input.designDraft,
    p_build_year: input.buildYear,
    p_build_date: input.buildDate,
    p_contract_date: input.contractDate,
    p_keel_laid_date: input.keelLaidDate,
    p_commissioning_date: input.commissioningDate,
    p_port_of_registry: input.portOfRegistry || null,
    p_date_of_registry: input.dateOfRegistry,
    p_registry_number: input.registryNumber || null,
    p_official_number: input.officialNumber || null,
    p_call_sign: input.callSign || null,
    p_signal_letter: input.signalLetter || null,
    p_mmsi_number: input.mmsiNumber || null,
    p_parties: input.parties,
    p_responsible_office_unit_id: input.responsibleOfficeUnitId,
  })
}

export async function setShipResponsibleOffice(
  client: PgrstClient,
  shipId: string,
  officeUnitId: string | null,
  reason: string,
): Promise<void> {
  await client.rpc('ship_set_responsible_office', {
    p_ship_id: shipId,
    p_responsible_office_unit_id: officeUnitId,
    p_reason: reason,
  })
}

export type ShipClassificationSocietyField = 'classed_by' | 'previous_society' | 'dual_class'

export async function setShipClassificationSociety(
  client: PgrstClient,
  shipId: string,
  field: ShipClassificationSocietyField,
  societyCode: string | null,
  reason: string,
): Promise<void> {
  await client.rpc('ship_set_classification_society', {
    p_ship_id: shipId,
    p_field: field,
    p_society_code: societyCode,
    p_reason: reason,
  })
}

export async function createShipCertificate(
  client: PgrstClient,
  input: {
    shipId: string
    certCode: string
    issueDate: string
    issuingSocietyCode: string
    status: string
    validityType: string
    category: string
    internalCategory: string
    expiryDate: string | null
    extendedDate: string | null
    description: string | null
    remarks: string | null
  },
): Promise<string> {
  return client.rpc('ship_certificate_create', {
    p_ship_id: input.shipId,
    p_cert_code: input.certCode,
    p_issue_date: input.issueDate,
    p_issuing_society_code: input.issuingSocietyCode,
    p_status: input.status,
    p_validity_type: input.validityType,
    p_category: input.category,
    p_internal_category: input.internalCategory,
    p_expiry_date: input.expiryDate,
    p_extended_date: input.extendedDate,
    p_description: input.description,
    p_remarks: input.remarks,
  })
}

export async function createShipSurveyAudit(
  client: PgrstClient,
  input: {
    shipId: string
    lastHeldDate: string
    placeHeld: string
    certificateId: string | null
    surveyCatalogId: number | null
    description: string | null
    nextDueDate: string | null
    rangeFromDate: string | null
    rangeToDate: string | null
    postponementDate: string | null
    scheduleStatus: string | null
  },
): Promise<string> {
  return client.rpc('ship_survey_audit_create', {
    p_ship_id: input.shipId,
    p_last_held_date: input.lastHeldDate,
    p_place_held: input.placeHeld,
    p_certificate_id: input.certificateId,
    p_survey_catalog_id: input.surveyCatalogId,
    p_description: input.description,
    p_next_due_date: input.nextDueDate,
    p_range_from_date: input.rangeFromDate,
    p_range_to_date: input.rangeToDate,
    p_postponement_date: input.postponementDate,
    p_schedule_status: input.scheduleStatus,
  })
}

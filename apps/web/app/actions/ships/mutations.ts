import type { PgrstClient } from '@mms/pgrst-client'
import type { ShipPartyAffiliationInput } from './types.ts'

export async function createShip(
  client: PgrstClient,
  input: {
    imoNumber: string
    name: string
    flagCode: string
    typeIacs: string
    typeMms: string
    status: string
    administrationType: string
    classedBy: string
    classStatus: string
    mainClass: string
    grossTonnage: number | null
    deadweight: number | null
    buildYear: number | null
    portOfRegistry: string
    callSign: string
    mmsiNumber: string
    responsibleMtsUnitId: string | null
    parties: ShipPartyAffiliationInput[]
    responsibleOfficeUnitId: string | null
  },
): Promise<string> {
  return client.rpc('ship_create', {
    p_imo_number: input.imoNumber,
    p_name: input.name,
    p_flag_code: input.flagCode,
    p_type_iacs: input.typeIacs,
    p_type_mms: input.typeMms,
    p_status: input.status,
    p_administration_type: input.administrationType,
    p_classed_by: input.classedBy || null,
    p_class_status: input.classStatus || null,
    p_main_class: input.mainClass || null,
    p_gross_tonnage: input.grossTonnage,
    p_deadweight: input.deadweight,
    p_build_year: input.buildYear,
    p_port_of_registry: input.portOfRegistry || null,
    p_call_sign: input.callSign || null,
    p_mmsi_number: input.mmsiNumber || null,
    p_responsible_mts_unit_id: input.responsibleMtsUnitId,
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

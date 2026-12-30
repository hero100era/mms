import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type {
  CertificateTypeRow,
  FlagCertMatrixRow,
  ShipApplicabilityDecisionRow,
  ShipCertificateRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import { addMonthsClampedIso, buildCertificateTypeOptionGroups, getCertificateDraftWarnings, certificateActionMeta } from './certificate-helpers.ts'

const SAMPLE_CERT_TYPES: CertificateTypeRow[] = [
  { code: 'CL', description: 'Classification', convention_code: null, flag_code: null, is_statutory: false },
  { code: 'SC', description: 'Cargo Ships Safety Construction', convention_code: 'SOLAS', flag_code: null, is_statutory: true },
  { code: 'SE', description: 'Cargo Ships Safety Equipment', convention_code: 'SOLAS', flag_code: null, is_statutory: true },
  { code: 'LL', description: 'International Convention on Load Lines', convention_code: 'LOAD_LINES', flag_code: null, is_statutory: true },
  { code: 'PSS', description: 'Passenger Ships Safety', convention_code: 'SOLAS', flag_code: null, is_statutory: true },
  { code: 'IGC', description: 'Fitness for the Carriage of Liquefied Gases in Bulk', convention_code: 'SOLAS', flag_code: null, is_statutory: true },
  { code: 'SMC', description: 'Safety Management - Vessel', convention_code: 'ISM', flag_code: null, is_statutory: true },
  { code: 'ISO9001', description: 'Quality management systems', convention_code: null, flag_code: null, is_statutory: false },
  { code: 'PA-NSC', description: 'Panama National Safety Certificate', convention_code: null, flag_code: 'PA', is_statutory: true },
  { code: 'LR-NSC', description: 'Liberia National Safety Certificate', convention_code: null, flag_code: 'LR', is_statutory: true },
]

function makeMatrix(overrides: Partial<FlagCertMatrixRow> & { cert_code: string; flag_code: string }): FlagCertMatrixRow {
  return {
    id: `m-${overrides.cert_code}`,
    instrument_id: 'inst-1',
    instrument_reference_no: 'RO-PA-2026',
    instrument_status: 'active',
    cert_description: overrides.cert_code,
    convention_code: 'SOLAS',
    document_outcome_code: 'FULL_TERM',
    document_outcome_name: 'Full Term',
    full_term_auth: 'full',
    short_term_auth: 'full',
    conditional_auth: 'full',
    endorse_auth: 'full',
    extend_auth: 'full',
    exemption_auth: 'none',
    template_code: null,
    max_validity_months: 60,
    ship_type_iacs: null,
    min_gt: null,
    max_gt: null,
    notes: null,
    updated_at: '2026-01-01T00:00:00Z',
    ...overrides,
  }
}

function makeDecision(
  target_code: string,
  decision: ShipApplicabilityDecisionRow['decision'],
): ShipApplicabilityDecisionRow {
  return {
    id: `dec-${target_code}`,
    assessment_id: 'ass-1',
    target_kind: 'certificate',
    target_code,
    decision,
    delegation_route: null,
    reason_code: null,
    explanation: null,
    clause_reference: null,
    missing_inputs: [],
    materialized_survey_cycle_id: null,
    materialized_survey_audit_id: null,
    created_at: '2026-01-01T00:00:00Z',
    updated_at: '2026-01-01T00:00:00Z',
  }
}

describe('buildCertificateTypeOptionGroups', () => {
  it('filters out other-flag national certs, audit certs on survey jobs, and NOT_APPLICABLE certs while grouping by scope and delegation', () => {
    let surveyCatalog = [
      { id: 10, code: 'SC-A', name: 'SC Annual', item_kind: 'survey', certificate_type_code: 'SC' },
      { id: 20, code: 'SMC-I', name: 'SMC Initial', item_kind: 'audit', certificate_type_code: 'SMC' },
    ] as SurveyAuditCatalogRow[]

    let shipCertificates = [
      { id: 'c1', cert_code: 'CL', is_active: true },
    ] as ShipCertificateRow[]

    let shipSurveyAudits = [
      { id: 'sa1', certificate_type_code: 'SC', survey_catalog_id: 10 },
    ] as ShipSurveyAuditRow[]

    let groups = buildCertificateTypeOptionGroups({
      certificateTypes: SAMPLE_CERT_TYPES,
      shipFlagCode: 'PA',
      jobType: 'survey',
      surveyLines: [
        {
          id: 'sl1',
          surveyAuditId: 'sa1',
          surveyCatalogId: 10,
          description: 'SC Annual',
          executionStatus: 'pending',
          dueDate: null,
          postponementDate: null,
          windowFrom: null,
          windowTo: null,
          creditPeriodical: true,
        },
      ],
      surveyCatalog,
      shipSurveyAudits,
      shipCertificates,
      applicabilityDecisions: [
        makeDecision('SC', 'REQUIRED'),
        makeDecision('SE', 'REQUIRED'),
        makeDecision('LL', 'CONDITIONAL'),
        makeDecision('PA-NSC', 'REQUIRED'),
        makeDecision('PSS', 'NOT_APPLICABLE'),
        makeDecision('IGC', 'NOT_APPLICABLE'),
      ],
      flagCertMatrices: [
        makeMatrix({ flag_code: 'PA', cert_code: 'SC', full_term_auth: 'full' }),
        makeMatrix({ flag_code: 'PA', cert_code: 'SE', full_term_auth: 'admin_only', short_term_auth: 'admin_only', document_outcome_code: 'SURVEY_RECOMMENDATION' }),
        makeMatrix({ flag_code: 'PA', cert_code: 'LL', full_term_auth: 'none', short_term_auth: 'none', conditional_auth: 'none' }),
        makeMatrix({ flag_code: 'PA', cert_code: 'PA-NSC', full_term_auth: 'case_by_case', short_term_auth: 'case_by_case' }),
      ],
    })

    let allCodes = groups.flatMap((g) => g.options.map((o) => o.code))
    assert.ok(!allCodes.includes('LR-NSC'), 'must exclude other-flag national cert')
    assert.ok(!allCodes.includes('SMC'), 'must exclude ISM audit cert on survey job')
    assert.ok(!allCodes.includes('ISO9001'), 'must exclude ISO cert on survey job')
    assert.ok(!allCodes.includes('PSS'), 'must exclude NOT_APPLICABLE passenger cert')
    assert.ok(!allCodes.includes('IGC'), 'must exclude NOT_APPLICABLE gas carrier cert')

    assert.equal(groups[0]?.label, "In This Job's Scope")
    assert.deepEqual(groups[0]?.options.map((o) => o.code), ['SC'])

    assert.equal(groups[1]?.label, 'Applicable & Authorized for Vessel')
    assert.deepEqual(groups[1]?.options.map((o) => o.code), ['CL', 'SE', 'PA-NSC'])
    assert.match(groups[1]!.options[1]!.label, /Admin Only \/ Recommendation/)
    assert.match(groups[1]!.options[2]!.label, /PA National/)
    assert.match(groups[1]!.options[2]!.label, /Case-by-Case/)

    assert.equal(groups[2]?.label, 'Other Catalog Types (Unscoped / Ad-hoc)')
    assert.deepEqual(groups[2]?.options.map((o) => o.code), ['LL'])
    assert.match(groups[2]!.options[0]!.label, /Not Delegated/)
  })

  it('scopes audit jobs to audit/MS certificates and preserves currently staged code on edit', () => {
    let groups = buildCertificateTypeOptionGroups({
      certificateTypes: SAMPLE_CERT_TYPES,
      shipFlagCode: 'PA',
      jobType: 'audit',
      preserveCode: 'LR-NSC',
    })

    let allCodes = groups.flatMap((g) => g.options.map((o) => o.code))
    assert.ok(allCodes.includes('SMC'))
    assert.ok(allCodes.includes('ISO9001'))
    assert.ok(allCodes.includes('LR-NSC'), 'must preserve currently staged code when editing')
    assert.ok(!allCodes.includes('SC'), 'must exclude technical survey certs on audit job')
  })
})

describe('addMonthsClampedIso', () => {
  it('clamps month-end dates without overflowing like Date.UTC', () => {
    assert.equal(addMonthsClampedIso('2026-11-30', 3), '2027-02-28')
    assert.equal(addMonthsClampedIso('2026-09-30', 5), '2027-02-28')
    assert.equal(addMonthsClampedIso('2027-11-30', 3), '2028-02-29')
  })
})

describe('getCertificateDraftWarnings', () => {
  const baseLine = {
    id: 'cl-1',
    certificateNo: 1,
    refCertificateId: null,
    actionCode: 'I',
    certCode: 'CL',
    validityType: 'F',
    category: 'IC',
    description: null,
    issueDate: '2026-12-27',
    expiryDate: '2027-03-27',
    extendedDate: null,
    surveyAuditId: null,
    issuedOnboardAt: null,
    lineStatus: 'active' as const,
  }

  it('requires linked survey completion only for I/RI actions', () => {
    const sa = { id: 'sa-1', completed_for_cycle: false, obligation_kind: 'annual', window_to: '2027-05-01', due_date: '2027-02-01' } as unknown as ShipSurveyAuditRow
    const warnI = getCertificateDraftWarnings({
      line: { ...baseLine, actionCode: 'I', surveyAuditId: 'sa-1' },
      surveyLines: [],
      shipSurveyAudits: [sa],
      referenceDate: '2026-12-27',
    })
    assert.ok(warnI.some((w) => w.code === 'linked_survey_not_completed'))

    const warnEn = getCertificateDraftWarnings({
      line: { ...baseLine, actionCode: 'EN', surveyAuditId: 'sa-1' },
      surveyLines: [],
      shipSurveyAudits: [sa],
      referenceDate: '2026-12-27',
    })
    assert.ok(!warnEn.some((w) => w.code === 'linked_survey_not_completed'))

    const warnCompletedSa = getCertificateDraftWarnings({
      line: { ...baseLine, actionCode: 'RI', surveyAuditId: 'sa-1' },
      surveyLines: [],
      shipSurveyAudits: [{ ...sa, completed_for_cycle: true }],
      referenceDate: '2026-12-27',
    })
    assert.ok(!warnCompletedSa.some((w) => w.code === 'linked_survey_not_completed'))
  })

  it('flags future issue date and job completion date against reference date', () => {
    const warnings = getCertificateDraftWarnings({
      line: { ...baseLine, issueDate: '2026-12-28' },
      surveyLines: [],
      shipSurveyAudits: [],
      jobCompletedDate: '2026-12-29',
      referenceDate: '2026-12-27',
    })
    assert.ok(warnings.some((w) => w.code === 'certificate_issue_date_in_future'))
    assert.ok(warnings.some((w) => w.code === 'job_completed_date_in_future'))
  })

  it('enforces 5m (I/S), 3m (C), and non-renewal FT window due caps', () => {
    const warnS = getCertificateDraftWarnings({
      line: { ...baseLine, validityType: 'S', issueDate: '2026-09-30', expiryDate: '2027-03-01' },
      surveyLines: [],
      shipSurveyAudits: [],
      referenceDate: '2026-12-27',
    })
    assert.ok(warnS.some((w) => w.code === 'certificate_expiry_exceeds_5_months'))

    const warnC = getCertificateDraftWarnings({
      line: { ...baseLine, validityType: 'C', issueDate: '2026-11-30', expiryDate: '2027-03-01' },
      surveyLines: [],
      shipSurveyAudits: [],
      referenceDate: '2026-12-27',
    })
    assert.ok(warnC.some((w) => w.code === 'certificate_expiry_exceeds_3_months'))

    const annualSa = { id: 'sa-a', completed_for_cycle: true, obligation_kind: 'annual', window_to: '2027-03-01', due_date: '2027-01-01' } as unknown as ShipSurveyAuditRow
    const warnF = getCertificateDraftWarnings({
      line: { ...baseLine, validityType: 'F', surveyAuditId: 'sa-a', expiryDate: '2027-03-02' },
      surveyLines: [],
      shipSurveyAudits: [annualSa],
      referenceDate: '2026-12-27',
    })
    assert.ok(warnF.some((w) => w.code === 'certificate_expiry_after_window_due'))

    const renewalSa = { id: 'sa-r', completed_for_cycle: true, obligation_kind: 'renewal', window_to: '2027-03-01', due_date: '2027-03-01' } as unknown as ShipSurveyAuditRow
    const okRenewal = getCertificateDraftWarnings({
      line: { ...baseLine, validityType: 'F', surveyAuditId: 'sa-r', expiryDate: '2032-03-01' },
      surveyLines: [],
      shipSurveyAudits: [renewalSa],
      referenceDate: '2026-12-27',
    })
    assert.ok(!okRenewal.some((w) => w.code === 'certificate_expiry_after_window_due'))
  })

  it('blocks unlinked I/RI cert when matching cert_code survey in current job is incomplete, even if prior cycle was completed', () => {
    const llAudit = {
      id: 'sa-ll',
      certificate_type_code: 'LL',
      completed_for_cycle: true,
      last_completed_job_id: 'prev-job-1',
      obligation_kind: 'annual',
      window_to: '2027-05-01',
      due_date: '2027-02-01',
    } as unknown as ShipSurveyAuditRow
    const stagedIncomplete = [{
      id: 'sl-1',
      surveyAuditId: 'sa-ll',
      surveyCatalogId: null,
      executionStatus: 'in_progress',
    }] as unknown as Parameters<typeof getCertificateDraftWarnings>[0]['surveyLines']

    const blocked = getCertificateDraftWarnings({
      line: { ...baseLine, certCode: 'LL', actionCode: 'I', surveyAuditId: null },
      surveyLines: stagedIncomplete,
      shipSurveyAudits: [llAudit],
      referenceDate: '2026-12-27',
    })
    assert.ok(blocked.some((w) => w.code === 'linked_survey_not_completed'))

    const stagedCompleted = [{
      id: 'sl-1',
      surveyAuditId: 'sa-ll',
      surveyCatalogId: null,
      executionStatus: 'completed',
    }] as unknown as Parameters<typeof getCertificateDraftWarnings>[0]['surveyLines']

    const okCurrent = getCertificateDraftWarnings({
      line: { ...baseLine, certCode: 'LL', actionCode: 'I', surveyAuditId: null },
      surveyLines: stagedCompleted,
      shipSurveyAudits: [llAudit],
      referenceDate: '2026-12-27',
    })
    assert.ok(!okCurrent.some((w) => w.code === 'linked_survey_not_completed'))
  })

  it('allows follow-up job I/RI cert with no staged survey when prior job completed it, and blocks TOCA with no prior completion', () => {
    const llCatalog = [{ id: 10, code: 'LL-R', certificate_type_code: 'LL' }] as unknown as SurveyAuditCatalogRow[]
    const neverCompleted = {
      id: 'sa-ll-new',
      certificate_type_code: 'LL',
      completed_for_cycle: false,
      last_completed_job_id: null,
      obligation_kind: 'renewal',
    } as unknown as ShipSurveyAuditRow
    const completedInPrevJob = {
      ...neverCompleted,
      last_completed_job_id: 'job-prev-1',
    } as unknown as ShipSurveyAuditRow

    const blockedToca = getCertificateDraftWarnings({
      line: { ...baseLine, certCode: 'LL', actionCode: 'I', surveyAuditId: null },
      surveyLines: [],
      shipSurveyAudits: [neverCompleted],
      surveyCatalog: llCatalog,
      referenceDate: '2026-12-27',
    })
    assert.ok(blockedToca.some((w) => w.code === 'linked_survey_not_completed'))

    const okFollowUp = getCertificateDraftWarnings({
      line: { ...baseLine, certCode: 'LL', actionCode: 'RI', surveyAuditId: null },
      surveyLines: [],
      shipSurveyAudits: [completedInPrevJob],
      surveyCatalog: llCatalog,
      referenceDate: '2026-12-27',
    })
    assert.ok(!okFollowUp.some((w) => w.code === 'linked_survey_not_completed'))
  })
})

describe('TM Conditional prohibition & REG external certificate validation', () => {
  let baseLine = {
    id: 'cl-tm-1',
    certificateNo: 1001,
    refCertificateId: null,
    actionCode: 'I',
    certCode: 'TM',
    validityType: 'I',
    category: 'IC',
    internalCategory: 'ST',
    description: null,
    issueDate: '2026-06-01',
    expiryDate: '2026-09-01',
    extendedDate: null,
    issuedOnboardAt: null,
  }
  it('labels REG action as Registered', () => {
    assert.deepEqual(certificateActionMeta('REG'), { label: 'Registered', tone: 'info' })
  })

  it('rejects Conditional (C) validity for International Tonnage Certificate (TM)', () => {
    let warnings = getCertificateDraftWarnings({
      line: {
        ...baseLine,
        certCode: 'TM',
        actionCode: 'I',
        validityType: 'C',
        expiryDate: '2026-08-01',
      },
      surveyLines: [],
      shipSurveyAudits: [],
      surveyCatalog: [],
      referenceDate: '2026-06-01',
    })
    assert.ok(warnings.some((w) => w.code === 'tm_conditional_not_permitted'))
  })

  it('requires external issuer and <= 3m expiry for REG TM without requiring a completed survey', () => {
    let missingIssuer = getCertificateDraftWarnings({
      line: {
        ...baseLine,
        certCode: 'TM',
        actionCode: 'REG',
        validityType: 'S',
        expiryDate: '2026-08-15',
        issuingSocietyCode: null,
      },
      surveyLines: [],
      shipSurveyAudits: [],
      surveyCatalog: [{ id: 99, code: 'TM-I', certificate_type_code: 'TM' } as any],
      referenceDate: '2026-06-01',
    })
    assert.ok(missingIssuer.some((w) => w.code === 'registered_certificate_requires_external_issuer'))
    assert.ok(!missingIssuer.some((w) => w.code === 'linked_survey_not_completed'))

    let tooLong = getCertificateDraftWarnings({
      line: {
        ...baseLine,
        certCode: 'TM',
        actionCode: 'REG',
        validityType: 'S',
        expiryDate: '2026-10-01',
        issuingSocietyCode: 'LR',
      },
      surveyLines: [],
      shipSurveyAudits: [],
      surveyCatalog: [],
      referenceDate: '2026-06-01',
    })
    assert.ok(tooLong.some((w) => w.code === 'tm_carryover_exceeds_3_months'))

    let validReg = getCertificateDraftWarnings({
      line: {
        ...baseLine,
        certCode: 'TM',
        actionCode: 'REG',
        validityType: 'S',
        expiryDate: '2026-09-01',
        issuingSocietyCode: 'LR',
      },
      surveyLines: [],
      shipSurveyAudits: [],
      surveyCatalog: [{ id: 99, code: 'TM-I', certificate_type_code: 'TM' } as any],
      referenceDate: '2026-06-01',
    })
    assert.equal(validReg.length, 0)
  })
})

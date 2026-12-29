import { daysBetween } from '../../../../../lib/format/date.ts'
import type {
  CertificateTypeRow,
  FlagCertMatrixRow,
  ShipApplicabilityDecisionRow,
  ShipCertificateRow,
  ShipSurveyAuditRow,
  SurveyAuditCatalogRow,
} from '@mms/pgrst-client'
import type { badgeToneStyles } from '../../../../theme.ts'
import type { JobReportContent } from '../../types.ts'


export function certificateActionMeta(code: string | null | undefined): {
  label: string
  tone: keyof typeof badgeToneStyles
} {
  switch (code) {
    case 'I':
      return { label: 'Issued', tone: 'success' }
    case 'RI':
      return { label: 'Reissued', tone: 'info' }
    case 'REG':
      return { label: 'Registered', tone: 'info' }
    case 'EN':
      return { label: 'Endorsed', tone: 'success' }
    case 'S':
      return { label: 'Statement for Endorsement', tone: 'info' }
    case 'EX':
      return { label: 'Extended', tone: 'warn' }
    case 'W':
      return { label: 'Withdrawn', tone: 'danger' }
    default:
      return { label: code ?? '—', tone: 'neutral' }
  }
}

export function certificateValidityLabel(code: string | null | undefined): string {
  switch (code) {
    case 'F':
      return 'Full Term'
    case 'S':
      return 'Short Term'
    case 'I':
      return 'Interim'
    case 'C':
      return 'Conditional'
    default:
      return code ?? '—'
  }
}

export function certificateInternalCategoryLabel(code: string | null | undefined): string {
  switch (code) {
    case 'CL':
      return 'Classification'
    case 'ST':
      return 'Statutory'
    case 'SI':
      return 'Statement for Issue'
    case 'DoC':
      return 'Document of Compliance'
    case 'SoC':
      return 'Statement of Compliance'
    case 'OT':
      return 'Other'
    default:
      return code ?? ''
  }
}

export function vesselCertificateExpiryMeta(cert: ShipCertificateRow): {
  label: string
  tone: keyof typeof badgeToneStyles
} | null {
  let today = new Date().toISOString().slice(0, 10)
  let ext = cert.extended_date?.slice(0, 10) ?? null
  let exp = cert.expiry_date?.slice(0, 10) ?? null
  let eff = ext ?? exp
  if (!eff) return null
  if (today > eff) return { label: 'Expired', tone: 'danger' }
  if (ext && (!exp || ext > exp)) return { label: 'Extended', tone: 'info' }
  let daysLeft = Math.ceil((Date.parse(`${eff}T00:00:00Z`) - Date.parse(`${today}T00:00:00Z`)) / 86400000)
  if (daysLeft <= 90) return { label: `Expiring (${daysLeft}d)`, tone: 'warn' }
  return { label: 'Valid', tone: 'success' }
}

export interface EndorsementSlotOption {
  value: string
  label: string
  kind: string
  anniversaryIndex: number | null
}

export function formatEndorsementSlotLabel(
  kind: string | null | undefined,
  anniversaryIndex: number | null | undefined,
): string | null {
  if (!kind) return null
  let k = kind.toLowerCase()
  if (k === 'annual') return anniversaryIndex ? `Y${anniversaryIndex} · Annual` : 'Annual'
  if (k === 'intermediate') return anniversaryIndex ? `Y${anniversaryIndex} · Intermediate` : 'Intermediate'
  if (k === 'periodical') return anniversaryIndex ? `Y${anniversaryIndex} · Periodical` : 'Periodical'
  if (k === 'bottom') return 'Bottom / Dry-Dock'
  if (k === 'extension') return 'Extension (PR1C / SOLAS)'
  if (k === 'statement') return 'Statement for Endorsement'
  return kind
}

export function addMonthsClampedIso(
  dateStr: string | null | undefined,
  months: number,
): string | undefined {
  if (!dateStr) return undefined
  let m = /^(\d{4})-(\d{2})-(\d{2})/.exec(dateStr)
  if (!m) return undefined
  let year = Number(m[1])
  let monthIndex = Number(m[2]) - 1 + months
  let targetYear = year + Math.floor(monthIndex / 12)
  let targetMonthIndex = ((monthIndex % 12) + 12) % 12
  let lastDay = new Date(Date.UTC(targetYear, targetMonthIndex + 1, 0)).getUTCDate()
  let clampedDay = Math.min(Number(m[3]), lastDay)
  let dt = new Date(Date.UTC(targetYear, targetMonthIndex, clampedDay))
  if (Number.isNaN(dt.getTime())) return undefined
  return dt.toISOString().slice(0, 10)
}

export function addThreeMonthsIso(dateStr: string | null | undefined): string | undefined {
  return addMonthsClampedIso(dateStr, 3)
}

export interface CertificateDraftWarning {
  code: string
  message: string
}

export function getCertificateDraftWarnings(params: {
  line: JobReportContent['certificateLines'][number]
  surveyLines: JobReportContent['surveyLines']
  shipSurveyAudits: ShipSurveyAuditRow[]
  surveyCatalog?: SurveyAuditCatalogRow[]
  jobCompletedDate?: string | null
  referenceDate?: string | null
}): CertificateDraftWarning[] {
  let { line, surveyLines, shipSurveyAudits, surveyCatalog = [], jobCompletedDate } = params
  if (line.lineStatus && line.lineStatus !== 'active') return []

  let warnings: CertificateDraftWarning[] = []
  let today = params.referenceDate?.slice(0, 10) || new Date().toISOString().slice(0, 10)
  let issueDate = line.issueDate?.slice(0, 10) ?? line.issuedOnboardAt?.slice(0, 10) ?? null
  let completedDate = jobCompletedDate?.slice(0, 10) ?? null
  let anchor = issueDate ?? completedDate ?? today

  let saById = new Map(shipSurveyAudits.map((a) => [a.id, a]))
  let catById = new Map(surveyCatalog.map((c) => [c.id, c]))
  let linkedSa = line.surveyAuditId ? saById.get(line.surveyAuditId) : undefined

  let certCodeForSurveyLine = (sl: JobReportContent['surveyLines'][number]): string | null => {
    let sa = sl.surveyAuditId ? saById.get(sl.surveyAuditId) : undefined
    let catId = sl.surveyCatalogId ?? sa?.survey_catalog_id ?? null
    let cat = catId != null ? catById.get(catId) : undefined
    return sa?.certificate_type_code ?? cat?.certificate_type_code ?? null
  }
  let certCodeForAudit = (sa: ShipSurveyAuditRow): string | null => {
    let cat = sa.survey_catalog_id != null ? catById.get(sa.survey_catalog_id) : undefined
    return sa.certificate_type_code ?? cat?.certificate_type_code ?? null
  }
  let isPriorCompleted = (sa: ShipSurveyAuditRow | undefined): boolean =>
    Boolean(sa && (sa.last_completed_job_id || sa.completed_for_cycle === true))

  // (a) Only for issue/reissue actions (I/RI):
  //   1. If a matching survey is staged in this job, it must be completed in this job.
  //   2. Otherwise, if this cert_code has a survey requirement, require a matching ship survey completed in a prior job.
  if (line.actionCode === 'I' || line.actionCode === 'RI') {
    if (line.surveyAuditId) {
      let stagedForLinked = surveyLines.filter((sl) => sl.surveyAuditId === line.surveyAuditId)
      if (stagedForLinked.length > 0) {
        if (!stagedForLinked.some((sl) => sl.executionStatus === 'completed')) {
          warnings.push({
            code: 'linked_survey_not_completed',
            message: 'Linked survey must be completed before onboard approval / issuing.',
          })
        }
      } else if (!isPriorCompleted(linkedSa)) {
        warnings.push({
          code: 'linked_survey_not_completed',
          message: 'Linked survey must be completed before onboard approval / issuing.',
        })
      }
    } else {
      let matchingStaged = surveyLines.filter((sl) => certCodeForSurveyLine(sl) === line.certCode)
      if (matchingStaged.length > 0) {
        if (!matchingStaged.some((sl) => sl.executionStatus === 'completed')) {
          warnings.push({
            code: 'linked_survey_not_completed',
            message: `Related ${line.certCode} survey in this job must be completed before onboard approval / issuing.`,
          })
        }
      } else {
        let matchingAudits = shipSurveyAudits.filter((sa) => certCodeForAudit(sa) === line.certCode)
        let hasCatalogRequirement = surveyCatalog.some((c) => c.certificate_type_code === line.certCode)
        if ((hasCatalogRequirement || matchingAudits.length > 0) && !matchingAudits.some(isPriorCompleted)) {
          warnings.push({
            code: 'linked_survey_not_completed',
            message: `A related ${line.certCode} survey must be completed before onboard approval / issuing.`,
          })
        }
      }
    }
  }

  // (a2) ITC 1969: Conditional (C) validity is not permitted for International Tonnage Certificate (TM).
  if ((line.actionCode === 'I' || line.actionCode === 'RI') && line.certCode === 'TM' && line.validityType === 'C') {
    warnings.push({
      code: 'tm_conditional_not_permitted',
      message:
        'TM cannot be issued as Conditional (C) under ITC 1969. Issue Interim/Short-Term (I/S) if authorized, Full-Term (F), or Register previous-flag TM (REG, max 3m).',
    })
  }

  // (a3) External registration (REG): require external issuer and enforce ITC 1969 Art. 10(3) 3-month ceiling for TM.
  if (line.actionCode === 'REG') {
    if (!line.issuingSocietyCode || !line.issuingSocietyCode.trim()) {
      warnings.push({
        code: 'registered_certificate_requires_external_issuer',
        message: 'Registered certificate (REG) must specify the external issuing society or Flag Administration.',
      })
    }
    if (line.certCode === 'TM') {
      let max3m = addMonthsClampedIso(anchor, 3)
      let expTm = line.expiryDate?.slice(0, 10) ?? null
      if (!expTm || (max3m && expTm > max3m)) {
        warnings.push({
          code: 'tm_carryover_exceeds_3_months',
          message: `Registered previous-flag TM (ITC 1969 Art. 10(3)) must specify an expiry date <= 3 months from ${anchor} (max ${max3m}).`,
        })
      }
    }
  }

  // (b) Issue date and job completion date <= reference today (UTC).
  if (issueDate && issueDate > today) {
    warnings.push({
      code: 'certificate_issue_date_in_future',
      message: `Issue date (${issueDate}) cannot be later than ${today}.`,
    })
  }
  if (completedDate && completedDate > today) {
    warnings.push({
      code: 'job_completed_date_in_future',
      message: `Job completion date (${completedDate}) cannot be later than ${today}.`,
    })
  }

  // (c) Expiry date caps by validity type (skip withdrawals and blank expiry dates).
  let exp = line.expiryDate?.slice(0, 10) ?? null
  if (line.actionCode !== 'W' && exp) {
    if (line.validityType === 'I' || line.validityType === 'S') {
      let max5m = addMonthsClampedIso(anchor, 5)
      if (max5m && exp > max5m) {
        warnings.push({
          code: 'certificate_expiry_exceeds_5_months',
          message: `Interim/Short-Term expiry exceeds 5 months from ${anchor} (max ${max5m}).`,
        })
      }
    } else if (line.validityType === 'C') {
      let max3m = addMonthsClampedIso(anchor, 3)
      if (max3m && exp > max3m) {
        warnings.push({
          code: 'certificate_expiry_exceeds_3_months',
          message: `Conditional expiry exceeds 3 months from ${anchor} (max ${max3m}).`,
        })
      }
    } else if (
      line.validityType === 'F' &&
      linkedSa &&
      linkedSa.obligation_kind !== 'renewal' &&
      linkedSa.obligation_kind !== 'audit_renewal'
    ) {
      let windowDue = linkedSa.window_to?.slice(0, 10) ?? linkedSa.due_date?.slice(0, 10) ?? null
      if (windowDue && exp > windowDue) {
        warnings.push({
          code: 'certificate_expiry_after_window_due',
          message: `Full-Term expiry is after linked window due date (${windowDue}).`,
        })
      }
    }
  }

  return warnings
}

export function computeAvailableEndorsementSlots(
  cert: ShipCertificateRow,
  stagedLines: JobReportContent['certificateLines'],
  excludeLineId?: string | null,
): EndorsementSlotOption[] {
  let profile = cert.endorsement_profile ?? 'none'
  if (cert.validity_type !== 'F' || profile === 'none') return []

  type Entry = { kind: string; idx: number | null }
  let existing: Entry[] = []
  for (let ce of cert.endorsements ?? []) {
    existing.push({ kind: ce.endorsementKind, idx: ce.anniversaryIndex })
  }
  for (let cl of stagedLines) {
    if (cl.id === excludeLineId) continue
    if (cl.refCertificateId !== cert.id || cl.actionCode !== 'EN' || cl.postedReportId) continue
    if (cl.lineStatus && cl.lineStatus !== 'active') continue
    if (cl.endorsementKind) {
      existing.push({ kind: cl.endorsementKind, idx: cl.anniversaryIndex ?? null })
    }
  }

  let takenYears = new Set<number>()
  let hasIntermediate = false
  let hasPeriodical = false
  let y2IsAnnual = false
  let y3IsAnnual = false
  for (let e of existing) {
    if ((e.kind === 'annual' || e.kind === 'intermediate' || e.kind === 'periodical') && e.idx) {
      takenYears.add(e.idx)
    }
    if (e.kind === 'intermediate') hasIntermediate = true
    if (e.kind === 'periodical') hasPeriodical = true
    if (e.kind === 'annual' && e.idx === 2) y2IsAnnual = true
    if (e.kind === 'annual' && e.idx === 3) y3IsAnnual = true
  }

  let options: EndorsementSlotOption[] = []
  if (profile === 'intermediate_1') {
    if (!hasIntermediate) {
      options.push({
        value: 'intermediate:',
        label: 'Intermediate Verification (2nd–3rd Anniversary Window)',
        kind: 'intermediate',
        anniversaryIndex: null,
      })
    }
    return options
  }

  for (let yr of [1, 2, 3, 4]) {
    if (takenYears.has(yr)) continue
    if (profile === 'annual_4') {
      options.push({ value: `annual:${yr}`, label: `Year ${yr} — Annual Survey`, kind: 'annual', anniversaryIndex: yr })
    } else if (profile === 'periodical_4') {
      options.push({ value: `periodical:${yr}`, label: `Year ${yr} — Periodical Survey`, kind: 'periodical', anniversaryIndex: yr })
    } else if (profile === 'annual_3_intermediate_1') {
      let blockAnnual = (yr === 3 && y2IsAnnual) || (yr === 2 && y3IsAnnual)
      if (!blockAnnual) {
        options.push({ value: `annual:${yr}`, label: `Year ${yr} — Annual Survey`, kind: 'annual', anniversaryIndex: yr })
      }
      if ((yr === 2 || yr === 3) && !hasIntermediate) {
        options.push({
          value: `intermediate:${yr}`,
          label: `Year ${yr} — Intermediate Survey`,
          kind: 'intermediate',
          anniversaryIndex: yr,
        })
      }
    } else if (profile === 'annual_3_periodical_1') {
      let blockAnnual = (yr === 3 && y2IsAnnual) || (yr === 2 && y3IsAnnual)
      if (!blockAnnual) {
        options.push({ value: `annual:${yr}`, label: `Year ${yr} — Annual Survey`, kind: 'annual', anniversaryIndex: yr })
      }
      if ((yr === 2 || yr === 3) && !hasPeriodical) {
        options.push({
          value: `periodical:${yr}`,
          label: `Year ${yr} — Periodical Survey`,
          kind: 'periodical',
          anniversaryIndex: yr,
        })
      }
    }
  }

  if (profile === 'annual_3_intermediate_1' && (cert.cert_code === 'CL' || cert.cert_code === 'SC')) {
    options.push({ value: 'bottom:', label: 'Bottom / Dry-Docking Endorsement', kind: 'bottom', anniversaryIndex: null })
  }
  return options
}

export function endorsementProgressSummary(
  cert: ShipCertificateRow,
): { chips: Array<{ label: string; filled: boolean; tone: 'success' | 'neutral' | 'info' }> } | null {
  let profile = cert.endorsement_profile ?? 'none'
  if (cert.validity_type !== 'F' || profile === 'none') return null

  let byYear = new Map<number, string>()
  let hasInt = false
  let hasExt = false
  for (let ce of cert.endorsements ?? []) {
    if (ce.endorsementKind === 'extension') hasExt = true
    if (ce.endorsementKind === 'intermediate') hasInt = true
    if (ce.anniversaryIndex && (ce.endorsementKind === 'annual' || ce.endorsementKind === 'intermediate' || ce.endorsementKind === 'periodical')) {
      byYear.set(ce.anniversaryIndex, ce.endorsementKind)
    }
  }

  let chips: Array<{ label: string; filled: boolean; tone: 'success' | 'neutral' | 'info' }> = []
  if (profile === 'intermediate_1') {
    chips.push({ label: hasInt ? 'Int ✓' : 'Int ○', filled: hasInt, tone: hasInt ? 'success' : 'neutral' })
  } else {
    for (let yr of [1, 2, 3, 4]) {
      let k = byYear.get(yr)
      if (k === 'intermediate') chips.push({ label: `Y${yr} Int ✓`, filled: true, tone: 'success' })
      else if (k === 'periodical') chips.push({ label: `Y${yr} Per ✓`, filled: true, tone: 'success' })
      else if (k === 'annual') chips.push({ label: `Y${yr} Ann ✓`, filled: true, tone: 'success' })
      else chips.push({ label: `Y${yr} ○`, filled: false, tone: 'neutral' })
    }
  }
  if (hasExt) {
    chips.push({ label: 'Ext', filled: true, tone: 'info' })
  }
  return { chips }
}

export function mapObligationToEndorsementKind(obligationKind: string | null | undefined): string | null {
  if (!obligationKind) return null
  let k = obligationKind.toLowerCase()
  if (k === 'annual') return 'annual'
  if (k === 'intermediate' || k === 'audit_intermediate') return 'intermediate'
  if (k === 'periodical') return 'periodical'
  return null
}

export function mapCatalogToEndorsementKind(cat: SurveyAuditCatalogRow): string | null {
  let t = cat.survey_audit_type_code
  if (t === 'A') return 'annual'
  if (t === 'In') return 'intermediate'
  if (t === 'P') return 'periodical'
  if (cat.code === 'CL-DS' || cat.code === 'CL-UWILD' || cat.code === 'SC-DS' || cat.code === 'SC-UWILD') {
    return 'bottom'
  }
  return null
}

export function inferTargetAnniversaryYear(
  expiryDateIso: string | null | undefined,
  refDateIso?: string | null,
): number | null {
  if (!expiryDateIso) return null
  let m = /^(\d{4})-(\d{2})-(\d{2})/.exec(expiryDateIso)
  if (!m) return null
  let expYear = Number(m[1])
  let expMonth = Number(m[2])
  let expDay = Number(m[3])
  let refStr = refDateIso?.slice(0, 10) ?? new Date().toISOString().slice(0, 10)
  let refMs = Date.parse(`${refStr}T00:00:00Z`)
  if (Number.isNaN(refMs)) return null

  let bestYr: number | null = null
  let bestDiff = Number.POSITIVE_INFINITY
  for (let yr of [1, 2, 3, 4]) {
    let annivYear = expYear - (5 - yr)
    let daysInMonth = new Date(Date.UTC(annivYear, expMonth, 0)).getUTCDate()
    let clampedDay = Math.min(expDay, daysInMonth)
    let annivMs = Date.UTC(annivYear, expMonth - 1, clampedDay)
    let diff = Math.abs(refMs - annivMs)
    if (diff < bestDiff) {
      bestDiff = diff
      bestYr = yr
    }
  }
  return bestYr
}

export function resolveAutoEndorsementSlot(
  cert: ShipCertificateRow,
  openSlots: EndorsementSlotOption[],
  surveyLines: JobReportContent['surveyLines'],
  shipSurveyAudits: ShipSurveyAuditRow[],
  surveyCatalog: SurveyAuditCatalogRow[],
): { autoSlot: EndorsementSlotOption | null; reason: string | null } {
  if (openSlots.length === 0) return { autoSlot: null, reason: null }
  if (openSlots.length === 1) {
    return { autoSlot: openSlots[0]!, reason: 'Only remaining open slot' }
  }

  let saById = new Map<string, ShipSurveyAuditRow>()
  for (let sa of shipSurveyAudits) saById.set(sa.id, sa)

  let catById = new Map<number, SurveyAuditCatalogRow>()
  for (let cat of surveyCatalog) catById.set(cat.id, cat)

  let targetYear = inferTargetAnniversaryYear(cert.expiry_date)

  let pickByKindAndYear = (kind: string, explicitYear: number | null | undefined): EndorsementSlotOption | undefined => {
    if (explicitYear != null) {
      let exact = openSlots.find((s) => s.kind === kind && s.anniversaryIndex === explicitYear)
      if (exact) return exact
    }
    if (targetYear != null) {
      let byExpiry = openSlots.find((s) => s.kind === kind && s.anniversaryIndex === targetYear)
      if (byExpiry) return byExpiry
    }
    return openSlots.find((s) => s.kind === kind)
  }

  let collectMatches = (requireCrediting: boolean): EndorsementSlotOption[] => {
    let candidates: EndorsementSlotOption[] = []
    for (let sl of surveyLines) {
      if (requireCrediting && sl.creditPeriodical === false) continue
      let sa = sl.surveyAuditId ? saById.get(sl.surveyAuditId) : undefined
      if (sa) {
        let matchesCert =
          (sa.certificate_id && sa.certificate_id === cert.id) ||
          (!sa.certificate_id && sa.certificate_type_code === cert.cert_code) ||
          sa.certificate_type_code === cert.cert_code
        if (!matchesCert) continue
        let kind = mapObligationToEndorsementKind(sa.obligation_kind)
        if (!kind) continue
        let picked = pickByKindAndYear(kind, sa.cycle_anniversary_index)
        if (picked && !candidates.some((c) => c.value === picked.value)) {
          candidates.push(picked)
        }
        continue
      }

      let cat = sl.surveyCatalogId != null ? catById.get(sl.surveyCatalogId) : undefined
      if (cat && cat.certificate_type_code === cert.cert_code) {
        let kind = mapCatalogToEndorsementKind(cat)
        if (!kind) continue
        let picked = pickByKindAndYear(kind, null)
        if (picked && !candidates.some((c) => c.value === picked.value)) {
          candidates.push(picked)
        }
      }
    }
    return candidates
  }

  let matchedCandidates = collectMatches(true)
  if (matchedCandidates.length === 0) {
    matchedCandidates = collectMatches(false)
  }
  if (matchedCandidates.length === 1) {
    return { autoSlot: matchedCandidates[0]!, reason: 'Auto-selected from job survey scope' }
  }

  let numbered = openSlots.filter((s) => s.anniversaryIndex !== null)
  if (targetYear != null && numbered.length > 0) {
    let targetYearSlots = numbered.filter((s) => s.anniversaryIndex === targetYear)
    if (targetYearSlots.length === 1) {
      return { autoSlot: targetYearSlots[0]!, reason: 'Auto-selected from certificate expiry cycle' }
    }
    if (targetYearSlots.length > 1) {
      return {
        autoSlot: targetYearSlots[0]!,
        reason: 'Suggested from certificate expiry cycle (override if Intermediate/Periodical)',
      }
    }
  }

  if (numbered.length > 0) {
    let minYear = Math.min(...numbered.map((s) => s.anniversaryIndex!))
    let earliestYearSlots = numbered.filter((s) => s.anniversaryIndex === minYear)
    if (earliestYearSlots.length > 0) {
      return { autoSlot: earliestYearSlots[0]!, reason: 'Next open anniversary slot' }
    }
  }

  return { autoSlot: openSlots[0]!, reason: null }
}

export function hasAmendExpiryAdvanceSurvey(
  cert: ShipCertificateRow,
  surveyLines: JobReportContent['surveyLines'],
  shipSurveyAudits: ShipSurveyAuditRow[],
): boolean {
  let saById = new Map<string, ShipSurveyAuditRow>()
  for (let sa of shipSurveyAudits) saById.set(sa.id, sa)
  return surveyLines.some((sl) => {
    if (sl.advanceMode !== 'amend_expiry' || sl.creditPeriodical === false || !sl.surveyAuditId) return false
    let sa = saById.get(sl.surveyAuditId)
    if (!sa) return false
    return (
      (sa.certificate_id && sa.certificate_id === cert.id) ||
      sa.certificate_type_code === cert.cert_code
    )
  })
}

export interface CertificateTypeOption {
  code: string
  label: string
}

export interface CertificateTypeOptionGroup {
  label: string
  options: CertificateTypeOption[]
}

export interface BuildCertificateTypeOptionGroupsInput {
  certificateTypes: CertificateTypeRow[]
  shipFlagCode?: string | null
  jobType?: string | null
  surveyLines?: JobReportContent['surveyLines']
  surveyCatalog?: SurveyAuditCatalogRow[]
  shipSurveyAudits?: ShipSurveyAuditRow[]
  shipCertificates?: ShipCertificateRow[]
  applicabilityDecisions?: ShipApplicabilityDecisionRow[]
  flagCertMatrices?: FlagCertMatrixRow[]
  preserveCode?: string | null
}

const AUDIT_AND_MS_CERT_CODES = new Set([
  'DOC',
  'SMC',
  'ISPS',
  'MLC',
  'ISO9001',
  'ISO14001',
  'ISO45001',
  'ISO50001',
])

type FlagDelegationTag = 'authorized' | 'case_by_case' | 'admin_only' | 'not_delegated' | 'unknown'

function resolveFlagDelegationTag(
  code: string,
  hasFlagMatrix: boolean,
  matrixByCode: Map<string, FlagCertMatrixRow>,
): FlagDelegationTag {
  if (code === 'CL') return 'authorized'
  if (!hasFlagMatrix) return 'unknown'
  let row = matrixByCode.get(code)
  if (!row) return 'not_delegated'
  if (
    row.full_term_auth === 'none' &&
    row.short_term_auth === 'none' &&
    row.conditional_auth === 'none'
  ) {
    return 'not_delegated'
  }
  if (
    row.document_outcome_code === 'SURVEY_RECOMMENDATION' ||
    (row.full_term_auth === 'admin_only' && row.short_term_auth === 'admin_only')
  ) {
    return 'admin_only'
  }
  if (row.full_term_auth === 'case_by_case' || row.short_term_auth === 'case_by_case') {
    return 'case_by_case'
  }
  return 'authorized'
}

export function buildCertificateTypeOptionGroups(
  input: BuildCertificateTypeOptionGroupsInput,
): CertificateTypeOptionGroup[] {
  let {
    certificateTypes,
    shipFlagCode = null,
    jobType = null,
    surveyLines = [],
    surveyCatalog = [],
    shipSurveyAudits = [],
    shipCertificates = [],
    applicabilityDecisions = [],
    flagCertMatrices = [],
    preserveCode = null,
  } = input

  let normFlag = shipFlagCode?.trim().toUpperCase() || null
  let normPreserve = preserveCode?.trim().toUpperCase() || null

  let catById = new Map<number, SurveyAuditCatalogRow>()
  let auditOnlyCatalogCodes = new Set<string>()
  let surveyCatalogCodes = new Set<string>()
  for (let cat of surveyCatalog) {
    catById.set(cat.id, cat)
    if (cat.certificate_type_code) {
      if (cat.item_kind === 'audit' || cat.item_kind === 'doc') {
        auditOnlyCatalogCodes.add(cat.certificate_type_code)
      } else {
        surveyCatalogCodes.add(cat.certificate_type_code)
      }
    }
  }
  for (let code of surveyCatalogCodes) auditOnlyCatalogCodes.delete(code)

  let isAuditCertCode = (code: string) =>
    AUDIT_AND_MS_CERT_CODES.has(code) || auditOnlyCatalogCodes.has(code)

  let saById = new Map<string, ShipSurveyAuditRow>()
  let vesselCertCodes = new Set<string>()
  for (let sa of shipSurveyAudits) {
    saById.set(sa.id, sa)
    if (sa.certificate_type_code) vesselCertCodes.add(sa.certificate_type_code)
  }
  for (let sc of shipCertificates) {
    if (sc.is_active) vesselCertCodes.add(sc.cert_code)
  }

  let inScopeCertCodes = new Set<string>()
  for (let sl of surveyLines) {
    if (sl.surveyCatalogId != null) {
      let cat = catById.get(sl.surveyCatalogId)
      if (cat?.certificate_type_code) inScopeCertCodes.add(cat.certificate_type_code)
    }
    if (sl.surveyAuditId) {
      let sa = saById.get(sl.surveyAuditId)
      if (sa?.certificate_type_code) inScopeCertCodes.add(sa.certificate_type_code)
      if (sa?.survey_catalog_id != null) {
        let cat = catById.get(sa.survey_catalog_id)
        if (cat?.certificate_type_code) inScopeCertCodes.add(cat.certificate_type_code)
      }
    }
  }

  let applicabilityByCode = new Map<string, ShipApplicabilityDecisionRow>()
  for (let dec of applicabilityDecisions) {
    if (dec.target_kind === 'certificate') {
      applicabilityByCode.set(dec.target_code, dec)
    }
  }
  let hasApplicability = applicabilityByCode.size > 0

  let matrixByCode = new Map<string, FlagCertMatrixRow>()
  for (let m of flagCertMatrices) {
    if (!normFlag || m.flag_code.toUpperCase() === normFlag) {
      matrixByCode.set(m.cert_code, m)
    }
  }
  let hasFlagMatrix = matrixByCode.size > 0

  let isSurveyStream = jobType === 'survey' || jobType === 'newbuilding'
  let isAuditStream = jobType === 'audit'

  let inScope: CertificateTypeOption[] = []
  let applicableAndAuthorized: CertificateTypeOption[] = []
  let otherCatalog: CertificateTypeOption[] = []
  let includedCodes = new Set<string>()

  for (let ct of certificateTypes) {
    let isPreserved = normPreserve !== null && ct.code.toUpperCase() === normPreserve
    let ctFlag = ct.flag_code?.trim().toUpperCase() || null

    // 1. Exclude other flags' national certificates (unless preserved on edit)
    if (ctFlag !== null && (!normFlag || ctFlag !== normFlag) && !isPreserved) {
      continue
    }

    let inJobScope = inScopeCertCodes.has(ct.code)

    // 2. Stream scoping: keep technical surveys and management-system audits separated
    if (!inJobScope && !isPreserved) {
      if (isSurveyStream && isAuditCertCode(ct.code)) continue
      if (isAuditStream && !isAuditCertCode(ct.code)) continue
    }

    let appDec = applicabilityByCode.get(ct.code)
    let isNotApplicable = hasApplicability && appDec?.decision === 'NOT_APPLICABLE'
    let onVessel = vesselCertCodes.has(ct.code)

    // 3. Exclude certificates explicitly assessed NOT_APPLICABLE for this vessel
    if (isNotApplicable && !inJobScope && !onVessel && !isPreserved) {
      continue
    }

    let delegation = resolveFlagDelegationTag(ct.code, hasFlagMatrix, matrixByCode)
    let tags: string[] = []
    if (ctFlag) tags.push(`${ctFlag} National`)
    if (delegation === 'admin_only') tags.push('Admin Only / Recommendation')
    else if (delegation === 'case_by_case') tags.push('Case-by-Case')
    else if (delegation === 'not_delegated') tags.push('Not Delegated')

    let label =
      tags.length > 0
        ? `${ct.code} — ${ct.description} [${tags.join(' · ')}]`
        : `${ct.code} — ${ct.description}`
    let opt: CertificateTypeOption = { code: ct.code, label }
    includedCodes.add(ct.code)

    if (inJobScope) {
      inScope.push(opt)
      continue
    }

    let isApplicable = hasApplicability
      ? appDec?.decision === 'REQUIRED' ||
        appDec?.decision === 'CONDITIONAL' ||
        ct.code === 'CL' ||
        (onVessel && !isNotApplicable)
      : ct.code === 'CL' || onVessel

    if (isApplicable && delegation !== 'not_delegated') {
      applicableAndAuthorized.push(opt)
    } else {
      otherCatalog.push(opt)
    }
  }

  if (normPreserve && !includedCodes.has(normPreserve)) {
    let exact = certificateTypes.find((ct) => ct.code.toUpperCase() === normPreserve)
    inScope.unshift({
      code: exact?.code ?? preserveCode!,
      label: exact ? `${exact.code} — ${exact.description}` : preserveCode!,
    })
  }

  let groups: CertificateTypeOptionGroup[] = []
  if (inScope.length > 0) {
    groups.push({ label: "In This Job's Scope", options: inScope })
  }
  if (applicableAndAuthorized.length > 0) {
    groups.push({ label: 'Applicable & Authorized for Vessel', options: applicableAndAuthorized })
  }
  if (otherCatalog.length > 0) {
    groups.push({ label: 'Other Catalog Types (Unscoped / Ad-hoc)', options: otherCatalog })
  }
  return groups
}

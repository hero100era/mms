import { formatClassStatusLabel, formatFindingActionStatus } from './format-labels.ts'
import { formatDate as fmtDate, formatDateTime as fmtDateTime } from '../lib/format/date.ts'
import type { JobReportContent, JobReportDetailPayload } from '../actions/jobs/report/types.ts'

export interface RenderReportOptions {
  revisionNo?: number | null
  audience?: 'internal' | 'client'
}

export function escapeHtml(value: unknown): string {
  if (value === null || value === undefined) return ''
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;')
}





/**
 * Deterministic, CSP-safe HTML renderer for survey job reports (ADR-0039).
 * Renders either a watermarked draft preview or an official released revision snapshot.
 */
export function renderJobReportHtml(
  detail: JobReportDetailPayload,
  options: RenderReportOptions = {},
): string {
  let { report, job, revisions } = detail
  let audience = options.audience ?? 'internal'

  let targetRev =
    options.revisionNo && options.revisionNo !== report.revisionNo
      ? revisions.find((r) => r.revisionNo === options.revisionNo) ?? null
      : null

  let revisionNo = targetRev ? targetRev.revisionNo : report.revisionNo
  let status = targetRev ? targetRev.status : report.status
  let releasedAt = targetRev ? targetRev.releasedAt : report.releasedAt
  let amendmentReasonCode = targetRev ? targetRev.amendmentReasonCode : report.amendmentReasonCode
  let amendmentReasonText = targetRev ? targetRev.amendmentReasonText : report.amendmentReasonText
  let content: JobReportContent = targetRev?.contentSnapshot ?? detail.content

  let isOfficial = status === 'released'
  let findings = audience === 'client' ? content.publicFindings : content.findings

  let watermarkBlock = isOfficial
    ? ''
    : `<div class="watermark" aria-hidden="true">DRAFT (${escapeHtml(status.toUpperCase())}) — NOT OFFICIAL</div>`

  let surveyRows =
    content.surveyLines.length === 0
      ? '<tr><td colspan="5" class="muted">No survey lines recorded.</td></tr>'
      : content.surveyLines
          .map(
            (sl) => `<tr>
  <td>${escapeHtml(sl.description ?? '—')}</td>
  <td>${escapeHtml(sl.executionStatus ?? '—')}</td>
  <td>${escapeHtml(fmtDate(sl.dueDate))}</td>
  <td>${escapeHtml(sl.windowFrom || sl.windowTo ? `${fmtDate(sl.windowFrom)} to ${fmtDate(sl.windowTo)}` : '—')}</td>
  <td>${sl.creditPeriodical ? 'Yes' : 'No'}</td>
</tr>`,
          )
          .join('\n')

  let checklistRows =
    content.checklistEntries.length === 0
      ? '<tr><td colspan="4" class="muted">No checklist items recorded.</td></tr>'
      : content.checklistEntries
          .map((ce) => {
            let nodeLabel =
              ce.breakdownNodeCode || ce.breakdownNodeName
                ? `${ce.breakdownNodeCode ?? ''} ${ce.breakdownNodeName ?? ''}`.trim()
                : '—'
            return `<tr>
  <td>${escapeHtml(ce.sectionCode ?? '—')} ${escapeHtml(ce.sectionTitle ?? '')}</td>
  <td><strong>${escapeHtml(ce.itemCode ?? '')}</strong> ${escapeHtml(ce.itemContent ?? '—')}</td>
  <td>${escapeHtml(nodeLabel)}</td>
  <td class="mono">${escapeHtml(ce.result ?? '—')}</td>
</tr>`
          })
          .join('\n')

  let findingRows =
    findings.length === 0
      ? '<tr><td colspan="5" class="muted">No findings recorded.</td></tr>'
      : findings
          .map(
            (f) => `<tr>
  <td>${escapeHtml(f.findingType ?? '—')}${f.isPrivate && audience === 'internal' ? ' <span class="tag-internal">INTERNAL</span>' : ''}</td>
  <td><strong>${escapeHtml(f.subject ?? '—')}</strong>${f.body ? `<div>${escapeHtml(f.body)}</div>` : ''}${f.regulatoryReference ? `<div class="mono">${escapeHtml(f.regulatoryReference)}</div>` : ''}</td>
  <td>${escapeHtml(f.status ?? '—')}</td>
  <td>${escapeHtml(fmtDate(f.dueDate))}</td>
  <td>${escapeHtml(fmtDate(f.issuedOnboardAt))}</td>
</tr>`,
          )
          .join('\n')

  let certRows =
    content.certificateLines.length === 0
      ? '<tr><td colspan="6" class="muted">No certificate actions recorded.</td></tr>'
      : content.certificateLines
          .map(
            (cl) => `<tr>
  <td class="mono">#${escapeHtml(cl.certificateNo)}</td>
  <td>${escapeHtml(cl.actionCode)}</td>
  <td><strong>${escapeHtml(cl.certCode)}</strong>${cl.description ? ` — ${escapeHtml(cl.description)}` : ''}</td>
  <td>${escapeHtml(cl.validityType)} / ${escapeHtml(cl.category)}</td>
  <td>${escapeHtml(fmtDate(cl.expiryDate))}${cl.extendedDate ? ` (Ext: ${escapeHtml(fmtDate(cl.extendedDate))})` : ''}</td>
  <td>${escapeHtml(fmtDate(cl.issuedOnboardAt))}</td>
</tr>`,
          )
          .join('\n')

  let attendanceRows =
    content.attendance.length === 0
      ? '<tr><td colspan="4" class="muted">No field attendance records.</td></tr>'
      : content.attendance
          .map(
            (a) => `<tr>
  <td>${escapeHtml(a.attendanceMode)}</td>
  <td>${escapeHtml(fmtDateTime(a.attendedFrom))}</td>
  <td>${escapeHtml(fmtDateTime(a.attendedTo))}</td>
  <td>${escapeHtml([a.portCode, a.locationDetail].filter(Boolean).join(' · ') || '—')}</td>
</tr>`,
          )
          .join('\n')

  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<title>${escapeHtml(report.workflowTypeName)} — Rev ${escapeHtml(revisionNo)} — ${escapeHtml(job.shipName ?? job.id.slice(0, 8))}</title>
<style>
  * { box-sizing: border-box; }
  body { font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif; color: #111827; margin: 2rem; line-height: 1.45; }
  h1 { font-size: 1.5rem; margin: 0 0 0.25rem; }
  h2 { font-size: 1.1rem; margin: 1.5rem 0 0.5rem; border-bottom: 1px solid #d1d5db; padding-bottom: 0.25rem; }
  .meta-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(14rem, 1fr)); gap: 0.5rem 1rem; padding: 0.75rem 1rem; background: #f9fafb; border: 1px solid #e5e7eb; border-radius: 6px; margin: 1rem 0; font-size: 0.9rem; }
  table { width: 100%; border-collapse: collapse; margin: 0.5rem 0 1rem; font-size: 0.88rem; }
  th, td { border: 1px solid #d1d5db; padding: 0.45rem 0.6rem; text-align: left; vertical-align: top; }
  th { background: #f3f4f6; font-weight: 600; }
  .mono { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.82rem; }
  .muted { color: #6b7280; }
  .tag-internal { display: inline-block; background: #fef3c7; color: #92400e; padding: 0.1rem 0.35rem; border-radius: 4px; font-size: 0.75rem; font-weight: 600; }
  .watermark { position: fixed; top: 40%; left: 10%; right: 10%; text-align: center; font-size: 3rem; font-weight: 800; color: rgba(220, 38, 38, 0.14); transform: rotate(-24deg); pointer-events: none; z-index: 9999; }
  .footer { margin-top: 2rem; padding-top: 0.75rem; border-top: 1px solid #d1d5db; font-size: 0.8rem; color: #4b5563; }
</style>
</head>
<body>
${watermarkBlock}
<header>
  <h1>${escapeHtml(report.workflowTypeName)} (Revision ${escapeHtml(revisionNo)})</h1>
  <div class="muted">Maritime Management System (MMS) · ${isOfficial ? 'Official Released Report' : `Uncontrolled ${escapeHtml(status.toUpperCase())} Copy`}</div>
</header>

<section class="meta-grid">
  <div><strong>Vessel:</strong> ${escapeHtml(job.shipName ?? '—')}${job.shipImoNumber ? ` (IMO ${escapeHtml(job.shipImoNumber)})` : ''}</div>
  <div><strong>Job ID:</strong> <span class="mono">${escapeHtml(job.id)}</span></div>
  <div><strong>Workflow:</strong> ${escapeHtml(report.workflowTypeCode)}</div>
  <div><strong>Status:</strong> ${escapeHtml(status)}</div>
  <div><strong>Prepared By:</strong> ${escapeHtml(report.preparedByName ?? report.preparedBy)}</div>
  <div><strong>Countersigned By:</strong> ${escapeHtml(report.countersignedByName ?? '—')}</div>
  <div><strong>Reviewed By:</strong> ${escapeHtml(report.reviewedByName ?? job.reviewerUserName ?? '—')}</div>
  <div><strong>Released By:</strong> ${escapeHtml(report.releasedByName ?? '—')}</div>
  <div><strong>Released At:</strong> ${escapeHtml(fmtDateTime(releasedAt))}</div>
  ${amendmentReasonCode ? `<div><strong>Amendment Reason:</strong> ${escapeHtml(amendmentReasonCode)}${amendmentReasonText ? ` — ${escapeHtml(amendmentReasonText)}` : ''}</div>` : ''}
</section>

<h2>1. Survey / Audit Scope</h2>
<table>
  <thead>
    <tr><th>Description</th><th>Status</th><th>Next Due</th><th>Window</th><th>Credit Periodical</th></tr>
  </thead>
  <tbody>
    ${surveyRows}
  </tbody>
</table>

<h2>2. Checklist Verification</h2>
<table>
  <thead>
    <tr><th>Section</th><th>Checklist Item</th><th>Breakdown Node</th><th>Result</th></tr>
  </thead>
  <tbody>
    ${checklistRows}
  </tbody>
</table>

<h2>3. Findings &amp; Conditions of Class</h2>
<table>
  <thead>
    <tr><th>Type</th><th>Subject &amp; Details</th><th>Status</th><th>Due Date</th><th>Issued Onboard</th></tr>
  </thead>
  <tbody>
    ${findingRows}
  </tbody>
</table>

<h2>4. Certificate Actions</h2>
<table>
  <thead>
    <tr><th>No.</th><th>Action</th><th>Certificate</th><th>Validity / Category</th><th>Expiry / Extended</th><th>Issued Onboard</th></tr>
  </thead>
  <tbody>
    ${certRows}
  </tbody>
</table>

<h2>5. Field Attendance</h2>
<table>
  <thead>
    <tr><th>Mode</th><th>From</th><th>To</th><th>Port / Location</th></tr>
  </thead>
  <tbody>
    ${attendanceRows}
  </tbody>
</table>

<footer class="footer">
  <div>Report ID: <span class="mono">${escapeHtml(report.id)}</span> · Revision ${escapeHtml(revisionNo)}</div>
  ${report.contentHash && !targetRev ? `<div>Content SHA-256: <span class="mono">${escapeHtml(report.contentHash)}</span></div>` : ''}
</footer>
</body>
</html>`
}

export interface OnboardAttendanceSummary {
  attendance_mode: string
  attended_from: string
  attended_to: string
  port_code: string | null
  location_detail: string | null
}





/**
 * Deterministic, CSP-safe HTML renderer for the Onboard Survey Statement (ADR-0044).
 * When an official statement has been issued (Stage 1 Onboard Approval), renders strictly
 * from its immutable contentSnapshot with Statement No., Class Status, and SHA-256 seal hash.
 */
function formatContinuousAction(action: string): string {
  switch (action) {
    case 'credit':
      return 'Credit'
    case 'postpone':
      return 'Postpone'
    case 'defer_with_coc':
      return 'Defer (CoC)'
    case 'not_examined':
      return 'Not Examined'
    default:
      return action
  }
}

function formatContinuousCreditMethod(method: string | null | undefined): string {
  switch (method) {
    case 'surveyor_open_up':
      return 'Surveyor Open-Up'
    case 'surveyor_external_running':
      return 'External / Running Test'
    case 'ce_confirmatory':
      return 'CE Confirmatory'
    case 'pms_audit':
      return 'PMS Audit (UR Z20)'
    case 'checklist_auto':
      return 'Checklist Auto'
    default:
      return '—'
  }
}

export function renderOnboardStatementHtml(
  detail: JobReportDetailPayload,
  attendanceRecords: OnboardAttendanceSummary[] = [],
  options: { revisionNo?: number | null; statementId?: string | null } = {},
): string {
  let { report, job, revisions } = detail
  let statements = detail.statements ?? []
  let targetStatement = options.statementId
    ? statements.find((st) => st.id === options.statementId) ?? null
    : statements.find((st) => st.status !== 'superseded') ?? statements[0] ?? null

  let targetRev =
    !targetStatement && options.revisionNo && options.revisionNo !== report.revisionNo
      ? revisions.find((r) => r.revisionNo === options.revisionNo) ?? null
      : null

  let revisionNo = targetRev ? targetRev.revisionNo : report.revisionNo
  let status = targetRev ? targetRev.status : report.status
  let content: JobReportContent =
    targetStatement?.contentSnapshot ?? targetRev?.contentSnapshot ?? detail.content

  // Never include internal-only private findings on an onboard statement handed to the vessel Master.
  let publicFindings = content.publicFindings ?? content.findings.filter((f) => !f.isPrivate)
  let findingsToShow = targetStatement
    ? publicFindings
    : publicFindings.filter((f) => Boolean(f.issuedOnboardAt))

  let cocAndDefFindings = findingsToShow.filter((f) => {
    let t = (f.findingType ?? 'C').toUpperCase()
    return t === 'C' || t === 'S' || t === 'NC' || t === 'MNC' || t === 'D'
  })
  let memoAndRecFindings = findingsToShow.filter((f) => !cocAndDefFindings.includes(f))

  let activeCerts = content.certificateLines.filter((c) => (c.lineStatus ?? 'active') === 'active')
  let certsToShow = targetStatement
    ? activeCerts
    : activeCerts.filter((c) => Boolean(c.issuedOnboardAt))

  let retroReqs = content.retroactiveRequirements ?? []
  let continuousItems = (content.continuousSurveyItems ?? []).filter(
    (item) => item.action !== 'not_examined',
  )

  let portSummary =
    targetStatement?.issuedPlace ||
    attendanceRecords
      .map((a) => [a.port_code, a.location_detail].filter(Boolean).join(' — '))
      .filter(Boolean)
      .join('; ') ||
    job.location ||
    '—'

  let dateRange =
    attendanceRecords.length > 0
      ? `${fmtDate(attendanceRecords[0]!.attended_from)} to ${fmtDate(attendanceRecords[attendanceRecords.length - 1]!.attended_to)}`
      : '—'

  let surveyRows =
    content.surveyLines.length === 0
      ? '<tr><td colspan="5" class="muted">No survey / audit actions recorded.</td></tr>'
      : content.surveyLines
          .map(
            (sl) => `<tr>
  <td><strong>${escapeHtml(sl.description ?? '—')}</strong></td>
  <td>${escapeHtml(sl.executionStatus ?? '—')}</td>
  <td>${escapeHtml(fmtDate(sl.dueDate))}</td>
  <td>${escapeHtml(sl.windowFrom || sl.windowTo ? `${fmtDate(sl.windowFrom)} to ${fmtDate(sl.windowTo)}` : '—')}</td>
  <td>${sl.creditPeriodical ? 'Credited' : 'Not Credited'}</td>
</tr>`,
          )
          .join('\n')

  let renderFindingRows = (rows: typeof findingsToShow, emptyLabel: string) =>
    rows.length === 0
      ? `<tr><td colspan="5" class="muted">${emptyLabel}</td></tr>`
      : rows
          .map(
            (f) => `<tr>
  <td class="mono"><strong>${escapeHtml(f.findingType ?? '—')}</strong></td>
  <td><strong>${escapeHtml(f.subject ?? '—')}</strong>${f.body ? `<div>${escapeHtml(f.body)}</div>` : ''}${f.regulatoryReference ? `<div class="mono">${escapeHtml(f.regulatoryReference)}</div>` : ''}</td>
  <td>${escapeHtml(formatFindingActionStatus(f.status))}</td>
  <td>${escapeHtml(fmtDate(f.postponedDueDate ?? f.dueDate))}</td>
  <td>${f.issuedOnboardAt ? escapeHtml(fmtDateTime(f.issuedOnboardAt)) : 'Pending Stage 1 Issuance'}</td>
</tr>`,
          )
          .join('\n')

  let cocRows = renderFindingRows(cocAndDefFindings, 'No Conditions of Class or statutory deficiencies recorded.')
  let memoRows = renderFindingRows(memoAndRecFindings, 'No memos or recommendations issued onboard.')

  let certRows =
    certsToShow.length === 0
      ? '<tr><td colspan="6" class="muted">No certificate actions issued onboard.</td></tr>'
      : certsToShow
          .map(
            (cl) => `<tr>
  <td class="mono">#${escapeHtml(cl.certificateNo)}</td>
  <td><strong>${escapeHtml(cl.actionCode)}</strong>${cl.endorsementKind ? `<div class="muted">${escapeHtml(cl.endorsementKind)}</div>` : ''}</td>
  <td><strong>${escapeHtml(cl.certCode)}</strong>${cl.description ? ` — ${escapeHtml(cl.description)}` : ''}</td>
  <td>${escapeHtml(cl.validityType)} / ${escapeHtml(cl.category)}</td>
  <td>${escapeHtml(fmtDate(cl.expiryDate))}${cl.extendedDate ? ` (Ext: ${escapeHtml(fmtDate(cl.extendedDate))})` : ''}</td>
  <td>${cl.issuedOnboardAt ? escapeHtml(fmtDateTime(cl.issuedOnboardAt)) : 'Pending Stage 1 Issuance'}</td>
</tr>`,
          )
          .join('\n')

  let continuousSection =
    continuousItems.length === 0
      ? ''
      : `  <h3>1B. Continuous Survey Items (CMS / CHS / Periodic)</h3>
  <table>
    <thead><tr><th>Equipment / Node</th><th>Scheme</th><th>Decision</th><th>Method / Dates</th><th>Remarks</th></tr></thead>
    <tbody>${continuousItems
      .map((item) => {
        let detailCell = '—'
        if (item.action === 'credit') {
          let cePart = item.ceOverhaulDate ? ` · CE Overhaul: ${escapeHtml(fmtDate(item.ceOverhaulDate))}` : ''
          detailCell = `${escapeHtml(formatContinuousCreditMethod(item.creditMethod))}<div class="muted">Exam: ${escapeHtml(fmtDate(item.examinationDate))}${cePart}</div>`
        } else if (item.action === 'postpone') {
          let reasonPart = item.postponementReason ? `<div class="muted">${escapeHtml(item.postponementReason)}</div>` : ''
          detailCell = `Postpone to ${escapeHtml(fmtDate(item.postponeTo))}${reasonPart}`
        } else if (item.action === 'defer_with_coc') {
          detailCell = item.linkedFindingSubject
            ? `CoC: ${escapeHtml(item.linkedFindingSubject)}`
            : 'Deferred with CoC'
        }
        return `<tr>
  <td><span class="mono"><strong>${escapeHtml(item.nodeCode)}</strong></span> — <strong>${escapeHtml(item.nodeName)}</strong><div class="muted"><span class="mono">${escapeHtml(item.surveyCatalogCode)}</span> · ${escapeHtml(item.surveyCatalogName)}</div></td>
  <td>${escapeHtml(item.scheme)}</td>
  <td>${escapeHtml(formatContinuousAction(item.action))}</td>
  <td>${detailCell}</td>
  <td>${escapeHtml(item.remarks ?? '—')}</td>
</tr>`
      })
      .join('\n')}</tbody>
  </table>`

  let retroSection =
    retroReqs.length === 0
      ? ''
      : `  <h2>4. Applicable Retroactive Requirements Status</h2>
  <table>
    <thead><tr><th>Code</th><th>Requirement</th><th>Authority / Reference</th><th>Status</th><th>Due Date</th></tr></thead>
    <tbody>${retroReqs
      .map(
        (rr) => `<tr>
  <td class="mono"><strong>${escapeHtml(rr.requirementCode)}</strong></td>
  <td>${escapeHtml(rr.subject)}</td>
  <td>${escapeHtml(rr.sourceAuthority)} · <span class="mono">${escapeHtml(rr.regulatoryReference)}</span></td>
  <td>${rr.closedAt ? `Verified / Closed (${escapeHtml(fmtDate(rr.closedAt))})` : escapeHtml(rr.applicabilityStatus)}</td>
  <td>${escapeHtml(fmtDate(rr.computedDueDate))}</td>
</tr>`,
      )
      .join('\n')}</tbody>
  </table>`

  let bannerClass = 'banner'
  let statusBanner: string
  if (targetStatement?.status === 'superseded') {
    bannerClass = 'banner superseded'
    statusBanner = `SUPERSEDED ONBOARD STATEMENT (${escapeHtml(targetStatement.statementNo)}) — REPLACED BY SUBSEQUENT REVISED STATEMENT`
  } else if (status === 'released') {
    bannerClass = 'banner released'
    statusBanner = targetStatement
      ? `OFFICIAL ONBOARD SURVEY STATEMENT (${escapeHtml(targetStatement.statementNo)}) — OFFICIALLY RELEASED &amp; POSTED TO VESSEL REGISTER`
      : 'ONBOARD BASELINE — OFFICIALLY RELEASED &amp; POSTED TO VESSEL REGISTER'
  } else if (targetStatement) {
    let kindPrefix =
      targetStatement.statementKind === 'revised'
        ? `REVISED ONBOARD SURVEY STATEMENT (${escapeHtml(targetStatement.statementNo)}${targetStatement.supersedesStatementNo ? `, SUPERSEDES ${escapeHtml(targetStatement.supersedesStatementNo)}` : ''})`
        : `OFFICIAL ONBOARD SURVEY STATEMENT (${escapeHtml(targetStatement.statementNo)})`
    statusBanner = `${kindPrefix} — STAGE 1 ONBOARD APPROVED; SUBJECT TO HEAD OFFICE TECHNICAL REVIEW &amp; RELEASE`
  } else {
    statusBanner = 'ONBOARD SURVEY STATEMENT (BASELINE) — SUBJECT TO HEAD OFFICE TECHNICAL REVIEW &amp; RELEASE'
  }

  let hasOpenCoc = cocAndDefFindings.some((f) => (f.findingType ?? '').toUpperCase() === 'C' && (f.status ?? 'A').toUpperCase() !== 'C')
  let classStatusText = formatClassStatusLabel(
    targetStatement?.classStatus ?? (hasOpenCoc ? 'maintained_with_conditions' : 'maintained'),
  )
  let sealHash = targetStatement?.contentHash ?? report.onboardContentHash ?? null

  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>Onboard Statement${targetStatement ? ` ${escapeHtml(targetStatement.statementNo)}` : ''} — ${escapeHtml(job.shipName ?? job.id.slice(0, 8))} — Rev ${revisionNo}</title>
<style>
  body { font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif; color: #16202a; background: #fff; margin: 0; padding: 28px; line-height: 1.45; }
  .sheet { max-width: 960px; margin: 0 auto; }
  .banner { padding: 9px 13px; border-radius: 6px; font-size: 12px; font-weight: 700; letter-spacing: 0.04em; margin-bottom: 16px; border: 1px solid #93c5fd; background: #eff6ff; color: #1e3a8a; }
  .banner.released { border-color: #86efac; background: #dcfce7; color: #14532d; }
  .banner.superseded { border-color: #fca5a5; background: #fee2e2; color: #991b1b; }
  header { border-bottom: 2px solid #0b6bcb; padding-bottom: 12px; margin-bottom: 18px; display: flex; justify-content: space-between; align-items: flex-end; gap: 16px; flex-wrap: wrap; }
  h1 { margin: 0; font-size: 21px; }
  .sub { margin: 4px 0 0; color: #52606d; font-size: 13px; }
  .meta-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 10px; background: #f8fafc; border: 1px solid #d5dde5; border-radius: 8px; padding: 12px 14px; margin-bottom: 18px; font-size: 13px; }
  .meta-label { color: #52606d; font-size: 11px; text-transform: uppercase; letter-spacing: 0.04em; font-weight: 700; }
  .remarks-box { background: #f8fafc; border: 1px solid #d5dde5; border-left: 3px solid #0b6bcb; border-radius: 6px; padding: 10px 14px; margin: 14px 0; font-size: 13px; }
  h2 { font-size: 15px; margin: 20px 0 8px; border-bottom: 1px solid #d5dde5; padding-bottom: 4px; }
  h3 { font-size: 13px; margin: 14px 0 6px; color: #334155; }
  table { width: 100%; border-collapse: collapse; font-size: 13px; margin-bottom: 12px; }
  th, td { border: 1px solid #d5dde5; padding: 7px 9px; text-align: left; vertical-align: top; }
  th { background: #f1f5f9; font-size: 11px; text-transform: uppercase; letter-spacing: 0.03em; color: #334155; }
  .mono { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 12px; }
  .muted { color: #64748b; font-style: italic; }
  .sig-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 24px; margin-top: 28px; }
  .sig-box { border: 1px solid #9aa5b1; border-radius: 8px; padding: 14px; min-height: 115px; display: flex; flex-direction: column; justify-content: space-between; }
  .sig-title { font-size: 12px; text-transform: uppercase; letter-spacing: 0.04em; font-weight: 700; color: #334155; }
  .sig-meta { font-size: 12px; color: #334155; margin-top: 6px; }
  .sig-line { border-top: 1px solid #64748b; padding-top: 6px; margin-top: 32px; font-size: 12px; color: #52606d; }
  footer { margin-top: 22px; font-size: 11px; color: #64748b; border-top: 1px solid #e2e8f0; padding-top: 10px; }
  @media print { body { padding: 0; } .sheet { max-width: none; } }
</style>
</head>
<body>
<div class="sheet">
  <div class="${bannerClass}">${statusBanner}</div>
  <header>
    <div>
      <h1>Onboard Survey Statement</h1>
      <p class="sub">${escapeHtml(report.workflowTypeName)} · Job <span class="mono">${escapeHtml(job.id.slice(0, 8))}</span> · Rev ${revisionNo}${targetStatement ? ` · Statement <span class="mono">${escapeHtml(targetStatement.statementNo)}</span>` : ''}</p>
    </div>
    <div class="mono">${targetStatement ? `Issued: ${escapeHtml(fmtDateTime(targetStatement.issuedAt))}` : `Previewed: ${escapeHtml(fmtDateTime(new Date().toISOString()))}`}</div>
  </header>

  <section class="meta-grid">
    <div><div class="meta-label">Vessel Name</div><div><strong>${escapeHtml(job.shipName ?? '—')}</strong></div></div>
    <div><div class="meta-label">IMO Number</div><div class="mono">${escapeHtml(job.shipImoNumber ?? '—')}</div></div>
    <div><div class="meta-label">Class Status</div><div><strong>${escapeHtml(classStatusText)}</strong></div></div>
    <div><div class="meta-label">Port / Place of Issuance</div><div>${escapeHtml(portSummary)}</div></div>
    <div><div class="meta-label">Attendance Dates</div><div>${escapeHtml(dateRange)}</div></div>
    <div><div class="meta-label">Attending Surveyor (Lead)</div><div>${escapeHtml(targetStatement?.issuedByName ?? job.leadUserName ?? report.preparedByName ?? '—')}</div></div>
    <div><div class="meta-label">Designated Reviewer</div><div>${escapeHtml(job.reviewerUserName ?? 'Unassigned')}</div></div>
    ${sealHash ? `<div><div class="meta-label">Onboard Seal (SHA-256)</div><div class="mono">${escapeHtml(sealHash.slice(0, 24))}…</div></div>` : ''}
  </section>

  ${targetStatement?.remarks ? `<div class="remarks-box"><strong>Attending Surveyor Remarks:</strong> ${escapeHtml(targetStatement.remarks)}</div>` : ''}

  <h2>1. Surveys / Audits Attended Onboard</h2>
  <table>
    <thead><tr><th>Description</th><th>Execution Status</th><th>Next Due</th><th>Window</th><th>Periodical Credit</th></tr></thead>
    <tbody>${surveyRows}</tbody>
  </table>
  ${continuousSection}

  <h2>2. Findings, Conditions of Class &amp; Deficiencies Issued Onboard</h2>
  <h3>2A. Conditions of Class &amp; Statutory Deficiencies</h3>
  <table>
    <thead><tr><th>Type</th><th>Subject &amp; Details</th><th>Onboard Action</th><th>Due Date</th><th>Issued Onboard</th></tr></thead>
    <tbody>${cocRows}</tbody>
  </table>
  ${memoAndRecFindings.length > 0 ? `<h3>2B. Memos &amp; Recommendations</h3>
  <table>
    <thead><tr><th>Type</th><th>Subject &amp; Details</th><th>Onboard Action</th><th>Due Date</th><th>Issued Onboard</th></tr></thead>
    <tbody>${memoRows}</tbody>
  </table>` : ''}

  <h2>3. Certificate Actions Issued / Endorsed Onboard</h2>
  <table>
    <thead><tr><th>No.</th><th>Action / Endorsement</th><th>Certificate</th><th>Validity / Category</th><th>Expiry / Extended</th><th>Issued Onboard</th></tr></thead>
    <tbody>${certRows}</tbody>
  </table>

  ${retroSection}

  <section class="sig-grid">
    <div class="sig-box">
      <div>
        <div class="sig-title">Attending Surveyor / Auditor</div>
        ${targetStatement ? `<div class="sig-meta">Issued by ${escapeHtml(targetStatement.issuedByName ?? job.leadUserName ?? '—')} on ${escapeHtml(fmtDateTime(targetStatement.issuedAt))}</div>` : ''}
      </div>
      <div class="sig-line">Signature, Name (${escapeHtml(targetStatement?.issuedByName ?? job.leadUserName ?? report.preparedByName ?? '—')}) &amp; Date</div>
    </div>
    <div class="sig-box">
      <div>
        <div class="sig-title">Master / Owner&rsquo;s Representative Acknowledgment</div>
        ${targetStatement?.masterAcknowledgedAt ? `<div class="sig-meta">Acknowledged by <strong>${escapeHtml(targetStatement.masterName ?? '—')}</strong> (${escapeHtml(targetStatement.masterRank ?? 'Master')}) on ${escapeHtml(fmtDateTime(targetStatement.masterAcknowledgedAt))}</div>` : targetStatement?.masterName ? `<div class="sig-meta">Recipient: ${escapeHtml(targetStatement.masterName)}${targetStatement.masterRank ? ` (${escapeHtml(targetStatement.masterRank)})` : ''}</div>` : ''}
      </div>
      <div class="sig-line">Signature, Name, Vessel Stamp &amp; Date</div>
    </div>
  </section>

  <footer>
    This Onboard Survey Statement records the attendance baseline completed onboard${targetStatement ? ` (Statement ${escapeHtml(targetStatement.statementNo)}, SHA-256 ${escapeHtml(targetStatement.contentHash)})` : ''}. Final official vessel register updates (survey credits, certificates, and findings) are confirmed upon Head Office technical review and official report release.
  </footer>
</div>
</body>
</html>`
}

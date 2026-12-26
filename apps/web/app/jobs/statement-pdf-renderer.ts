import { formatClassStatusLabel, formatFindingActionStatus } from './format-labels.ts'
import { formatDate as fmtDate, formatDateTime as fmtDateTime } from '../lib/format/date.ts'
import { RML2PDF } from 'rml2pdf'
import type { JobReportContent, JobReportDetailPayload } from '../actions/jobs/report/types.ts'
import type { OnboardAttendanceSummary } from './report-renderer.ts'

function escapeXml(value: string | null | undefined): string {
  if (!value) return ''
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;')
    // Strip control chars illegal in XML 1.0 (except TAB/LF/CR)
    .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '')
}









export interface StatementPdfOptions {
  revisionNo?: number
  statementId?: string
}

/**
 * Deterministic RML (ReportLab Markup Language) builder for the Onboard Survey Statement (ADR-0044).
 * Uses standard PDF fonts (Helvetica / Courier) so PDF generation is self-contained and reproducible.
 * Strictly omits private/internal findings and renders issued statements from their immutable snapshot.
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

export function renderOnboardStatementRml(
  detail: JobReportDetailPayload,
  attendanceRecords: OnboardAttendanceSummary[] = [],
  options: StatementPdfOptions = {},
): string {
  let { job, report, revisions } = detail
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
  let isDraftPreview = !targetStatement && status === 'draft'
  let findingsToShow = targetStatement
    ? publicFindings
    : isDraftPreview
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
    : isDraftPreview
      ? activeCerts
      : activeCerts.filter((c) => Boolean(c.issuedOnboardAt))

  let retroReqs = content.retroactiveRequirements ?? []
  let continuousItems = (content.continuousSurveyItems ?? []).filter(
    (item) => item.action !== 'not_examined',
  )

  let portSummary =
    targetStatement?.issuedPlace ||
    attendanceRecords
      .map((a) => [a.port_code, a.location_detail].filter(Boolean).join(' - '))
      .filter(Boolean)
      .join('; ') ||
    job.location ||
    '—'

  let dateRange =
    attendanceRecords.length > 0
      ? `${fmtDate(attendanceRecords[0]!.attended_from)} to ${fmtDate(attendanceRecords[attendanceRecords.length - 1]!.attended_to)}`
      : '—'

  let hasOpenCoc = cocAndDefFindings.some(
    (f) => (f.findingType ?? '').toUpperCase() === 'C' && (f.status ?? 'A').toUpperCase() !== 'C',
  )
  let classStatusText = formatClassStatusLabel(
    targetStatement?.classStatus ?? (hasOpenCoc ? 'maintained_with_conditions' : 'maintained'),
  )
  let sealHash = targetStatement?.contentHash ?? report.onboardContentHash ?? null
  let statementLabel = targetStatement?.statementNo ?? 'DRAFT PREVIEW'

  let bannerBg = '#eff6ff'
  let bannerBorder = '#93c5fd'
  let bannerText = '#1e3a8a'
  let statusBanner: string

  if (targetStatement?.status === 'superseded') {
    bannerBg = '#fee2e2'
    bannerBorder = '#fca5a5'
    bannerText = '#991b1b'
    statusBanner = `SUPERSEDED ONBOARD STATEMENT (${targetStatement.statementNo}) — REPLACED BY SUBSEQUENT REVISED STATEMENT`
  } else if (isDraftPreview) {
    bannerBg = '#fef3c7'
    bannerBorder = '#f59e0b'
    bannerText = '#92400e'
    statusBanner = 'DRAFT PREVIEW — NOT ISSUED ONBOARD (COMPLETE STAGE 1 ONBOARD APPROVAL TO ISSUE OFFICIAL STATEMENT)'
  } else if (status === 'released') {
    bannerBg = '#dcfce7'
    bannerBorder = '#86efac'
    bannerText = '#14532d'
    statusBanner = targetStatement
      ? `OFFICIAL ONBOARD SURVEY STATEMENT (${targetStatement.statementNo}) — OFFICIALLY RELEASED & POSTED TO VESSEL REGISTER`
      : 'ONBOARD BASELINE — OFFICIALLY RELEASED & POSTED TO VESSEL REGISTER'
  } else if (targetStatement) {
    let kindPrefix =
      targetStatement.statementKind === 'revised'
        ? `REVISED ONBOARD SURVEY STATEMENT (${targetStatement.statementNo}${targetStatement.supersedesStatementNo ? `, SUPERSEDES ${targetStatement.supersedesStatementNo}` : ''})`
        : `OFFICIAL ONBOARD SURVEY STATEMENT (${targetStatement.statementNo})`
    statusBanner = `${kindPrefix} — STAGE 1 ONBOARD APPROVED; SUBJECT TO HEAD OFFICE TECHNICAL REVIEW & RELEASE`
  } else {
    statusBanner = 'ONBOARD SURVEY STATEMENT (BASELINE) — SUBJECT TO HEAD OFFICE TECHNICAL REVIEW & RELEASE'
  }

  let surveyRows =
    content.surveyLines.length === 0
      ? `<tr><td colspan="5"><para style="cellMuted">No survey / audit actions recorded.</para></td></tr>`
      : content.surveyLines
          .map(
            (sl) => `<tr>
        <td><para style="cellBold">${escapeXml(sl.description ?? '—')}</para></td>
        <td><para style="cell">${escapeXml(sl.executionStatus ?? '—')}</para></td>
        <td><para style="cell">${escapeXml(fmtDate(sl.dueDate))}</para></td>
        <td><para style="cell">${escapeXml(sl.windowFrom || sl.windowTo ? `${fmtDate(sl.windowFrom)} to ${fmtDate(sl.windowTo)}` : '—')}</para></td>
        <td><para style="cell">${sl.creditPeriodical ? 'Credited' : 'Not Credited'}</para></td>
      </tr>`,
          )
          .join('\n')

  let renderFindingRows = (rows: typeof findingsToShow, emptyLabel: string) =>
    rows.length === 0
      ? `<tr><td colspan="5"><para style="cellMuted">${escapeXml(emptyLabel)}</para></td></tr>`
      : rows
          .map((f) => {
            let bodyPart = f.body ? `<br/>${escapeXml(f.body)}` : ''
            let refPart = f.regulatoryReference ? `<br/><font name="Courier" size="7.5">${escapeXml(f.regulatoryReference)}</font>` : ''
            return `<tr>
        <td><para style="cellMonoBold">${escapeXml(f.findingType ?? '—')}</para></td>
        <td><para style="cell"><b>${escapeXml(f.subject ?? '—')}</b>${bodyPart}${refPart}</para></td>
        <td><para style="cell">${escapeXml(formatFindingActionStatus(f.status))}</para></td>
        <td><para style="cell">${escapeXml(fmtDate(f.postponedDueDate ?? f.dueDate))}</para></td>
        <td><para style="cell">${f.issuedOnboardAt ? escapeXml(fmtDateTime(f.issuedOnboardAt)) : 'Pending Stage 1'}</para></td>
      </tr>`
          })
          .join('\n')

  let cocRows = renderFindingRows(
    cocAndDefFindings,
    'No Conditions of Class or statutory deficiencies recorded.',
  )
  let memoRows = renderFindingRows(memoAndRecFindings, 'No memos or recommendations issued onboard.')

  let certRows =
    certsToShow.length === 0
      ? `<tr><td colspan="6"><para style="cellMuted">No certificate actions issued onboard.</para></td></tr>`
      : certsToShow
          .map((cl) => {
            let kindPart = cl.endorsementKind ? `<br/><font color="#52606d">${escapeXml(cl.endorsementKind)}</font>` : ''
            let descPart = cl.description ? ` — ${escapeXml(cl.description)}` : ''
            let extPart = cl.extendedDate ? ` (Ext: ${escapeXml(fmtDate(cl.extendedDate))})` : ''
            return `<tr>
        <td><para style="cellMono">#${escapeXml(String(cl.certificateNo))}</para></td>
        <td><para style="cell"><b>${escapeXml(cl.actionCode)}</b>${kindPart}</para></td>
        <td><para style="cell"><b>${escapeXml(cl.certCode)}</b>${descPart}</para></td>
        <td><para style="cell">${escapeXml(cl.validityType)} / ${escapeXml(cl.category)}</para></td>
        <td><para style="cell">${escapeXml(fmtDate(cl.expiryDate))}${extPart}</para></td>
        <td><para style="cell">${cl.issuedOnboardAt ? escapeXml(fmtDateTime(cl.issuedOnboardAt)) : 'Pending Stage 1'}</para></td>
      </tr>`
          })
          .join('\n')

  let continuousBlock =
    continuousItems.length === 0
      ? ''
      : `
    <spacer length="6"/>
    <para style="subHeading">1B. Continuous Survey Items (CMS / CHS / Periodic)</para>
    <blockTable colWidths="155,44,64,145,115" style="dataTable" repeatRows="1">
      <tr>
        <td><para style="th">Equipment / Node</para></td>
        <td><para style="th">Scheme</para></td>
        <td><para style="th">Decision</para></td>
        <td><para style="th">Method / Dates</para></td>
        <td><para style="th">Remarks</para></td>
      </tr>
      ${continuousItems
        .map((item) => {
          let detailCell = '—'
          if (item.action === 'credit') {
            let cePart = item.ceOverhaulDate ? ` · CE: ${escapeXml(fmtDate(item.ceOverhaulDate))}` : ''
            detailCell = `${escapeXml(formatContinuousCreditMethod(item.creditMethod))}<br/><font color="#52606d">Exam: ${escapeXml(fmtDate(item.examinationDate))}${cePart}</font>`
          } else if (item.action === 'postpone') {
            let reasonPart = item.postponementReason
              ? `<br/><font color="#52606d">${escapeXml(item.postponementReason)}</font>`
              : ''
            detailCell = `Postpone to ${escapeXml(fmtDate(item.postponeTo))}${reasonPart}`
          } else if (item.action === 'defer_with_coc') {
            detailCell = item.linkedFindingSubject
              ? `CoC: ${escapeXml(item.linkedFindingSubject)}`
              : 'Deferred with CoC'
          }
          return `<tr>
        <td><para style="cell"><font name="Courier-Bold" size="7.5">${escapeXml(item.nodeCode)}</font> — <b>${escapeXml(item.nodeName)}</b><br/><font color="#52606d">${escapeXml(item.surveyCatalogCode)} · ${escapeXml(item.surveyCatalogName)}</font></para></td>
        <td><para style="cellBold">${escapeXml(item.scheme)}</para></td>
        <td><para style="cellBold">${escapeXml(formatContinuousAction(item.action))}</para></td>
        <td><para style="cell">${detailCell}</para></td>
        <td><para style="cell">${escapeXml(item.remarks ?? '—')}</para></td>
      </tr>`
        })
        .join('\n')}
    </blockTable>`

  let retroBlock =
    retroReqs.length === 0
      ? ''
      : `
    <spacer length="10"/>
    <para style="sectionHeading">4. Applicable Retroactive Requirements Status</para>
    <blockTable colWidths="75,180,120,85,63" style="dataTable" repeatRows="1">
      <tr>
        <td><para style="th">Code</para></td>
        <td><para style="th">Requirement</para></td>
        <td><para style="th">Authority / Reference</para></td>
        <td><para style="th">Status</para></td>
        <td><para style="th">Due Date</para></td>
      </tr>
      ${retroReqs
        .map(
          (rr) => `<tr>
        <td><para style="cellMonoBold">${escapeXml(rr.requirementCode)}</para></td>
        <td><para style="cell">${escapeXml(rr.subject)}</para></td>
        <td><para style="cell">${escapeXml(rr.sourceAuthority)} · ${escapeXml(rr.regulatoryReference)}</para></td>
        <td><para style="cell">${rr.closedAt ? `Verified / Closed (${escapeXml(fmtDate(rr.closedAt))})` : escapeXml(rr.applicabilityStatus)}</para></td>
        <td><para style="cell">${escapeXml(fmtDate(rr.computedDueDate))}</para></td>
      </tr>`,
        )
        .join('\n')}
    </blockTable>`

  let remarksBlock = targetStatement?.remarks
    ? `
    <spacer length="6"/>
    <blockTable colWidths="523" style="remarksBox">
      <tr>
        <td><para style="cell"><b>Attending Surveyor Remarks:</b> ${escapeXml(targetStatement.remarks)}</para></td>
      </tr>
    </blockTable>`
    : ''

  let footerSealText = sealHash
    ? `Statement: ${statementLabel} | SHA-256: ${sealHash.slice(0, 16)}...`
    : `Statement: ${statementLabel} | Unsealed Draft Preview`

  let masterAckLine = targetStatement?.masterAcknowledgedAt
    ? `Acknowledged: ${fmtDateTime(targetStatement.masterAcknowledgedAt)}`
    : 'Acknowledged: Pending Master Sign-Off'

  let issuedByLine = targetStatement
    ? `Issued by: ${targetStatement.issuedByName ?? 'Attending Surveyor'} (${fmtDateTime(targetStatement.issuedAt)})`
    : 'Issued by: Pending Stage 1 Onboard Approval'

  let masterNameLine = targetStatement?.masterName
    ? `${targetStatement.masterName}${targetStatement.masterRank ? ` (${targetStatement.masterRank})` : ''}`
    : 'Vessel Master / Owner Representative'

  return `<?xml version="1.0" encoding="utf-8"?>
<document filename="onboard-survey-statement.pdf" pageSize="A4">
  <template>
    <pageTemplate id="main">
      <pageGraphics>
        <fill color="#0b6bcb"/>
        <rect x="36" y="794" width="523" height="3" fill="yes" stroke="no"/>
        <fill color="#16202a"/>
        <setFont name="Helvetica-Bold" size="14"/>
        <drawString x="36" y="805">ONBOARD SURVEY STATEMENT</drawString>
        <fill color="#52606d"/>
        <setFont name="Helvetica" size="8.5"/>
        <drawRightString x="559" y="810">Maritime Management System (MMS)</drawRightString>
        <setFont name="Courier-Bold" size="8.5"/>
        <drawRightString x="559" y="799">${escapeXml(statementLabel)} · Rev ${revisionNo}</drawRightString>
        <stroke color="#cbd5e1"/>
        <line x1="36" y1="42" x2="559" y2="42"/>
        <fill color="#64748b"/>
        <setFont name="Helvetica" size="7.5"/>
        <drawString x="36" y="29">${escapeXml(footerSealText)}</drawString>
        <drawRightString x="559" y="29">Page <pageNumber/> of <pageCount/></drawRightString>
      </pageGraphics>
      <frame id="body" x1="36" y1="50" width="523" height="736" showBoundary="false"/>
    </pageTemplate>
  </template>

  <stylesheet>
    <paraStyle name="Normal" fontName="Helvetica" fontSize="8.5" leading="11.5" textColor="#16202a"/>
    <paraStyle name="banner" fontName="Helvetica-Bold" fontSize="8.5" leading="11.5" textColor="${bannerText}"/>
    <paraStyle name="sectionHeading" fontName="Helvetica-Bold" fontSize="10.5" leading="14" spaceBefore="6" spaceAfter="4" textColor="#0b6bcb"/>
    <paraStyle name="subHeading" fontName="Helvetica-Bold" fontSize="9" leading="12" spaceBefore="4" spaceAfter="3" textColor="#334155"/>
    <paraStyle name="th" fontName="Helvetica-Bold" fontSize="7.5" leading="10" textColor="#334155"/>
    <paraStyle name="metaLabel" fontName="Helvetica-Bold" fontSize="7" leading="9" textColor="#52606d"/>
    <paraStyle name="metaVal" fontName="Helvetica" fontSize="8.5" leading="11" textColor="#16202a"/>
    <paraStyle name="cell" fontName="Helvetica" fontSize="8" leading="10.5" textColor="#16202a"/>
    <paraStyle name="cellBold" fontName="Helvetica-Bold" fontSize="8" leading="10.5" textColor="#16202a"/>
    <paraStyle name="cellMono" fontName="Courier" fontSize="7.5" leading="10" textColor="#16202a"/>
    <paraStyle name="cellMonoBold" fontName="Courier-Bold" fontSize="7.5" leading="10" textColor="#16202a"/>
    <paraStyle name="cellMuted" fontName="Helvetica-Oblique" fontSize="8" leading="10.5" textColor="#64748b"/>
    <paraStyle name="sigTitle" fontName="Helvetica-Bold" fontSize="8" leading="10.5" textColor="#334155"/>
    <paraStyle name="sigMeta" fontName="Helvetica" fontSize="8" leading="10.5" textColor="#334155"/>
    <paraStyle name="footerNote" fontName="Helvetica" fontSize="7.5" leading="10" textColor="#64748b"/>

    <blockTableStyle id="bannerTable">
      <blockBackground colorName="${bannerBg}" start="0,0" stop="-1,-1"/>
      <lineStyle kind="BOX" colorName="${bannerBorder}" thickness="0.8"/>
      <blockLeftPadding length="8"/>
      <blockRightPadding length="8"/>
      <blockTopPadding length="6"/>
      <blockBottomPadding length="6"/>
    </blockTableStyle>

    <blockTableStyle id="metaTable">
      <blockBackground colorName="#f8fafc" start="0,0" stop="-1,-1"/>
      <lineStyle kind="GRID" colorName="#d5dde5" thickness="0.5"/>
      <blockValign value="top" start="0,0" stop="-1,-1"/>
      <blockLeftPadding length="7"/>
      <blockRightPadding length="7"/>
      <blockTopPadding length="5"/>
      <blockBottomPadding length="5"/>
    </blockTableStyle>

    <blockTableStyle id="remarksBox">
      <blockBackground colorName="#f8fafc" start="0,0" stop="-1,-1"/>
      <lineStyle kind="BOX" colorName="#d5dde5" thickness="0.5"/>
      <lineStyle kind="LINEBEFORE" colorName="#0b6bcb" thickness="2.5" start="0,0" stop="0,-1"/>
      <blockLeftPadding length="8"/>
      <blockRightPadding length="8"/>
      <blockTopPadding length="6"/>
      <blockBottomPadding length="6"/>
    </blockTableStyle>

    <blockTableStyle id="dataTable">
      <blockBackground colorName="#f1f5f9" start="0,0" stop="-1,0"/>
      <lineStyle kind="GRID" colorName="#d5dde5" thickness="0.5"/>
      <blockValign value="top" start="0,0" stop="-1,-1"/>
      <blockLeftPadding length="5"/>
      <blockRightPadding length="5"/>
      <blockTopPadding length="4"/>
      <blockBottomPadding length="4"/>
    </blockTableStyle>

    <blockTableStyle id="sigTable">
      <lineStyle kind="GRID" colorName="#9aa5b1" thickness="0.6"/>
      <blockValign value="top" start="0,0" stop="-1,-1"/>
      <blockLeftPadding length="9"/>
      <blockRightPadding length="9"/>
      <blockTopPadding length="8"/>
      <blockBottomPadding length="8"/>
    </blockTableStyle>
  </stylesheet>

  <story>
    <blockTable colWidths="523" style="bannerTable">
      <tr>
        <td><para style="banner">${escapeXml(statusBanner)}</para></td>
      </tr>
    </blockTable>

    <spacer length="8"/>

    <blockTable colWidths="174,174,175" style="metaTable">
      <tr>
        <td>
          <para style="metaLabel">VESSEL NAME</para>
          <para style="metaVal"><b>${escapeXml(job.shipName ?? '—')}</b></para>
        </td>
        <td>
          <para style="metaLabel">IMO NUMBER</para>
          <para style="metaVal">${escapeXml(job.shipImoNumber ?? '—')}</para>
        </td>
        <td>
          <para style="metaLabel">CLASS STATUS</para>
          <para style="metaVal"><b>${escapeXml(classStatusText)}</b></para>
        </td>
      </tr>
      <tr>
        <td>
          <para style="metaLabel">STATEMENT NO. / KIND</para>
          <para style="metaVal">${escapeXml(statementLabel)}${targetStatement ? ` (${escapeXml(targetStatement.statementKind)})` : ''}</para>
        </td>
        <td>
          <para style="metaLabel">PLACE OF ISSUE / PORT</para>
          <para style="metaVal">${escapeXml(portSummary)}</para>
        </td>
        <td>
          <para style="metaLabel">ATTENDANCE DATES</para>
          <para style="metaVal">${escapeXml(dateRange)}</para>
        </td>
      </tr>
      <tr>
        <td>
          <para style="metaLabel">JOB REFERENCE</para>
          <para style="metaVal"><font name="Courier" size="8">${escapeXml(job.id.slice(0, 8))}</font></para>
        </td>
        <td>
          <para style="metaLabel">REPORT STATUS</para>
          <para style="metaVal">${escapeXml(status)} (Rev ${revisionNo})</para>
        </td>
        <td>
          <para style="metaLabel">SEAL HASH (SHA-256)</para>
          <para style="metaVal"><font name="Courier" size="7.5">${escapeXml(sealHash ? sealHash.slice(0, 24) + '...' : 'Unsealed Draft')}</font></para>
        </td>
      </tr>
    </blockTable>
    ${remarksBlock}

    <spacer length="8"/>
    <para style="sectionHeading">1. Surveys &amp; Audits Conducted</para>
    <blockTable colWidths="198,80,68,110,67" style="dataTable" repeatRows="1">
      <tr>
        <td><para style="th">Survey / Audit Description</para></td>
        <td><para style="th">Status</para></td>
        <td><para style="th">Due Date</para></td>
        <td><para style="th">Window</para></td>
        <td><para style="th">Credit</para></td>
      </tr>
      ${surveyRows}
    </blockTable>
    ${continuousBlock}

    <spacer length="8"/>
    <para style="sectionHeading">2. Findings, Conditions of Class &amp; Recommendations</para>
    <para style="subHeading">2A. Conditions of Class &amp; Statutory Deficiencies</para>
    <blockTable colWidths="40,213,90,70,110" style="dataTable" repeatRows="1">
      <tr>
        <td><para style="th">Type</para></td>
        <td><para style="th">Subject &amp; Details</para></td>
        <td><para style="th">Action / Status</para></td>
        <td><para style="th">Due Date</para></td>
        <td><para style="th">Issued Onboard</para></td>
      </tr>
      ${cocRows}
    </blockTable>

    <spacer length="6"/>
    <para style="subHeading">2B. Memos &amp; Recommendations</para>
    <blockTable colWidths="40,213,90,70,110" style="dataTable" repeatRows="1">
      <tr>
        <td><para style="th">Type</para></td>
        <td><para style="th">Subject &amp; Details</para></td>
        <td><para style="th">Action / Status</para></td>
        <td><para style="th">Due Date</para></td>
        <td><para style="th">Issued Onboard</para></td>
      </tr>
      ${memoRows}
    </blockTable>

    <spacer length="8"/>
    <para style="sectionHeading">3. Certificates Issued, Endorsed, Extended, or Withdrawn Onboard</para>
    <blockTable colWidths="60,92,148,68,68,87" style="dataTable" repeatRows="1">
      <tr>
        <td><para style="th">Cert No.</para></td>
        <td><para style="th">Action / Endorsement</para></td>
        <td><para style="th">Certificate</para></td>
        <td><para style="th">Validity / Cat</para></td>
        <td><para style="th">Expiry</para></td>
        <td><para style="th">Issued Onboard</para></td>
      </tr>
      ${certRows}
    </blockTable>
    ${retroBlock}

    <spacer length="14"/>
    <blockTable colWidths="261,262" style="sigTable">
      <tr>
        <td>
          <para style="sigTitle">ATTENDING SURVEYOR</para>
          <spacer length="4"/>
          <para style="sigMeta">${escapeXml(issuedByLine)}</para>
          <spacer length="26"/>
          <para style="footerNote">________________________________________</para>
          <para style="footerNote">Signature, Name &amp; Official Stamp</para>
        </td>
        <td>
          <para style="sigTitle">MASTER / OWNER REPRESENTATIVE</para>
          <spacer length="4"/>
          <para style="sigMeta">${escapeXml(masterNameLine)}<br/>${escapeXml(masterAckLine)}</para>
          <spacer length="16"/>
          <para style="footerNote">________________________________________</para>
          <para style="footerNote">Acknowledgment Signature &amp; Ship&apos;s Stamp</para>
        </td>
      </tr>
    </blockTable>

    <spacer length="8"/>
    <para style="footerNote">
      This Onboard Survey Statement records the attending surveyor&apos;s onboard findings, class status, and certificate actions.
      Internal surveyor notes are excluded. Final register posting remains subject to Head Office Technical Review and Release.
      ${sealHash ? `Full SHA-256 Seal: ${escapeXml(sealHash)}` : ''}
    </para>
  </story>
</document>`
}

/**
 * Generates a PDF Buffer for the Onboard Survey Statement using packages/rml2pdf.
 */
export async function renderOnboardStatementPdf(
  detail: JobReportDetailPayload,
  attendanceRecords: OnboardAttendanceSummary[] = [],
  options: StatementPdfOptions = {},
): Promise<Buffer> {
  let rml = renderOnboardStatementRml(detail, attendanceRecords, options)
  let generator = new RML2PDF({ computePageCount: true })
  return generator.fromString(rml)
}

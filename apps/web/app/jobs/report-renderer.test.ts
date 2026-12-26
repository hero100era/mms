import * as assert from 'remix/assert'
import { describe, it } from 'remix/test'

import type { JobReportDetailPayload } from '../actions/jobs/report/types.ts'
import { escapeHtml, renderJobReportHtml, renderOnboardStatementHtml } from './report-renderer.ts'

function makeSampleDetail(overrides?: {
  status?: JobReportDetailPayload['report']['status']
  revisionNo?: number
}): JobReportDetailPayload {
  let status = overrides?.status ?? 'draft'
  let revisionNo = overrides?.revisionNo ?? 1
  return {
    report: {
      id: '11111111-1111-4111-8111-111111111111',
      jobId: '22222222-2222-4222-8222-222222222222',
      revisionNo,
      workflowTypeCode: 'survey_class',
      workflowTypeName: 'Classification Survey Report',
      countersignPolicy: 'if_lead_lacks_release',
      reviewPolicy: 'mandatory',
      releaseActionCode: 'survey.report.release',
      submitDeadlineDays: 14,
      status,
      supersedesReportId: null,
      amendmentReasonCode: revisionNo > 1 ? 'clerical_correction' : null,
      amendmentReasonText: revisionNo > 1 ? 'Corrected hull remark' : null,
      preparedBy: '33333333-3333-4333-8333-333333333333',
      preparedByName: 'Lead Surveyor',
      submittedAt: status === 'draft' ? null : '2026-12-10T10:00:00Z',
      countersignRequired: false,
      countersignedBy: null,
      countersignedByName: null,
      countersignedAt: null,
      reviewedBy: status === 'released' ? '44444444-4444-4444-8444-444444444444' : null,
      reviewedByName: status === 'released' ? 'Designated Reviewer' : null,
      reviewedAt: status === 'released' ? '2026-12-10T11:00:00Z' : null,
      releasedBy: status === 'released' ? '44444444-4444-4444-8444-444444444444' : null,
      releasedByName: status === 'released' ? 'Designated Reviewer' : null,
      releasedAt: status === 'released' ? '2026-12-10T12:00:00Z' : null,
      contentHash: status === 'released' ? 'abcdef0123456789' : null,
      reportDocumentId: null,
      draftDocumentId: null,
      lastAttendanceDate: '2026-12-09',
      rowVersion: 3,
      createdAt: '2026-12-09T08:00:00Z',
      updatedAt: '2026-12-10T12:00:00Z',
    },
    job: {
      id: '22222222-2222-4222-8222-222222222222',
      jobType: 'survey',
      jobStatus: 'executing',
      shipId: '55555555-5555-4555-8555-555555555555',
      shipName: 'MV <Horizon> & Co',
      shipImoNumber: '9876543',
      leadUserId: '33333333-3333-4333-8333-333333333333',
      leadUserName: 'Lead Surveyor',
      reviewerUserId: '44444444-4444-4444-8444-444444444444',
      reviewerUserName: 'Designated Reviewer',
      location: 'Singapore',
      description: 'Annual Class Survey',
      rowVersion: 2,
    },
    content: {
      surveyLines: [
        {
          id: '66666666-6666-4666-8666-666666666666',
          surveyAuditId: null,
          surveyCatalogId: 1,
          description: 'Annual Classification Survey',
          executionStatus: 'C',
          dueDate: '2027-12-09',
          postponementDate: null,
          windowFrom: '2027-09-09',
          windowTo: '2028-03-09',
          creditPeriodical: true,
        },
      ],
      checklistEntries: [
        {
          id: 101,
          surveyLineId: '66666666-6666-4666-8666-666666666666',
          itemId: 1,
          itemCode: 'HULL-01',
          itemContent: 'Cargo hold bulkhead framing',
          sectionCode: 'HULL',
          sectionTitle: 'Hull Structure',
          shipBreakdownNodeId: '77777777-7777-4777-8777-777777777777',
          breakdownNodeCode: 'HOLD-1',
          breakdownNodeName: 'Cargo Hold No. 1',
          result: 'X',
          metadata: {},
          particulars: [],
        },
      ],
      findings: [
        {
          id: '88888888-8888-4888-8888-888888888881',
          findingCommentId: null,
          findingType: 'CC',
          isPrivate: false,
          status: 'O',
          severity: 'major',
          dueDate: '2027-03-01',
          postponedDueDate: null,
          subject: 'Hatch coaming bracket wastage',
          body: 'Crop and renew port bracket',
          regulatoryReference: 'IACS UR Z7',
          shipBreakdownNodeId: null,
          issuedOnboardAt: '2026-12-09T14:00:00Z',
        },
        {
          id: '88888888-8888-4888-8888-888888888882',
          findingCommentId: null,
          findingType: 'MC',
          isPrivate: true,
          status: 'O',
          severity: 'minor',
          dueDate: null,
          postponedDueDate: null,
          subject: 'Internal surveyor handover note',
          body: 'Check ballast pump seal at next attendance',
          regulatoryReference: null,
          shipBreakdownNodeId: null,
          issuedOnboardAt: null,
        },
      ],
      publicFindings: [
        {
          id: '88888888-8888-4888-8888-888888888881',
          findingCommentId: null,
          findingType: 'CC',
          isPrivate: false,
          status: 'O',
          severity: 'major',
          dueDate: '2027-03-01',
          postponedDueDate: null,
          subject: 'Hatch coaming bracket wastage',
          body: 'Crop and renew port bracket',
          regulatoryReference: 'IACS UR Z7',
          shipBreakdownNodeId: null,
          issuedOnboardAt: '2026-12-09T14:00:00Z',
        },
      ],
      certificateLines: [
        {
          id: '99999999-9999-4999-8999-999999999999',
          certificateNo: 1,
          refCertificateId: null,
          actionCode: 'EN',
          certCode: 'CL',
          validityType: 'FT',
          category: 'C',
          description: 'Class Certificate Endorsed',
          expiryDate: '2030-12-09',
          extendedDate: null,
          issuedOnboardAt: '2026-12-09T15:00:00Z',
        },
      ],
      attendance: [
        {
          id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          attendedFrom: '2026-12-09T08:00:00Z',
          attendedTo: '2026-12-09T16:00:00Z',
          attendanceMode: 'onboard_afloat',
          portCode: 'SGSIN',
          locationDetail: 'Anchorage A',
        },
      ],
    },
    completeness: { isComplete: true, countersignRequired: false, issues: [] },
    revisions: [
      {
        id: '11111111-1111-4111-8111-111111111111',
        revisionNo,
        status,
        amendmentReasonCode: revisionNo > 1 ? 'clerical_correction' : null,
        amendmentReasonText: revisionNo > 1 ? 'Corrected hull remark' : null,
        submittedAt: status === 'draft' ? null : '2026-12-10T10:00:00Z',
        releasedAt: status === 'released' ? '2026-12-10T12:00:00Z' : null,
        contentSnapshot: null,
      },
    ],
    events: [],
    reviews: [],
  }
}

describe('ADR-0039 Deterministic HTML Report Renderer', () => {
  it('escapes HTML entities safely', () => {
    assert.equal(escapeHtml('<script>"alert(\'x\')&"</script>'), '&lt;script&gt;&quot;alert(&#39;x&#39;)&amp;&quot;&lt;/script&gt;')
  })

  it('renders watermarked draft preview and escapes vessel name', () => {
    let html = renderJobReportHtml(makeSampleDetail({ status: 'draft' }))
    assert.ok(html.includes('DRAFT (DRAFT) — NOT OFFICIAL'))
    assert.ok(html.includes('MV &lt;Horizon&gt; &amp; Co'))
    assert.ok(!html.includes('MV <Horizon>'))
    assert.ok(html.includes('HOLD-1 Cargo Hold No. 1'))
    assert.ok(html.includes('Internal surveyor handover note'))
    assert.ok(html.includes('INTERNAL'))
  })

  it('renders official released report without watermark, with content hash and amendment info', () => {
    let html = renderJobReportHtml(makeSampleDetail({ status: 'released', revisionNo: 2 }), {
      audience: 'client',
    })
    assert.ok(!html.includes('NOT OFFICIAL'))
    assert.ok(html.includes('Official Released Report'))
    assert.ok(html.includes('abcdef0123456789'))
    assert.ok(html.includes('clerical_correction'))
    assert.ok(html.includes('Hatch coaming bracket wastage'))
    assert.ok(!html.includes('Internal surveyor handover note'))
  })

  it('produces identical byte-for-byte HTML for the same input', () => {
    let detail = makeSampleDetail({ status: 'released' })
    assert.equal(renderJobReportHtml(detail), renderJobReportHtml(detail))
  })

  it('renders Onboard Survey Statement with surveys, signature blocks, and only onboard-issued findings/certificates while hiding private findings', () => {
    let detail = makeSampleDetail({ status: 'draft' })
    let html = renderOnboardStatementHtml(detail, [
      {
        attendance_mode: 'onboard_afloat',
        attended_from: '2026-12-09T08:00:00Z',
        attended_to: '2026-12-09T16:00:00Z',
        port_code: 'SGSIN',
        location_detail: 'Anchorage A',
      },
    ])
    assert.ok(html.includes('Onboard Survey Statement'))
    assert.ok(html.includes('Annual Classification Survey'))
    assert.ok(!html.includes('DRAFT PREVIEW — NOT ISSUED ONBOARD'))
    assert.ok(html.includes('Attending Surveyor'))
    assert.ok(html.includes('Master'))
    assert.ok(!html.includes('Internal surveyor handover note'))
  })

  it('renders official Onboard Survey Statement from immutable snapshot with seal hash, class status, CoC vs Memo, endorsement kind, retroactive requirements, and Master acknowledgment', () => {
    let detail = makeSampleDetail({ status: 'onboard_approved' })
    let extraFindings = [
      {
        id: '33333333-3333-4333-8333-333333333334',
        findingType: 'C',
        subject: 'Cleared Steering Gear Leak',
        body: 'Repaired and tested to satisfaction.',
        isPrivate: false,
        status: 'C',
        dueDate: '2026-12-01',
        postponedDueDate: null,
        regulatoryReference: 'SOLAS II-1/29',
        issuedOnboardAt: '2026-12-09T15:00:00Z',
        findingCommentId: null,
        severity: null,
        shipBreakdownNodeId: null,
      },
      {
        id: '33333333-3333-4333-8333-333333333335',
        findingType: 'M',
        subject: 'Ballast Tank Coating Memo',
        body: 'Monitor at next dry-docking.',
        isPrivate: false,
        status: 'A',
        dueDate: null,
        postponedDueDate: null,
        regulatoryReference: null,
        issuedOnboardAt: '2026-12-09T15:00:00Z',
        findingCommentId: null,
        severity: null,
        shipBreakdownNodeId: null,
      },
    ]
    detail.content.findings.push(...extraFindings)
    detail.content.publicFindings.push(...extraFindings)
    detail.content.certificateLines[0]!.endorsementKind = 'Annual Endorsement (Year 2)'
    detail.content.retroactiveRequirements = [
      {
        id: '55555555-5555-4555-8555-555555555555',
        requirementCode: 'RR-IMO-2026-01',
        subject: 'Enclosed Space Entry Drill Equipment',
        sourceAuthority: 'IMO',
        regulatoryReference: 'MSC.532(107)',
        applicabilityStatus: 'applicable',
        computedDueDate: '2027-01-01',
        closedAt: null,
        closedJobId: null,
      },
    ]

    let issuedStatement = {
      id: '66666666-6666-4666-8666-666666666666',
      jobId: detail.job.id,
      jobReportId: detail.report.id,
      statementNo: 'STMT-44444444-01',
      sequenceNo: 1,
      statementKind: 'final_onboard' as const,
      status: 'acknowledged' as const,
      classStatus: 'maintained_with_conditions' as const,
      issuedPlace: 'Singapore Anchorage A',
      issuedAt: '2026-12-09T16:00:00Z',
      issuedBy: '77777777-7777-4777-8777-777777777777',
      issuedByName: 'Alex Surveyor',
      reason: 'Stage 1 onboard approval',
      remarks: 'All hull items examined afloat.',
      masterName: 'Capt. Henrik Lindqvist',
      masterRank: 'Master',
      masterAcknowledgedAt: '2026-12-09T16:30:00Z',
      masterAcknowledgedBy: '77777777-7777-4777-8777-777777777777',
      masterAcknowledgedByName: 'Alex Surveyor',
      signedDocumentId: null,
      signedDocumentTitle: null,
      supersedesStatementId: null,
      supersedesStatementNo: null,
      supersededAt: null,
      supersededReason: null,
      contentHash: '9999888877776666555544443333222211110000aaaabbbbccccddddeeeeffff',
      contentSnapshot: detail.content,
      rowVersion: 1,
    }
    detail.statements = [issuedStatement]

    let html = renderOnboardStatementHtml(detail, [], { statementId: issuedStatement.id })
    assert.ok(!html.includes('DRAFT PREVIEW'))
    assert.ok(html.includes('OFFICIAL ONBOARD SURVEY STATEMENT (STMT-44444444-01)'))
    assert.ok(html.includes('Class Maintained Subject to Conditions of Class'))
    assert.ok(html.includes('Singapore Anchorage A'))
    assert.ok(html.includes('9999888877776666'))
    assert.ok(html.includes('2A. Conditions of Class &amp; Statutory Deficiencies'))
    assert.ok(html.includes('2B. Memos &amp; Recommendations'))
    assert.ok(html.includes('Cleared / Closed Onboard'))
    assert.ok(html.includes('Ballast Tank Coating Memo'))
    assert.ok(html.includes('Annual Endorsement (Year 2)'))
    assert.ok(html.includes('4. Applicable Retroactive Requirements Status'))
    assert.ok(html.includes('RR-IMO-2026-01'))
    assert.ok(html.includes('Capt. Henrik Lindqvist'))
    assert.ok(html.includes('All hull items examined afloat.'))
    assert.ok(!html.includes('Internal surveyor handover note'))

    detail.statements = [{ ...issuedStatement, status: 'superseded' }]
    let supersededHtml = renderOnboardStatementHtml(detail, [], { statementId: issuedStatement.id })
    assert.ok(supersededHtml.includes('SUPERSEDED ONBOARD STATEMENT (STMT-44444444-01)'))
  })

  it('lists credited, postponed, and deferred continuous survey items while excluding not_examined in Section 1B of the Onboard Survey Statement', () => {
    let detail = makeSampleDetail({ status: 'draft' })
    detail.content.continuousSurveyItems = [
      {
        id: 'c1111111-1111-4111-8111-111111111111',
        shipBreakdownSurveyItemId: 'd1111111-1111-4111-8111-111111111111',
        shipBreakdownNodeId: 'd2222222-2222-4222-8222-222222222222',
        surveyCatalogId: 10,
        ceEligible: true,
        lastCreditedDate: '2021-12-09',
        nextDueDate: '2026-12-09',
        effectiveDueDate: '2026-12-09',
        postponementCount: 0,
        evidenceDocumentId: null,
        evidenceDocumentTitle: null,
        postedReportId: null,
        updatedByName: 'Lead Surveyor',
        rowVersion: 1,
        nodeCode: 'ME-CYL-01',
        nodeName: 'Main Engine Cylinder No. 1',
        surveyCatalogCode: 'CMS-ME',
        surveyCatalogName: 'Main Engine Continuous Survey',
        scheme: 'CMS',
        intervalMonths: 60,
        action: 'credit',
        creditMethod: 'ce_confirmatory',
        examinationDate: '2026-12-09',
        ceOverhaulDate: '2026-11-20',
        postponeTo: null,
        postponementReason: null,
        linkedFindingLineId: null,
        linkedFindingSubject: null,
        remarks: 'Confirmatory check & running test satisfactory',
      },
      {
        id: 'c2222222-2222-4222-8222-222222222222',
        shipBreakdownSurveyItemId: 'd1111111-1111-4111-8111-111111111111',
        shipBreakdownNodeId: 'd2222222-2222-4222-8222-222222222222',
        surveyCatalogId: 10,
        ceEligible: true,
        lastCreditedDate: '2021-12-09',
        nextDueDate: '2026-12-09',
        effectiveDueDate: '2026-12-09',
        postponementCount: 0,
        evidenceDocumentId: null,
        evidenceDocumentTitle: null,
        postedReportId: null,
        updatedByName: 'Lead Surveyor',
        rowVersion: 1,
        nodeCode: 'AUX-GEN-02',
        nodeName: 'Auxiliary Generator No. 2',
        surveyCatalogCode: 'CMS-AUX',
        surveyCatalogName: 'Auxiliary Engine Continuous Survey',
        scheme: 'CMS',
        intervalMonths: 60,
        action: 'postpone',
        creditMethod: null,
        examinationDate: null,
        ceOverhaulDate: null,
        postponeTo: '2027-03-09',
        postponementReason: 'Spares awaited at next dry-dock',
        linkedFindingLineId: null,
        linkedFindingSubject: null,
        remarks: 'External running check satisfactory',
      },
      {
        id: 'c3333333-3333-4333-8333-333333333333',
        shipBreakdownSurveyItemId: 'd1111111-1111-4111-8111-111111111111',
        shipBreakdownNodeId: 'd2222222-2222-4222-8222-222222222222',
        surveyCatalogId: 10,
        ceEligible: true,
        lastCreditedDate: '2021-12-09',
        nextDueDate: '2026-12-09',
        effectiveDueDate: '2026-12-09',
        postponementCount: 0,
        evidenceDocumentId: null,
        evidenceDocumentTitle: null,
        postedReportId: null,
        updatedByName: 'Lead Surveyor',
        rowVersion: 1,
        nodeCode: 'WBT-3P',
        nodeName: 'Water Ballast Tank 3P',
        surveyCatalogCode: 'CHS-WBT',
        surveyCatalogName: 'Ballast Tank Continuous Hull Survey',
        scheme: 'CHS',
        intervalMonths: 60,
        action: 'defer_with_coc',
        creditMethod: null,
        examinationDate: null,
        ceOverhaulDate: null,
        postponeTo: null,
        postponementReason: null,
        linkedFindingLineId: '88888888-8888-4888-8888-888888888881',
        linkedFindingSubject: 'Coating breakdown on aft bulkhead',
        remarks: 'Deferred subject to CoC',
      },
      {
        id: 'c4444444-4444-4444-8444-444444444444',
        shipBreakdownSurveyItemId: 'd1111111-1111-4111-8111-111111111111',
        shipBreakdownNodeId: 'd2222222-2222-4222-8222-222222222222',
        surveyCatalogId: 10,
        ceEligible: true,
        lastCreditedDate: '2021-12-09',
        nextDueDate: '2026-12-09',
        effectiveDueDate: '2026-12-09',
        postponementCount: 0,
        evidenceDocumentId: null,
        evidenceDocumentTitle: null,
        postedReportId: null,
        updatedByName: 'Lead Surveyor',
        rowVersion: 1,
        nodeCode: 'FW-PUMP-01',
        nodeName: 'Fresh Water Pump No. 1',
        surveyCatalogCode: 'CMS-PUMP',
        surveyCatalogName: 'Pump Continuous Survey',
        scheme: 'CMS',
        intervalMonths: 60,
        action: 'not_examined',
        creditMethod: null,
        examinationDate: null,
        ceOverhaulDate: null,
        postponeTo: null,
        postponementReason: null,
        linkedFindingLineId: null,
        linkedFindingSubject: null,
        remarks: 'Not examined during this attendance',
      },
    ]

    let html = renderOnboardStatementHtml(detail, [])
    assert.ok(html.includes('1B. Continuous Survey Items (CMS / CHS / Periodic)'))
    assert.ok(html.includes('ME-CYL-01'))
    assert.ok(html.includes('CE Confirmatory'))
    assert.ok(html.includes('CE Overhaul: 2026-11-20'))
    assert.ok(html.includes('Confirmatory check &amp; running test satisfactory'))
    assert.ok(html.includes('AUX-GEN-02'))
    assert.ok(html.includes('Postpone to 2027-03-09'))
    assert.ok(html.includes('Spares awaited at next dry-dock'))
    assert.ok(html.includes('WBT-3P'))
    assert.ok(html.includes('Defer (CoC)'))
    assert.ok(html.includes('CoC: Coating breakdown on aft bulkhead'))
    assert.ok(!html.includes('FW-PUMP-01'))
  })
})

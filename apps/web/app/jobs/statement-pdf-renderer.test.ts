import * as assert from 'remix/assert'
import { describe, it } from 'remix/test'
import type { JobReportDetailPayload } from '../actions/jobs/report/types.ts'
import { renderOnboardStatementPdf, renderOnboardStatementRml } from './statement-pdf-renderer.ts'

function makeDetail(status: JobReportDetailPayload['report']['status'] = 'draft'): JobReportDetailPayload {
  return {
    job: {
      id: '44444444-4444-4444-8444-444444444444',
      jobType: 'survey',
      jobStatus: 'executing',
      description: 'Annual Class Survey',
      location: 'Singapore',
      shipId: '22222222-2222-4222-8222-222222222222',
      shipName: 'MV <Pacific> & Star',
      shipImoNumber: '9876543',
      leadUserId: '77777777-7777-4777-8777-777777777777',
      leadUserName: 'Alex Surveyor',
      reviewerUserId: '88888888-8888-4888-8888-888888888888',
      reviewerUserName: 'Senior Reviewer',
      rowVersion: 1,
    },
    report: {
      id: '33333333-3333-4333-8333-333333333333',
      jobId: '44444444-4444-4444-8444-444444444444',
      workflowTypeCode: 'class_periodical',
      workflowTypeName: 'Class Periodical Survey Report',
      countersignPolicy: 'if_lead_lacks_release',
      reviewPolicy: 'mandatory',
      releaseActionCode: 'survey.report.release',
      submitDeadlineDays: 14,
      revisionNo: 1,
      status,
      preparedBy: '77777777-7777-4777-8777-777777777777',
      preparedByName: 'Alex Surveyor',
      countersignRequired: false,
      countersignedBy: null,
      countersignedByName: null,
      countersignedAt: null,
      reviewedBy: null,
      reviewedByName: null,
      reviewedAt: null,
      releasedBy: null,
      releasedByName: null,
      releasedAt: null,
      onboardApprovedBy: status === 'draft' ? null : '77777777-7777-4777-8777-777777777777',
      onboardApprovedAt: status === 'draft' ? null : '2026-12-09T16:00:00Z',
      onboardContentHash: status === 'draft' ? null : '9999888877776666555544443333222211110000aaaabbbbccccddddeeeeffff',
      submittedAt: null,
      amendmentReasonCode: null,
      amendmentReasonText: null,
      supersedesReportId: null,
      contentHash: null,
      reportDocumentId: null,
      draftDocumentId: null,
      lastAttendanceDate: '2026-12-09',
      rowVersion: 1,
      createdAt: '2026-12-09T08:00:00Z',
      updatedAt: '2026-12-09T16:00:00Z',
    },
    content: {
      surveyLines: [
        {
          id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          surveyAuditId: null,
          surveyCatalogId: null,
              description: 'Annual Classification Survey',
          executionStatus: 'completed',
          dueDate: '2026-12-31',
          windowFrom: '2026-09-30',
          windowTo: '2027-03-31',
          postponementDate: null,
          creditPeriodical: true,
        },
      ],
      jobChecklists: [],
      checklistEntries: [],
      attendance: [],
      findings: [
        {
          id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
          findingCommentId: null,
          findingType: 'C',
          severity: 'major',
          subject: 'Port Hatch Coaming Wastage',
          body: 'Renew wasted bracket before next dry-docking.',
          dueDate: '2027-03-01',
          postponedDueDate: null,
          status: 'A',
          isPrivate: false,
          regulatoryReference: 'IACS UR Z10.2',
          shipBreakdownNodeId: null,
          issuedOnboardAt: '2026-12-09T15:00:00Z',
        },
        {
          id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
          findingCommentId: null,
          findingType: 'M',
          severity: null,
          subject: 'Private Handover Remark',
          body: 'Strictly internal — must never appear on PDF.',
          dueDate: null,
          postponedDueDate: null,
          status: 'A',
          isPrivate: true,
          regulatoryReference: null,
          shipBreakdownNodeId: null,
          issuedOnboardAt: null,
        },
      ],
      publicFindings: [
        {
          id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
          findingCommentId: null,
          findingType: 'C',
          severity: 'major',
          subject: 'Port Hatch Coaming Wastage',
          body: 'Renew wasted bracket before next dry-docking.',
          dueDate: '2027-03-01',
          postponedDueDate: null,
          status: 'A',
          isPrivate: false,
          regulatoryReference: 'IACS UR Z10.2',
          shipBreakdownNodeId: null,
          issuedOnboardAt: '2026-12-09T15:00:00Z',
        },
      ],
      certificateLines: [
        {
          id: 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
          refCertificateId: null,
          actionCode: 'EN',
          certificateNo: 900001,
          certCode: 'CL',
          validityType: 'F',
          category: 'IC',
          description: 'Class Certificate',
          endorsementKind: 'Annual Endorsement (Year 2)',
          expiryDate: '2030-12-10',
          extendedDate: null,
          lineStatus: 'active',
          issuedOnboardAt: '2026-12-09T15:30:00Z',
        },
      ],
      continuousSurveyItems: [],
      retroactiveRequirements: [
        {
          id: 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
          requirementCode: 'RR-IMO-2026-01',
          subject: 'Enclosed Space Entry Drill Equipment',
          sourceAuthority: 'IMO',
          regulatoryReference: 'MSC.532(107)',
          applicabilityStatus: 'applicable',
          computedDueDate: '2027-01-01',
          closedAt: null,
          closedJobId: null,
        },
      ],
    },
    completeness: { isComplete: true, countersignRequired: false, issues: [] },
    revisions: [
      {
        id: '33333333-3333-4333-8333-333333333333',
        revisionNo: 1,
        status,
        amendmentReasonCode: null,
        amendmentReasonText: null,
        submittedAt: null,
        releasedAt: null,
        contentSnapshot: null,
      },
    ],
    statements: [],
    events: [],
    reviews: [],
  }
}

describe('ADR-0044 RML2PDF Onboard Survey Statement Renderer', () => {
  it('renders XML-escaped draft preview RML and generates a valid PDF buffer via rml2pdf', async () => {
    let detail = makeDetail('draft')
    let attendance = [
      {
        attendance_mode: 'onboard_afloat',
        attended_from: '2026-12-09T08:00:00Z',
        attended_to: '2026-12-09T16:00:00Z',
        port_code: 'SGSIN',
        location_detail: 'Anchorage A',
      },
    ]

    let rml = renderOnboardStatementRml(detail, attendance)
    assert.ok(rml.includes('DRAFT PREVIEW — NOT ISSUED ONBOARD'))
    assert.ok(rml.includes('MV &lt;Pacific&gt; &amp; Star'))
    assert.ok(rml.includes('Port Hatch Coaming Wastage'))
    assert.ok(rml.includes('Annual Endorsement (Year 2)'))
    assert.ok(rml.includes('RR-IMO-2026-01'))
    assert.ok(!rml.includes('Private Handover Remark'))

    let pdf = await renderOnboardStatementPdf(detail, attendance)
    assert.ok(Buffer.isBuffer(pdf))
    assert.equal(pdf.subarray(0, 5).toString('ascii'), '%PDF-')
    assert.ok(pdf.length > 1500, `Expected non-trivial PDF size, got ${pdf.length} bytes`)
  })

  it('renders official and superseded statements from immutable snapshot via rml2pdf', async () => {
    let detail = makeDetail('onboard_approved')
    let stmt = {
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
      remarks: 'Hull examined afloat.',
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
    detail.statements = [stmt]

    let rml = renderOnboardStatementRml(detail, [], { statementId: stmt.id })
    assert.ok(!rml.includes('DRAFT PREVIEW'))
    assert.ok(rml.includes('OFFICIAL ONBOARD SURVEY STATEMENT (STMT-44444444-01)'))
    assert.ok(rml.includes('Class Maintained Subject to Conditions of Class'))
    assert.ok(rml.includes('Capt. Henrik Lindqvist'))
    assert.ok(rml.includes('9999888877776666'))
    assert.ok(!rml.includes('Private Handover Remark'))

    let pdf = await renderOnboardStatementPdf(detail, [], { statementId: stmt.id })
    assert.equal(pdf.subarray(0, 5).toString('ascii'), '%PDF-')
    assert.ok(pdf.length > 1500)

    detail.statements = [{ ...stmt, status: 'superseded' }]
    let supRml = renderOnboardStatementRml(detail, [], { statementId: stmt.id })
    assert.ok(supRml.includes('SUPERSEDED ONBOARD STATEMENT (STMT-44444444-01)'))
  })

  it('renders credited, postponed, and deferred continuous survey items while excluding not_examined in Section 1B RML and compiles valid PDF', async () => {
    let detail = makeDetail('draft')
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
        creditMethod: 'surveyor_open_up',
        examinationDate: '2026-12-09',
        ceOverhaulDate: '2026-11-20',
        postponeTo: null,
        postponementReason: null,
        linkedFindingLineId: null,
        linkedFindingSubject: null,
        remarks: 'Opened up & gauged within limits',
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
        postponementReason: 'Awaiting spares',
        linkedFindingLineId: null,
        linkedFindingSubject: null,
        remarks: 'External check ok',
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
        linkedFindingLineId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        linkedFindingSubject: 'Port Hatch Coaming Wastage',
        remarks: 'CoC issued for bearing wear',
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

    let rml = renderOnboardStatementRml(detail, [])
    assert.ok(rml.includes('1B. Continuous Survey Items (CMS / CHS / Periodic)'))
    assert.ok(rml.includes('ME-CYL-01'))
    assert.ok(rml.includes('Surveyor Open-Up'))
    assert.ok(rml.includes('CE: 2026-11-20'))
    assert.ok(rml.includes('Opened up &amp; gauged within limits'))
    assert.ok(rml.includes('AUX-GEN-02'))
    assert.ok(rml.includes('Postpone to 2027-03-09'))
    assert.ok(rml.includes('Awaiting spares'))
    assert.ok(rml.includes('WBT-3P'))
    assert.ok(rml.includes('Defer (CoC)'))
    assert.ok(rml.includes('CoC: Port Hatch Coaming Wastage'))
    assert.ok(!rml.includes('FW-PUMP-01'))

    let pdf = await renderOnboardStatementPdf(detail, [])
    assert.ok(Buffer.isBuffer(pdf))
    assert.equal(pdf.subarray(0, 5).toString('ascii'), '%PDF-')
    assert.ok(pdf.length > 1500)
  })
})

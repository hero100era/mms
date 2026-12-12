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
          nextDueDate: '2027-12-09',
          postponementDate: null,
          rangeFromDate: '2027-09-09',
          rangeToDate: '2028-03-09',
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

  it('renders Onboard Survey Statement with surveys, public findings, certificates, and signature blocks while hiding private findings', () => {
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
    assert.ok(html.includes('Hatch coaming bracket wastage'))
    assert.ok(html.includes('Class Certificate Endorsed'))
    assert.ok(html.includes('Attending Surveyor'))
    assert.ok(html.includes('Master'))
    assert.ok(!html.includes('Internal surveyor handover note'))
  })
})

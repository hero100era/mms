import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type {
  PaCommentsRow,
  PaDocumentRevisionsRow,
  PaDocumentsRow,
  PaLetterItemsRow,
  PaLettersRow,
  PaSubmissionsRow,
} from '@mms/pgrst-client'

import {
  buildDrawingWorkflowMap,
  buildLetterReadinessMap,
  buildProjectSearchOrClause,
  filterProjectComments,
  findActiveSubmissions,
  getAllowedProjectStatusTransitions,
  getEligibleRevisionsForDraftLetter,
  isSodBlockedForLetterIssue,
  normalizeCommentFilter,
  normalizePlanApprovalView,
  normalizeProjectStatusFilter,
  sanitizeIlikeTerm,
} from './workflow.ts'

describe('Plan Approval drawing-centric workflow helpers', () => {
  it('normalizes canonical and legacy tab parameters to the 5 project views', () => {
    assert.equal(normalizePlanApprovalView(null), 'drawings')
    assert.equal(normalizePlanApprovalView('drawings'), 'drawings')
    assert.equal(normalizePlanApprovalView('documents'), 'drawings')
    assert.equal(normalizePlanApprovalView('comments'), 'comments')
    assert.equal(normalizePlanApprovalView('review'), 'comments')
    assert.equal(normalizePlanApprovalView('letters'), 'letters')
    assert.equal(normalizePlanApprovalView('handover'), 'handover')
    assert.equal(normalizePlanApprovalView('setup'), 'setup')
    assert.equal(normalizePlanApprovalView('overview'), 'setup')
    assert.equal(normalizePlanApprovalView('disciplines'), 'setup')
  })

  it('filters project-wide review comments by open, blocking NC, responded, SAV, and all', () => {
    assert.equal(normalizeCommentFilter(null), 'all_open')
    assert.equal(normalizeCommentFilter('unknown'), 'all_open')
    assert.equal(normalizeCommentFilter('blocking_nc'), 'blocking_nc')
    assert.equal(normalizeCommentFilter('responded'), 'responded')
    assert.equal(normalizeCommentFilter('survey_attention'), 'survey_attention')
    assert.equal(normalizeCommentFilter('all'), 'all')

    let comments = [
      { id: 'c-1', severity: 'non_conformity', status: 'open' } as PaCommentsRow,
      { id: 'c-2', severity: 'observation', status: 'responded' } as PaCommentsRow,
      { id: 'c-3', severity: 'survey_attention', status: 'open' } as PaCommentsRow,
      { id: 'c-4', severity: 'non_conformity', status: 'closed' } as PaCommentsRow,
      { id: 'c-5', severity: 'survey_attention', status: 'carried_to_survey' } as PaCommentsRow,
    ]

    assert.deepEqual(
      filterProjectComments(comments, 'all_open').map((c) => c.id),
      ['c-1', 'c-2', 'c-3'],
    )
    assert.deepEqual(
      filterProjectComments(comments, 'blocking_nc').map((c) => c.id),
      ['c-1'],
    )
    assert.deepEqual(
      filterProjectComments(comments, 'responded').map((c) => c.id),
      ['c-2'],
    )
    assert.deepEqual(
      filterProjectComments(comments, 'survey_attention').map((c) => c.id),
      ['c-3', 'c-5'],
    )
    assert.equal(filterProjectComments(comments, 'all').length, 5)
  })

  it('tracks a drawing across Upload -> Draft -> Submitted -> Under Review -> Comments Open -> Ready for Letter -> Approved', () => {
    let doc = { id: 'doc-1', document_no: 'HULL-001', title: 'Midship Section', status: 'active' } as PaDocumentsRow

    let m0 = buildDrawingWorkflowMap({
      documents: [doc],
      revisions: [],
      comments: [],
      letters: [],
      letterItems: [],
    })
    assert.equal(m0.get('doc-1')?.statusKey, 'awaiting_upload')
    assert.equal(m0.get('doc-1')?.stepIndex, 1)

    let mDraft = buildDrawingWorkflowMap({
      documents: [doc],
      revisions: [{ id: 'rev-1', document_id: 'doc-1', submission_no: 1, submission_status: 'draft' } as PaDocumentRevisionsRow],
      comments: [],
      letters: [],
      letterItems: [],
    })
    assert.equal(mDraft.get('doc-1')?.statusKey, 'in_draft')
    assert.equal(mDraft.get('doc-1')?.stepIndex, 1)

    let mSub = buildDrawingWorkflowMap({
      documents: [doc],
      revisions: [{ id: 'rev-1', document_id: 'doc-1', submission_no: 1, submission_status: 'submitted' } as PaDocumentRevisionsRow],
      comments: [],
      letters: [],
      letterItems: [],
    })
    assert.equal(mSub.get('doc-1')?.statusKey, 'submitted')
    assert.equal(mSub.get('doc-1')?.stepIndex, 2)

    let mReview = buildDrawingWorkflowMap({
      documents: [doc],
      revisions: [{ id: 'rev-1', document_id: 'doc-1', submission_no: 1, submission_status: 'acknowledged' } as PaDocumentRevisionsRow],
      comments: [{ id: 'c-1', revision_id: 'rev-1', severity: 'non_conformity', status: 'open' } as PaCommentsRow],
      letters: [],
      letterItems: [],
    })
    assert.equal(mReview.get('doc-1')?.statusKey, 'comments_open')
    assert.equal(mReview.get('doc-1')?.openBlockingNcCount, 1)
    assert.equal(mReview.get('doc-1')?.stepIndex, 3)

    let mStaged = buildDrawingWorkflowMap({
      documents: [doc],
      revisions: [{ id: 'rev-1', document_id: 'doc-1', submission_no: 1, submission_status: 'acknowledged' } as PaDocumentRevisionsRow],
      comments: [{ id: 'c-1', revision_id: 'rev-1', severity: 'non_conformity', status: 'closed' } as PaCommentsRow],
      letters: [{ id: 'let-1', title: 'Hull Approval', status: 'draft' } as PaLettersRow],
      letterItems: [{ id: 'li-1', letter_id: 'let-1', revision_id: 'rev-1', determination: 'approved' } as PaLetterItemsRow],
    })
    assert.equal(mStaged.get('doc-1')?.statusKey, 'ready_for_letter')
    assert.equal(mStaged.get('doc-1')?.stepIndex, 4)

    let mIssued = buildDrawingWorkflowMap({
      documents: [doc],
      revisions: [{ id: 'rev-1', document_id: 'doc-1', submission_no: 1, submission_status: 'acknowledged' } as PaDocumentRevisionsRow],
      comments: [],
      letters: [{ id: 'let-1', letter_no: 'PAL-2026-000001', title: 'Hull Approval', status: 'issued' } as PaLettersRow],
      letterItems: [
        {
          id: 'li-1',
          letter_id: 'let-1',
          letter_no: 'PAL-2026-000001',
          revision_id: 'rev-1',
          determination: 'approved',
        } as PaLetterItemsRow,
      ],
    })
    assert.equal(mIssued.get('doc-1')?.statusKey, 'approved')
    assert.equal(mIssued.get('doc-1')?.stepIndex, 5)
  })

  it('distinguishes blocking non-conformity comments from site-surveyor follow-up comments on draft letters', () => {
    let letters = [{ id: 'let-1', title: 'Batch 1 Approval', status: 'draft' } as PaLettersRow]
    let letterItems = [
      {
        id: 'li-1',
        letter_id: 'let-1',
        revision_id: 'rev-1',
        determination: 'approved_with_comments',
        requires_survey_verification: true,
      } as PaLetterItemsRow,
    ]

    let blocked = buildLetterReadinessMap({
      letters,
      letterItems,
      comments: [
        { id: 'c-1', revision_id: 'rev-1', severity: 'non_conformity', status: 'open' } as PaCommentsRow,
        { id: 'c-2', revision_id: 'rev-1', severity: 'survey_attention', status: 'open' } as PaCommentsRow,
      ],
    })
    assert.equal(blocked.get('let-1')?.ready, false)
    assert.equal(blocked.get('let-1')?.blockingNcCount, 1)
    assert.equal(blocked.get('let-1')?.siteSurveyorCommentsCount, 1)
    assert.equal(blocked.get('let-1')?.savItemsCount, 1)

    let ready = buildLetterReadinessMap({
      letters,
      letterItems,
      comments: [
        { id: 'c-1', revision_id: 'rev-1', severity: 'non_conformity', status: 'closed' } as PaCommentsRow,
        { id: 'c-2', revision_id: 'rev-1', severity: 'survey_attention', status: 'carried_to_survey' } as PaCommentsRow,
      ],
    })
    assert.equal(ready.get('let-1')?.ready, true)
    assert.equal(ready.get('let-1')?.blockingNcCount, 0)
    assert.equal(ready.get('let-1')?.siteSurveyorCommentsCount, 1)
  })

  it('identifies active ready draft transmittals and submitted transmittals awaiting acknowledgment', () => {
    let res = findActiveSubmissions([
      { id: 's-1', status: 'draft', revision_count: 0 } as PaSubmissionsRow,
      { id: 's-2', status: 'draft', revision_count: 2 } as PaSubmissionsRow,
      { id: 's-3', status: 'submitted', revision_count: 1 } as PaSubmissionsRow,
      { id: 's-4', status: 'acknowledged', revision_count: 1 } as PaSubmissionsRow,
    ])
    assert.equal(res.readyDrafts.length, 1)
    assert.equal(res.readyDrafts[0].id, 's-2')
    assert.equal(res.awaitingAck.length, 1)
    assert.equal(res.awaitingAck[0].id, 's-3')
  })

  it('filters eligible revisions for a draft letter by acknowledgment, discipline, and deduplication', () => {
    let letter = { id: 'let-1', discipline_id: 'disc-hull', letter_kind: 'approval', prepared_by: 'u-1' } as PaLettersRow
    let revisions = [
      { id: 'rev-1', primary_discipline_id: 'disc-hull', submission_status: 'acknowledged', status: 'under_review' } as PaDocumentRevisionsRow,
      { id: 'rev-2', primary_discipline_id: 'disc-hull', submission_status: 'acknowledged', status: 'under_review' } as PaDocumentRevisionsRow,
      { id: 'rev-3', primary_discipline_id: 'disc-hull', submission_status: 'draft', status: 'submitted' } as PaDocumentRevisionsRow,
      { id: 'rev-4', primary_discipline_id: 'disc-mach', submission_status: 'acknowledged', status: 'under_review' } as PaDocumentRevisionsRow,
      { id: 'rev-5', primary_discipline_id: 'disc-hull', submission_status: 'acknowledged', status: 'superseded' } as PaDocumentRevisionsRow,
    ]
    let existingItems = [{ id: 'li-1', letter_id: 'let-1', revision_id: 'rev-1' } as PaLetterItemsRow]

    let eligible = getEligibleRevisionsForDraftLetter({ letter, revisions, existingItems })
    assert.deepEqual(
      eligible.map((r) => r.id),
      ['rev-2'],
    )

    assert.equal(isSodBlockedForLetterIssue(letter, 'u-1'), true)
    assert.equal(isSodBlockedForLetterIssue(letter, 'u-2'), false)
    assert.equal(
      isSodBlockedForLetterIssue({ ...letter, letter_kind: 'comment_sheet' }, 'u-1'),
      false,
    )
  })

  it('normalizes project status filter defaulting to open and builds safe PostgREST ilike clauses', () => {
    assert.equal(normalizeProjectStatusFilter(null), 'open')
    assert.equal(normalizeProjectStatusFilter(undefined), 'open')
    assert.equal(normalizeProjectStatusFilter(''), 'all')
    assert.equal(normalizeProjectStatusFilter('all'), 'all')
    assert.equal(normalizeProjectStatusFilter('open'), 'open')
    assert.equal(normalizeProjectStatusFilter('on_hold'), 'on_hold')
    assert.equal(normalizeProjectStatusFilter('closed'), 'closed')
    assert.equal(normalizeProjectStatusFilter('cancelled'), 'cancelled')
    assert.equal(normalizeProjectStatusFilter('active'), 'open')

    assert.equal(sanitizeIlikeTerm('MV (Nordic), *1001*%'), 'MV Nordic 1001')
    let clause = buildProjectSearchOrClause('Nordic', ['p-1', 'p-2'])
    assert.match(clause, /project_no\.ilike\.\*Nordic\*/)
    assert.match(clause, /title\.ilike\.\*Nordic\*/)
    assert.match(clause, /id\.in\.\(p-1,p-2\)/)
  })

  it('returns valid project status transitions matching api.pa_project_set_status', () => {
    assert.deepEqual(
      getAllowedProjectStatusTransitions('open').map((t) => t.value),
      ['on_hold', 'closed', 'cancelled'],
    )
    assert.deepEqual(
      getAllowedProjectStatusTransitions('on_hold').map((t) => t.value),
      ['open', 'closed', 'cancelled'],
    )
    assert.deepEqual(getAllowedProjectStatusTransitions('closed'), [])
    assert.deepEqual(getAllowedProjectStatusTransitions('cancelled'), [])
  })
})

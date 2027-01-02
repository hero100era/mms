import type {
  PaCommentsRow,
  PaDocumentRevisionsRow,
  PaDocumentsRow,
  PaLetterItemsRow,
  PaLettersRow,
  PaSubmissionsRow,
} from '@mms/pgrst-client'

export type PlanApprovalView = 'drawings' | 'comments' | 'letters' | 'handover' | 'setup'

export type PlanApprovalTab =
  | PlanApprovalView
  | 'overview'
  | 'disciplines'
  | 'documents'
  | 'review'

export type CommentFilterKey = 'all_open' | 'blocking_nc' | 'responded' | 'survey_attention' | 'all'

export type WorkflowTone = 'info' | 'success' | 'warn' | 'danger' | 'neutral'

export type DrawingStatusKey =
  | 'awaiting_upload'
  | 'in_draft'
  | 'submitted'
  | 'under_review'
  | 'comments_open'
  | 'ready_for_letter'
  | 'approved'
  | 'returned'

export interface DrawingWorkflowInfo {
  statusKey: DrawingStatusKey
  label: string
  tone: WorkflowTone
  detail: string
  stepIndex: 1 | 2 | 3 | 4 | 5
  latestRevision: PaDocumentRevisionsRow | null
  openCommentsCount: number
  openBlockingNcCount: number
  surveyAttentionCommentsCount: number
  stagedLetterItem: PaLetterItemsRow | null
  stagedLetter: PaLettersRow | null
  issuedLetterItem: PaLetterItemsRow | null
  issuedLetter: PaLettersRow | null
}

export interface LetterReadinessInfo {
  ready: boolean
  itemCount: number
  blockingNcCount: number
  siteSurveyorCommentsCount: number
  savItemsCount: number
  reason: string
}

export function normalizePlanApprovalView(raw: string | null | undefined): PlanApprovalView {
  switch (raw) {
    case 'comments':
    case 'review':
      return 'comments'
    case 'letters':
      return 'letters'
    case 'handover':
      return 'handover'
    case 'setup':
    case 'overview':
    case 'disciplines':
      return 'setup'
    case 'drawings':
    case 'documents':
    default:
      return 'drawings'
  }
}

export function normalizeCommentFilter(raw: string | null | undefined): CommentFilterKey {
  switch (raw) {
    case 'blocking_nc':
    case 'responded':
    case 'survey_attention':
    case 'all':
      return raw
    case 'all_open':
    default:
      return 'all_open'
  }
}

export function isCommentOpen(c: PaCommentsRow): boolean {
  return c.status !== 'closed' && c.status !== 'carried_to_survey' && c.status !== 'withdrawn'
}

export function isSiteSurveyorFollowupComment(c: PaCommentsRow): boolean {
  return c.status === 'carried_to_survey' || (isCommentOpen(c) && c.severity === 'survey_attention')
}

export function filterProjectComments(
  comments: PaCommentsRow[],
  filter: CommentFilterKey,
): PaCommentsRow[] {
  switch (filter) {
    case 'blocking_nc':
      return comments.filter((c) => isCommentOpen(c) && c.severity === 'non_conformity')
    case 'responded':
      return comments.filter((c) => c.status === 'responded')
    case 'survey_attention':
      return comments.filter(isSiteSurveyorFollowupComment)
    case 'all':
      return comments
    case 'all_open':
    default:
      return comments.filter(isCommentOpen)
  }
}

export function buildDrawingWorkflowMap(params: {
  documents: PaDocumentsRow[]
  revisions: PaDocumentRevisionsRow[]
  comments: PaCommentsRow[]
  letters: PaLettersRow[]
  letterItems: PaLetterItemsRow[]
}): Map<string, DrawingWorkflowInfo> {
  let { documents, revisions, comments, letters, letterItems } = params

  let letterById = new Map<string, PaLettersRow>()
  for (let l of letters) {
    if (l.id) letterById.set(l.id, l)
  }

  let itemsByRevisionId = new Map<string, PaLetterItemsRow[]>()
  for (let li of letterItems) {
    if (!li.revision_id) continue
    let bucket = itemsByRevisionId.get(li.revision_id) ?? []
    bucket.push(li)
    itemsByRevisionId.set(li.revision_id, bucket)
  }

  let revisionsByDocId = new Map<string, PaDocumentRevisionsRow[]>()
  for (let r of revisions) {
    if (!r.document_id) continue
    let bucket = revisionsByDocId.get(r.document_id) ?? []
    bucket.push(r)
    revisionsByDocId.set(r.document_id, bucket)
  }

  let commentsByRevisionId = new Map<string, PaCommentsRow[]>()
  for (let c of comments) {
    if (!c.revision_id) continue
    let bucket = commentsByRevisionId.get(c.revision_id) ?? []
    bucket.push(c)
    commentsByRevisionId.set(c.revision_id, bucket)
  }

  let result = new Map<string, DrawingWorkflowInfo>()

  for (let doc of documents) {
    if (!doc.id) continue
    let docRevs = revisionsByDocId.get(doc.id) ?? []
    let latestRev = docRevs[0] ?? null

    // Gather open comments across active revisions of this drawing (prioritizing latest revision)
    let docComments: PaCommentsRow[] = []
    for (let r of docRevs) {
      if (r.id) {
        let rc = commentsByRevisionId.get(r.id)
        if (rc) docComments.push(...rc)
      }
    }
    let openComments = docComments.filter(isCommentOpen)
    let openBlockingNc = openComments.filter((c) => c.severity === 'non_conformity')
    let surveyAttentionComments = docComments.filter(isSiteSurveyorFollowupComment)

    if (!latestRev) {
      result.set(doc.id, {
        statusKey: 'awaiting_upload',
        label: 'Awaiting Upload',
        tone: 'neutral',
        detail: 'Open drawing to upload Rev A',
        stepIndex: 1,
        latestRevision: null,
        openCommentsCount: openComments.length,
        openBlockingNcCount: openBlockingNc.length,
        surveyAttentionCommentsCount: surveyAttentionComments.length,
        stagedLetterItem: null,
        stagedLetter: null,
        issuedLetterItem: null,
        issuedLetter: null,
      })
      continue
    }

    let latestItems = latestRev.id ? (itemsByRevisionId.get(latestRev.id) ?? []) : []
    let issuedItem =
      latestItems.find((li) => {
        let l = li.letter_id ? letterById.get(li.letter_id) : null
        return l?.status === 'issued'
      }) ?? null
    let issuedLetter = issuedItem?.letter_id ? (letterById.get(issuedItem.letter_id) ?? null) : null

    let stagedItem =
      latestItems.find((li) => {
        let l = li.letter_id ? letterById.get(li.letter_id) : null
        return l?.status === 'draft'
      }) ?? null
    let stagedLetter = stagedItem?.letter_id ? (letterById.get(stagedItem.letter_id) ?? null) : null

    let latestRevOpenComments = latestRev.id
      ? (commentsByRevisionId.get(latestRev.id) ?? []).filter(isCommentOpen)
      : []
    let latestRevBlockingNc = latestRevOpenComments.filter((c) => c.severity === 'non_conformity')

    if (issuedItem) {
      let det = issuedItem.determination ?? 'approved'
      let isReturned = det === 'returned_for_resubmission' || det === 'rejected' || det === 'not_approved'
      result.set(doc.id, {
        statusKey: isReturned ? 'returned' : 'approved',
        label: det.replace(/_/g, ' '),
        tone: isReturned ? 'danger' : det === 'approved' ? 'success' : 'info',
        detail: issuedItem.letter_no ? `Released via ${issuedItem.letter_no}` : 'Released via Approval Letter',
        stepIndex: isReturned ? 1 : 5,
        latestRevision: latestRev,
        openCommentsCount: openComments.length,
        openBlockingNcCount: openBlockingNc.length,
        surveyAttentionCommentsCount: surveyAttentionComments.length,
        stagedLetterItem: stagedItem,
        stagedLetter,
        issuedLetterItem: issuedItem,
        issuedLetter,
      })
    } else if (stagedItem) {
      result.set(doc.id, {
        statusKey: 'ready_for_letter',
        label: 'Ready for Letter',
        tone: latestRevBlockingNc.length > 0 ? 'warn' : 'info',
        detail:
          latestRevBlockingNc.length > 0
            ? `Staged (${latestRevBlockingNc.length} blocking NC open)`
            : `Staged as ${(stagedItem.determination ?? 'approved').replace(/_/g, ' ')}`,
        stepIndex: 4,
        latestRevision: latestRev,
        openCommentsCount: openComments.length,
        openBlockingNcCount: openBlockingNc.length,
        surveyAttentionCommentsCount: surveyAttentionComments.length,
        stagedLetterItem: stagedItem,
        stagedLetter,
        issuedLetterItem: null,
        issuedLetter: null,
      })
    } else if (latestRevOpenComments.length > 0) {
      result.set(doc.id, {
        statusKey: 'comments_open',
        label: `${latestRevOpenComments.length} Comment${latestRevOpenComments.length === 1 ? '' : 's'} Open`,
        tone: latestRevBlockingNc.length > 0 ? 'danger' : 'warn',
        detail:
          latestRevBlockingNc.length > 0
            ? `${latestRevBlockingNc.length} non-conformity blocking approval`
            : 'Technical discussion in progress',
        stepIndex: 3,
        latestRevision: latestRev,
        openCommentsCount: openComments.length,
        openBlockingNcCount: openBlockingNc.length,
        surveyAttentionCommentsCount: surveyAttentionComments.length,
        stagedLetterItem: null,
        stagedLetter: null,
        issuedLetterItem: null,
        issuedLetter: null,
      })
    } else if (latestRev.submission_status === 'acknowledged') {
      result.set(doc.id, {
        statusKey: 'under_review',
        label: 'Under Review',
        tone: 'info',
        detail: `Transmittal #${latestRev.submission_no ?? '?'} acknowledged`,
        stepIndex: 3,
        latestRevision: latestRev,
        openCommentsCount: openComments.length,
        openBlockingNcCount: openBlockingNc.length,
        surveyAttentionCommentsCount: surveyAttentionComments.length,
        stagedLetterItem: null,
        stagedLetter: null,
        issuedLetterItem: null,
        issuedLetter: null,
      })
    } else if (latestRev.submission_status === 'submitted') {
      result.set(doc.id, {
        statusKey: 'submitted',
        label: 'Submitted',
        tone: 'warn',
        detail: `Transmittal #${latestRev.submission_no ?? '?'} awaiting acknowledgment`,
        stepIndex: 2,
        latestRevision: latestRev,
        openCommentsCount: openComments.length,
        openBlockingNcCount: openBlockingNc.length,
        surveyAttentionCommentsCount: surveyAttentionComments.length,
        stagedLetterItem: null,
        stagedLetter: null,
        issuedLetterItem: null,
        issuedLetter: null,
      })
    } else {
      result.set(doc.id, {
        statusKey: 'in_draft',
        label: 'Draft Upload',
        tone: 'neutral',
        detail: `In draft transmittal #${latestRev.submission_no ?? '?'} (not submitted)`,
        stepIndex: 1,
        latestRevision: latestRev,
        openCommentsCount: openComments.length,
        openBlockingNcCount: openBlockingNc.length,
        surveyAttentionCommentsCount: surveyAttentionComments.length,
        stagedLetterItem: null,
        stagedLetter: null,
        issuedLetterItem: null,
        issuedLetter: null,
      })
    }
  }

  return result
}

export function buildLetterReadinessMap(params: {
  letters: PaLettersRow[]
  letterItems: PaLetterItemsRow[]
  comments: PaCommentsRow[]
}): Map<string, LetterReadinessInfo> {
  let { letters, letterItems, comments } = params

  let itemsByLetterId = new Map<string, PaLetterItemsRow[]>()
  for (let li of letterItems) {
    if (!li.letter_id) continue
    let bucket = itemsByLetterId.get(li.letter_id) ?? []
    bucket.push(li)
    itemsByLetterId.set(li.letter_id, bucket)
  }

  let commentsByRevId = new Map<string, PaCommentsRow[]>()
  for (let c of comments) {
    if (!c.revision_id) continue
    let bucket = commentsByRevId.get(c.revision_id) ?? []
    bucket.push(c)
    commentsByRevId.set(c.revision_id, bucket)
  }

  let map = new Map<string, LetterReadinessInfo>()
  for (let l of letters) {
    if (!l.id) continue
    let items = itemsByLetterId.get(l.id) ?? []
    let blockingNcCount = 0
    let siteSurveyorCommentsCount = 0
    let savItemsCount = 0

    for (let li of items) {
      if (li.requires_survey_verification) savItemsCount += 1
      if (!li.revision_id) continue
      let revComments = commentsByRevId.get(li.revision_id) ?? []
      siteSurveyorCommentsCount += revComments.filter(isSiteSurveyorFollowupComment).length

      let isApprovalDet =
        li.determination === 'approved' ||
        li.determination === 'approved_with_comments' ||
        li.determination === 'examined_no_objection'
      if (isApprovalDet) {
        blockingNcCount += revComments.filter((c) => isCommentOpen(c) && c.severity === 'non_conformity').length
      }
    }

    if (l.status !== 'draft') {
      map.set(l.id, {
        ready: false,
        itemCount: items.length,
        blockingNcCount: 0,
        siteSurveyorCommentsCount,
        savItemsCount,
        reason: l.status === 'issued' ? 'Issued & Released' : String(l.status ?? ''),
      })
    } else if (items.length === 0) {
      map.set(l.id, {
        ready: false,
        itemCount: 0,
        blockingNcCount: 0,
        siteSurveyorCommentsCount: 0,
        savItemsCount: 0,
        reason: 'Stage at least 1 drawing before releasing',
      })
    } else if (blockingNcCount > 0) {
      map.set(l.id, {
        ready: false,
        itemCount: items.length,
        blockingNcCount,
        siteSurveyorCommentsCount,
        savItemsCount,
        reason: `Blocked by ${blockingNcCount} open non-conformity comment${blockingNcCount === 1 ? '' : 's'}`,
      })
    } else {
      map.set(l.id, {
        ready: true,
        itemCount: items.length,
        blockingNcCount: 0,
        siteSurveyorCommentsCount,
        savItemsCount,
        reason: `Ready to release (${items.length} drawing${items.length === 1 ? '' : 's'})`,
      })
    }
  }
  return map
}

export function findActiveSubmissions(submissions: PaSubmissionsRow[]): {
  readyDrafts: PaSubmissionsRow[]
  awaitingAck: PaSubmissionsRow[]
} {
  return {
    readyDrafts: submissions.filter((s) => s.status === 'draft' && (s.revision_count ?? 0) > 0),
    awaitingAck: submissions.filter((s) => s.status === 'submitted'),
  }
}

export function getEligibleRevisionsForDraftLetter(params: {
  letter: PaLettersRow
  revisions: PaDocumentRevisionsRow[]
  existingItems: PaLetterItemsRow[]
}): PaDocumentRevisionsRow[] {
  let { letter, revisions, existingItems } = params
  let existingRevIds = new Set(
    existingItems.map((li) => li.revision_id).filter((id): id is string => Boolean(id)),
  )
  return revisions.filter((r) => {
    if (!r.id || existingRevIds.has(r.id)) return false
    if (r.submission_status !== 'acknowledged') return false
    if (r.status === 'withdrawn' || r.status === 'superseded') return false
    if (letter.discipline_id && r.primary_discipline_id && r.primary_discipline_id !== letter.discipline_id) {
      return false
    }
    return true
  })
}

export function isSodBlockedForLetterIssue(
  letter: PaLettersRow,
  currentUserId: string | null | undefined,
): boolean {
  if (!currentUserId || !letter.prepared_by) return false
  if (letter.letter_kind !== 'approval' && letter.letter_kind !== 'superseding_approval') {
    return false
  }
  return letter.prepared_by === currentUserId
}

export const PA_PROJECT_STATUSES = ['open', 'on_hold', 'closed', 'cancelled'] as const
export type PaProjectStatusFilter = (typeof PA_PROJECT_STATUSES)[number] | 'all'

export function normalizeProjectStatusFilter(raw: string | null | undefined): PaProjectStatusFilter {
  if (raw == null) return 'open'
  let trimmed = raw.trim()
  if (trimmed === '' || trimmed === 'all') return 'all'
  if ((PA_PROJECT_STATUSES as readonly string[]).includes(trimmed)) {
    return trimmed as (typeof PA_PROJECT_STATUSES)[number]
  }
  return 'open'
}

export function sanitizeIlikeTerm(raw: string): string {
  return raw.replace(/[(),\\."*_%]/g, ' ').replace(/\s+/g, ' ').trim()
}

export function buildProjectSearchOrClause(term: string, matchedProjectIds: string[]): string {
  let clauses = [
    `project_no.ilike.*${term}*`,
    `title.ilike.*${term}*`,
    `primary_applicant_name.ilike.*${term}*`,
    `handling_unit_name.ilike.*${term}*`,
    `handling_unit_code.ilike.*${term}*`,
  ]
  if (matchedProjectIds.length > 0) {
    clauses.push(`id.in.(${matchedProjectIds.join(',')})`)
  }
  return `(${clauses.join(',')})`
}

export function getAllowedProjectStatusTransitions(
  currentStatus: string | null | undefined,
): Array<{ value: (typeof PA_PROJECT_STATUSES)[number]; label: string }> {
  switch (currentStatus) {
    case 'open':
      return [
        { value: 'on_hold', label: 'Put On Hold' },
        { value: 'closed', label: 'Close Project (Terminal)' },
        { value: 'cancelled', label: 'Cancel Project (Terminal)' },
      ]
    case 'on_hold':
      return [
        { value: 'open', label: 'Reopen Project' },
        { value: 'closed', label: 'Close Project (Terminal)' },
        { value: 'cancelled', label: 'Cancel Project (Terminal)' },
      ]
    case 'closed':
    case 'cancelled':
    default:
      return []
  }
}

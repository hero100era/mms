import { softLoadValue, formatDegradedLabels } from '../../../lib/load.ts'
import { createController } from 'remix/router'
import type { PgrstClient, PositionProposalRow } from '@mms/pgrst-client'
import { routes } from '../../../routes.ts'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { getPgrst, render, requireRole } from '../../context.ts'
import { PositionProposalsPage } from '../pages/proposals.tsx'
import { actionProblemResponse, isJsonOrProblemRequest, safeActionError, actionStatusFor } from '../../errors.ts'
import {
  optionalText,
  requireBoundedReason,
  requireText,
  requireUuid,
} from '../../validation.ts'
import { parseUuidOrNull } from '../../utils.ts'

/** Fetches the reads the proposals page needs, in parallel. */
function loadProposalPageData(context: Parameters<typeof getPgrst>[0], client: PgrstClient, degradedLabels: string[] = []) {
  return Promise.all([
    client.select('position_proposals', { status: 'eq.pending', order: 'proposed_at' }),
    client.select('position_job_titles'),
    client.select('position_units'),
    softLoadValue(context, 'user_directory', () => client.select('user_directory', { order: 'display_name.asc', limit: '300' }), [], degradedLabels),
  ])
}

type ProposalFilters = {
  kind: 'all' | 'initial' | 'transfer_drift'
  q: string
  readyOnly: boolean
}

function readFilters(url: URL): ProposalFilters {
  let rawKind = (url.searchParams.get('kind') ?? 'all').trim()
  let kind: ProposalFilters['kind'] =
    rawKind === 'initial' || rawKind === 'transfer_drift' ? rawKind : 'all'
  let q = (url.searchParams.get('q') ?? '').trim()
  let readyParam = (url.searchParams.get('ready_only') ?? '').trim().toLowerCase()
  let readyOnly = readyParam === '1' || readyParam === 'true' || readyParam === 'on'
  return { kind, q, readyOnly }
}

function filterProposals(proposals: PositionProposalRow[], filters: ProposalFilters): PositionProposalRow[] {
  let needle = filters.q.toLowerCase()
  return proposals.filter((p) => {
    if (filters.kind !== 'all') {
      let rowKind = p.proposal_kind ?? 'initial'
      if (rowKind !== filters.kind) return false
    }
    if (filters.readyOnly && (!p.job_title_code || !p.unit_id)) {
      return false
    }
    if (needle) {
      let haystack = [
        p.display_name,
        p.email,
        p.entra_job_title,
        p.entra_department,
        p.entra_office,
        p.job_title_code,
        p.job_title_label,
        p.unit_code,
        p.unit_name,
        p.line_manager_name,
      ]
        .filter(Boolean)
        .join(' ')
        .toLowerCase()
      if (!haystack.includes(needle)) return false
    }
    return true
  })
}

export default createController(routes.admin.proposals, {
  actions: {
    async index(context) {
      let auth = requireRole(context, ['int_hr', 'int_sysadmin'])
      let client = getPgrst(context)
      let url = new URL(context.request.url)
      let filters = readFilters(url)
      let notice = (url.searchParams.get('notice') ?? '').trim() || undefined

      let [proposals, jobTitles, units, staff] = await loadProposalPageData(context, client)
      let filtered = filterProposals(proposals, filters)
      return render(
        context,
        <PositionProposalsPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          canDecide={auth.activeRole === 'int_hr'}
          message={notice}
          filters={filters}
          totalCount={proposals.length}
          proposals={filtered}
          jobTitles={jobTitles}
          units={units}
          staff={staff.map((s) => ({ id: s.id, display_name: s.display_name }))}
        />,
      )
    },
    async confirm(context) {
      let auth = requireRole(context, ['int_hr'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let id = requireUuid(form, 'id')
        let jobTitleCode = requireText(form, 'job_title_code')
        let unitId = requireUuid(form, 'unit_id')
        let lineManagerId = parseUuidOrNull(optionalText(form, 'line_manager_id'))
        let reason = requireBoundedReason(form, 'reason')

        await client.rpc('position_proposal_confirm', {
          p_id: id,
          p_job_title_code: jobTitleCode,
          p_unit_id: unitId,
          p_line_manager_id: lineManagerId,
          p_reason: reason,
        })
        return redirect(routes.admin.proposals.index.href())
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        let [proposals, jobTitles, units, staff] = await loadProposalPageData(context, client)
        return render(
          context,
          <PositionProposalsPage
            role={auth.activeRole}
            csrf={getCsrfToken(context)}
            proposals={proposals}
            totalCount={proposals.length}
            jobTitles={jobTitles}
            units={units}
            staff={staff.map((s) => ({ id: s.id, display_name: s.display_name }))}
            error={safeActionError(error, 'Could not confirm the proposal')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async bulkConfirm(context) {
      let auth = requireRole(context, ['int_hr'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let rawIds = form
          .getAll('proposal_ids')
          .map((v) => (typeof v === 'string' ? parseUuidOrNull(v) : null))
          .filter((v): v is string => v !== null)
        let uniqueIds = Array.from(new Set(rawIds))
        if (uniqueIds.length === 0) {
          throw new Error('Select at least one ready proposal to confirm.')
        }
        let reason = requireBoundedReason(form, 'reason')
        let result = await client.rpc('position_proposal_bulk_confirm', {
          p_ids: uniqueIds,
          p_reason: reason,
        })
        let confirmed = result?.confirmed_count ?? 0
        let skipped = result?.skipped_count ?? 0
        let notice =
          `Confirmed ${confirmed} proposal${confirmed === 1 ? '' : 's'}` +
          (skipped > 0 ? ` (${skipped} skipped)` : '') +
          '.'
        return redirect(`${routes.admin.proposals.index.href()}?notice=${encodeURIComponent(notice)}`)
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        let [proposals, jobTitles, units, staff] = await loadProposalPageData(context, client)
        return render(
          context,
          <PositionProposalsPage
            role={auth.activeRole}
            csrf={getCsrfToken(context)}
            proposals={proposals}
            totalCount={proposals.length}
            jobTitles={jobTitles}
            units={units}
            staff={staff.map((s) => ({ id: s.id, display_name: s.display_name }))}
            error={safeActionError(error, 'Could not bulk-confirm the selected proposals')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async reject(context) {
      let auth = requireRole(context, ['int_hr'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let id = requireUuid(form, 'id')
        let reason = requireBoundedReason(form, 'reason')

        await client.rpc('position_proposal_reject', {
          p_id: id,
          p_reason: reason,
        })
        return redirect(routes.admin.proposals.index.href())
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        let [proposals, jobTitles, units, staff] = await loadProposalPageData(context, client)
        return render(
          context,
          <PositionProposalsPage
            role={auth.activeRole}
            csrf={getCsrfToken(context)}
            proposals={proposals}
            totalCount={proposals.length}
            jobTitles={jobTitles}
            units={units}
            staff={staff.map((s) => ({ id: s.id, display_name: s.display_name }))}
            error={safeActionError(error, 'Could not reject the proposal')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})

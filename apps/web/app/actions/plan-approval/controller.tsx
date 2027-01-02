import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../routes.ts'
import {
  getPgrst,
  notFoundResponse,
  render,
  requireAuth,
  requireRole,
} from '../context.ts'
import { buildPaginationState, parsePaginationParams, sliceForPage } from '../../lib/pagination.ts'
import { actionStatusFor, safeActionError } from '../errors.ts'
import { parseUuidOrNull, safeReturnTo } from '../utils.ts'
import { PlanApprovalListPage } from './pages/list.tsx'
import { PlanApprovalNewPage } from './pages/new.tsx'
import type { StaffPickerOption, StaffPickerUnitOption } from '../public/staff-picker.tsx'
import {
  PlanApprovalDetailPage,
  type PaUploadedFileRow,
} from './pages/detail.tsx'
import { PlanApprovalDocumentDetailPage } from './pages/document-detail.tsx'
import {
  buildDrawingWorkflowMap,
  buildProjectSearchOrClause,
  normalizeCommentFilter,
  normalizePlanApprovalView,
  normalizeProjectStatusFilter,
  sanitizeIlikeTerm,
  type PlanApprovalView,
} from './workflow.ts'

const PA_DISCIPLINES = [
  { code: 'PA_2A', label: 'Hull Structures' },
  { code: 'PA_2B', label: 'Stability & Load Lines' },
  { code: 'PA_2C', label: 'Machinery & Propulsion' },
  { code: 'PA_2D', label: 'Electrical & Automation' },
  { code: 'PA_2E', label: 'Fire Protection & Safety' },
  { code: 'PA_2F', label: 'LSA & Navigation' },
  { code: 'PA_2G', label: 'Pollution Prevention (MARPOL)' },
  { code: 'PA_2H', label: 'Materials & Welding' },
  { code: 'PA_2I', label: 'Lifting Appliances' },
  { code: 'PA_2J', label: 'Pressure Vessels & Piping' },
  { code: 'PA_2K', label: 'Noise, Vibration & Habitability' },
  { code: 'PA_2L', label: 'Special / Offshore Systems' },
  { code: 'PA_CYBER', label: 'Cyber Resilience (UR E26/E27)' },
] as const

function resolveTab(raw: string | null): PlanApprovalView {
  return normalizePlanApprovalView(raw)
}

function redirectWithNotice(target: string, kind: 'flash' | 'error', message: string): Response {
  let sep = target.includes('?') ? '&' : '?'
  return redirect(`${target}${sep}${kind}=${encodeURIComponent(message)}`)
}

export default createController(routes.planApproval, {
  actions: {
    async index(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let client = getPgrst(context)
      let url = new URL(context.request.url)
      let { page, pageSize, offset } = parsePaginationParams(url.searchParams)
      let statusFilter = normalizeProjectStatusFilter(url.searchParams.get('status'))
      let kindFilter = (url.searchParams.get('kind') ?? '').trim()
      let searchQuery = (url.searchParams.get('q') ?? '').trim()

      let query: Record<string, string> = { order: 'created_at.desc' }
      if (statusFilter !== 'all') query.status = `eq.${statusFilter}`
      if (kindFilter) query.project_kind = `eq.${kindFilter}`

      let term = sanitizeIlikeTerm(searchQuery)
      if (term) {
        let matchedProjectIds = new Set<string>()
        let [vesselHits, classShipHits] = await Promise.all([
          client
            .select('pa_project_vessels', {
              select: 'project_id',
              or: `(ship_name.ilike.*${term}*,imo_number.ilike.*${term}*,yard_hull_no.ilike.*${term}*,identity_label.ilike.*${term}*,builder_name.ilike.*${term}*,contract_ref.ilike.*${term}*)`,
              limit: '200',
            })
            .catch(() => []),
          /^\d+$/.test(term)
            ? client
                .select('ships', {
                  select: 'id',
                  class_number: `eq.${term}`,
                  limit: '50',
                })
                .catch(() => [])
            : Promise.resolve([]),
        ])
        for (let row of vesselHits) {
          if (row.project_id) matchedProjectIds.add(row.project_id)
        }
        let shipIds = classShipHits.map((s) => s.id).filter((sid): sid is string => Boolean(sid))
        if (shipIds.length > 0) {
          let classVesselHits = await client
            .select('pa_project_vessels', {
              select: 'project_id',
              ship_id: `in.(${shipIds.join(',')})`,
              limit: '200',
            })
            .catch(() => [])
          for (let row of classVesselHits) {
            if (row.project_id) matchedProjectIds.add(row.project_id)
          }
        }
        query.or = buildProjectSearchOrClause(term, Array.from(matchedProjectIds))
      }

      query.limit = String(pageSize)
      query.offset = String(offset)
      let { items: projects, total } = await client.selectWithCount('pa_projects', query)
      let pagination = buildPaginationState(total, page, pageSize)
      let canCreate = auth.activeRole === 'int_coordinator' || auth.activeRole === 'int_manager'

      return render(
        context,
        <PlanApprovalListPage
          role={auth.activeRole}
          projects={projects}
          pagination={pagination}
          statusFilter={statusFilter}
          kindFilter={kindFilter}
          searchQuery={searchQuery}
          canCreate={canCreate}
        />,
      )
    },

    async new(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let client = getPgrst(context)
      let csrfToken = getCsrfToken(context)
      let [units, orgs] = await Promise.all([
        client.select('org_units', { active: 'eq.true', order: 'code.asc' }),
        client.select('organizations', { status: 'eq.active', order: 'name.asc' }),
      ])
      let pacUnits = units
        .filter((u) => u.unit_type === 'plan_approval_centre')
        .map((u) => ({ id: u.id, code: u.code, name: u.name }))
      let officeUnits = units
        .filter((u) => u.unit_type === 'station' || u.unit_type === 'regional_office')
        .map((u) => ({ id: u.id, code: u.code, name: u.name }))
      let organizations = orgs.map((o) => ({ id: o.id, name: o.name }))

      return render(
        context,
        <PlanApprovalNewPage
          csrfToken={csrfToken}
          pacUnits={pacUnits}
          officeUnits={officeUnits}
          organizations={organizations}
        />,
      )
    },

    async create(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let client = getPgrst(context)
      let csrfToken = getCsrfToken(context)
      let form = (await context.get(FormData)) as FormData
      try {
        let projectId = await client.rpc('pa_project_create', {
          p_project_kind: String(form.get('project_kind') ?? 'newbuilding'),
          p_title: String(form.get('title') ?? ''),
          p_office_unit_id: String(form.get('office_unit_id') ?? ''),
          p_handling_unit_id: String(form.get('handling_unit_id') ?? ''),
          p_applicant_org_id: String(form.get('applicant_org_id') ?? ''),
          p_reason: String(form.get('reason') ?? '') || null,
        })
        return redirect(routes.planApproval.detail.href({ id: projectId }))
      } catch (err) {
        let message = safeActionError(err, 'Unable to create plan approval project')
        let [units, orgs] = await Promise.all([
          client.select('org_units', { active: 'eq.true', order: 'code.asc' }),
          client.select('organizations', { status: 'eq.active', order: 'name.asc' }),
        ])
        return render(
          context,
          <PlanApprovalNewPage
            csrfToken={csrfToken}
            pacUnits={units.filter((u) => u.unit_type === 'plan_approval_centre').map((u) => ({ id: u.id, code: u.code, name: u.name }))}
            officeUnits={units.filter((u) => u.unit_type === 'station' || u.unit_type === 'regional_office').map((u) => ({ id: u.id, code: u.code, name: u.name }))}
            organizations={orgs.map((o) => ({ id: o.id, name: o.name }))}
            errorMessage={message}
          />,
          { status: actionStatusFor(err) },
        )
      }
    },

    async detail(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)

      let client = getPgrst(context)
      let csrfToken = getCsrfToken(context)
      let url = new URL(context.request.url)
      let tab = resolveTab(url.searchParams.get('tab'))
      let disciplineFilter = (url.searchParams.get('discipline') ?? '').trim()
      let statusFilter = (url.searchParams.get('status') ?? '').trim()
      let searchQuery = (url.searchParams.get('q') ?? '').trim()
      let commentFilter = normalizeCommentFilter(url.searchParams.get('cfilter'))
      let { page, pageSize } = parsePaginationParams(url.searchParams)
      let flashMessage = url.searchParams.get('flash')
      let errorMessage = url.searchParams.get('error')

      let projects = await client.select('pa_projects', { id: `eq.${id}` })
      if (projects.length === 0) {
        return notFoundResponse(context)
      }
      let project = projects[0]
      let isExternal = auth.activeRole === 'ext_user'
      let [
        parties,
        contracts,
        vessels,
        projectDisciplines,
        documents,
        submissions,
        revisions,
        comments,
        commentResponses,
        consultations,
        letters,
        letterItems,
        surveyAttention,
        availableShips,
      ] = await Promise.all([
        client.select('pa_project_parties', { project_id: `eq.${id}` }),
        client.select('pa_construction_contracts', { project_id: `eq.${id}`, order: 'signed_date.asc' }),
        client.select('pa_project_vessels', { project_id: `eq.${id}`, order: 'created_at.asc' }),
        client.select('pa_project_disciplines', { project_id: `eq.${id}`, order: 'created_at.asc' }),
        client.select('pa_documents', { project_id: `eq.${id}`, order: 'document_no.asc' }),
        client.select('pa_submissions', { project_id: `eq.${id}`, order: 'created_at.desc' }),
        client.select('pa_document_revisions', { project_id: `eq.${id}`, order: 'created_at.desc' }),
        client.select('pa_comments', { project_id: `eq.${id}`, order: 'comment_no.asc' }),
        client.select('pa_comment_responses', { project_id: `eq.${id}`, order: 'created_at.asc' }),
        isExternal ? Promise.resolve([]) : client.select('pa_consultations', { project_id: `eq.${id}`, order: 'created_at.desc' }),
        client.select('pa_letters', { project_id: `eq.${id}`, order: 'created_at.desc' }),
        client.select('pa_letter_items', { project_id: `eq.${id}`, order: 'created_at.asc' }),
        client.select('pa_survey_attention', { project_id: `eq.${id}`, order: 'created_at.desc' }),
        isExternal
          ? Promise.resolve([])
          : client.select('ships', { order: 'name.asc', limit: '200' }).then((rows) =>
              rows.map((s) => ({
                id: s.id,
                name: s.name,
                imo_number: s.imo_number,
                yard_hull_no: s.yard_hull_no ?? null,
              })),
            ),
      ])

      let filesByPaDocumentId: Record<string, PaUploadedFileRow[]> = {}
      let paDocIds = documents.map((d) => d.id).filter((docId): docId is string => Boolean(docId))
      if (paDocIds.length > 0) {
        let coreDocs = await client.select('documents', {
          entity_type: 'eq.pa_document',
          entity_id: `in.(${paDocIds.join(',')})`,
        })
        if (coreDocs.length > 0) {
          let docMetaById = new Map<string, { paDocId: string; docType: string; docTitle: string }>()
          for (let cd of coreDocs) {
            docMetaById.set(cd.id, {
              paDocId: cd.entity_id,
              docType: cd.doc_type,
              docTitle: cd.title,
            })
          }
          let docVersions = await client.select('document_versions', {
            document_id: `in.(${coreDocs.map((cd) => cd.id).join(',')})`,
            order: 'created_at.desc',
          })
          for (let v of docVersions) {
            let meta = docMetaById.get(v.document_id)
            if (!meta) continue
            let bucket = filesByPaDocumentId[meta.paDocId]
            if (!bucket) {
              bucket = []
              filesByPaDocumentId[meta.paDocId] = bucket
            }
            bucket.push({
              ...v,
              doc_type: meta.docType,
              doc_title: meta.docTitle,
            })
          }
        }
      }

      let drawingWorkflowMap = buildDrawingWorkflowMap({
        documents,
        revisions,
        comments,
        letters,
        letterItems,
      })
      let qLower = searchQuery.toLowerCase()
      let filteredDocuments = documents.filter((d) => {
        if (disciplineFilter && d.discipline_row_code !== disciplineFilter) return false
        if (statusFilter) {
          let wf = d.id ? drawingWorkflowMap.get(d.id) : undefined
          if (!wf || wf.statusKey !== statusFilter) return false
        }
        if (qLower) {
          let hay = `${d.document_no ?? ''} ${d.title ?? ''}`.toLowerCase()
          if (!hay.includes(qLower)) return false
        }
        return true
      })
      let { items: paginatedDocuments, pagination: documentsPagination } = sliceForPage(
        filteredDocuments,
        page,
        pageSize,
      )

      return render(
        context,
        <PlanApprovalDetailPage
          role={auth.activeRole}
          currentUserId={auth.userId}
          csrfToken={csrfToken}
          tab={tab}
          project={project}
          parties={parties}
          contracts={contracts}
          vessels={vessels}
          projectDisciplines={projectDisciplines}
          documents={documents}
          paginatedDocuments={paginatedDocuments}
          documentsPagination={documentsPagination}
          disciplineFilter={disciplineFilter}
          statusFilter={statusFilter}
          searchQuery={searchQuery}
          commentFilter={commentFilter}
          filesByPaDocumentId={filesByPaDocumentId}
          submissions={submissions}
          revisions={revisions}
          comments={comments}
          commentResponses={commentResponses}
          consultations={consultations}
          letters={letters}
          letterItems={letterItems}
          surveyAttention={surveyAttention}
          disciplines={PA_DISCIPLINES}
          availableShips={availableShips}
          flashMessage={flashMessage}
          errorMessage={errorMessage}
        />,
      )
    },

    async projectSetStatus(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=setup`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      let status = String(form.get('status') ?? '').trim()
      let reason = String(form.get('reason') ?? '').trim()
      if (reason.length < 3) {
        return redirectWithNotice(target, 'error', 'Reason must be at least 3 characters')
      }
      try {
        await client.rpc('pa_project_set_status', {
          p_project_id: id,
          p_status: status,
          p_expected_row_version: Number(form.get('row_version') ?? 1),
          p_reason: reason,
        })
        return redirectWithNotice(target, 'flash', `Project status updated to ${status.replace(/_/g, ' ')}`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to update project status')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async contractCreate(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager', 'int_surveyor'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        await client.rpc('pa_contract_create', {
          p_project_id: id,
          p_contract_kind: String(form.get('contract_kind') ?? 'original'),
          p_contract_ref: String(form.get('contract_ref') ?? ''),
          p_signed_date: String(form.get('signed_date') ?? ''),
          p_class_rules_edition: String(form.get('class_rules_edition') ?? ''),
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=overview&flash=Contract+added`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to add construction contract')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=overview&error=${encodeURIComponent(message)}`)
      }
    },

    async vesselAdd(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager', 'int_surveyor'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let contractId = String(form.get('contract_id') ?? '').trim() || null
      let contractBasis = String(form.get('contract_basis') ?? '').trim() || null
      try {
        await client.rpc('pa_project_vessel_add', {
          p_project_id: id,
          p_ship_id: String(form.get('ship_id') ?? ''),
          p_rules_edition: String(form.get('rules_edition') ?? ''),
          p_contract_id: contractId,
          p_contract_basis: contractBasis,
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=overview&flash=Vessel+added`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to add vessel to project')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=overview&error=${encodeURIComponent(message)}`)
      }
    },

    async disciplineCreate(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        await client.rpc('pa_project_discipline_create', {
          p_project_id: id,
          p_discipline_row_code: String(form.get('discipline_row_code') ?? ''),
          p_description: String(form.get('description') ?? '') || null,
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=disciplines&flash=Discipline+added`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to add discipline')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=disciplines&error=${encodeURIComponent(message)}`)
      }
    },

    async disciplineAssign(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let disciplineId = parseUuidOrNull(context.params.disciplineId)
      if (!id || !disciplineId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        await client.rpc('pa_project_discipline_assign', {
          p_discipline_id: disciplineId,
          p_lead_user_id: String(form.get('lead_user_id') ?? ''),
          p_reviewer_user_id: String(form.get('reviewer_user_id') ?? ''),
          p_expected_row_version: Number(form.get('row_version') ?? 1),
          p_reason: String(form.get('reason') ?? '') || null,
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=disciplines&flash=Discipline+team+assigned`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to assign discipline team')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=disciplines&error=${encodeURIComponent(message)}`)
      }
    },

    async disciplineClose(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let disciplineId = parseUuidOrNull(context.params.disciplineId)
      if (!id || !disciplineId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        await client.rpc('pa_project_discipline_close', {
          p_discipline_id: disciplineId,
          p_expected_row_version: Number(form.get('row_version') ?? 1),
          p_reason: String(form.get('reason') ?? ''),
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=disciplines&flash=Discipline+closed`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to close discipline')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=disciplines&error=${encodeURIComponent(message)}`)
      }
    },

    async disciplineAssignableStaff(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let disciplineId = parseUuidOrNull(context.params.disciplineId)
      let slot = context.params.slot === 'reviewer' ? 'reviewer' : context.params.slot === 'lead' ? 'lead' : null
      if (!id || !disciplineId || !slot) {
        return Response.json({ items: [], hasMore: false }, { status: 400 })
      }

      let client = getPgrst(context)
      let url = new URL(context.request.url)
      let q = (url.searchParams.get('q') ?? '').trim().slice(0, 100).toLowerCase()
      let tokens = q ? q.split(/\s+/).filter(Boolean) : []
      let unitId = parseUuidOrNull(url.searchParams.get('unit_id'))
      let excludeId = parseUuidOrNull(url.searchParams.get('exclude'))
      let rawLimit = Number(url.searchParams.get('limit'))
      let limit = Number.isFinite(rawLimit) && rawLimit >= 1 ? Math.min(50, Math.floor(rawLimit)) : 20
      let includeUnits = url.searchParams.get('include_units') === '1'

      let discs = await client.select('pa_project_disciplines', {
        id: `eq.${disciplineId}`,
        project_id: `eq.${id}`,
        limit: '1',
      })
      let disc = discs[0]
      if (!disc?.discipline_row_code) {
        return Response.json({ items: [], hasMore: false }, { status: 404 })
      }

      let needUnits = includeUnits || Boolean(unitId)
      let [staffRows, orgUnitRows] = await Promise.all([
        client.rpc('pa_assignable_staff', {
          p_project_id: id,
          p_discipline_row_code: disc.discipline_row_code,
        }),
        needUnits
          ? client
              .select('org_units', {
                select: 'id,code,name,unit_type',
                active: 'eq.true',
                order: 'code.asc',
                limit: '500',
              })
              .catch(() => [])
          : Promise.resolve([]),
      ])

      let unitCodeFilter = unitId
        ? (orgUnitRows.find((u) => u.id === unitId)?.code ?? null)
        : null

      let matched = staffRows.filter((r) => {
        if (slot === 'reviewer' ? !r.can_review : !r.can_lead) return false
        if (excludeId && r.user_id === excludeId) return false
        if (unitCodeFilter && r.unit_code !== unitCodeFilter) return false
        if (tokens.length === 0) return true
        let hay = [r.display_name, r.email, r.unit_code, r.job_title_code, r.job_family]
          .filter(Boolean)
          .join(' ')
          .toLowerCase()
        return tokens.every((t) => hay.includes(t))
      })

      let items: StaffPickerOption[] = matched.slice(0, limit).map((r) => ({
        id: r.user_id,
        displayName: r.display_name,
        email: r.email,
        jobTitle: r.job_title_code,
        unitCode: r.unit_code,
        badge: r.monitoring_status === 'overdue' ? 'Monitoring Overdue' : 'Qualified',
        badgeTone: r.monitoring_status === 'overdue' ? 'warn' : 'success',
        detail: [r.unit_code, r.job_title_code, r.job_family].filter(Boolean).join(' · ') || null,
      }))

      let units: StaffPickerUnitOption[] | undefined = includeUnits
        ? orgUnitRows.map((u) => ({
            id: u.id,
            code: u.code,
            name: u.name,
            unitType: u.unit_type,
          }))
        : undefined

      return Response.json(
        { items, hasMore: matched.length > limit, ...(units ? { units } : {}) },
        { headers: { 'Cache-Control': 'no-store' } },
      )
    },

    async documentRegister(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let primaryDisciplineId = parseUuidOrNull(String(form.get('primary_discipline_id') ?? ''))
      if (!primaryDisciplineId) {
        return redirect(
          `${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent('Please select a primary discipline')}`,
        )
      }
      try {
        let projectDisciplines = await client.select('pa_project_disciplines', {
          id: `eq.${primaryDisciplineId}`,
          project_id: `eq.${id}`,
        })
        let primaryDiscipline = projectDisciplines[0]
        if (!primaryDiscipline?.discipline_row_code) {
          return redirect(
            `${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent('Selected primary discipline was not found on this project')}`,
          )
        }
        await client.rpc('pa_document_register', {
          p_project_id: id,
          p_document_no: String(form.get('document_no') ?? ''),
          p_title: String(form.get('title') ?? ''),
          p_discipline_row_code: primaryDiscipline.discipline_row_code,
          p_primary_discipline_id: primaryDisciplineId,
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=drawings&flash=Drawing+registered`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to register document')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=drawings&error=${encodeURIComponent(message)}`)
      }
    },

    async documentDetail(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let docId = parseUuidOrNull(context.params.docId)
      if (!id || !docId) return notFoundResponse(context)

      let client = getPgrst(context)
      let csrfToken = getCsrfToken(context)
      let url = new URL(context.request.url)
      let flashMessage = url.searchParams.get('flash')
      let errorMessage = url.searchParams.get('error')

      let [projects, docs] = await Promise.all([
        client.select('pa_projects', { id: `eq.${id}` }),
        client.select('pa_documents', { id: `eq.${docId}`, project_id: `eq.${id}` }),
      ])
      if (projects.length === 0 || docs.length === 0) return notFoundResponse(context)
      let project = projects[0]
      let doc = docs[0]

      let [submissions, revisions, comments, commentResponses, letters, letterItems] = await Promise.all([
        client.select('pa_submissions', { project_id: `eq.${id}`, order: 'created_at.desc' }),
        client.select('pa_document_revisions', {
          project_id: `eq.${id}`,
          document_id: `eq.${docId}`,
          order: 'created_at.desc',
        }),
        client.select('pa_comments', { project_id: `eq.${id}`, order: 'comment_no.asc' }),
        client.select('pa_comment_responses', { project_id: `eq.${id}`, order: 'created_at.asc' }),
        client.select('pa_letters', { project_id: `eq.${id}`, order: 'created_at.desc' }),
        client.select('pa_letter_items', { project_id: `eq.${id}`, order: 'created_at.asc' }),
      ])

      let revIds = new Set(revisions.map((r) => r.id).filter((rid): rid is string => Boolean(rid)))
      let docComments = comments.filter((c) => Boolean(c.revision_id && revIds.has(c.revision_id)))
      let docCommentIds = new Set(docComments.map((c) => c.id).filter((cid): cid is string => Boolean(cid)))
      let docCommentResponses = commentResponses.filter((cr) => Boolean(cr.comment_id && docCommentIds.has(cr.comment_id)))

      let uploadedFiles: PaUploadedFileRow[] = []
      let coreDocs = await client.select('documents', {
        entity_type: 'eq.pa_document',
        entity_id: `eq.${docId}`,
      })
      if (coreDocs.length > 0) {
        let metaById = new Map<string, { docType: string; docTitle: string }>()
        for (let cd of coreDocs) {
          metaById.set(cd.id, { docType: cd.doc_type, docTitle: cd.title })
        }
        let versions = await client.select('document_versions', {
          document_id: `in.(${coreDocs.map((cd) => cd.id).join(',')})`,
          order: 'created_at.desc',
        })
        for (let v of versions) {
          let meta = metaById.get(v.document_id)
          if (!meta) continue
          uploadedFiles.push({ ...v, doc_type: meta.docType, doc_title: meta.docTitle })
        }
      }

      let wfMap = buildDrawingWorkflowMap({
        documents: [doc],
        revisions,
        comments: docComments,
        letters,
        letterItems,
      })
      let workflow = wfMap.get(docId)!

      let disciplineDraftLetters = letters.filter(
        (l) => l.status === 'draft' && (!doc.primary_discipline_id || l.discipline_id === doc.primary_discipline_id),
      )

      let letterById: Record<string, (typeof letters)[number]> = {}
      for (let l of letters) {
        if (l.id) letterById[l.id] = l
      }
      let letterItemsByRevisionId: Record<string, (typeof letterItems)> = {}
      for (let li of letterItems) {
        if (!li.revision_id || !revIds.has(li.revision_id)) continue
        let bucket = letterItemsByRevisionId[li.revision_id]
        if (!bucket) {
          bucket = []
          letterItemsByRevisionId[li.revision_id] = bucket
        }
        bucket.push(li)
      }

      return render(
        context,
        <PlanApprovalDocumentDetailPage
          role={auth.activeRole}
          csrfToken={csrfToken}
          project={project}
          document={doc}
          workflow={workflow}
          revisions={revisions}
          uploadedFiles={uploadedFiles}
          submissions={submissions}
          comments={docComments}
          commentResponses={docCommentResponses}
          disciplineDraftLetters={disciplineDraftLetters}
          letterById={letterById}
          letterItemsByRevisionId={letterItemsByRevisionId}
          flashMessage={flashMessage}
          errorMessage={errorMessage}
        />,
      )
    },

    async documentStageForLetter(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager', 'int_coordinator'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let docId = parseUuidOrNull(context.params.docId)
      if (!id || !docId) return notFoundResponse(context)

      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let docHref = routes.planApproval.documentDetail.href({ id, docId })
      let revisionId = parseUuidOrNull(String(form.get('revision_id') ?? ''))
      if (!revisionId) {
        return redirectWithNotice(docHref, 'error', 'No drawing revision selected to stage')
      }

      let rawLetterId = String(form.get('letter_id') ?? '').trim()
      let determination = String(form.get('determination') ?? 'approved')
      let conditionsText = String(form.get('conditions_text') ?? '').trim()
      let requiresSav = form.get('requires_survey_verification') === 'on'
      let verificationScope = String(form.get('verification_scope') ?? '').trim()

      try {
        let letterId: string | null = null
        if (!rawLetterId || rawLetterId === '__new__') {
          let docs = await client.select('pa_documents', { id: `eq.${docId}`, project_id: `eq.${id}`, limit: '1' })
          let doc = docs[0]
          if (!doc?.primary_discipline_id) {
            return redirectWithNotice(docHref, 'error', 'Drawing has no primary discipline assigned')
          }
          let title = `${doc.discipline_row_code ?? 'PA'} Approval Letter`
          letterId = await client.rpc('pa_letter_create', {
            p_project_id: id,
            p_discipline_id: doc.primary_discipline_id,
            p_title: title,
            p_letter_kind: 'approval',
          })
        } else {
          letterId = parseUuidOrNull(rawLetterId)
          if (!letterId) {
            return redirectWithNotice(docHref, 'error', 'Invalid draft letter selected')
          }
        }

        await client.rpc('pa_letter_add_item', {
          p_letter_id: letterId,
          p_revision_id: revisionId,
          p_determination: determination,
          p_conditions_text: conditionsText || null,
          p_requires_survey_verification: requiresSav,
          p_verification_scope: requiresSav && verificationScope ? verificationScope : null,
        })
        return redirectWithNotice(docHref, 'flash', 'Drawing staged in draft Approval Letter')
      } catch (err) {
        let message = safeActionError(err, 'Unable to stage drawing for Approval Letter')
        return redirectWithNotice(docHref, 'error', message)
      }
    },

    async revisionAttach(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let wantsJson = (context.request.headers.get('accept') ?? '').includes('application/json')
      let id = parseUuidOrNull(context.params.id)
      if (!id) {
        return wantsJson ? Response.json({ error: 'Project not found' }, { status: 404 }) : notFoundResponse(context)
      }
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let documentId = parseUuidOrNull(String(form.get('document_id') ?? ''))
      let coreVersionId = parseUuidOrNull(String(form.get('core_version_id') ?? ''))
      let revisionLabel = String(form.get('revision_label') ?? '').trim()
      let rawSubmissionId = String(form.get('submission_id') ?? '').trim()

      if (!documentId || !coreVersionId || !revisionLabel) {
        let msg = 'Document, uploaded file version, and revision label are required'
        if (wantsJson) return Response.json({ error: msg, detail: msg }, { status: 400 })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent(msg)}`)
      }

      try {
        let submissionId: string | null = null
        let createdSubmission = false
        if (!rawSubmissionId || rawSubmissionId === '__new__') {
          submissionId = await client.rpc('pa_submission_create', {
            p_project_id: id,
            p_transmittal_ref: null,
          })
          createdSubmission = true
        } else {
          submissionId = parseUuidOrNull(rawSubmissionId)
          if (!submissionId) {
            let msg = 'Invalid draft transmittal selected'
            if (wantsJson) return Response.json({ error: msg, detail: msg }, { status: 400 })
            return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent(msg)}`)
          }
        }

        let revisionId = await client.rpc('pa_revision_attach', {
          p_submission_id: submissionId,
          p_document_id: documentId,
          p_revision_label: revisionLabel,
          p_core_version_id: coreVersionId,
        })

        if (wantsJson) {
          let submissionLabel: string | undefined
          if (createdSubmission && submissionId) {
            try {
              let rows = await client.select('pa_submissions', { id: `eq.${submissionId}`, limit: '1' })
              let created = rows[0]
              if (created?.submission_no != null) {
                submissionLabel = `#${created.submission_no}${created.transmittal_ref ? ` — ${created.transmittal_ref}` : ''} (draft)`
              }
            } catch {
              // Fall back to client-side label if read fails
            }
          }
          return Response.json({ revisionId, submissionId, revisionLabel, submissionLabel }, { status: 201 })
        }
        return redirect(
          `${routes.planApproval.detail.href({ id })}?tab=documents&flash=${encodeURIComponent(`Revision ${revisionLabel} attached`)}`,
        )
      } catch (err) {
        let message = safeActionError(err, 'Unable to attach revision to transmittal')
        if (wantsJson) {
          return Response.json({ error: message, detail: message }, { status: actionStatusFor(err) })
        }
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent(message)}`)
      }
    },

    async revisionDetach(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let revId = parseUuidOrNull(context.params.revId)
      if (!id || !revId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=drawings`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      try {
        await client.rpc('pa_revision_detach', { p_revision_id: revId })
        return redirectWithNotice(target, 'flash', 'Revision detached')
      } catch (err) {
        let message = safeActionError(err, 'Unable to detach revision')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async revisionAttachStamped(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let wantsJson = (context.request.headers.get('accept') ?? '').includes('application/json')
      let id = parseUuidOrNull(context.params.id)
      if (!id) {
        return wantsJson ? Response.json({ error: 'Project not found' }, { status: 404 }) : notFoundResponse(context)
      }
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let revisionId = parseUuidOrNull(String(form.get('revision_id') ?? ''))
      let stampedCoreVersionId = parseUuidOrNull(String(form.get('stamped_core_version_id') ?? ''))
      let reason = String(form.get('reason') ?? '').trim() || null

      if (!revisionId || !stampedCoreVersionId) {
        let msg = 'Target revision and uploaded stamped file version are required'
        if (wantsJson) return Response.json({ error: msg, detail: msg }, { status: 400 })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent(msg)}`)
      }

      try {
        let rowVersion = await client.rpc('pa_revision_attach_stamped', {
          p_revision_id: revisionId,
          p_stamped_core_version_id: stampedCoreVersionId,
          p_reason: reason,
        })
        if (wantsJson) {
          return Response.json({ revisionId, stampedCoreVersionId, rowVersion }, { status: 200 })
        }
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&flash=Stamped+drawing+attached`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to attach stamped drawing to revision')
        if (wantsJson) {
          return Response.json({ error: message, detail: message }, { status: actionStatusFor(err) })
        }
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent(message)}`)
      }
    },

    async submissionCreate(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        await client.rpc('pa_submission_create', {
          p_project_id: id,
          p_transmittal_ref: String(form.get('transmittal_ref') ?? '') || null,
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&flash=Draft+submission+created`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to create submission')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=documents&error=${encodeURIComponent(message)}`)
      }
    },

    async submissionSubmit(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let subId = parseUuidOrNull(context.params.subId)
      if (!id || !subId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=drawings`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      try {
        await client.rpc('pa_submission_submit', {
          p_submission_id: subId,
          p_expected_row_version: Number(form.get('row_version') ?? 1),
        })
        return redirectWithNotice(target, 'flash', 'Transmittal submitted')
      } catch (err) {
        let message = safeActionError(err, 'Unable to submit transmittal')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async submissionAcknowledge(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager', 'int_surveyor'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let subId = parseUuidOrNull(context.params.subId)
      if (!id || !subId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=drawings`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      try {
        await client.rpc('pa_submission_acknowledge', {
          p_submission_id: subId,
          p_expected_row_version: Number(form.get('row_version') ?? 1),
        })
        return redirectWithNotice(target, 'flash', 'Transmittal acknowledged')
      } catch (err) {
        let message = safeActionError(err, 'Unable to acknowledge submission')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async commentCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager', 'int_coordinator'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=drawings`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      try {
        await client.rpc('pa_comment_create', {
          p_revision_id: String(form.get('revision_id') ?? ''),
          p_severity: String(form.get('severity') ?? 'observation'),
          p_title: String(form.get('title') ?? ''),
          p_body: String(form.get('body') ?? ''),
        })
        return redirectWithNotice(target, 'flash', 'Comment raised')
      } catch (err) {
        let message = safeActionError(err, 'Unable to raise comment')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async commentRespond(context) {
      let auth = requireAuth(context)
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let commentId = parseUuidOrNull(context.params.commentId)
      if (!id || !commentId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=drawings`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      try {
        await client.rpc('pa_comment_respond', {
          p_comment_id: commentId,
          p_body: String(form.get('body') ?? ''),
        })
        return redirectWithNotice(target, 'flash', 'Response posted')
      } catch (err) {
        let message = safeActionError(err, 'Unable to post comment response')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async commentClose(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let commentId = parseUuidOrNull(context.params.commentId)
      if (!id || !commentId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let resolvedRevId = parseUuidOrNull(String(form.get('resolved_in_revision_id') ?? ''))
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=drawings`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      try {
        await client.rpc('pa_comment_close', {
          p_comment_id: commentId,
          p_status: String(form.get('status') ?? 'closed'),
          p_closure_note: String(form.get('closure_note') ?? ''),
          p_resolved_in_revision_id: resolvedRevId,
          p_expected_row_version: Number(form.get('row_version') ?? 1),
        })
        return redirectWithNotice(target, 'flash', 'Comment status updated')
      } catch (err) {
        let message = safeActionError(err, 'Unable to close comment')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async letterCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager', 'int_coordinator'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        await client.rpc('pa_letter_create', {
          p_project_id: id,
          p_discipline_id: String(form.get('discipline_id') ?? ''),
          p_title: String(form.get('title') ?? ''),
          p_letter_kind: String(form.get('letter_kind') ?? 'approval'),
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=letters&flash=Draft+letter+created`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to create draft letter')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=letters&error=${encodeURIComponent(message)}`)
      }
    },

    async letterAddItem(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager', 'int_coordinator'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let letterId = parseUuidOrNull(context.params.letterId)
      if (!id || !letterId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let revisionId = parseUuidOrNull(String(form.get('revision_id') ?? ''))
      if (!revisionId) {
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=letters&error=${encodeURIComponent('Select a drawing revision to add')}`)
      }
      let conditionsText = String(form.get('conditions_text') ?? '').trim()
      let requiresSav = form.get('requires_survey_verification') === 'on'
      let verificationScope = String(form.get('verification_scope') ?? '').trim()
      try {
        await client.rpc('pa_letter_add_item', {
          p_letter_id: letterId,
          p_revision_id: revisionId,
          p_determination: String(form.get('determination') ?? 'approved'),
          p_conditions_text: conditionsText || null,
          p_requires_survey_verification: requiresSav,
          p_verification_scope: requiresSav && verificationScope ? verificationScope : null,
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=letters&flash=Drawing+item+added+to+draft+letter`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to add drawing item to letter')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=letters&error=${encodeURIComponent(message)}`)
      }
    },

    async letterRemoveItem(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager', 'int_coordinator'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let letterId = parseUuidOrNull(context.params.letterId)
      let itemId = parseUuidOrNull(context.params.itemId)
      if (!id || !letterId || !itemId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      let fallback = `${routes.planApproval.detail.href({ id })}?tab=letters`
      let target = safeReturnTo(String(form.get('return_to') ?? ''), fallback)
      try {
        await client.rpc('pa_letter_remove_item', { p_letter_item_id: itemId })
        return redirectWithNotice(target, 'flash', 'Drawing removed from draft letter')
      } catch (err) {
        let message = safeActionError(err, 'Unable to remove drawing from draft letter')
        return redirectWithNotice(target, 'error', message)
      }
    },

    async letterIssue(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let letterId = parseUuidOrNull(context.params.letterId)
      if (!id || !letterId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        let letterNo = await client.rpc('pa_letter_issue', {
          p_letter_id: letterId,
          p_expected_row_version: Number(form.get('row_version') ?? 1),
          p_reason: String(form.get('reason') ?? ''),
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=letters&flash=${encodeURIComponent(`Issued ${letterNo}`)}`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to issue approval letter')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=letters&error=${encodeURIComponent(message)}`)
      }
    },

    async surveyAttentionVerify(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let savId = parseUuidOrNull(context.params.savId)
      if (!id || !savId) return notFoundResponse(context)
      let client = getPgrst(context)
      let form = (await context.get(FormData)) as FormData
      try {
        await client.rpc('pa_survey_attention_verify', {
          p_verification_id: savId,
          p_status: 'verified',
          p_verification_note: String(form.get('verification_note') ?? ''),
          p_expected_row_version: Number(form.get('row_version') ?? 1),
        })
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=handover&flash=Survey+attention+verified`)
      } catch (err) {
        let message = safeActionError(err, 'Unable to verify survey attention item')
        return redirect(`${routes.planApproval.detail.href({ id })}?tab=handover&error=${encodeURIComponent(message)}`)
      }
    },
  },
})

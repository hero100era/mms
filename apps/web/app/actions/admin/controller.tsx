import { createController } from 'remix/router'
import type { PgrstClient } from '@mms/pgrst-client'
import { routes } from '../../routes.ts'
import { buildPaginationState, DEFAULT_PAGE_SIZE, parsePaginationParams, sliceForPage, type PaginationParams } from '../../lib/pagination.ts'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { getPgrst, render, requireRole } from '../context.ts'
import { ADMIN_HUB_ROLES } from './nav.ts'
import { AssignmentsPage } from './pages/assignments.tsx'
import { AdminHubPage } from './pages/hub.tsx'
import { resolveStaffPickerOption } from '../staff/lookup.ts'
import { PositionsPage } from './pages/positions.tsx'
import { safeActionError, actionProblemResponse, actionStatusFor, isJsonOrProblemRequest } from '../errors.ts'
import {
  optionalText,
  optionalUuid,
  requireBoundedReason,
  requireEnum,
  requireText,
  requireUuid,
  safeFormText,
  ValidationError,
} from '../validation.ts'

async function loadPositionsData(
  client: PgrstClient,
  paging: PaginationParams = { page: 1, pageSize: DEFAULT_PAGE_SIZE, limit: DEFAULT_PAGE_SIZE, offset: 0 },
) {
  let [positionsResult, units, jobTitles] = await Promise.all([
    client.selectWithCount('staff_positions', {
      order: 'display_name.asc,id.asc',
      limit: String(paging.limit),
      offset: String(paging.offset),
    }),
    client.select('position_units'),
    client.select('position_job_titles'),
  ])
  return [
    positionsResult.items,
    units,
    jobTitles,
    buildPaginationState(positionsResult.total, paging.page, paging.pageSize),
  ] as const
}

async function loadAssignmentsData(client: PgrstClient) {
  return Promise.all([
    client.rpc('staff_assignments', {}),
    client.rpc('assignable_roles', {}),
    client.select('position_units'),
  ])
}

export default createController(routes.admin, {
  actions: {
    async index(context) {
      let auth = requireRole(context, ADMIN_HUB_ROLES)
      return render(
        context,
        <AdminHubPage role={auth.activeRole} account={auth.email ?? auth.userId} />,
      )
    },
    async positions(context) {
      let auth = requireRole(context, ['int_hr'])

      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let paging = parsePaginationParams(url.searchParams)
      let [positions, units, jobTitles, pagination] = await loadPositionsData(client, paging)
      return render(
        context,
        <PositionsPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          positions={positions}
          pagination={pagination}
          units={units}
          jobTitles={jobTitles}
        />,
      )
    },
    async positionSet(context) {
      let auth = requireRole(context, ['int_hr'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let userId = requireUuid(form, 'user_id')
        let jobTitleCode = requireText(form, 'job_title_code')
        let unitId = requireUuid(form, 'unit_id')
        let familyOverride = optionalText(form, 'family_override')
        let lineManagerId = optionalUuid(form, 'line_manager_id')
        let reason = requireBoundedReason(form, 'reason', 5)

        await client.rpc('staff_position_set', {
          p_user_id: userId,
          p_job_title_code: jobTitleCode,
          p_unit_id: unitId,
          p_family_override: familyOverride,
          p_line_manager_id: lineManagerId,
          p_valid_from: new Date().toISOString(),
          p_reason: reason,
        })
        return redirect(routes.admin.positions.href())
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        let [[positions, units, jobTitles], selectedUser, selectedManager] = await Promise.all([
          loadPositionsData(client),
          resolveStaffPickerOption(client, optionalUuid(form, 'user_id')),
          resolveStaffPickerOption(client, optionalUuid(form, 'line_manager_id')),
        ])
        return render(
          context,
          <PositionsPage
            role={auth.activeRole}
            csrf={getCsrfToken(context)}
            positions={positions}
            units={units}
            jobTitles={jobTitles}
            selectedUser={selectedUser}
            selectedManager={selectedManager}
            values={{
              user_id: safeFormText(form, 'user_id'),
              job_title_code: safeFormText(form, 'job_title_code'),
              unit_id: safeFormText(form, 'unit_id'),
              family_override: safeFormText(form, 'family_override'),
              line_manager_id: safeFormText(form, 'line_manager_id'),
              reason: safeFormText(form, 'reason'),
            }}
            error={safeActionError(error, 'Could not set position')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    // Card H-13: positions proposed by the directory sync, decided by HR. The sync only
    // stages the proposal; a person becomes staff here by a human decision with a reason.
    async assignments(context) {
      let auth = requireRole(context, ['int_sysadmin'])
      let client = getPgrst(context)
      let url = context.url ?? new URL(context.request.url)
      let { page, pageSize } = parsePaginationParams(url.searchParams)
      let [assignments, grantableRoles, units] = await loadAssignmentsData(client)
      let paged = sliceForPage(assignments ?? [], page, pageSize)
      return render(
        context,
        <AssignmentsPage
          role={auth.activeRole}
          csrf={getCsrfToken(context)}
          assignments={paged.items}
          pagination={paged.pagination}
          grantableRoles={grantableRoles}
          units={units}
        />,
      )
    },
    async assignmentGrant(context) {
      let auth = requireRole(context, ['int_sysadmin'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let userId = requireUuid(form, 'user_id')
        let dbRole = requireText(form, 'db_role')
        let scopeType = requireEnum(form, 'scope_type', ['global', 'unit'] as const)
        let scopeUnitId = optionalUuid(form, 'scope_unit_id')
        let reason = requireBoundedReason(form, 'reason', 5)

        if (scopeType === 'unit' && !scopeUnitId) {
          throw new ValidationError(
            {
              scope_unit_id: 'Unit required for unit scope',
            },
            'Unit scope requires a valid unit selection',
          )
        }

        await client.rpc('role_assignment_grant', {
          p_user_id: userId,
          p_db_role: dbRole,
          p_scope_type: scopeType,
          p_scope_unit_id: scopeType === 'global' ? null : scopeUnitId,
          p_reason: reason,
        })
        return redirect(routes.admin.assignments.href())
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        let [[assignments, grantableRoles, units], selectedUser] = await Promise.all([
          loadAssignmentsData(client),
          resolveStaffPickerOption(client, optionalUuid(form, 'user_id')),
        ])
        return render(
          context,
          <AssignmentsPage
            role={auth.activeRole}
            csrf={getCsrfToken(context)}
            assignments={assignments}
            grantableRoles={grantableRoles}
            units={units}
            selectedUser={selectedUser}
            values={{
              user_id: safeFormText(form, 'user_id'),
              db_role: safeFormText(form, 'db_role'),
              scope_type: safeFormText(form, 'scope_type'),
              scope_unit_id: safeFormText(form, 'scope_unit_id'),
              reason: safeFormText(form, 'reason'),
            }}
            error={safeActionError(error, 'Could not grant assignment')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
    async assignmentRevoke(context) {
      let auth = requireRole(context, ['int_sysadmin'])
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let id = requireUuid(form, 'id')
        let reason = requireBoundedReason(form, 'reason', 5)

        await client.rpc('role_assignment_revoke', {
          p_id: id,
          p_reason: reason,
        })
        return redirect(routes.admin.assignments.href())
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        let [assignments, grantableRoles, units] = await loadAssignmentsData(client)
        return render(
          context,
          <AssignmentsPage
            role={auth.activeRole}
            csrf={getCsrfToken(context)}
            assignments={assignments}
            grantableRoles={grantableRoles}
            units={units}
            error={safeActionError(error, 'Could not revoke assignment')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})

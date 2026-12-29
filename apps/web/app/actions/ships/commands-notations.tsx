import { softLoadValue } from '../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { routes } from '../../routes.ts'
import { buildCertificatePdfResponse } from '../../certificates/certificate-pdf-http.ts'
import { type AnyRequestContext,
  forbiddenResponse,
  getPgrst,
  render,
  requireAuth, notFoundResponse , requireRole } from '../context.ts'
import { classifyActionError, isJsonOrProblemRequest, mutationProtocolResponse, safeActionError, actionStatusFor } from '../errors.ts'
import { parseUuidOrNull } from '../utils.ts'
import {
  optionalText,
  optionalUuid,
  requireUuid,
  requireBoundedReason,
  requireEnum,
  requireText,
  validateIsoDate,
  validateOptionalIsoDate,
  validatePagination,
  ValidationError,
} from '../validation.ts'
import { loadShipDetail, loadShipDetailViewData, loadShipRegistrationLookups, loadShipsList } from './loaders.ts'
import { ShipDetailPage } from './pages/detail.tsx'
import { ShipsListPage } from './pages/list.tsx'
import { ShipRegisterPage } from './pages/register.tsx'
import { PARTY_ROLE_LABELS } from './presenters.ts'
import { FLEET_MANAGER_ROLE_SET as FLEET_MANAGER_ROLES, SURVEY_REQUEST_ROLE_SET as SURVEY_REQUEST_ROLES } from '../roles.ts'
import type { ShipDetailView, ShipPartyAffiliationInput, ShipRegisterFormValues } from './types.ts'
import {
  createShip,
  setShipClassificationSociety,
  setShipResponsibleOffice,
  type ShipClassificationSocietyField,
} from './mutations.ts'
import { logError } from '../../logger.ts'
import {
  ALLOWED_PARTY_ROLES,
  ALLOWED_STATUS_FILTERS,
  CLASSIFICATION_SOCIETY_FIELDS,
  extractRawPartyAffiliations,
  handleScheduleMutationError,
  mapNotationDomainError,
  NOTATION_DOMAIN_ERRORS,
  NOTATION_OPERATOR_ROLES,
  parseParameterValuesFromForm,
  requirePositiveInt,
  SHIP_ERROR_MESSAGES,
  SHIP_NOTICE_MESSAGES,
  validatePartyAffiliations,
  wantsJsonPayload,
} from './shared.tsx'

type ControllerType = ReturnType<typeof createController<typeof routes.ships>>
type ActionMap = Parameters<typeof createController<typeof routes.ships>>[1]['actions']

export const commandsPartA: Pick<ActionMap, 'setResponsibleOffice' | 'setClassificationSociety' | 'notationRequest' | 'notationAssign' | 'notationSuspend' | 'notationReinstate' | 'notationWithdraw' | 'notationCancel' | 'notationAmend' | 'notationConvert' | 'notationBulkTransfer' | 'syncRetroactiveRequirements'> = {
    async setResponsibleOffice(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can update vessel responsible office')
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let officeUnitId = optionalUuid(formData, 'responsible_office_unit_id')
        let reason = requireBoundedReason(formData, 'reason', 5, 200)

        await setShipResponsibleOffice(client, id, officeUnitId, reason)

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?notice=responsible_office_updated`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to update vessel responsible office.',
        )
      }
    },

    async setClassificationSociety(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can update vessel classification societies')
      }

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let field = requireEnum(formData, 'field', CLASSIFICATION_SOCIETY_FIELDS)
        let societyCode = optionalText(formData, 'society_code', 20)?.toUpperCase() ?? null
        let reason = requireBoundedReason(formData, 'reason', 5, 200)

        await setShipClassificationSociety(client, id, field, societyCode, reason)

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?notice=classification_society_updated`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to update vessel classification society.',
        )
      }
    },

    async notationRequest(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can request class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let notationId = requirePositiveInt(formData, 'notation_id', 'Class notation')
        let parameterValues = parseParameterValuesFromForm(formData)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let expiryDate = validateOptionalIsoDate(optionalText(formData, 'expiry_date', 20), 'expiry_date')
        let surveyRequestId = optionalUuid(formData, 'survey_request_id')
        let remarks = optionalText(formData, 'remarks', 500)
        let constructionMark = optionalText(formData, 'construction_mark', 10)
        let rawDisplayOrder = optionalText(formData, 'display_order', 10)
        let displayOrder = rawDisplayOrder ? Number(rawDisplayOrder) : 0

        let createdId = await client.rpc('ship_notation_request', {
          p_ship_id: id,
          p_notation_id: notationId,
          p_parameter_values: parameterValues,
          p_effective_date: effectiveDate,
          p_expiry_date: expiryDate,
          p_display_order: Number.isInteger(displayOrder) ? displayOrder : 0,
          p_survey_request_id: surveyRequestId,
          p_remarks: remarks,
          p_construction_mark: constructionMark,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: createdId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_requested#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to request class notation.',
        )
      }
    },

    async notationAssign(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can assign class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let assignedDate = validateOptionalIsoDate(optionalText(formData, 'assigned_date', 20), 'assigned_date')
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let approvalReference = optionalText(formData, 'approval_reference', 100)
        let jobId = optionalUuid(formData, 'job_id')
        let remarks = optionalText(formData, 'remarks', 500)

        await client.rpc('ship_notation_assign', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_assigned_date: assignedDate,
          p_effective_date: effectiveDate,
          p_approval_reference: approvalReference,
          p_job_id: jobId,
          p_remarks: remarks,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_assigned#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to assign class notation.',
        )
      }
    },

    async notationSuspend(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can suspend class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let findingId = optionalUuid(formData, 'finding_id')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_suspend', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_finding_id: findingId,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_suspended#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to suspend class notation.',
        )
      }
    },

    async notationReinstate(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can reinstate class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let approvalReference = optionalText(formData, 'approval_reference', 100)
        let jobId = optionalUuid(formData, 'job_id')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_reinstate', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_approval_reference: approvalReference,
          p_job_id: jobId,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_reinstated#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to reinstate class notation.',
        )
      }
    },

    async notationWithdraw(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can withdraw class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_withdraw', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_withdrawn#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to withdraw class notation.',
        )
      }
    },

    async notationCancel(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can cancel requested class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_cancel', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_cancelled#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to cancel requested class notation.',
        )
      }
    },

    async notationAmend(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can amend class notation parameters')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let parameterValues = parseParameterValuesFromForm(formData) ?? {}
        let reasonCode = requireText(formData, 'reason_code', { maxLength: 60 })
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let internalNote = optionalText(formData, 'internal_note', 500)

        await client.rpc('ship_notation_amend_parameters', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_parameter_values: parameterValues,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_internal_note: internalNote,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_amended#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to amend class notation parameters.',
        )
      }
    },

    async notationConvert(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can convert class notations')
      }
      let id = parseUuidOrNull(context.params.id)
      let notationId = parseUuidOrNull(context.params.notationId)
      if (!id || !notationId) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rowVersion = requirePositiveInt(formData, 'expected_row_version', 'Row version')
        let targetNotationId = requirePositiveInt(formData, 'target_notation_id', 'Target notation')
        let parameterValues = parseParameterValuesFromForm(formData)
        let reasonCode = optionalText(formData, 'reason_code', 60) ?? 'SUPERSEDED_BY_RULE'
        let reasonText = optionalText(formData, 'reason_text', 500)
        let effectiveDate = validateOptionalIsoDate(optionalText(formData, 'effective_date', 20), 'effective_date')
        let approvalReference = optionalText(formData, 'approval_reference', 100)

        let newId = await client.rpc('ship_notation_convert', {
          p_ship_class_notation_id: notationId,
          p_expected_row_version: rowVersion,
          p_target_notation_id: targetNotationId,
          p_parameter_values: parameterValues,
          p_reason_code: reasonCode,
          p_reason_text: reasonText,
          p_effective_date: effectiveDate,
          p_approval_reference: approvalReference,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: newId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_converted#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to convert class notation.',
        )
      }
    },

    async notationBulkTransfer(context) {
      let auth = requireAuth(context)
      if (!NOTATION_OPERATOR_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized staff can execute Transfer of Class bulk notation requests')
      }
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let rawIds = formData.getAll('notation_ids')
        let items: Array<{ notation_id: number; parameter_values?: Record<string, string> | null; display_order?: number; remarks?: string | null }> = []
        let rawItemsJson = optionalText(formData, 'items_json', 8000)
        if (rawItemsJson) {
          let parsed = JSON.parse(rawItemsJson)
          if (!Array.isArray(parsed) || parsed.length === 0) {
            throw new ValidationError({ items_json: 'Select at least one class notation for Transfer of Class.' })
          }
          items = parsed
        } else {
          for (let [idx, rawVal] of rawIds.entries()) {
            let n = Number(String(rawVal).trim())
            if (Number.isInteger(n) && n > 0) {
              items.push({ notation_id: n, display_order: idx + 1 })
            }
          }
        }
        if (items.length === 0) {
          throw new ValidationError({ notation_ids: 'Select at least one class notation for Transfer of Class.' })
        }
        let surveyRequestId = optionalUuid(formData, 'survey_request_id')
        let remarks = optionalText(formData, 'remarks', 500) ?? 'Transfer of Class bulk request'

        let result = await client.rpc('ship_notation_bulk_transfer', {
          p_ship_id: id,
          p_items: items,
          p_survey_request_id: surveyRequestId,
          p_remarks: remarks,
        })

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(result, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=notations&notice=notation_bulk_transferred#ship-notations-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to complete Transfer of Class bulk notation request.',
        )
      }
    },

    async syncRetroactiveRequirements(context) {
      let auth = requireRole(context, ['int_compliance', 'int_manager', 'int_coordinator', 'int_surveyor', 'int_sysadmin'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let summary = await client.rpc('ship_retroactive_requirements_sync', { p_ship_id: id })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json(summary, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=retroactive&notice=rr_synced#ship-retroactive-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to re-evaluate retroactive requirements.',
        )
      }
    },

}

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

export const commandsPartB: Pick<ActionMap, 'setRetroactiveRequirementStatus' | 'updateParticulars' | 'additionalTypeAdd' | 'additionalTypeRemove' | 'applicabilityCreate' | 'applicabilityActivate' | 'admissionCreate' | 'admissionSubmit' | 'admissionApproveScope' | 'admissionUpdateRequirement' | 'admissionAddRequirement' | 'admissionRemoveRequirement' | 'admissionCreateRequest' | 'admissionCreateFinalEntryMsJob' | 'admissionDecide'> = {
    async setRetroactiveRequirementStatus(context) {
      let auth = requireRole(context, ['int_compliance', 'int_manager', 'int_surveyor', 'int_sysadmin'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let formData = (await context.get(FormData)) as FormData
        let shipReqId = requireUuid(formData, 'ship_req_id')
        let status = requireText(formData, 'status')
        if (status !== 'applicable' && status !== 'not_applicable_verified' && status !== 'exempted') {
          throw new ValidationError({ status: 'Invalid retroactive requirement status.' })
        }
        let reason = requireText(formData, 'reason', { minLength: 5 })
        let exemptionDocId = optionalUuid(formData, 'exemption_document_id')
        let updatedId = await client.rpc('ship_retroactive_requirement_set_status', {
          p_ship_req_id: shipReqId,
          p_status: status,
          p_reason: reason,
          p_exemption_document_id: exemptionDocId,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: updatedId }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=retroactive&notice=rr_status_updated#ship-retroactive-heading`)
      } catch (err) {
        return handleScheduleMutationError(
          context,
          client,
          id,
          auth.activeRole,
          auth.userId,
          err,
          'Unable to update retroactive requirement status.',
        )
      }
    },

    async updateParticulars(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedRowVersion = Number(requireText(fd, 'expected_row_version'))
        let reason = requireText(fd, 'reason', { minLength: 3 })
        let optNum = (k: string) => {
          let raw = String(fd.get(k) ?? '').trim()
          return raw ? Number(raw) : null
        }
        let optBool = (k: string) => {
          let raw = String(fd.get(k) ?? '').trim()
          return raw === 'true' ? true : raw === 'false' ? false : null
        }
        let optStr = (k: string) => {
          let raw = String(fd.get(k) ?? '').trim()
          return raw || null
        }
        await client.rpc('ship_update_particulars', {
          p_ship_id: id,
          p_expected_row_version: expectedRowVersion,
          p_reason: reason,
          p_flag_code: optStr('flag_code'),
          p_delivery_date: optStr('delivery_date'),
          p_gross_tonnage: optNum('gross_tonnage'),
          p_deadweight: optNum('deadweight'),
          p_length: optNum('length'),
          p_type_iacs: optStr('type_iacs'),
          p_type_mms: optStr('type_mms'),
          p_max_passengers: optNum('max_passengers'),
          p_certified_persons_count: optNum('certified_persons_count'),
          p_propulsion_power_kw: optNum('propulsion_power_kw'),
          p_is_international_voyage: optBool('is_international_voyage'),
          p_is_commercial: optBool('is_commercial'),
          p_is_inland_waterway: optBool('is_inland_waterway'),
          p_has_ballast_water_tanks: optBool('has_ballast_water_tanks'),
          p_is_self_propelled: optBool('is_self_propelled'),
          p_port_of_registry: optStr('port_of_registry'),
          p_call_sign: optStr('call_sign'),
          p_mmsi_number: optStr('mmsi_number'),
        })
        return redirect(`${routes.ships.detail.href({ id })}?notice=particulars_updated#ship-particulars-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to update vessel particulars.')
      }
    },

    async additionalTypeAdd(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let typeIacs = requireText(fd, 'type_iacs').toUpperCase()
        let typeMms = requireText(fd, 'type_mms').toUpperCase()
        let reason = optionalText(fd, 'reason', 300)
        await client.rpc('ship_additional_type_add', {
          p_ship_id: id,
          p_type_iacs: typeIacs,
          p_type_mms: typeMms,
          p_reason: reason,
        })
        return redirect(`${routes.ships.detail.href({ id })}?notice=additional_type_added#ship-particulars-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to add additional vessel type.')
      }
    },

    async additionalTypeRemove(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let additionalTypeId = parseUuidOrNull(context.params.additionalTypeId)
      if (!id || !additionalTypeId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let reason = requireText(fd, 'reason', { minLength: 3 })
        await client.rpc('ship_additional_type_remove', {
          p_additional_type_id: additionalTypeId,
          p_reason: reason,
        })
        return redirect(`${routes.ships.detail.href({ id })}?notice=additional_type_removed#ship-particulars-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to remove additional vessel type.')
      }
    },

    async applicabilityCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let ctxName = String(fd.get('context') ?? 'registration').trim() || 'registration'
        await client.rpc('ship_applicability_create', { p_ship_id: id, p_context: ctxName })
        return redirect(`${routes.ships.detail.href({ id })}?view=applicability&notice=applicability_created#ship-applicability-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to evaluate applicability.')
      }
    },

    async applicabilityActivate(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let idempotencyKey = requireText(fd, 'idempotency_key')
        await client.rpc('ship_applicability_activate', { p_assessment_id: assessmentId, p_idempotency_key: idempotencyKey })
        return redirect(`${routes.ships.detail.href({ id })}?view=applicability&notice=applicability_activated#ship-applicability-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to activate applicability.')
      }
    },

    async admissionCreate(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let previousSociety = String(fd.get('previous_society') ?? '').trim() || null
        let previousClassStatus = String(fd.get('previous_class_status') ?? 'active').trim() || 'active'
        let withdrawnDate = String(fd.get('previous_class_withdrawn_date') ?? '').trim() || null
        let alteredSinceWithdrawal = String(fd.get('altered_since_withdrawal') ?? 'false') === 'true'
        let statusSource = String(fd.get('status_source') ?? 'losing_society').trim()
        let lsDueDate = String(fd.get('ls_due_date') ?? '').trim() || null
        let hasOverdueCocs = String(fd.get('has_overdue_cocs') ?? 'false') === 'true'
        let proposedFlag = String(fd.get('proposed_flag_code') ?? '').trim().toUpperCase() || null
        let inputs: Record<string, unknown> = {
          previous_society: previousSociety,
          previous_class_status: previousClassStatus,
          altered_since_withdrawal: alteredSinceWithdrawal,
          status_source: statusSource,
          has_overdue_cocs: hasOverdueCocs,
        }
        if (lsDueDate) inputs.ls_due_date = lsDueDate
        if (withdrawnDate) inputs.previous_class_withdrawn_date = withdrawnDate
        if (proposedFlag) inputs.proposed_flag_code = proposedFlag
        await client.rpc('class_admission_create', { p_ship_id: id, p_inputs: inputs })
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_created#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to create class admission assessment.')
      }
    },

    async admissionSubmit(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        await client.rpc('class_admission_submit', { p_assessment_id: assessmentId, p_expected_version: expectedVersion })
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_submitted#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to submit class admission scope.')
      }
    },

    async admissionApproveScope(context) {
      let auth = requireRole(context, ['int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        await client.rpc('class_admission_approve_scope', { p_assessment_id: assessmentId, p_expected_version: expectedVersion })
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_approved#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to approve class admission scope.')
      }
    },

    async admissionUpdateRequirement(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let requirementId = parseUuidOrNull(context.params.requirementId)
      if (!id || !requirementId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let status = requireText(fd, 'status')
        let reason = requireText(fd, 'reason', { minLength: 3 })
        await client.rpc('class_admission_update_requirement', {
          p_requirement_id: requirementId,
          p_status: status,
          p_reason: reason,
        })
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_req_updated#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to update admission requirement.')
      }
    },

    async admissionAddRequirement(context) {
      let auth = requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let procedureCode = requireText(fd, 'procedure_code', { maxLength: 20 }).toUpperCase()
        let clauseReference = requireText(fd, 'clause_reference', { maxLength: 60 })
        let kind = requireText(fd, 'kind', { maxLength: 30 })
        let blocksStage = requireText(fd, 'blocks_stage', { maxLength: 30 })
        let ownerDepartmentType = requireText(fd, 'owner_department_type', { maxLength: 30 })
        let responsibleSociety = requireText(fd, 'responsible_society', { maxLength: 20 })
        let description = requireText(fd, 'description', { maxLength: 1000 })
        let evidenceRequired = optionalText(fd, 'evidence_required', 500)
        let reason = requireText(fd, 'reason', { maxLength: 500 })
        await client.rpc('class_admission_add_requirement', {
          p_assessment_id: assessmentId,
          p_procedure_code: procedureCode,
          p_clause_reference: clauseReference,
          p_kind: kind,
          p_blocks_stage: blocksStage,
          p_owner_department_type: ownerDepartmentType,
          p_responsible_society: responsibleSociety,
          p_description: description,
          p_evidence_required: evidenceRequired,
          p_reason: reason,
        })
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_req_added#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to add custom class admission blocker.')
      }
    },

    async admissionRemoveRequirement(context) {
      let auth = requireRole(context, ['int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let requirementId = parseUuidOrNull(context.params.requirementId)
      if (!id || !requirementId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let reason = requireText(fd, 'reason', { maxLength: 500 })
        await client.rpc('class_admission_remove_requirement', {
          p_requirement_id: requirementId,
          p_reason: reason,
        })
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_req_removed#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to remove custom class admission blocker.')
      }
    },

    async admissionCreateRequest(context) {
      requireRole(context, ['int_coordinator', 'int_manager'])
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) return notFoundResponse(context, 'Ship or assessment not found')
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let portName = optionalText(form, 'port_name')
        if (!portName) throw new ValidationError({ port_name: 'Port name is required.' })
        let requestedDate = optionalText(form, 'requested_date') ?? new Date().toISOString().slice(0, 10)
        let scopeDescription = optionalText(form, 'scope_description')
        let autoAccept = optionalText(form, 'auto_accept') === 'true'
        let idempotencyKey = optionalText(form, 'idempotency_key')
        let result = await client.rpc('class_admission_create_survey_request', {
          p_assessment_id: assessmentId,
          p_port_name: portName,
          p_requested_date: requestedDate,
          p_scope_description: scopeDescription,
          p_auto_accept: autoAccept,
          p_idempotency_key: idempotencyKey,
          p_reason: 'Created TOCA survey request from approved class admission scope',
        })
        if (result?.autoAccepted && result?.jobId) {
          return redirect(routes.jobs.detail.href({ id: result.jobId }))
        }
        if (result?.requestId) {
          return redirect(routes.requests.detail.href({ id: result.requestId }))
        }
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_request_created`)
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error)
        if (protocolResponse) return protocolResponse
        let msg = safeActionError(error, 'Failed to create TOCA survey request')
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&error=${encodeURIComponent(msg)}`)
      }
    },

    async admissionCreateFinalEntryMsJob(context) {
      let auth = requireRole(context, ['int_coordinator', 'int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let form = (await context.get(FormData)) as FormData
        let fullTermExpiryDate = optionalText(form, 'full_term_expiry_date')
        let upgradeInterimStatutory = form.get('upgrade_interim_statutory') === 'true'
        let description = optionalText(form, 'description')
        let reason = optionalText(form, 'reason') ?? 'Registered Final Class Entry Manual Support (MS) job'
        let res = await client.rpc('class_admission_create_final_entry_ms_job', {
          p_assessment_id: assessmentId,
          p_full_term_expiry_date: fullTermExpiryDate,
          p_upgrade_interim_statutory: upgradeInterimStatutory,
          p_description: description,
          p_reason: reason,
        })
        return redirect(routes.msjobs.detail.href({ id: res.jobId }))
      } catch (error) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, error, 'Unable to register Final Class Entry MS job.')
      }
    },

    async admissionDecide(context) {
      let auth = requireRole(context, ['int_manager', 'int_compliance'])
      if (auth instanceof Response) return auth
      let id = parseUuidOrNull(context.params.id)
      let assessmentId = parseUuidOrNull(context.params.assessmentId)
      if (!id || !assessmentId) throw notFoundResponse(context)
      let client = getPgrst(context)
      try {
        let fd = (await context.get(FormData)) as FormData
        let decision = requireText(fd, 'decision') as 'issue_interim' | 'withdraw_interim' | 'final_entry' | 'reject' | 'defer'
        if (decision === 'issue_interim') {
          throw new ValidationError({ decision: 'Interim Class Certificate is issued automatically when the TOCA Job Report is released.' })
        }
        if (decision === 'final_entry') {
          throw new ValidationError({ decision: 'Final Class Entry and Full-Term issuance must be completed by approving a Final Class Entry MS Job.' })
        }
        let expectedVersion = Number(requireText(fd, 'expected_version'))
        let decisionBasis = requireText(fd, 'decision_basis', { minLength: 3 })
        let effectiveDate = new Date().toISOString().slice(0, 10)
        await client.rpc('class_admission_decide', {
          p_assessment_id: assessmentId,
          p_decision: decision,
          p_effective_date: effectiveDate,
          p_decision_basis: decisionBasis,
          p_expected_version: expectedVersion,
        })
        return redirect(`${routes.ships.detail.href({ id })}?view=admission&notice=admission_decided#ship-admission-heading`)
      } catch (err) {
        return handleScheduleMutationError(context, client, id, auth.activeRole, auth.userId, err, 'Unable to record class admission decision.')
      }
    },
}

import { requireCapability } from '../context.ts'
import { commands } from './commands.tsx'
import { softLoadValue } from '../../lib/load.ts'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { routes } from '../../routes.ts'
import { buildPaginationState, parsePaginationParams } from '../../lib/pagination.ts'
import { buildCertificatePdfResponse, issueCertificatePdfResponse } from '../../certificates/certificate-pdf-http.ts'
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

export default createController(routes.ships, {
  actions: {
    async certificatePdf(context) {
      let auth = requireRole(context, [
        'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
        'int_manager', 'int_compliance', 'int_sysadmin', 'ext_user',
      ])
      if (auth instanceof Response) return auth
      let certId = parseUuidOrNull(context.params.certificateId)
      if (!certId) throw notFoundResponse(context)
      let client = getPgrst(context)
      let origin = new URL(context.request.url).origin
      return buildCertificatePdfResponse(client, origin, { certificateId: certId })
    },
    async certificateIssue(context) {
      requireCapability(context, 'cert.issue')
      let shipId = parseUuidOrNull(context.params.id)
      let certId = parseUuidOrNull(context.params.certificateId)
      if (!shipId || !certId) throw notFoundResponse(context)
      let client = getPgrst(context)
      let origin = new URL(context.request.url).origin
      let form = context.has(FormData) ? ((await context.get(FormData)) as FormData) : null
      let rawReturnTo = form ? optionalText(form, 'return_to') : null
      let returnTo = rawReturnTo && rawReturnTo.startsWith('/') && !rawReturnTo.startsWith('//') ? rawReturnTo : ''
      let res = await issueCertificatePdfResponse(client, origin, { certificateId: certId, shipId })
      if (returnTo && !isJsonOrProblemRequest(context.request) && !(context.request.headers.get('accept') ?? '').includes('application/pdf')) {
        let sep = returnTo.includes('?') ? '&' : '?'
        if (res.ok) {
          let utn = res.headers.get('X-Certificate-UTN') ?? ''
          let msg = utn ? `Official e-Certificate issued (UTN ${utn}).` : 'Official e-Certificate issued.'
          return redirect(`${returnTo}${sep}message=${encodeURIComponent(msg)}`, 303)
        }
        let errMsg = (await res.text()).trim() || 'Failed to issue official e-Certificate.'
        return redirect(`${returnTo}${sep}error=${encodeURIComponent(errMsg)}`, 303)
      }
      return res
    },
    async index(context) {
      let auth = requireAuth(context)
      let client = getPgrst(context)

      let url = context.url ?? new URL(context.request.url)
      let q = (url.searchParams.get('q') ?? '').trim().slice(0, 100)
      let notation = (url.searchParams.get('notation') ?? '').trim().slice(0, 80)
      let rawStatus = url.searchParams.get('status') ?? 'all'
      let status = ALLOWED_STATUS_FILTERS.has(rawStatus) ? rawStatus : 'all'
      let rawType = (url.searchParams.get('type_iacs') ?? 'all').trim()
      let typeIacs = /^[a-z0-9_]{1,20}$/i.test(rawType) ? rawType : 'all'

      let { page, pageSize, limit, offset } = parsePaginationParams(url.searchParams)
      let filters = { q, notation, status, typeIacs, limit, offset }
      let { ships, total, availableTypes, suspensionCandidates } = await loadShipsList(client, filters, auth.activeRole)
      let pagination = buildPaginationState(total, page, pageSize)

      if (wantsJsonPayload(context.request)) {
        return Response.json(
          { ships, filters, pagination, availableTypes, suspensionCandidates },
          { headers: { 'Cache-Control': 'no-store' } },
        )
      }

      return render(
        context,
        <ShipsListPage
          role={auth.activeRole}
          ships={ships}
          filters={filters}
          pagination={pagination}
          availableTypes={availableTypes}
          suspensionCandidates={suspensionCandidates}
        />,
      )
    },

    async new(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can register vessels')
      }

      let client = getPgrst(context)
      let lookups = await loadShipRegistrationLookups(client)
      return render(
        context,
        <ShipRegisterPage
          csrf={getCsrfToken(context)}
          lookups={lookups}
        />,
      )
    },

    async create(context) {
      let auth = requireAuth(context)
      if (!FLEET_MANAGER_ROLES.has(auth.activeRole)) {
        return forbiddenResponse(context, 'Only authorized operational staff can register vessels')
      }

      let client = getPgrst(context)
      let values: ShipRegisterFormValues = {}
      try {
        let formData = (await context.get(FormData)) as FormData
        let rawText = (field: string, fallback = '') => {
          let v = formData.get(field)
          return typeof v === 'string' ? v.trim() : fallback
        }
        let optDecimal = (
          field: string,
          label: string,
          options?: { positive?: boolean },
        ): number | null => {
          let raw = rawText(field)
          if (!raw) return null
          let parsed = Number(raw)
          let minOk = options?.positive ? parsed > 0 : parsed >= 0
          if (!Number.isFinite(parsed) || !minOk || parsed > 9_999_999.99) {
            throw new ValidationError({
              [field]: options?.positive
                ? `${label} must be greater than 0.`
                : `${label} must be a valid non-negative number.`,
            })
          }
          return parsed
        }
        let optInt = (
          field: string,
          label: string,
          options: { min: number; max?: number; errorMessage?: string },
        ): number | null => {
          let raw = rawText(field)
          if (!raw) return null
          let parsed = Number(raw)
          let outOfMax = options.max !== undefined && parsed > options.max
          if (!Number.isInteger(parsed) || parsed < options.min || outOfMax) {
            throw new ValidationError({
              [field]: options.errorMessage ?? `${label} must be an integer >= ${options.min}.`,
            })
          }
          return parsed
        }
        let optBoundedText = (field: string, label: string, maxLength: number): string => {
          let raw = rawText(field)
          if (raw.length > maxLength) {
            throw new ValidationError({ [field]: `${label} cannot exceed ${maxLength} characters.` })
          }
          return raw
        }

        let rawParties = extractRawPartyAffiliations(formData)
        values = {
          name: rawText('name'),
          imo_number: rawText('imo_number'),
          previous_names: rawText('previous_names'),
          flag_code: rawText('flag_code'),
          type_iacs: rawText('type_iacs'),
          type_mms: rawText('type_mms'),
          type_other: rawText('type_other'),
          status: rawText('status', 'in_service') || 'in_service',
          administration_type: rawText('administration_type', 'C') || 'C',
          previous_society: rawText('previous_society'),
          dual_class: rawText('dual_class'),
          class_status: rawText('class_status'),
          class_entry_date: rawText('class_entry_date'),
          gross_tonnage: rawText('gross_tonnage'),
          net_tons: rawText('net_tons'),
          national_tons: rawText('national_tons'),
          deadweight: rawText('deadweight'),
          light_ship: rawText('light_ship'),
          ballast_capacity: rawText('ballast_capacity'),
          equipment_number: rawText('equipment_number'),
          length: rawText('length'),
          length_oa: rawText('length_oa'),
          length_bp: rawText('length_bp'),
          moulded_breadth: rawText('moulded_breadth'),
          moulded_depth: rawText('moulded_depth'),
          moulded_draft: rawText('moulded_draft'),
          design_draft: rawText('design_draft'),
          build_year: rawText('build_year'),
          build_date: rawText('build_date'),
          contract_date: rawText('contract_date'),
          keel_laid_date: rawText('keel_laid_date'),
          commissioning_date: rawText('commissioning_date'),
          delivery_date: rawText('delivery_date'),
          propulsion_power_kw: rawText('propulsion_power_kw'),
          max_passengers: rawText('max_passengers'),
          certified_persons_count: rawText('certified_persons_count'),
          is_international_voyage: rawText('is_international_voyage'),
          is_commercial: rawText('is_commercial'),
          is_inland_waterway: rawText('is_inland_waterway'),
          has_ballast_water_tanks: rawText('has_ballast_water_tanks'),
          is_self_propelled: rawText('is_self_propelled'),
          port_of_registry: rawText('port_of_registry'),
          date_of_registry: rawText('date_of_registry'),
          registry_number: rawText('registry_number'),
          official_number: rawText('official_number'),
          call_sign: rawText('call_sign'),
          signal_letter: rawText('signal_letter'),
          mmsi_number: rawText('mmsi_number'),
          responsible_office_unit_id: rawText('responsible_office_unit_id'),
          parties: rawParties,
        }

        let name = requireText(formData, 'name', { maxLength: 200 })
        let imoNumber = optionalText(formData, 'imo_number', 20)
        if (imoNumber && !/^[0-9]{7}$/.test(imoNumber)) {
          throw new ValidationError({ imo_number: 'IMO number must be exactly 7 digits.' })
        }

        let previousNames = optBoundedText('previous_names', 'Previous names', 500)
        let typeOther = optBoundedText('type_other', 'Other vessel type', 50)
        let portOfRegistry = optBoundedText('port_of_registry', 'Port of registry', 50)
        let registryNumber = optBoundedText('registry_number', 'Registry number', 20)
        let officialNumber = optBoundedText('official_number', 'Official number', 10)
        let callSign = optBoundedText('call_sign', 'Call sign', 10)
        let signalLetter = optBoundedText('signal_letter', 'Signal letter', 10)
        let mmsiNumber = optBoundedText('mmsi_number', 'MMSI number', 10)

        let dateOfRegistry = validateOptionalIsoDate(optionalText(formData, 'date_of_registry', 20), 'date_of_registry')
        let classEntryDate = validateOptionalIsoDate(optionalText(formData, 'class_entry_date', 20), 'class_entry_date')
        let contractDate = validateOptionalIsoDate(optionalText(formData, 'contract_date', 20), 'contract_date')
        let keelLaidDate = validateOptionalIsoDate(optionalText(formData, 'keel_laid_date', 20), 'keel_laid_date')
        let buildDate = validateOptionalIsoDate(optionalText(formData, 'build_date', 20), 'build_date')
        let commissioningDate = validateOptionalIsoDate(
          optionalText(formData, 'commissioning_date', 20),
          'commissioning_date',
        )

        let grossTonnage = optDecimal('gross_tonnage', 'Gross tonnage', { positive: true })
        let netTons = optDecimal('net_tons', 'Net tons')
        let nationalTons = optDecimal('national_tons', 'National tons')
        let deadweight = optInt('deadweight', 'Deadweight', {
          min: 1,
          errorMessage: 'Deadweight must be a positive whole number.',
        })
        let lightShip = optDecimal('light_ship', 'Light ship')
        let ballastCapacity = optDecimal('ballast_capacity', 'Ballast capacity')
        let equipmentNumber = optInt('equipment_number', 'Equipment number', { min: 0 })
        let length = optDecimal('length', 'Length')
        let lengthOa = optDecimal('length_oa', 'Length overall (LOA)')
        let lengthBp = optDecimal('length_bp', 'Length between perpendiculars (LBP)')
        let mouldedBreadth = optDecimal('moulded_breadth', 'Moulded breadth')
        let mouldedDepth = optDecimal('moulded_depth', 'Moulded depth')
        let mouldedDraft = optDecimal('moulded_draft', 'Moulded draft')
        let designDraft = optDecimal('design_draft', 'Design draft')
        let buildYear = optInt('build_year', 'Build year', {
          min: 1900,
          max: 2100,
          errorMessage: 'Build year must be between 1900 and 2100.',
        })

        let responsibleOfficeUnitId = optionalUuid(formData, 'responsible_office_unit_id')
        let parties = validatePartyAffiliations(rawParties)

        let optTriBool = (field: string): boolean | null => {
          let raw = rawText(field)
          if (raw === 'true') return true
          if (raw === 'false') return false
          return null
        }
        let deliveryDate = validateOptionalIsoDate(values.delivery_date || null, 'delivery_date')
        let propulsionPowerKw = optDecimal('propulsion_power_kw', 'Propulsion power (kW)')
        let maxPassengers = optInt('max_passengers', 'Max passengers', { min: 0 })
        let certifiedPersonsCount = optInt('certified_persons_count', 'Certified persons', { min: 0 })
        let isInternationalVoyage = optTriBool('is_international_voyage')
        let isCommercial = optTriBool('is_commercial')
        let isInlandWaterway = optTriBool('is_inland_waterway')
        let hasBallastWaterTanks = optTriBool('has_ballast_water_tanks')
        let isSelfPropelled = optTriBool('is_self_propelled')

        let shipId = await createShip(client, {
          imoNumber,
          name,
          previousNames,
          flagCode: values.flag_code || null,
          typeIacs: values.type_iacs ?? '',
          typeMms: values.type_mms ?? '',
          typeOther,
          status: values.status!,
          administrationType: values.administration_type!,
          previousSociety: values.previous_society ?? '',
          dualClass: values.dual_class ?? '',
          classStatus: values.class_status ?? '',
          classEntryDate,
          grossTonnage,
          netTons,
          nationalTons,
          deadweight,
          lightShip,
          ballastCapacity,
          equipmentNumber,
          length,
          lengthOa,
          lengthBp,
          mouldedBreadth,
          mouldedDepth,
          mouldedDraft,
          designDraft,
          buildYear,
          buildDate,
          contractDate,
          keelLaidDate,
          commissioningDate,
          portOfRegistry,
          dateOfRegistry,
          registryNumber,
          officialNumber,
          callSign,
          signalLetter,
          mmsiNumber,
          parties,
          responsibleOfficeUnitId,
        })

        if (
          deliveryDate !== null ||
          propulsionPowerKw !== null ||
          maxPassengers !== null ||
          certifiedPersonsCount !== null ||
          isInternationalVoyage !== null ||
          isCommercial !== null ||
          isInlandWaterway !== null ||
          hasBallastWaterTanks !== null ||
          isSelfPropelled !== null
        ) {
          await client.rpc('ship_update_particulars', {
            p_ship_id: shipId,
            p_expected_row_version: 1,
            p_reason: 'Initial statutory particulars at vessel registration',
            p_delivery_date: deliveryDate,
            p_propulsion_power_kw: propulsionPowerKw,
            p_max_passengers: maxPassengers,
            p_certified_persons_count: certifiedPersonsCount,
            p_is_international_voyage: isInternationalVoyage,
            p_is_commercial: isCommercial,
            p_is_inland_waterway: isInlandWaterway,
            p_has_ballast_water_tanks: hasBallastWaterTanks,
            p_is_self_propelled: isSelfPropelled,
          })
        }

        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ id: shipId }, { status: 201, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.ships.detail.href({ id: shipId })}?notice=registered`)
      } catch (err) {
        let protocolResponse = mutationProtocolResponse(context, err, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let kind = classifyActionError(err)
        let status = actionStatusFor(err)
        let rawMsg = typeof (err as { message?: unknown })?.message === 'string'
          ? (err as { message: string }).message
          : ''
        let errMsg =
          err instanceof ValidationError
            ? Object.values(err.fields)[0] ?? err.message
            : rawMsg.includes('duplicate_ship_party')
              ? 'Each organization and role pair may only be added once.'
              : rawMsg.includes('imo_number_already_exists') || kind === 'conflict'
                ? 'A vessel with this IMO number is already registered.'
                : safeActionError(err, 'Unable to register vessel.')
        let lookups = await loadShipRegistrationLookups(client)
        return render(
          context,
          <ShipRegisterPage
            csrf={getCsrfToken(context as unknown as Parameters<typeof getCsrfToken>[0])}
            lookups={lookups}
            error={errMsg}
            values={values}
          />,
          { status },
        )
      }
    },

    async detail(context) {
      let auth = requireAuth(context)

      let id = parseUuidOrNull(context.params.id)
      if (!id) throw notFoundResponse(context)

      let client = getPgrst(context)
      let detail = await loadShipDetail(client, id)
      if (!detail) {
        return notFoundResponse(context, 'Vessel not found')
      }

      if (wantsJsonPayload(context.request)) {
        return Response.json(detail, { headers: { 'Cache-Control': 'no-store' } })
      }

      let {
        permissions,
        officeUnits,
        classificationSocieties,
        notationCatalog,
        notationParameters,
        notationReasons,
        vesselTypesIacs,
        vesselTypesMms,
      } = await loadShipDetailViewData(client, detail.ship, auth.activeRole)
      let canRequestSurvey = SURVEY_REQUEST_ROLES.has(auth.activeRole)
      let canManageRetroactiveRequirements = ['int_compliance', 'int_manager', 'int_surveyor', 'int_coordinator', 'int_sysadmin'].includes(auth.activeRole)
      let degradedLabels: string[] = []
      let [retroactiveRequirements, cmsItems, approvedPlans, surveyAttentionItems] = await Promise.all([
        softLoadValue(context, 'ship_retroactive_requirements', () => client
          .select('ship_retroactive_requirements', {
            ship_id: `eq.${id}`,
            order: 'computed_due_date.asc.nullslast,requirement_code.asc',
          }), [], degradedLabels),
        softLoadValue(context, 'ship_breakdown_survey_items', () => client
          .select('ship_breakdown_survey_items', {
            ship_id: `eq.${id}`,
            status: 'eq.active',
            order: 'effective_due_date.asc.nullslast,node_code.asc',
          }), [], degradedLabels),
        softLoadValue(context, 'pa_ship_approved_documents', () => client
          .select('pa_ship_approved_documents', {
            ship_id: `eq.${id}`,
            order: 'issued_at.desc.nullslast,document_no.asc',
          }), [], degradedLabels),
        softLoadValue(context, 'pa_survey_attention', () => client
          .select('pa_survey_attention', {
            ship_id: `eq.${id}`,
            order: 'created_at.desc',
          }), [], degradedLabels),
      ])
      let canManageApplicability = ['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance'].includes(auth.activeRole)
      let canActivateApplicability = ['int_coordinator', 'int_manager', 'int_compliance'].includes(auth.activeRole)
      let canConfigureApplicabilityRules = ['int_manager', 'int_compliance', 'int_sysadmin'].includes(auth.activeRole)
      let canManageAdmission = ['int_surveyor', 'int_coordinator', 'int_manager'].includes(auth.activeRole)
      let canDecideAdmission = ['int_manager', 'int_compliance'].includes(auth.activeRole)
      let [applicabilityAssessments, classAdmissionAssessments] = await Promise.all([
        softLoadValue(context, 'ship_applicability_assessments', () => client
          .select('ship_applicability_assessments', { ship_id: `eq.${id}`, order: 'revision_no.desc' }), [], degradedLabels),
        auth.activeRole === 'ext_user'
          ? Promise.resolve([])
          : softLoadValue(context, 'class_admission_assessments', () => client
              .select('class_admission_assessments', { ship_id: `eq.${id}`, order: 'assessment_revision.desc' }), [], degradedLabels),
      ])
      let latestAppId = applicabilityAssessments[0]?.id
      let latestAdmId = classAdmissionAssessments[0]?.id
      let latestAdmReqId = classAdmissionAssessments[0]?.survey_request_id ?? null
      let [
        applicabilityDecisions,
        classAdmissionRequirements,
        classAdmissionDecisions,
        finalEntryMsJob,
        shipFlagHistoryRows,
        linkedAdmJobs,
        admissionCertificateTypes,
        admissionSurveyCatalog,
      ] = await Promise.all([
        latestAppId
          ? softLoadValue(context, 'ship_applicability_decisions', () => client
              .select('ship_applicability_decisions', { assessment_id: `eq.${latestAppId}`, order: 'target_code.asc' }), [], degradedLabels)
          : Promise.resolve([]),
        latestAdmId
          ? softLoadValue(context, 'class_admission_requirements', () => client
              .select('class_admission_requirements', { assessment_id: `eq.${latestAdmId}`, order: 'blocks_stage.asc,requirement_code.asc' }), [], degradedLabels)
          : Promise.resolve([]),
        latestAdmId
          ? softLoadValue(context, 'class_admission_decisions', () => client
              .select('class_admission_decisions', { assessment_id: `eq.${latestAdmId}`, order: 'approved_at.desc' }), [], degradedLabels)
          : Promise.resolve([]),
        classAdmissionAssessments[0]?.final_entry_job_id
          ? softLoadValue(context, 'jobs', async () => {
              let rows = await client.select('jobs', { id: `eq.${classAdmissionAssessments[0]!.final_entry_job_id}`, limit: '1' })
              let j = rows[0]
              return j ? { id: j.id, job_status: j.job_status, review_status: j.review_status } : null
            }, null, degradedLabels)
          : Promise.resolve(null),
        latestAdmId
          ? softLoadValue(context, 'ship_flag_history', () => client
              .select('ship_flag_history', { assessment_id: `eq.${latestAdmId}`, order: 'effective_date.desc' }), [], degradedLabels)
          : Promise.resolve([]),
        latestAdmReqId
          ? softLoadValue(context, 'jobs', () => client
              .select('jobs', { survey_request_id: `eq.${latestAdmReqId}`, order: 'created_at.desc', limit: '1' }), [], degradedLabels)
          : Promise.resolve([]),
        latestAdmId
          ? softLoadValue(context, 'certificate_types', () => client
              .select('certificate_types', { order: 'code.asc' }), [], degradedLabels)
          : Promise.resolve([]),
        latestAdmId
          ? softLoadValue(context, 'survey_audit_catalog', () => client
              .select('survey_audit_catalog', { is_periodical: 'eq.true', order: 'certificate_type_code.asc,code.asc' }), [], degradedLabels)
          : Promise.resolve([]),
      ])
      let latestAdmRow = classAdmissionAssessments[0] ?? null
      let linkedAdmissionJob = linkedAdmJobs[0]
        ? { id: linkedAdmJobs[0].id, job_no: linkedAdmJobs[0].id.slice(0, 8), job_status: linkedAdmJobs[0].job_status }
        : latestAdmRow?.linked_job_id && latestAdmRow.linked_job_status
          ? {
              id: latestAdmRow.linked_job_id,
              job_no: latestAdmRow.linked_job_id.slice(0, 8),
              job_status: latestAdmRow.linked_job_status,
            }
          : null
      let linkedAdmissionReport =
        latestAdmRow?.linked_report_id && latestAdmRow.linked_report_revision_no != null && latestAdmRow.linked_report_status
          ? {
              id: latestAdmRow.linked_report_id,
              revision_no: latestAdmRow.linked_report_revision_no,
              status: latestAdmRow.linked_report_status,
            }
          : null
      let url = context.url ?? new URL(context.request.url)
      let rawView = url.searchParams.get('view') ?? 'status'
      let activeView: ShipDetailView =
        rawView === 'notations' ||
        rawView === 'applicability' ||
        rawView === 'admission' ||
        rawView === 'retroactive' ||
        rawView === 'requests' ||
        rawView === 'approved_plans'
          ? rawView
          : 'status'
      let notice = url.searchParams.get('notice')
      let errorCode = url.searchParams.get('error')
      let message =
        (notice && Object.hasOwn(SHIP_NOTICE_MESSAGES, notice) ? SHIP_NOTICE_MESSAGES[notice] : undefined) ??
        url.searchParams.get('message') ??
        undefined
      let error =
        (errorCode && Object.hasOwn(SHIP_ERROR_MESSAGES, errorCode) ? SHIP_ERROR_MESSAGES[errorCode] : undefined) ??
        errorCode ??
        undefined

      return render(
        context,
        <ShipDetailPage
          activeView={activeView}
          role={auth.activeRole}
          currentUserId={auth.userId}
          csrf={getCsrfToken(context)}
          canSetResponsibleOffice={permissions.canSetResponsibleOffice}
          canSetClassificationSociety={permissions.canSetClassificationSociety}
          canRequestSurvey={canRequestSurvey}
          canRequestNotation={permissions.canRequestNotation}
          canAssignNotation={permissions.canAssignNotation}
          canSuspendNotation={permissions.canSuspendNotation}
          canReinstateNotation={permissions.canReinstateNotation}
          canWithdrawNotation={permissions.canWithdrawNotation}
          ship={detail.ship}
          additionalTypes={detail.additionalTypes ?? []}
          vesselTypesIacs={vesselTypesIacs}
          vesselTypesMms={vesselTypesMms}
          composedClassString={detail.composedClassString ?? detail.ship.composed_class_string ?? null}
          parties={detail.parties}
          notations={detail.notations}
          notationAdvisories={detail.notationAdvisories ?? []}
          notationEvents={detail.notationEvents ?? []}
          notationCatalog={notationCatalog}
          notationParameters={notationParameters}
          notationReasons={notationReasons}
          certificates={detail.certificates}
          surveyAudits={detail.surveyAudits}
          findings={detail.findings}
          cmsItems={cmsItems}
          retroactiveRequirements={retroactiveRequirements}
          approvedPlans={approvedPlans}
          surveyAttentionItems={surveyAttentionItems}
          canManageRetroactiveRequirements={canManageRetroactiveRequirements}
          applicabilityAssessments={applicabilityAssessments}
          applicabilityDecisions={applicabilityDecisions}
          classAdmissionAssessments={classAdmissionAssessments}
          classAdmissionRequirements={classAdmissionRequirements}
          classAdmissionDecisions={classAdmissionDecisions}
          finalEntryMsJob={finalEntryMsJob}
          admissionCertificateTypes={admissionCertificateTypes}
          admissionSurveyCatalog={admissionSurveyCatalog}
          shipFlagHistory={shipFlagHistoryRows[0] ?? null}
          linkedAdmissionJob={linkedAdmissionJob}
          linkedAdmissionReport={linkedAdmissionReport}
          canManageApplicability={canManageApplicability}
          canActivateApplicability={canActivateApplicability}
          canConfigureApplicabilityRules={canConfigureApplicabilityRules}
          canManageAdmission={canManageAdmission}
          canDecideAdmission={canDecideAdmission}
          breakdownSummary={detail.breakdownSummary ?? null}
          espAdvisories={detail.espAdvisories ?? []}
          surveyRequests={detail.surveyRequests}
          officeUnits={officeUnits}
          classificationSocieties={classificationSocieties}
          message={message}
          error={error}
        />,
      )
    },

    ...commands,
  },
})

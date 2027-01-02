import type { AnyRequestContext, RequestContextLike } from '../context.ts'
import { getPgrst, getRouteParam, requireAuth, requireRole } from '../context.ts'
import { actionProblemResponse, safeActionError } from '../errors.ts'
import { MAX_JSON_BODY_BYTES } from '../../middleware/body-limits.ts'
import { readJsonWithLimit } from './validation.ts'
import { parseUuidOrNull } from '../utils.ts'
import { runtimePlan } from '../../jobs/runtime.ts'
import { getStorage, promoteQuarantinedBlob } from '../../storage/service.ts'
import type { SessionAuth } from '../../auth/context.ts'
import { log, logError } from '../../logger.ts'

export interface ErrorLike {
  name?: string
  status?: number
  code?: string
  message?: string
  threatName?: string
  sha256Hex?: string
  scannerEngine?: string
}

export function asErrorLike(err: unknown): ErrorLike {
  if (err && typeof err === 'object') {
    return err as ErrorLike
  }
  return { message: String(err) }
}

/**
 * Parses request form data supporting both application/json (with bounded reading)
 * and form-encoded bodies.
 */
export async function parseRequestFormData(context: AnyRequestContext): Promise<FormData> {
  let ctx = context as RequestContextLike
  let req = ctx.request
  let contentType = req?.headers?.get('content-type') || ''

  if (contentType.includes('application/json')) {
    let body = await readJsonWithLimit(req!, MAX_JSON_BODY_BYTES)
    let form = new FormData()
    if (body && typeof body === 'object' && !Array.isArray(body)) {
      for (let [key, value] of Object.entries(body)) {
        if (value === null || value === undefined) continue
        if (typeof value === 'object') continue
        form.append(key, String(value))
      }
    }
    return form
  }

  let existing = typeof ctx.get === 'function' ? ctx.get(FormData) : undefined
  if (existing instanceof FormData) {
    return existing
  }
  return await req!.formData()
}

/**
 * Parses upload JSON/form request data, returning a 413 Problem Details response
 * if the JSON body exceeds the limit, or falling back to an empty FormData.
 */
export async function parseUploadFormData(context: AnyRequestContext): Promise<FormData | Response> {
  try {
    return await parseRequestFormData(context)
  } catch (err: unknown) {
    if (asErrorLike(err).status === 413) {
      return actionProblemResponse(context, err, {
        status: 413,
        code: 'PAYLOAD_TOO_LARGE',
        detail: 'Request JSON payload exceeds 1 MiB limit',
      })
    }
    return new FormData()
  }
}

/**
 * Asserts entity authorization and non-rejected status for upload operations.
 * Returns null if allowed, or an error Response if denied.
 */
export async function assertUploadEntityAccess(
  context: AnyRequestContext,
  auth: SessionAuth,
  entityType: string,
  entityId: string,
  actionName: 'prepare' | 'finalize' = 'prepare',
): Promise<Response | null> {
  const SURVEY_UPLOAD_ROLES = new Set([
    'ext_user',
    'int_surveyor',
    'int_coordinator',
    'int_manager',
    'int_sysadmin',
  ])
  if (entityType === 'survey_request') {
    if (!SURVEY_UPLOAD_ROLES.has(auth.activeRole)) {
      return actionProblemResponse(context, new Error('insufficient_privilege'), {
        status: 403,
        detail: `Insufficient privileges to ${actionName} upload`,
        extra: { error: 'insufficient_privilege' },
      })
    }
    let client = getPgrst(context)
    let reqs: any[] = []
    try {
      reqs = await client.select('survey_requests', { id: `eq.${entityId}` })
    } catch {
      return actionProblemResponse(context, new Error('unauthorized'), {
        status: 403,
        detail: 'Unauthorized',
        extra: { error: 'unauthorized' },
      })
    }
    if (!reqs || reqs.length === 0) {
      return actionProblemResponse(context, new Error('survey_request_not_found'), {
        status: 404,
        detail: 'Survey request not found',
        extra: { error: 'survey_request_not_found' },
      })
    }
    let req = reqs[0]
    if (req.status === 'rejected') {
      return actionProblemResponse(context, new Error('invalid_state'), {
        status: 400,
        detail: 'cannot attach document to rejected request',
        extra: { error: 'invalid_state: cannot attach document to rejected request' },
      })
    }
    return null
  }

  if (entityType === 'survey_job') {
    const JOB_UPLOAD_ROLES = new Set([
      'int_surveyor',
      'int_coordinator',
      'int_manager',
      'int_sysadmin',
    ])
    if (!JOB_UPLOAD_ROLES.has(auth.activeRole)) {
      return actionProblemResponse(context, new Error('insufficient_privilege'), {
        status: 403,
        detail: `Insufficient privileges to ${actionName} upload for survey job`,
        extra: { error: 'insufficient_privilege' },
      })
    }
    let client = getPgrst(context)
    let jobs: any[] = []
    try {
      jobs = await client.select('survey_jobs', { id: `eq.${entityId}` })
    } catch {
      return actionProblemResponse(context, new Error('unauthorized'), {
        status: 403,
        detail: 'Unauthorized',
        extra: { error: 'unauthorized' },
      })
    }
    if (!jobs || jobs.length === 0) {
      return actionProblemResponse(context, new Error('survey_job_not_found'), {
        status: 404,
        detail: 'Survey job not found',
        extra: { error: 'survey_job_not_found' },
      })
    }
    let job = jobs[0]
    if (job.job_status === 'completed' || job.job_status === 'cancelled' || job.job_status === 'rejected') {
      return actionProblemResponse(context, new Error('invalid_state'), {
        status: 400,
        detail: `cannot attach document to ${job.job_status} survey job`,
        extra: { error: `invalid_state: cannot attach document to ${job.job_status} survey job` },
      })
    }
    return null
  }

  if (entityType === 'pa_document' || entityType === 'pa_letter') {
    if (!SURVEY_UPLOAD_ROLES.has(auth.activeRole)) {
      return actionProblemResponse(context, new Error('insufficient_privilege'), {
        status: 403,
        detail: `Insufficient privileges to ${actionName} upload`,
        extra: { error: 'insufficient_privilege' },
      })
    }
    if (entityType === 'pa_letter' && auth.activeRole === 'ext_user') {
      return actionProblemResponse(context, new Error('insufficient_privilege'), {
        status: 403,
        detail: `External users cannot upload plan approval letters`,
        extra: { error: 'insufficient_privilege' },
      })
    }
    let client = getPgrst(context)
    try {
      let rows = entityType === 'pa_document'
        ? await client.select('pa_documents', { id: `eq.${entityId}` })
        : await client.select('pa_letters', { id: `eq.${entityId}` })
      if (!rows || rows.length === 0) {
        return actionProblemResponse(context, new Error('not_found'), {
          status: 404,
          detail: `${entityType} not found`,
          extra: { error: `${entityType}_not_found` },
        })
      }
    } catch {
      return actionProblemResponse(context, new Error('unauthorized'), {
        status: 403,
        detail: 'Unauthorized',
        extra: { error: 'unauthorized' },
      })
    }
    return null
  }

  return actionProblemResponse(context, new Error('unsupported_entity_type'), {
    status: 400,
    detail: `unsupported_entity_type: ${entityType}`,
    extra: { error: `unsupported_entity_type: ${entityType}` },
  })
}

/**
 * Unified execution core for document version scan and promote actions.
 */
export async function executeVersionScanOrPromote(
  context: AnyRequestContext,
  mode: 'scan' | 'promote',
): Promise<Response> {
  requireAuth(context)

  // Enforce role authorization: external users and interns cannot trigger scans or promotions
  requireRole(context, ['int_surveyor', 'int_coordinator', 'int_manager', 'int_sysadmin'])

  let versionId = parseUuidOrNull(getRouteParam(context, 'versionId'))
  if (!versionId) {
    return actionProblemResponse(context, new Error('invalid_version_id'), {
      status: 400,
      detail: 'Invalid version ID',
      extra: { error: 'invalid_version_id' },
    })
  }

  let client = getPgrst(context)
  let versions: any[] = []
  try {
    versions = await client.select('document_versions', { id: `eq.${versionId}` })
  } catch {
    return actionProblemResponse(context, new Error('forbidden'), {
      status: 403,
      detail: 'Forbidden',
      extra: { error: 'forbidden' },
    })
  }
  if (!versions || versions.length === 0) {
    return actionProblemResponse(context, new Error('version_not_found'), {
      status: 404,
      detail: 'Version not found',
      extra: { error: 'version_not_found' },
    })
  }
  let version = versions[0]

  if (!version.storage_path.startsWith('quarantine/')) {
    if (mode === 'promote') {
      if (version.scan_status !== 'clean') {
        return actionProblemResponse(context, new Error('unscanned_document_cannot_be_promoted'), {
          status: 403,
          detail: 'Unscanned document cannot be promoted',
          extra: { error: 'unscanned_document_cannot_be_promoted', scanStatus: version.scan_status },
        })
      }
      return actionProblemResponse(context, new Error('already_promoted'), {
        status: 400,
        detail: 'Document version is already promoted',
        extra: { error: 'already_promoted', storagePath: version.storage_path },
      })
    }

    if (mode === 'scan') {
      if (version.scan_status === 'clean') {
        return Response.json({
          success: true,
          versionId,
          promotedPath: version.storage_path,
          scanStatus: 'clean',
          sha256: version.sha256,
          mimeType: version.mime_type,
          byteSize: version.byte_size,
        })
      }
      if (version.scan_status === 'infected') {
        return actionProblemResponse(context, new Error('malware_detected'), {
          status: 422,
          detail: `Malware detected in quarantined file: ${version.threat_name}`,
          extra: { error: 'malware_detected', threatName: version.threat_name },
        })
      }
      return actionProblemResponse(context, new Error('already_promoted'), {
        status: 400,
        detail: 'File is already promoted',
        extra: { error: 'already_promoted', scanStatus: version.scan_status, storagePath: version.storage_path },
      })
    }
  }

  if (mode === 'promote' && version.scan_status === 'infected') {
    return actionProblemResponse(context, new Error('malware_detected'), {
      status: 422,
      detail: `Malware detected in quarantined file: ${version.threat_name}`,
      extra: {
        error: 'malware_detected',
        threatName: version.threat_name,
        message: `Malware detected in quarantined file: ${version.threat_name}`,
      },
    })
  }

  let docs = await client.select('documents', { id: `eq.${version.document_id}` })
  if (!docs || docs.length === 0) {
    return actionProblemResponse(context, new Error('document_not_found'), {
      status: 404,
      detail: 'Document not found',
      extra: { error: 'document_not_found' },
    })
  }
  let doc = docs[0]

  if (!runtimePlan().jobs) {
    try {
      if (mode === 'promote') {
        if (version.scan_status !== 'clean') {
          return actionProblemResponse(context, new Error('unscanned_document_cannot_be_promoted'), {
            status: 403,
            detail: 'Unscanned document cannot be promoted before worker malware scan completes',
            extra: { error: 'unscanned_document_cannot_be_promoted', scanStatus: version.scan_status },
          })
        }
        let promoted = await promoteQuarantinedBlob(
          version.storage_path,
          doc.entity_type,
          doc.entity_id,
          version.file_name,
          version.sha256,
        )
        await client.rpc('document_version_promote', {
          p_version_id: versionId,
          p_storage_path: promoted.promotedPath,
        })
        try {
          await getStorage().remove(version.storage_path)
        } catch (removeErr) {
          log('warn', 'promoted_quarantine_blob_removal_failed', {
            quarantinePath: version.storage_path,
            errorMessage: removeErr instanceof Error ? removeErr.message : String(removeErr),
          })
        }
        return Response.json({
          success: true,
          versionId,
          promotedPath: promoted.promotedPath,
          scanStatus: 'clean',
          sha256: version.sha256,
          mimeType: version.mime_type,
          byteSize: version.byte_size,
        })
      }

      await client.rpc('upload_enqueue_scan', { p_version_id: versionId })
      return Response.json(
        {
          success: true,
          versionId,
          queued: true,
          scanStatus: version.scan_status,
        },
        { status: 202 },
      )
    } catch (err: unknown) {
      let fallback = mode === 'promote' ? 'Document promotion failed' : 'Failed to enqueue malware scan'
      let safeMsg = safeActionError(err, fallback)
      return actionProblemResponse(context, err, {
        status: mode === 'promote' ? 500 : 503,
        detail: safeMsg,
        extra: {
          error: mode === 'promote' ? 'promotion_failed' : 'scan_enqueue_failed',
          message: safeMsg,
        },
      })
    }
  }

  try {
    const { scanQuarantinedDocumentVersion } = await import('../../jobs/malware-scanner.ts')
    let outcome = await scanQuarantinedDocumentVersion({
      version_id: version.id,
      document_id: version.document_id,
      entity_type: doc.entity_type,
      entity_id: doc.entity_id,
      file_name: version.file_name,
      mime_type: version.mime_type,
      byte_size: version.byte_size,
      sha256: version.sha256,
      storage_path: version.storage_path,
      created_at: version.created_at,
    })

    if (outcome.status === 'clean') {
      return Response.json({
        success: true,
        versionId,
        promotedPath: outcome.promotedPath,
        scanStatus: 'clean',
        sha256: version.sha256,
        mimeType: version.mime_type,
        byteSize: version.byte_size,
      })
    }

    if (outcome.status === 'infected') {
      return actionProblemResponse(context, new Error('malware_detected'), {
        status: 422,
        detail: `Malware detected in quarantined file: ${outcome.threatName}`,
        extra: {
          error: 'malware_detected',
          threatName: outcome.threatName,
          message: `Malware detected in quarantined file: ${outcome.threatName}`,
        },
      })
    }

    if (outcome.error) {
      logError('malware_scan_failed', new Error(outcome.error ?? 'scanner_error'), { versionId })
    }
    let genericMessage = 'Malware scanning service unavailable; file remains quarantined'
    return actionProblemResponse(context, new Error('scanner_unavailable'), {
      status: 503,
      detail: genericMessage,
      extra: {
        error: 'scanner_unavailable',
        message: genericMessage,
      },
    })
  } catch (err: any) {
    if (mode === 'scan' && (err?.code === '22023' || (err instanceof Error && err.message === 'scan_already_recorded'))) {
      let settled = await client.select('document_versions', { id: `eq.${versionId}` })
      let row = settled?.[0]
      if (row?.scan_status === 'clean') {
        return Response.json({
          success: true,
          versionId,
          promotedPath: row.storage_path,
          scanStatus: 'clean',
          sha256: row.sha256,
          mimeType: row.mime_type,
          byteSize: row.byte_size,
        })
      }
      return actionProblemResponse(context, new Error('malware_detected'), {
        status: 422,
        detail: `Malware detected in quarantined file: ${row?.threat_name ?? 'unknown'}`,
        extra: {
          error: 'malware_detected',
          threatName: row?.threat_name,
          message: `Malware detected in quarantined file: ${row?.threat_name ?? 'unknown'}`,
        },
      })
    }

    let safeMsg = safeActionError(err, mode === 'promote' ? 'Promotion and scanning failed' : 'Malware scanning failed')
    return actionProblemResponse(context, err, {
      status: 503,
      detail: safeMsg,
      extra: {
        error: 'scanner_unavailable',
        message: safeMsg,
      },
    })
  }
}

import type { AnyRequestContext } from '../context.ts'
import { getPgrst, requireAuth } from '../context.ts'
import { runtimePlan } from '../../jobs/runtime.ts'
import {
  finalizeUpload,
  getMaxUploadBytesForDocType,
  inspectQuarantineFile,
  MalwareDetectedError,
  UploadEmptyError,
  UploadTooLargeError,
} from '../../storage/service.ts'
import { gatewayUploadMarkUploaded } from '../../auth/service.ts'
import { actionProblemResponse, safeActionError } from '../errors.ts'
import { parseFinalizeParams } from './validation.ts'
import { asErrorLike, assertUploadEntityAccess, parseRequestFormData } from './shared.ts'

export async function handleFinalize(context: AnyRequestContext): Promise<Response> {
  let auth = requireAuth(context)

  let form: FormData
  try {
    form = await parseRequestFormData(context)
  } catch (err: unknown) {
    let errLike = asErrorLike(err)
    if (errLike.status === 413) {
      return actionProblemResponse(context, err, {
        status: 413,
        code: 'PAYLOAD_TOO_LARGE',
        detail: 'Request JSON payload exceeds 1 MiB limit',
      })
    }
    form = new FormData()
  }

  let params
  try {
    params = parseFinalizeParams(form)
  } catch (err: unknown) {
    let msg = safeActionError(err, 'invalid_finalize_parameters')
    return actionProblemResponse(context, err, {
      status: 400,
      detail: msg,
      extra: { error: msg },
    })
  }

  const {
    parsedUploadId,
    quarantinePath,
    entityType,
    entityId,
    docType,
    title,
    safeName,
    expectedQuarantinePath,
  } = params

  if (quarantinePath !== expectedQuarantinePath) {
    return actionProblemResponse(context, new Error('invalid_quarantine_path'), {
      status: 400,
      detail: 'Invalid quarantine path',
      extra: { error: 'invalid_quarantine_path' },
    })
  }

  let accessError = await assertUploadEntityAccess(context, auth, entityType, entityId, 'finalize')
  if (accessError) return accessError

  let client = getPgrst(context)
  let existingRows = await client.rpc('upload_get_for_finalize', {
    p_upload_id: parsedUploadId,
  })
  let existing = existingRows?.[0]
  if (
    !existing ||
    existing.entity_type !== entityType ||
    existing.entity_id !== entityId ||
    existing.doc_type !== docType ||
    existing.quarantine_path !== expectedQuarantinePath ||
    (existing.created_by !== auth.userId && auth.activeRole !== 'int_sysadmin')
  ) {
    return actionProblemResponse(context, new Error('upload_binding_mismatch'), {
      status: 403,
      detail: 'Upload does not belong to this user, entity, or document category',
      extra: { error: 'upload_binding_mismatch' },
    })
  }
  if (existing.upload_state === 'finalizing') {
    return actionProblemResponse(context, new Error('upload_finalize_in_progress'), {
      status: 409,
      title: 'Conflict',
      code: 'CONFLICT',
      type: 'https://mms.local/problems/conflict',
      detail: 'Upload finalization is already in progress',
      extra: { error: 'upload_finalize_in_progress' },
    })
  }

  // Direct-to-storage uploads (e.g. Azure SAS) bypass /uploads/quarantine/:id,
  // so verify the quarantine blob directly and transition prepared -> uploaded first.
  if (existing.upload_state === 'prepared') {
    let inspected
    try {
      inspected = await inspectQuarantineFile(
        expectedQuarantinePath,
        getMaxUploadBytesForDocType(docType),
      )
    } catch (inspectErr: unknown) {
      if (inspectErr instanceof UploadTooLargeError) {
        return actionProblemResponse(context, inspectErr, {
          status: 413,
          code: 'PAYLOAD_TOO_LARGE',
          detail: inspectErr.message,
          extra: { error: 'payload_too_large' },
        })
      }
      if (inspectErr instanceof UploadEmptyError) {
        return actionProblemResponse(context, inspectErr, {
          status: 400,
          detail: 'quarantine_file_empty',
          extra: { error: 'quarantine_file_empty' },
        })
      }
      let msg = safeActionError(inspectErr, 'quarantine_verification_failed')
      return actionProblemResponse(context, inspectErr, {
        status: 400,
        detail: msg,
        extra: { error: msg },
      })
    }
    try {
      // The digest describes bytes the server just read from quarantine. It is recorded
      // through the auth gateway on purpose: PostgREST has no grant for this transition,
      // so a client cannot name its own hash for an upload it created.
      await gatewayUploadMarkUploaded({
        uploadId: parsedUploadId,
        sha256Hex: inspected.sha256Hex,
        byteSize: inspected.byteSize,
        mimeType: inspected.mimeType,
      })
    } catch {
      let current = (await client.rpc('upload_get_for_finalize', { p_upload_id: parsedUploadId }))?.[0]
      if (current?.upload_state === 'finalizing') {
        return actionProblemResponse(context, new Error('upload_finalize_in_progress'), {
          status: 409,
          title: 'Conflict',
          code: 'CONFLICT',
          type: 'https://mms.local/problems/conflict',
          detail: 'Upload finalization is already in progress',
          extra: { error: 'upload_finalize_in_progress' },
        })
      }
      return actionProblemResponse(context, new Error('upload_binding_mismatch'), {
        status: 403,
        detail: 'Upload does not belong to this user, entity, or document category',
        extra: { error: 'upload_binding_mismatch' },
      })
    }
  } else if (existing.upload_state !== 'uploaded') {
    return actionProblemResponse(context, new Error('upload_binding_mismatch'), {
      status: 403,
      detail: 'Upload does not belong to this user, entity, or document category',
      extra: { error: 'upload_binding_mismatch' },
    })
  }

  let claimedRows = await client.rpc('upload_claim_for_finalize', {
    p_upload_id: parsedUploadId,
    p_entity_type: entityType,
    p_entity_id: entityId,
    p_doc_type: docType,
    p_quarantine_path: expectedQuarantinePath,
  })
  let uploadRow = claimedRows?.[0]
  if (!uploadRow) {
    let refreshed = (await client.rpc('upload_get_for_finalize', {
      p_upload_id: parsedUploadId,
    }))?.[0]
    if (refreshed && refreshed.upload_state === 'finalizing') {
      return actionProblemResponse(context, new Error('upload_finalize_in_progress'), {
        status: 409,
        title: 'Conflict',
        code: 'CONFLICT',
        type: 'https://mms.local/problems/conflict',
        detail: 'Upload finalization is already in progress',
        extra: { error: 'upload_finalize_in_progress' },
      })
    }
    return actionProblemResponse(context, new Error('upload_binding_mismatch'), {
      status: 403,
      detail: 'Upload does not belong to this user, entity, or document category',
      extra: { error: 'upload_binding_mismatch' },
    })
  }

  let finalizeResult
  try {
    finalizeResult = await finalizeUpload({
      uploadId: parsedUploadId,
      quarantinePath: expectedQuarantinePath,
      entityType,
      entityId,
      docType,
      title,
      fileName: safeName,
    })
  } catch (err: unknown) {
    let errLike = asErrorLike(err)
    if (err instanceof MalwareDetectedError || errLike.name === 'MalwareDetectedError') {
      let threatName = err instanceof MalwareDetectedError ? err.threatName : (errLike as any).threatName
      let sha256Hex = err instanceof MalwareDetectedError ? err.sha256Hex : (errLike as any).sha256Hex
      let scannerEngine = err instanceof MalwareDetectedError ? err.scannerEngine : (errLike as any).scannerEngine
      if (runtimePlan().jobs) {
        try {
          const { dbUploadMarkVerdict, recordMalwareScanRun } = await import(
            '../../storage/upload-repository.ts'
          )
          await recordMalwareScanRun({
            fileName: safeName,
            sha256Hex: sha256Hex ?? '',
            byteSize: 0,
            scannerEngine: scannerEngine || 'mock',
            status: 'infected',
            threatName,
            quarantinePath: expectedQuarantinePath,
            scannedBy: auth.userId,
            detail: { uploadId: parsedUploadId, entityType, entityId },
          })
          await dbUploadMarkVerdict({
            uploadId: parsedUploadId,
            state: 'infected',
            engine: scannerEngine || 'mock',
            threatName,
          })
        } catch (logErr) {
          console.error('Failed to log infected scan in audit ledger:', logErr)
        }
      }

      return actionProblemResponse(context, err, {
        status: 422,
        detail: 'Malware detected in upload',
        extra: {
          error: 'malware_detected',
          threatName: typeof threatName === 'string' ? threatName : undefined,
        },
      })
    }
    await client.rpc('upload_release_finalize_claim', { p_upload_id: parsedUploadId }).catch(() => {})
    let msg = safeActionError(err, 'quarantine_verification_failed')
    return actionProblemResponse(context, err, {
      status: 400,
      detail: msg,
      extra: { error: msg },
    })
  }

  try {
    let versionId = await client.rpc('document_create_version', {
      p_entity_type: entityType,
      p_entity_id: entityId,
      p_doc_type: docType,
      p_title: title,
      p_file_name: safeName,
      p_mime_type: finalizeResult.mimeType,
      p_byte_size: finalizeResult.byteSize,
      p_sha256: `\\x${finalizeResult.sha256Hex}`,
      p_storage_path: finalizeResult.storagePath,
    })
    let vers = await client.select('document_versions', { id: `eq.${versionId}` })
    let documentId = vers?.[0]?.document_id

    let scanSettled = false
    if (
      finalizeResult.status === 'promoted' &&
      finalizeResult.scanStatus === 'clean' &&
      runtimePlan().jobs
    ) {
      try {
        const { dbUploadMarkVerdict, recordScan } = await import(
          '../../storage/upload-repository.ts'
        )
        await recordScan(
          versionId as string,
          'clean',
          finalizeResult.scannerEngine ?? 'mock',
          null,
          finalizeResult.storagePath,
          {
            promotedPath: finalizeResult.storagePath,
            byteSize: finalizeResult.byteSize,
            sha256: finalizeResult.sha256Hex,
            uploadId: parsedUploadId,
            engine_version: finalizeResult.engineVersion,
            signature_version: finalizeResult.signatureVersion,
            scan_timestamp: finalizeResult.scannedAt
              ? finalizeResult.scannedAt.toISOString()
              : new Date().toISOString(),
            outcome: 'clean',
            file_sha256: finalizeResult.sha256Hex,
          },
        )
        await dbUploadMarkVerdict({
          uploadId: parsedUploadId,
          state: 'clean',
          engine: finalizeResult.scannerEngine ?? 'mock',
          documentVersionId: versionId as string,
        })
        scanSettled = true
      } catch (recordErr) {
        console.error('Failed to record clean scan verdict:', recordErr)
      }
    } else {
      try {
        await client.rpc('upload_mark_pending_scan', { p_upload_id: parsedUploadId })
        await client.rpc('upload_enqueue_scan', { p_version_id: versionId as string })
      } catch (pendingErr) {
        console.error('Failed to mark upload pending_scan:', pendingErr)
      }
    }

    return Response.json({
      success: true,
      versionId,
      documentId,
      sha256: finalizeResult.sha256Hex,
      byteSize: finalizeResult.byteSize,
      mimeType: finalizeResult.mimeType,
      storagePath: finalizeResult.storagePath,
      status: finalizeResult.status,
      isQuarantined: finalizeResult.isQuarantined,
      scanStatus: scanSettled ? 'clean' : 'pending',
    })
  } catch (err: unknown) {
    await client.rpc('upload_release_finalize_claim', { p_upload_id: parsedUploadId }).catch(() => {})
    let msg = safeActionError(err, 'document_create_version_failed')
    return actionProblemResponse(context, err, {
      status: 400,
      detail: msg,
      extra: { error: msg },
    })
  }
}

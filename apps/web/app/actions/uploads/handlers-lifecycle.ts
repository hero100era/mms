import type { AnyRequestContext } from '../context.ts'
import { getPgrst, requireAuth } from '../context.ts'
import { getAppBaseUrl } from '../../auth/entra.ts'
import { gatewayUploadMarkUploaded } from '../../auth/service.ts'
import {
  MAX_UPLOAD_BYTES,
  prepareQuarantineUpload,
  putQuarantineStream,
  UploadEmptyError,
  UploadTooLargeError,
  verifyUploadToken,
} from '../../storage/service.ts'
import { sanitizeFileName } from '../../storage/sniff.ts'
import { actionProblemResponse, isJsonOrProblemRequest } from '../errors.ts'
import { MAX_JSON_BODY_BYTES } from '../../middleware/body-limits.ts'
import {
  parsePrepareParams,
  parseQuarantineParams,
} from './validation.ts'
import { asErrorLike, assertUploadEntityAccess, parseUploadFormData } from './shared.ts'

function quarantineErrorResponse(
  context: AnyRequestContext,
  err: unknown,
  options: { status: number; code?: 'PAYLOAD_TOO_LARGE' | 'BAD_REQUEST'; detail: string; extra: Record<string, unknown> },
): Response {
  if (isJsonOrProblemRequest(context.request)) {
    return actionProblemResponse(context, err, {
      status: options.status,
      ...(options.code ? { code: options.code } : {}),
      detail: options.detail,
      extra: options.extra,
    })
  }
  return new Response(options.detail, { status: options.status })
}

export async function handlePrepare(context: AnyRequestContext): Promise<Response> {
  let auth = requireAuth(context)

  let formOrErr = await parseUploadFormData(context)
  if (formOrErr instanceof Response) return formOrErr
  let form = formOrErr

  let params
  try {
    params = parsePrepareParams(form)
  } catch {
    return actionProblemResponse(context, new Error('missing_parameters'), {
      status: 400,
      title: 'Bad Request',
      code: 'BAD_REQUEST',
      type: 'https://mms.local/problems/bad-request',
      detail: 'Missing required upload parameters',
      extra: { error: 'missing_parameters' },
    })
  }

  const { entityType, entityId, docType, fileName, expiresInMinutes } = params

  let accessError = await assertUploadEntityAccess(context, auth, entityType, entityId, 'prepare')
  if (accessError) return accessError

  let result = await prepareQuarantineUpload({
    entityType,
    entityId,
    docType,
    fileName,
    expiresInMinutes,
    baseUrl: getAppBaseUrl(),
  })

  let client = getPgrst(context)
  try {
    await client.rpc('upload_prepare', {
      p_upload_id: result.uploadId,
      p_entity_type: entityType,
      p_entity_id: entityId,
      p_doc_type: docType,
      p_file_name: fileName,
      p_quarantine_path: result.quarantinePath,
      p_expires_at: result.expiresAt,
    })
  } catch (uploadErr) {
    return actionProblemResponse(context, uploadErr, {
      status: 500,
      detail: 'Failed to record core.upload prepare state',
      extra: { error: 'upload_prepare_failed' },
    })
  }

  return Response.json(result)
}

export async function handleQuarantine(context: AnyRequestContext): Promise<Response> {
  let req = context.request
  if (!req || !context.url) {
    return new Response('Bad Request', { status: 400 })
  }
  const {
    uploadId,
    fileName,
    entityType,
    entityId,
    docType,
    exp,
    token,
    maxBytes,
  } = parseQuarantineParams(context.url, context.params as Record<string, string | undefined>)

  // Token verification — clamp caller-supplied maxBytes and always bind the
  // enforced byte ceiling to the exact value authenticated by the HMAC token.
  let effectiveMaxBytes = Math.min(maxBytes, MAX_UPLOAD_BYTES)
  let validToken = verifyUploadToken(
    { uploadId, fileName, entityType, entityId, docType, expiresAtMs: exp, maxBytes: effectiveMaxBytes },
    token,
  )
  if (!validToken && effectiveMaxBytes !== MAX_UPLOAD_BYTES) {
    validToken = verifyUploadToken(
      { uploadId, fileName, entityType, entityId, docType, expiresAtMs: exp, maxBytes: MAX_UPLOAD_BYTES },
      token,
    )
    if (validToken) {
      effectiveMaxBytes = MAX_UPLOAD_BYTES
    }
  }
  if (!uploadId || !validToken) {
    return quarantineErrorResponse(context, new Error('invalid_or_expired_upload_token'), {
      status: 403,
      detail: 'Forbidden: invalid or expired upload token',
      extra: { error: 'forbidden' },
    })
  }

  // ADR-0023 §5: reject an oversized body before reading it if declared length is known.
  let declaredLength = Number(req.headers.get('content-length') ?? 0)
  if (Number.isFinite(declaredLength) && declaredLength > effectiveMaxBytes) {
    let detail = `Payload Too Large: upload exceeds ${effectiveMaxBytes} bytes`
    return quarantineErrorResponse(context, new UploadTooLargeError(detail), {
      status: 413,
      code: 'PAYLOAD_TOO_LARGE',
      detail,
      extra: { error: 'payload_too_large', maxBytes: effectiveMaxBytes },
    })
  }

  if (!req.body) {
    let detail = 'Bad Request: empty upload body'
    return quarantineErrorResponse(context, new UploadEmptyError(detail), {
      status: 400,
      code: 'BAD_REQUEST',
      detail,
      extra: { error: 'bad_request' },
    })
  }

  let safeName = sanitizeFileName(fileName)
  let quarantinePath = `quarantine/${uploadId}/${safeName}`
  let contentType = req.headers.get('content-type') || 'application/octet-stream'

  let streamResult
  try {
    streamResult = await putQuarantineStream(
      quarantinePath,
      req.body,
      safeName,
      contentType,
      effectiveMaxBytes,
    )
  } catch (err: unknown) {
    let errLike = asErrorLike(err)
    if (err instanceof UploadTooLargeError || errLike.code === 'UPLOAD_TOO_LARGE' || errLike.status === 413) {
      return quarantineErrorResponse(context, err, {
        status: 413,
        code: 'PAYLOAD_TOO_LARGE',
        detail: `Payload Too Large: upload exceeds ${effectiveMaxBytes} bytes`,
        extra: { error: 'payload_too_large', maxBytes: effectiveMaxBytes },
      })
    }
    if (err instanceof UploadEmptyError || errLike.code === 'UPLOAD_EMPTY' || errLike.status === 400) {
      return quarantineErrorResponse(context, err, {
        status: 400,
        code: 'BAD_REQUEST',
        detail: 'Bad Request: empty upload body',
        extra: { error: 'bad_request' },
      })
    }
    throw err
  }

  try {
    await gatewayUploadMarkUploaded({
      uploadId,
      sha256Hex: streamResult.sha256Hex,
      byteSize: streamResult.byteSize,
      mimeType: streamResult.mimeType,
    })
  } catch (markErr) {
    // prepared -> uploaded happens once. A second PUT for the same upload id therefore
    // means the URL was already used (or has expired), which is a conflict, not a fault.
    if (asErrorLike(markErr).code === '42501') {
      return actionProblemResponse(context, markErr, {
        status: 409,
        title: 'Conflict',
        code: 'CONFLICT',
        type: 'https://mms.local/problems/conflict',
        detail: 'Upload URL has already been used or is no longer in prepared state',
        extra: { error: 'upload_already_submitted' },
      })
    }
    return actionProblemResponse(context, markErr, {
      status: 500,
      detail: 'Failed to record core.upload uploaded state',
      extra: { error: 'upload_record_failed' },
    })
  }

  return new Response(null, { status: 201 })
}


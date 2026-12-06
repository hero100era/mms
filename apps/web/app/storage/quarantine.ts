import * as crypto from 'node:crypto'
import { defaultAlerter } from '../audit_trail/alerter.ts'
import { getMalwareScanner, type MalwareScanResult } from './scanner.ts'
import { sanitizeFileName, sha256, sha256Hex, sniffMimeType } from './sniff.ts'
import {
  getAzureStorageHelper,
  getMaxUploadBytesForDocType,
  getStorage,
  isDevEnvironment,
  MAX_UPLOAD_BYTES,
  UploadEmptyError,
  UploadTooLargeError,
} from './config.ts'
import { log, logError } from '../logger.ts'

async function setQuarantineWriteOnce(
  storage: ReturnType<typeof getStorage>,
  quarantinePath: string,
  file: File,
): Promise<void> {
  if (getAzureStorageHelper() !== storage && typeof storage.has === 'function') {
    if (await storage.has(quarantinePath)) {
      let err = new Error(`quarantine_already_exists: ${quarantinePath}`) as Error & {
        status?: number
        code?: string
      }
      err.status = 409
      err.code = 'CONFLICT'
      throw err
    }
  }
  await (storage.set as (key: string, value: File, options?: { ifNoneMatch?: boolean }) => Promise<void>)(
    quarantinePath,
    file,
    { ifNoneMatch: true },
  )
}

export interface QuarantineStreamResult {
  byteSize: number
  sha256: Buffer
  sha256Hex: string
  mimeType: string
}

/**
 * Saves a file buffer directly to quarantine storage.
 */
export async function putQuarantineFile(
  quarantinePath: string,
  buffer: Buffer | Uint8Array,
  fileName: string,
  contentType = 'application/octet-stream',
): Promise<void> {
  let storage = getStorage()
  let safeName = sanitizeFileName(fileName)
  let file = new File([new Uint8Array(buffer)], safeName, { type: contentType })
  await setQuarantineWriteOnce(storage, quarantinePath, file)
}

/**
 * Streams a quarantine upload directly to storage while computing SHA-256 and enforcing byte limits.
 * Avoids buffering arbitrary payloads in memory by rejecting as soon as maxBytes is exceeded.
 */
export async function putQuarantineStream(
  quarantinePath: string,
  stream: ReadableStream<Uint8Array>,
  fileName: string,
  contentType: string,
  maxBytes = MAX_UPLOAD_BYTES,
): Promise<QuarantineStreamResult> {
  let totalBytes = 0
  let hash = crypto.createHash('sha256')

  // Hash and enforce the byte limit in the same pass the bytes travel to storage.
  // The old implementation accumulated every chunk into an array and then copied that
  // array into a File, holding two full copies of a max-size upload in the web tier.
  let guard = new TransformStream<Uint8Array, Uint8Array>({
    transform(chunk, controller) {
      totalBytes += chunk.byteLength
      if (totalBytes > maxBytes) {
        throw new UploadTooLargeError(`upload_too_large: ${totalBytes} bytes exceeds limit of ${maxBytes} bytes`)
      }
      hash.update(chunk)
      controller.enqueue(chunk)
    },
  })

  let blob = await new Response(stream.pipeThrough(guard)).blob()
  if (totalBytes === 0) {
    throw new UploadEmptyError('upload_empty')
  }

  let sha256Buf = hash.digest()
  let sha256HexStr = sha256Buf.toString('hex')
  let safeName = sanitizeFileName(fileName)
  let head = Buffer.from(await blob.slice(0, 8192).arrayBuffer())
  let { mimeType } = sniffMimeType(head, safeName)
  let file = new File([blob], safeName, { type: mimeType })

  let storage = getStorage()
  await setQuarantineWriteOnce(storage, quarantinePath, file)

  return {
    byteSize: totalBytes,
    sha256: sha256Buf,
    sha256Hex: sha256HexStr,
    mimeType,
  }
}

export interface InspectResult {
  buffer: Buffer
  sha256: Buffer
  sha256Hex: string
  byteSize: number
  mimeType: string
  fileName: string
}

/**
 * Inspects a quarantine file: reads bytes, computes SHA-256 digest, sniffs MIME type, and measures byte size.
 *
 * ADR-0023 §5: this is the authority for the stored digest (the prepare step only
 * predicts one), so it also enforces the upload limit on the bytes it actually
 * read. A blob written by another path (a direct SAS upload, a restored backup)
 * never gets past here just because the prepare step approved a size.
 */
export async function inspectQuarantineFile(
  quarantinePath: string,
  maxBytes = MAX_UPLOAD_BYTES,
): Promise<InspectResult> {
  let storage = getStorage()
  let file = await (storage.get as (key: string, maxBytes?: number) => Promise<File | null>)(
    quarantinePath,
    maxBytes,
  )
  if (!file) {
    throw new Error(`quarantine_file_not_found: ${quarantinePath}`)
  }

  // Pre-buffer checks using File metadata to avoid loading oversized or empty payloads into RAM
  if (file.size === 0) {
    throw new UploadEmptyError('quarantine_file_empty')
  }
  if (file.size > maxBytes) {
    throw new UploadTooLargeError(`upload_too_large: ${file.size} bytes exceeds ${maxBytes}`)
  }

  let arrayBuffer = await file.arrayBuffer()
  let buffer = Buffer.from(arrayBuffer)
  if (buffer.length === 0) {
    throw new UploadEmptyError('quarantine_file_empty')
  }
  if (buffer.length > maxBytes) {
    throw new UploadTooLargeError(`upload_too_large: ${buffer.length} bytes exceeds ${maxBytes}`)
  }

  let hash = sha256(buffer)
  let hashHex = sha256Hex(buffer)
  let fileName = file.name || quarantinePath.split('/').pop() || 'document'
  let { mimeType } = sniffMimeType(buffer, fileName)

  return {
    buffer,
    sha256: hash,
    sha256Hex: hashHex,
    byteSize: buffer.length,
    mimeType,
    fileName,
  }
}

export class MalwareDetectedError extends Error {
  readonly threatName: string
  readonly scannerEngine: string
  readonly sha256Hex: string

  constructor(threatName: string, scannerEngine: string, sha256Hex: string) {
    super(`Malware detected in uploaded file: ${threatName}`)
    this.name = 'MalwareDetectedError'
    this.threatName = threatName
    this.scannerEngine = scannerEngine
    this.sha256Hex = sha256Hex
  }
}

export interface FinalizeUploadResult {
  sha256: Buffer
  sha256Hex: string
  byteSize: number
  mimeType: string
  storagePath: string
  status: 'promoted' | 'quarantined'
  isQuarantined: boolean
  scanStatus: 'clean' | 'pending' | 'infected' | 'error'
  threatName?: string
  scannerEngine?: string
  engineVersion?: string
  signatureVersion?: string
  scannedAt?: Date
}

export async function handleInfectedBlob(
  storage: ReturnType<typeof getStorage>,
  quarantinePath: string,
  meta: { fileName: string; sha256Hex: string },
  scanResult: MalwareScanResult,
  source: string,
  extraDetails?: Record<string, unknown>,
): Promise<void> {
  // Purge infected quarantine blob immediately to prevent infection persistence
  let quarantinePurgeFailed = false
  try {
    await storage.remove(quarantinePath)
  } catch (err) {
    quarantinePurgeFailed = true
    logError('infected_quarantine_purge_failed', err, { quarantinePath })
  }

  let message =
    source === 'upload-finalizer' && extraDetails?.uploadId
      ? `Malware detected in upload ${extraDetails.uploadId}: ${scanResult.threatName}`
      : source === 'malware-scanner-worker' && extraDetails?.versionId
        ? `Malware detected in document version ${extraDetails.versionId}: ${scanResult.threatName}`
        : `Malware detected in quarantined file ${quarantinePath}: ${scanResult.threatName}`

  let details: Record<string, unknown> = {
    fileName: meta.fileName,
    sha256: meta.sha256Hex,
    threatName: scanResult.threatName,
    scannerEngine: scanResult.scannerEngine,
    ...(quarantinePurgeFailed ? { quarantinePurgeFailed: true } : {}),
    ...extraDetails,
  }

  await defaultAlerter.emit('MALWARE_DETECTED', 'CRITICAL', source, message, details)
}

async function promoteInspectedBlob(
  storage: ReturnType<typeof getStorage>,
  quarantinePath: string,
  inspected: InspectResult,
  entityType: string,
  entityId: string,
  fileName: string,
  uploadId?: string,
): Promise<{ promotedPath: string; sha256Hex: string; byteSize: number; mimeType: string }> {
  let safeName = sanitizeFileName(fileName || inspected.fileName)
  let resolvedUploadId = uploadId
  if (!resolvedUploadId) {
    let parts = quarantinePath.split('/')
    resolvedUploadId = parts.length >= 3 && parts[0] === 'quarantine' ? parts[1] : crypto.randomUUID()
  }
  for (let seg of [entityType, entityId, resolvedUploadId]) {
    if (!seg || seg.includes('/') || seg.includes('\\') || seg === '.' || seg === '..' || seg.includes('..')) {
      throw new Error('invalid_promotion_path_segment')
    }
  }
  let promotedPath = `documents/${entityType}/${entityId}/${resolvedUploadId}/${safeName}`

  let cleanFile = new File([new Uint8Array(inspected.buffer)], safeName, { type: inspected.mimeType })
  try {
    await (storage.set as (key: string, file: File, opts?: { ifNoneMatch?: boolean }) => Promise<void>)(
      promotedPath,
      cleanFile,
      { ifNoneMatch: true },
    )
  } catch (err: any) {
    if (err?.status === 412 || err?.code === 'EEXIST') {
      let existing = await storage.get(promotedPath)
      if (existing) {
        let hasher = crypto.createHash('sha256')
        for await (let chunk of existing.stream()) {
          hasher.update(chunk)
        }
        let existingHash = hasher.digest('hex')
        if (existingHash === inspected.sha256Hex) {
          return {
            promotedPath,
            sha256Hex: inspected.sha256Hex,
            byteSize: inspected.byteSize,
            mimeType: inspected.mimeType,
          }
        }
      }
    }
    throw err
  }

  return {
    promotedPath,
    sha256Hex: inspected.sha256Hex,
    byteSize: inspected.byteSize,
    mimeType: inspected.mimeType,
  }
}

/**
 * Finalizes an upload: verifies quarantine file, computes digest, runs malware scanner,
 * and either promotes to clean storage (if scan clean and auto-promote enabled)
 * or leaves in quarantine outside dev until scanned/promoted with H-05.
 */
export async function finalizeUpload(params: {
  uploadId: string
  quarantinePath: string
  entityType: string
  entityId: string
  docType: string
  title: string
  fileName: string
  expectedSha256Hex?: string
  forceDevPromote?: boolean
  skipScan?: boolean
  prefetchedInspect?: Awaited<ReturnType<typeof inspectQuarantineFile>>
  retainQuarantineOnPromote?: boolean
}): Promise<FinalizeUploadResult> {
  // ADR-0023 §4: these switches exist so a developer can promote a file without
  // a scanner running locally. In production they are a refusal to enforce the
  // one control that decides whether bytes become a document, so they are not
  // reachable there at all.
  if ((params.skipScan || params.forceDevPromote) && !isDevEnvironment()) {
    throw new Error('scan_required: skipScan and forceDevPromote are development-only')
  }

  let maxBytes = getMaxUploadBytesForDocType(params.docType)
  let inspected = params.prefetchedInspect ?? (await inspectQuarantineFile(params.quarantinePath, maxBytes))
  if (
    params.expectedSha256Hex &&
    inspected.sha256Hex.toLowerCase() !== params.expectedSha256Hex.toLowerCase()
  ) {
    throw new Error(
      `quarantine_digest_mismatch: expected ${params.expectedSha256Hex}, got ${inspected.sha256Hex}`,
    )
  }
  let storage = getStorage()
  let safeName = sanitizeFileName(params.fileName || inspected.fileName)

  let shouldPromote = params.forceDevPromote ?? isDevEnvironment()

  // Only run a synchronous scan when promoting inline (dev/test). In production
  // the file stays quarantined for the async malware-scanner worker, avoiding
  // blocking the HTTP request and double-scanning the same blob.
  let scanResult: MalwareScanResult | null = null
  if (!params.skipScan && shouldPromote) {
    let scanner = getMalwareScanner()
    scanResult = await scanner.scanBuffer(inspected.buffer, safeName)
    if (scanResult.status === 'infected') {
      await handleInfectedBlob(storage, params.quarantinePath, inspected, scanResult, 'upload-finalizer', {
        uploadId: params.uploadId,
        fileName: safeName,
      })

      throw new MalwareDetectedError(
        scanResult.threatName || 'Malware.Detected',
        scanResult.scannerEngine,
        inspected.sha256Hex,
      )
    }
  }

  if (shouldPromote && (!scanResult || scanResult.status === 'clean')) {
    let promoted = await promoteInspectedBlob(
      storage,
      params.quarantinePath,
      inspected,
      params.entityType,
      params.entityId,
      safeName,
      params.uploadId,
    )
    if (!params.retainQuarantineOnPromote) {
      try {
        await storage.remove(params.quarantinePath)
      } catch (removeErr) {
        log('warn', 'promoted_quarantine_blob_removal_failed', {
          quarantinePath: params.quarantinePath,
          errorMessage: removeErr instanceof Error ? removeErr.message : String(removeErr),
        })
      }
    }

    return {
      sha256: inspected.sha256,
      sha256Hex: inspected.sha256Hex,
      byteSize: inspected.byteSize,
      mimeType: inspected.mimeType,
      storagePath: promoted.promotedPath,
      status: 'promoted',
      isQuarantined: false,
      scanStatus: scanResult?.status ?? (params.skipScan ? 'pending' : 'clean'),
      scannerEngine: scanResult?.scannerEngine,
      engineVersion: scanResult?.engineVersion,
      signatureVersion: scanResult?.signatureVersion,
      scannedAt: scanResult?.scannedAt,
    }
  } else {
    // Outside dev / pending async scan: leaves in quarantine
    return {
      sha256: inspected.sha256,
      sha256Hex: inspected.sha256Hex,
      byteSize: inspected.byteSize,
      mimeType: inspected.mimeType,
      storagePath: params.quarantinePath,
      status: 'quarantined',
      isQuarantined: true,
      scanStatus: scanResult?.status ?? 'pending',
      scannerEngine: scanResult?.scannerEngine,
      engineVersion: scanResult?.engineVersion,
      signatureVersion: scanResult?.signatureVersion,
      scannedAt: scanResult?.scannedAt,
    }
  }
}

/**
 * Promotes a quarantined blob to clean storage (used by H-05 malware scanner or admin).
 */
export async function promoteQuarantinedBlob(
  quarantinePath: string,
  entityType: string,
  entityId: string,
  fileName: string,
  expectedSha256Hex?: string,
  docType?: string,
): Promise<{ promotedPath: string; sha256Hex: string; byteSize: number; mimeType: string }> {
  let maxBytes = docType ? getMaxUploadBytesForDocType(docType) : undefined
  let inspected = await inspectQuarantineFile(quarantinePath, maxBytes)
  if (expectedSha256Hex) {
    let normalizedExpected = expectedSha256Hex.trim().replace(/^\\x/i, '').toLowerCase()
    if (inspected.sha256Hex.toLowerCase() !== normalizedExpected) {
      throw new Error(
        `quarantine_digest_mismatch: expected ${normalizedExpected}, got ${inspected.sha256Hex}`,
      )
    }
  }
  let storage = getStorage()
  return promoteInspectedBlob(storage, quarantinePath, inspected, entityType, entityId, fileName)
}

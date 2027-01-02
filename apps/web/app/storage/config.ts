import { isProductionEnv } from '../env.ts'
import type { FileStorage } from 'remix/file-storage'
import { createMemoryFileStorage } from 'remix/file-storage/memory'
import { createAzureBlobFileStorage } from './azure-blob.ts'

export interface StorageConfig {
  backend: 'azure' | 'memory'
  azureOptions?: {
    accountName: string
    accountKey: string
    endpoint: string
    container: string
  }
  quarantinePrefix?: string
  cleanPrefix?: string
}

let globalStorage: FileStorage<File> | null = null
let ecertStorage: FileStorage<File> | null = null
let azureStorageHelper: ReturnType<typeof createAzureBlobFileStorage> | null = null

export function getAzureStorageHelper(): ReturnType<typeof createAzureBlobFileStorage> | null {
  return azureStorageHelper
}

function resolveAzureStorageCredentials(container: string): {
  accountName: string
  accountKey: string
  endpoint: string
  container: string
} | null {
  // Check env for Azure configuration (Azurite is strictly disallowed in production)
  let allowAzurite = process.env.AZURITE_ENABLED === '1' && isDevEnvironment()
  let hasFullAzureEnv = Boolean(
    process.env.AZURE_STORAGE_ACCOUNT &&
      process.env.AZURE_STORAGE_KEY &&
      process.env.AZURE_STORAGE_ENDPOINT,
  )
  let accountName = hasFullAzureEnv
    ? process.env.AZURE_STORAGE_ACCOUNT!
    : allowAzurite
      ? 'devstoreaccount1'
      : ''
  let accountKey = hasFullAzureEnv
    ? process.env.AZURE_STORAGE_KEY!
    : allowAzurite
      ? 'Eby8vdM02xNOcqFlqUwJPLlmEtlCDXJ1OUzFT50uSRZ6IFsuFq2UVErCz4I6tq/K1SZFPTOtr/KBHBeksoGMGw=='
      : ''
  let endpoint = hasFullAzureEnv
    ? process.env.AZURE_STORAGE_ENDPOINT!
    : allowAzurite
      ? process.env.AZURE_STORAGE_ENDPOINT || 'http://127.0.0.1:10000/devstoreaccount1'
      : ''
  if (accountName && accountKey && endpoint) {
    return { accountName, accountKey, endpoint, container }
  }
  return null
}

export function initStorage(config?: Partial<StorageConfig>): FileStorage<File> {
  if (config?.backend === 'azure' && config.azureOptions) {
    let az = createAzureBlobFileStorage(config.azureOptions)
    azureStorageHelper = az
    globalStorage = az
    return az
  }

  let container = process.env.AZURE_STORAGE_CONTAINER || 'mms-files'
  let azureOptions = resolveAzureStorageCredentials(container)
  if (azureOptions) {
    let az = createAzureBlobFileStorage(azureOptions)
    azureStorageHelper = az
    globalStorage = az
    return az
  }

  if (!isDevEnvironment()) {
    throw new Error(
      'Azure Blob Storage (AZURE_STORAGE_ACCOUNT, AZURE_STORAGE_KEY, AZURE_STORAGE_ENDPOINT) is required in production',
    )
  }

  // Default to memory storage in dev/test only
  globalStorage = createMemoryFileStorage()
  azureStorageHelper = null
  return globalStorage
}

export function getStorage(): FileStorage<File> {
  if (!globalStorage) {
    return initStorage()
  }
  return globalStorage
}

/**
 * EC-13: Dedicated storage accessor for official signed e-Certificate PDFs.
 * When `AZURE_ECERT_STORAGE_CONTAINER` is configured alongside Azure credentials,
 * e-Certs are stored in a dedicated container (which can carry immutability,
 * versioning, and soft-delete policies independently of general uploads).
 * Falls back to `getStorage()` in dev/test or single-container deployments.
 */
export function getEcertStorage(): FileStorage<File> {
  if (ecertStorage) return ecertStorage
  let ecertContainer = process.env.AZURE_ECERT_STORAGE_CONTAINER?.trim()
  if (ecertContainer) {
    let azureOptions = resolveAzureStorageCredentials(ecertContainer)
    if (azureOptions) {
      ecertStorage = createAzureBlobFileStorage(azureOptions)
      return ecertStorage
    }
  }
  return getStorage()
}

export function resetStorageForTest(mockStorage?: FileStorage<File>) {
  globalStorage = mockStorage ?? createMemoryFileStorage()
  ecertStorage = null
  azureStorageHelper = null
}

export function isDevEnvironment(): boolean {
  if (process.env.MMS_FORCE_PROD_STORAGE === '1') return false
  return !isProductionEnv()
}

/**
 * Maximum upload size, in bytes (ADR-0023 §5). 100 MiB.
 *
 * Enforced in three places, because each one protects something different:
 * the upload action rejects an oversized body before reading it (memory), the
 * signed token carries it so a token cannot be used for a larger file than the
 * prepare step authorised (integrity), and `inspectQuarantineFile` checks the
 * bytes it actually read (truth — storage may have been written by another
 * path).
 */
export const MAX_UPLOAD_BYTES = 100 * 1024 * 1024

export class UploadTooLargeError extends Error {
  readonly code = 'UPLOAD_TOO_LARGE'
  readonly status = 413
  constructor(message = 'Upload payload exceeds size limit') {
    super(message)
    this.name = 'UploadTooLargeError'
  }
}

export class UploadEmptyError extends Error {
  readonly code = 'UPLOAD_EMPTY'
  readonly status = 400
  constructor(message = 'Upload payload is empty') {
    super(message)
    this.name = 'UploadEmptyError'
  }
}

/**
 * Maximum upload size limits per document category (R4.3).
 *
 * Drawings/plans: 100 MiB (maximum system upload ceiling)
 * Reports/specifications/logs: 25 MiB
 * Certificates/identity/other attachments: 10 MiB
 */
export const DOCUMENT_CATEGORY_LIMITS: Record<string, number> = {
  // Heavy CAD/engineering drawings and general arrangement plans
  general_arrangement: 100 * 1024 * 1024,
  spec_drawing: 100 * 1024 * 1024,
  plans: 100 * 1024 * 1024,
  drawings: 100 * 1024 * 1024,
  approved_drawings: 100 * 1024 * 1024,

  // Technical specifications, survey reports, logs
  specification: 25 * 1024 * 1024,
  calculations: 25 * 1024 * 1024,
  hull_report: 25 * 1024 * 1024,
  boiler_log: 25 * 1024 * 1024,
  radar_spec: 25 * 1024 * 1024,
  rudder_log: 25 * 1024 * 1024,
  fuel_test_report: 25 * 1024 * 1024,
  survey_report: 25 * 1024 * 1024,

  // Standard certificates, identity, and miscellaneous attachments
  certificate: 10 * 1024 * 1024,
  identity: 10 * 1024 * 1024,
  default: 10 * 1024 * 1024,
}

export function getMaxUploadBytesForDocType(docType: string): number {
  let key = (docType || '').toLowerCase().trim()
  return Object.hasOwn(DOCUMENT_CATEGORY_LIMITS, key)
    ? DOCUMENT_CATEGORY_LIMITS[key]
    : DOCUMENT_CATEGORY_LIMITS.default
}

import type { FileStorage } from 'remix/file-storage'

import { reconcileOrphanedCertificatePdfs } from '../certificates/certificate-pdf-http.ts'
import { log, logError } from '../logger.ts'
import { getEcertStorage } from '../storage/service.ts'
import { createScheduler } from './scheduler.ts'
import { getWorkerPool } from './worker-client.ts'

/**
 * Default conservative retention grace window (15 minutes) before an uncommitted
 * `ecerts/` PDF is eligible for orphan deletion. Protects in-flight issuance
 * requests between `storage.set()` and `certificate_record_issued_pdf()`.
 */
export const DEFAULT_ECERT_ORPHAN_GRACE_MS = 15 * 60 * 1000
const DEFAULT_BATCH_SIZE = 200
const DEFAULT_INTERVAL_MS = 15 * 60 * 1000

export interface EcertOrphanReconcileOptions {
  /** Override storage backend (defaults to `getEcertStorage()`). */
  storage?: FileStorage<File>
  /** Override authoritative DB lookup (defaults to `private.ecert_committed_storage_keys`). */
  queryCommittedKeys?: (candidateKeys: string[]) => Promise<ReadonlySet<string>>
  /** Minimum object age in ms before an uncommitted PDF may be deleted (default: 15 min). */
  minAgeMs?: number
  /** Page size for storage prefix listing (default: 200). */
  batchSize?: number
  /** Current timestamp in ms (for deterministic testing). */
  nowMs?: number
}

export interface EcertOrphanReconcileRunResult {
  scanned: number
  skippedRecent: string[]
  skippedCommitted: string[]
  deleted: string[]
  quarantined: string[]
  failed: string[]
}

function resolveGraceMs(override?: number): number {
  if (typeof override === 'number' && Number.isFinite(override) && override >= 0) {
    return Math.floor(override)
  }
  let raw = Number(process.env.MMS_ECERT_ORPHAN_GRACE_MS)
  if (Number.isFinite(raw) && raw >= 0) return Math.floor(raw)
  return DEFAULT_ECERT_ORPHAN_GRACE_MS
}

async function defaultQueryCommittedKeys(candidateKeys: string[]): Promise<ReadonlySet<string>> {
  if (candidateKeys.length === 0) return new Set()
  let res = await getWorkerPool().query<{ storage_key: string }>(
    'select storage_key from private.ecert_committed_storage_keys($1::text[])',
    [candidateKeys],
  )
  return new Set(res.rows.map((r) => r.storage_key))
}

/**
 * F-17: Operational orphan e-Certificate PDF reconciliation job.
 *
 * 1. Discovers objects under the `ecerts` storage prefix in paginated batches
 *    with metadata (`lastModified`).
 * 2. Skips any object newer than `minAgeMs` (or with missing `lastModified`) so
 *    in-flight issuances are never touched.
 * 3. Queries PostgreSQL (`private.ecert_committed_storage_keys`) for the
 *    authoritative set of committed storage keys across `fleet.certificate` and
 *    `survey.certificate_line`. Fails closed if the DB query fails.
 * 4. Deletes only aged, confirmed-uncommitted objects under `ecerts/` and logs
 *    an auditable summary of every reconciliation pass.
 */
export async function runEcertOrphanReconciliation(
  options: EcertOrphanReconcileOptions = {},
): Promise<EcertOrphanReconcileRunResult> {
  let storage = options.storage ?? getEcertStorage()
  let queryCommittedKeys = options.queryCommittedKeys ?? defaultQueryCommittedKeys
  let minAgeMs = resolveGraceMs(options.minAgeMs)
  let batchSize = options.batchSize ?? DEFAULT_BATCH_SIZE
  let nowMs = options.nowMs ?? Date.now()
  let cutoffMs = nowMs - minAgeMs

  let summary: EcertOrphanReconcileRunResult = {
    scanned: 0,
    skippedRecent: [],
    skippedCommitted: [],
    deleted: [],
    quarantined: [],
    failed: [],
  }

  let cursor: string | undefined
  let seenCursors = new Set<string>()

  do {
    // Use 'ecerts' (without trailing slash) so AzureBlob.list's segment validator passes,
    // then strictly filter to keys beginning with 'ecerts/'.
    let page = await storage.list({
      prefix: 'ecerts',
      includeMetadata: true,
      limit: batchSize,
      cursor,
    })

    let agedCandidates: string[] = []
    for (let entry of page.files) {
      if (!entry.key.startsWith('ecerts/')) continue
      summary.scanned += 1
      let lastModified = typeof entry.lastModified === 'number' && Number.isFinite(entry.lastModified)
        ? entry.lastModified
        : null
      // Fail closed on missing/recent lastModified to protect in-flight issuances
      if (lastModified === null || lastModified > cutoffMs) {
        summary.skippedRecent.push(entry.key)
        continue
      }
      agedCandidates.push(entry.key)
    }

    if (agedCandidates.length > 0) {
      // Fail closed: if DB lookup fails, abort this run without deleting any object
      let committedKeys = await queryCommittedKeys(agedCandidates)
      let batchResult = await reconcileOrphanedCertificatePdfs(storage, agedCandidates, committedKeys, { nowMs })
      summary.deleted.push(...batchResult.deleted)
      summary.quarantined.push(...batchResult.quarantined)
      summary.skippedCommitted.push(...batchResult.skippedCommitted)
      summary.failed.push(...batchResult.failed)
    }

    let nextCursor = page.cursor
    if (!nextCursor || seenCursors.has(nextCursor)) break
    seenCursors.add(nextCursor)
    cursor = nextCursor
  } while (cursor)

  if (summary.deleted.length > 0 || summary.failed.length > 0) {
    log('info', 'ecert_orphan_reconciliation_completed', {
      scanned: summary.scanned,
      deletedCount: summary.deleted.length,
      deletedKeys: summary.deleted,
      quarantinedCount: summary.quarantined.length,
      skippedCommittedCount: summary.skippedCommitted.length,
      skippedRecentCount: summary.skippedRecent.length,
      failedCount: summary.failed.length,
    })
  }

  return summary
}

const ecertOrphanReconcileScheduler = createScheduler({
  label: 'ecert orphan PDF reconciler',
  intervalMs: DEFAULT_INTERVAL_MS,
  run: () => runEcertOrphanReconciliation(),
  onError: (error) => logError('ecert_orphan_reconciliation_failed', error),
})

export function startEcertOrphanReconcileScheduler(intervalMs = DEFAULT_INTERVAL_MS): void {
  ecertOrphanReconcileScheduler.start(intervalMs)
}

export function drainEcertOrphanReconcileScheduler(timeoutMs = 15_000): Promise<boolean> {
  return ecertOrphanReconcileScheduler.drain(timeoutMs)
}

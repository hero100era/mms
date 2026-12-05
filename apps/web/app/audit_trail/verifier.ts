import type { Pool } from 'pg'
import {
  type SealManifest,
  computeSealHash,
  GENESIS_PREV_SEAL_HASH,
  sha256Hex,
} from './canonical.ts'
import {
  createBatchHasher,
  line as runLine,
  orderBy,
  parse as parseSealArtifact,
  selectList,
} from './seal-artifact.ts'
import { getSealerPool } from './sealer-client.ts'
import { logError } from '../logger.ts'
import { type WormStorage, getWormStorage } from './worm-storage.ts'

// Live-database verification must not load a whole seal into memory. Counts are
// answered by the database, and rows are read in keyset pages in the protocol's order.
const VERIFY_PAGE_SIZE = 1000

async function countSealedRows(
  client: { query<T>(sql: string, params?: unknown[]): Promise<{ rows: T[] }> },
  table: 'change_log' | 'event',
  fromXid: string,
  toXid: string,
): Promise<number> {
  let result = await client.query<{ n: string }>(
    `SELECT count(*)::text AS n FROM audit_trail.${table}
      WHERE tx_id >= $1::xid8 AND tx_id < $2::xid8`,
    [fromXid, toXid],
  )
  return Number.parseInt(result.rows[0]?.n ?? '0', 10)
}

export async function* streamSealedRows(
  client: { query<T>(sql: string, params?: unknown[]): Promise<{ rows: T[] }> },
  table: 'change_log' | 'event',
  fromXid: string,
  toXid: string,
  pageSize = VERIFY_PAGE_SIZE,
): AsyncGenerator<Record<string, unknown>> {
  let lastTx: string | null = null
  let lastId: string | null = null
  while (true) {
    let where = 'tx_id >= $1::xid8 AND tx_id < $2::xid8'
    let params: unknown[] = [fromXid, toXid]
    if (lastTx !== null) {
      where += ' AND (tx_id > $3::xid8 OR (tx_id = $3::xid8 AND id > $4::bigint))'
      params.push(lastTx, lastId)
    }
    let limitIndex = params.length + 1
    params.push(pageSize)
    let result = await client.query<Record<string, unknown>>(
      'SELECT ' + selectList(table) + ' FROM audit_trail.' + table +
        ' WHERE ' + where + ' ORDER BY ' + orderBy() + ' LIMIT $' + limitIndex,
      params,
    )
    if (result.rows.length === 0) break
    for (let row of result.rows) yield row
    let last = result.rows[result.rows.length - 1]!
    lastTx = String(last.tx_id)
    lastId = String(last.id)
    if (result.rows.length < pageSize) break
  }
}

export type TamperErrorKind =
  | 'CHAIN_BROKEN'
  | 'HORIZON_GAP'
  | 'WORM_OBJECT_NOT_FOUND'
  | 'WORM_SHA256_MISMATCH'
  | 'MANIFEST_CORRUPTED'
  | 'BATCH_HASH_MISMATCH'
  | 'SEAL_HASH_MISMATCH'
  | 'RECORD_COUNT_MISMATCH'
  | 'DATABASE_DIVERGENCE'

export interface VerificationError {
  sealId: string
  kind: TamperErrorKind
  message: string
  expected?: string
  actual?: string
}

export interface SealVerificationDetail {
  sealId: string
  fromXid: string
  toXid: string
  changeLogCount: number
  eventCount: number
  batchHash: string
  sealHash: string
  wormUri: string
  valid: boolean
  errors: VerificationError[]
}

export interface VerificationReport {
  status: 'PASS' | 'FAIL'
  totalSeals: number
  validSeals: number
  errors: VerificationError[]
  sealDetails: SealVerificationDetail[]
  residualRiskNote: string
}

import type { Alerter } from './alerter.ts'

export interface VerifyAuditSealsOptions {
  pool?: Pool
  wormStorage?: WormStorage
  verifyLiveDatabase?: boolean
  fromSealId?: string
  toSealId?: string
  alerter?: Alerter
  alertOnZeroRecords?: boolean
}

export const RESIDUAL_RISK_NOTE =
  'Residual Risk (ADR-0012 §6): A database superuser altering rows BEFORE sealing runs cannot be detected by cryptographic sealing alone. The mitigations this repository implements are pgaudit and the crypto-shredded retention path; an off-database append-only log forwarder exists as a library (log-forwarder.ts) but no sink is deployed, so it is NOT currently mitigating anything.'

/**
 * Independent Verification Engine for Head Office Compliance.
 * Verifies cryptographic hash chains, WORM storage authenticity, RFC 8785 canonical batches,
 * and live database row correspondence.
 */
export async function verifyAuditSeals(
  options: VerifyAuditSealsOptions = {},
): Promise<VerificationReport> {
  let pool = options.pool ?? getSealerPool()
  let wormStorage = options.wormStorage ?? getWormStorage()
  let verifyLiveDb = options.verifyLiveDatabase ?? true

  let client = await pool.connect()
  let inTx = false
  let released = false
  let verificationRecords: Array<{ sealId: string; valid: boolean; kinds: string[] }> = []
  try {
    await client.query('BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY')
    inTx = true

    let query = `
      SELECT id::text, sealed_at, sealed_by, from_xid::text, to_xid::text,
             change_log_count, event_count, batch_hash, prev_seal_hash,
             seal_hash, worm_uri, worm_sha256
      FROM audit_trail.seal
    `
    let whereClauses: string[] = []
    let queryParams: unknown[] = []
    if (options.fromSealId) {
      queryParams.push(options.fromSealId)
      whereClauses.push(`id >= $${queryParams.length}::bigint`)
    }
    if (options.toSealId) {
      queryParams.push(options.toSealId)
      whereClauses.push(`id <= $${queryParams.length}::bigint`)
    }
    if (whereClauses.length > 0) {
      query += ` WHERE ${whereClauses.join(' AND ')}`
    }
    query += ` ORDER BY audit_trail.seal.id ASC`

    let sealRes = await client.query<{
      id: string
      sealed_at: Date
      sealed_by: string
      from_xid: string
      to_xid: string
      change_log_count: number
      event_count: number
      batch_hash: string
      prev_seal_hash: string
      seal_hash: string
      worm_uri: string
      worm_sha256: string
    }>(query, queryParams)

    let seals = sealRes.rows
    let allErrors: VerificationError[] = []
    let sealDetails: SealVerificationDetail[] = []

    let tablePolicyMap = new Map<string, string>()
    let eventTypeMap = new Map<string, string>()
    if (verifyLiveDb && seals.length > 0) {
      let policyRes = await client.query<{ schema_name: string; table_name: string; retention_class: string }>(
        'SELECT schema_name, table_name, retention_class FROM audit_trail.table_retention_policy',
      )
      for (let row of policyRes.rows) {
        tablePolicyMap.set(`${row.schema_name}.${row.table_name}`, row.retention_class)
      }
      let evTypeRes = await client.query<{ code: string; retention_class: string }>(
        'SELECT code, retention_class FROM audit_trail.event_type',
      )
      for (let row of evTypeRes.rows) {
        eventTypeMap.set(row.code, row.retention_class)
      }
    }

    for (let index = 0; index < seals.length; index++) {
      let seal = seals[index]
      let sealErrors: VerificationError[] = []
      let parsedArtifact: ReturnType<typeof parseSealArtifact> | undefined

      // 1. Verify Hash Chain Continuity
      let prevSeal: { id: string; to_xid: string; seal_hash: string } | undefined
      if (index === 0) {
        let precedingRes = await client.query<{ id: string; to_xid: string; seal_hash: string }>(
          'SELECT id::text, to_xid::text, seal_hash FROM audit_trail.seal WHERE id < $1::bigint ORDER BY audit_trail.seal.id DESC LIMIT 1',
          [seal.id],
        )
        prevSeal = precedingRes.rows[0]
      } else {
        prevSeal = seals[index - 1]
      }

      if (!prevSeal) {
        if (seal.prev_seal_hash !== GENESIS_PREV_SEAL_HASH) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'CHAIN_BROKEN',
            message: `Genesis seal prev_seal_hash must be ${GENESIS_PREV_SEAL_HASH}`,
            expected: GENESIS_PREV_SEAL_HASH,
            actual: seal.prev_seal_hash,
          })
        }
      } else {
        if (seal.prev_seal_hash !== prevSeal.seal_hash) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'CHAIN_BROKEN',
            message: `Seal prev_seal_hash does not match previous seal_hash`,
            expected: prevSeal.seal_hash,
            actual: seal.prev_seal_hash,
          })
        }
        if (seal.from_xid !== prevSeal.to_xid) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'HORIZON_GAP',
            message: `Horizon gap detected: from_xid ${seal.from_xid} does not equal previous to_xid ${prevSeal.to_xid}`,
            expected: prevSeal.to_xid,
            actual: seal.from_xid,
          })
        }
      }

      // 2. Read and Verify WORM Storage Artifact
      let wormContent = await wormStorage.read(seal.worm_uri)
      if (!wormContent) {
        sealErrors.push({
          sealId: seal.id,
          kind: 'WORM_OBJECT_NOT_FOUND',
          message: `WORM storage object not found at URI: ${seal.worm_uri}`,
        })
      } else {
        // Validate WORM payload SHA-256
        let actualWormSha256 = sha256Hex(wormContent)
        if (actualWormSha256 !== seal.worm_sha256) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'WORM_SHA256_MISMATCH',
            message: `WORM artifact SHA-256 digest does not match database record (possible payload tampering in storage)`,
            expected: seal.worm_sha256,
            actual: actualWormSha256,
          })
        }

        // Parse through the shared protocol module. The verifier deliberately does
        // not re-derive the framing: parse() is the same function the sealer's bytes
        // must satisfy -- and carries its own canonical batch-hash check -- so
        // "canonical" means one thing in this codebase rather than two that agree.
        try {
          parsedArtifact = parseSealArtifact(wormContent)
          let manifest = parsedArtifact.manifest

          let expectedRecords = seal.change_log_count + seal.event_count
          let actualChangeLogCount = 0
          let actualEventCount = 0
          for (let rec of parsedArtifact.records) {
            if (rec.table === 'change_log') actualChangeLogCount++
            else actualEventCount++
          }
          if (
            parsedArtifact.records.length !== expectedRecords ||
            actualChangeLogCount !== seal.change_log_count ||
            actualEventCount !== seal.event_count
          ) {
            sealErrors.push({
              sealId: seal.id,
              kind: 'RECORD_COUNT_MISMATCH',
              message: `Record counts (change_log=${actualChangeLogCount}, event=${actualEventCount}) do not match seal counts (${seal.change_log_count}/${seal.event_count})`,
              expected: `${seal.change_log_count}/${seal.event_count}`,
              actual: `${actualChangeLogCount}/${actualEventCount}`,
            })
          }

          // Cross-check every manifest header field against the audit_trail.seal row
          if (
            manifest.from_xid !== seal.from_xid ||
            manifest.to_xid !== seal.to_xid ||
            manifest.prev_seal_hash !== seal.prev_seal_hash ||
            manifest.change_log_count !== seal.change_log_count ||
            manifest.event_count !== seal.event_count
          ) {
            sealErrors.push({
              sealId: seal.id,
              kind: 'MANIFEST_CORRUPTED',
              message: `WORM manifest metadata does not match audit_trail.seal row`,
              expected: `${seal.from_xid}..${seal.to_xid} (${seal.change_log_count}/${seal.event_count})`,
              actual: `${manifest.from_xid}..${manifest.to_xid} (${manifest.change_log_count}/${manifest.event_count})`,
            })
          }

          let manifestSealedMs = manifest.sealed_at ? new Date(manifest.sealed_at).getTime() : Number.NaN
          if (
            !manifest.sealed_at ||
            Number.isNaN(manifestSealedMs) ||
            Math.abs(manifestSealedMs - seal.sealed_at.getTime()) > 1000
          ) {
            sealErrors.push({
              sealId: seal.id,
              kind: 'MANIFEST_CORRUPTED',
              message: `WORM manifest sealed_at is missing or does not match audit_trail.seal.sealed_at`,
              expected: seal.sealed_at.toISOString(),
              actual: String(manifest.sealed_at ?? ''),
            })
          }

          // parse() already proved the batch hash; corroborate against the seal row
          if (manifest.batch_hash !== seal.batch_hash) {
            sealErrors.push({
              sealId: seal.id,
              kind: 'BATCH_HASH_MISMATCH',
              message: `Recomputed batch hash does not match seal batch_hash`,
              expected: seal.batch_hash,
              actual: manifest.batch_hash,
            })
          }

          // Recompute Seal Hash using the DB seal row timestamp (verified above)
          let recomputedSealHash = computeSealHash({
            prev_seal_hash: seal.prev_seal_hash,
            batch_hash: seal.batch_hash,
            from_xid: seal.from_xid,
            to_xid: seal.to_xid,
            change_log_count: seal.change_log_count,
            event_count: seal.event_count,
            sealed_at: manifest.sealed_at || seal.sealed_at.toISOString(),
          })

          if (recomputedSealHash !== seal.seal_hash) {
            sealErrors.push({
              sealId: seal.id,
              kind: 'SEAL_HASH_MISMATCH',
              message: `Recomputed seal hash does not match seal_hash in database`,
              expected: seal.seal_hash,
              actual: recomputedSealHash,
            })
          }
        } catch (parseErr) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'MANIFEST_CORRUPTED',
            message: `Artifact does not satisfy the seal protocol: ${(parseErr as Error).message}`,
          })
        }

      }

      // 3. Verify Against Live Database Rows (including partial retention purges)
      let overlappingPurges: Array<{ retention_class: string; cutoff_time: Date | string }> = []
      if (verifyLiveDb) {
        let purgeRes = await client.query<{ retention_class: string; cutoff_time: Date | string }>(
          `SELECT retention_class, cutoff_time
             FROM audit_trail.retention_purge_run
            WHERE status = 'completed'
              AND max_sealed_xid >= $1::xid8
              AND (change_log_purged_count > 0 OR event_purged_count > 0)`,
          [seal.to_xid],
        )
        overlappingPurges = purgeRes.rows
      }

      if (verifyLiveDb && overlappingPurges.length === 0) {
        let dbChangeLogCount = await countSealedRows(client, 'change_log', seal.from_xid, seal.to_xid)
        let dbEventCount = await countSealedRows(client, 'event', seal.from_xid, seal.to_xid)

        if (dbChangeLogCount !== seal.change_log_count) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'DATABASE_DIVERGENCE',
            message: `Live database change_log row count (${dbChangeLogCount}) does not match sealed count (${seal.change_log_count})`,
            expected: String(seal.change_log_count),
            actual: String(dbChangeLogCount),
          })
        }

        if (dbEventCount !== seal.event_count) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'DATABASE_DIVERGENCE',
            message: `Live database event row count (${dbEventCount}) does not match sealed count (${seal.event_count})`,
            expected: String(seal.event_count),
            actual: String(dbEventCount),
          })
        }

        // Reconstruct canonical lines in protocol order, page by page, and feed them
        // straight into the incremental batch hasher. No full-seal array is retained.
        let hasher = createBatchHasher()
        for await (let row of streamSealedRows(client, 'change_log', seal.from_xid, seal.to_xid)) {
          hasher.add(runLine({ table: 'change_log', data: row }))
        }
        for await (let row of streamSealedRows(client, 'event', seal.from_xid, seal.to_xid)) {
          hasher.add(runLine({ table: 'event', data: row }))
        }
        let dbBatchHash = hasher.digest()

        if (dbBatchHash !== seal.batch_hash) {
          sealErrors.push({
            sealId: seal.id,
            kind: 'DATABASE_DIVERGENCE',
            message: `Live database rows have diverged from sealed batch hash (unauthorized modification or deletion in live database)`,
            expected: seal.batch_hash,
            actual: dbBatchHash,
          })
        }
      } else if (verifyLiveDb && overlappingPurges.length > 0 && !parsedArtifact) {
        sealErrors.push({
          sealId: seal.id,
          kind: 'DATABASE_DIVERGENCE',
          message: `Cannot verify live database against partially purged seal because WORM artifact could not be parsed`,
        })
      } else if (verifyLiveDb && overlappingPurges.length > 0 && parsedArtifact) {
        // Streaming two-pointer merge scan in protocol order (tx_id ASC, id ASC).
        // Avoids materializing full-seal Set<string> copies in RAM and fails closed
        // for any unmapped change_log table (never defaulting to short-lived RC-5).
        let compareAuditKey = (a: Record<string, unknown>, b: Record<string, unknown>): number => {
          let txA = BigInt(String(a.tx_id ?? '0'))
          let txB = BigInt(String(b.tx_id ?? '0'))
          if (txA !== txB) return txA < txB ? -1 : 1
          let idA = BigInt(String(a.id ?? '0'))
          let idB = BigInt(String(b.id ?? '0'))
          if (idA !== idB) return idA < idB ? -1 : 1
          return 0
        }

        let isPurgeEligible = (rec: { table: 'change_log' | 'event'; data: Record<string, unknown> }): boolean => {
          let cls =
            rec.table === 'change_log'
              ? tablePolicyMap.get(`${String(rec.data.schema_name ?? '')}.${String(rec.data.table_name ?? '')}`)
              : eventTypeMap.get(String(rec.data.event_type ?? ''))
          if (!cls) return false
          let occurredMs = new Date(String(rec.data.occurred_at ?? 0)).getTime()
          if (Number.isNaN(occurredMs)) return false
          return overlappingPurges.some(
            (pr) => pr.retention_class === cls && occurredMs < new Date(pr.cutoff_time).getTime(),
          )
        }

        let reportedMissing = false
        for (let table of ['change_log', 'event'] as const) {
          let wormRecs = parsedArtifact.records.filter((r) => r.table === table)
          let wi = 0
          let reportedExtra = false

          for await (let liveRow of streamSealedRows(client, table, seal.from_xid, seal.to_xid)) {
            while (wi < wormRecs.length && compareAuditKey(wormRecs[wi]!.data, liveRow) < 0) {
              if (!isPurgeEligible(wormRecs[wi]!) && !reportedMissing) {
                sealErrors.push({
                  sealId: seal.id,
                  kind: 'DATABASE_DIVERGENCE',
                  message: `Non-purged sealed ${table} record missing or modified in live database`,
                })
                reportedMissing = true
              }
              wi++
            }

            if (wi < wormRecs.length && compareAuditKey(wormRecs[wi]!.data, liveRow) === 0) {
              let wormCanonical = runLine(wormRecs[wi]!)
              let liveCanonical = runLine({ table, data: liveRow })
              if (wormCanonical !== liveCanonical && !reportedMissing) {
                sealErrors.push({
                  sealId: seal.id,
                  kind: 'DATABASE_DIVERGENCE',
                  message: `Non-purged sealed ${table} record missing or modified in live database`,
                })
                reportedMissing = true
              }
              wi++
            } else if (!reportedExtra) {
              sealErrors.push({
                sealId: seal.id,
                kind: 'DATABASE_DIVERGENCE',
                message: `Live database ${table} contains unsealed or tampered record inside seal horizon`,
              })
              reportedExtra = true
            }
          }

          while (wi < wormRecs.length) {
            if (!isPurgeEligible(wormRecs[wi]!) && !reportedMissing) {
              sealErrors.push({
                sealId: seal.id,
                kind: 'DATABASE_DIVERGENCE',
                message: `Non-purged sealed ${table} record missing or modified in live database`,
              })
              reportedMissing = true
            }
            wi++
          }
        }
      }

      let isValid = sealErrors.length === 0
      verificationRecords.push({
        sealId: seal.id,
        valid: isValid,
        kinds: sealErrors.map((e) => e.kind),
      })

      sealDetails.push({
        sealId: seal.id,
        fromXid: seal.from_xid,
        toXid: seal.to_xid,
        changeLogCount: seal.change_log_count,
        eventCount: seal.event_count,
        batchHash: seal.batch_hash,
        sealHash: seal.seal_hash,
        wormUri: seal.worm_uri,
        valid: isValid,
        errors: sealErrors,
      })

      allErrors.push(...sealErrors)
    }

    let validCount = sealDetails.filter((s) => s.valid).length
    if (allErrors.length > 0 && options.alerter) {
      await options.alerter.emit(
        'SEAL_TAMPER_DETECTED',
        'CRITICAL',
        'AuditVerifier',
        `Audit verifier detected ${allErrors.length} tamper/divergence error(s) across ${seals.length} seal(s).`,
        { totalSeals: seals.length, validSeals: validCount, errors: allErrors },
      )
    }

    if (options.alerter && (options.alertOnZeroRecords ?? false)) {
      if (seals.length === 0) {
        await options.alerter.emit(
          'ZERO_RECORD_ANOMALY',
          'WARNING',
          'AuditVerifier',
          'Audit verifier found zero seals in audit_trail.seal; no evidence exists to analyze.',
          { totalSeals: 0 },
        )
      } else {
        let zeroRecordSeals = sealDetails.filter((s) => s.changeLogCount === 0 && s.eventCount === 0)
        if (zeroRecordSeals.length > 0) {
          await options.alerter.emit(
            'ZERO_RECORD_ANOMALY',
            'WARNING',
            'AuditVerifier',
            `Audit verifier detected ${zeroRecordSeals.length} seal(s) with zero change_log and event records.`,
            { zeroRecordSeals: zeroRecordSeals.map((s) => s.sealId) },
          )
        }
      }
    }

    let report: VerificationReport = {
      status: allErrors.length === 0 ? 'PASS' : 'FAIL',
      totalSeals: seals.length,
      validSeals: validCount,
      errors: allErrors,
      sealDetails,
      residualRiskNote: RESIDUAL_RISK_NOTE,
    }

    // The verification snapshot is READ ONLY. Record the outcome with a second client
    // after it commits; a failure here is swallowed, and purge then fails closed until
    // a later successful verification is recorded.
    if (inTx) {
      await client.query('COMMIT').catch(() => {})
      inTx = false
    }
    client.release()
    released = true
    if (verificationRecords.length > 0) {
      try {
        let recordClient = await pool.connect()
        try {
          for (let record of verificationRecords) {
            await recordClient.query(
              'INSERT INTO audit_trail.seal_verification (seal_id, status, detail) VALUES ($1, $2, $3)',
              [record.sealId, record.valid ? 'PASS' : 'FAIL', JSON.stringify({ errors: record.kinds })],
            )
          }
        } finally {
          recordClient.release()
        }
      } catch (err) {
        logError('seal_verification_outcome_record_failed', err)
      }
    }
    return report
  } finally {
    if (inTx) {
      await client.query('COMMIT').catch(() => {})
    }
    if (!released) client.release()
  }
}

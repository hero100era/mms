// Server-only. Tier 2 daily event reconciliation cross-referencing controlled-column changes.
import type { Pool } from 'pg'
import { Alerter, defaultAlerter } from './alerter.ts'
import { getSealerPool } from './sealer-client.ts'
import { log } from '../logger.ts'

export type DiscrepancyType =
  | 'missing_event'
  | 'mismatched_event_type'
  | 'event_failure_outcome'
  | 'unauthorized_mutation'

export interface DiscrepancyRecord {
  changeLogId: string
  txId: string
  schemaName: string
  tableName: string
  columnName: string
  rowId?: string
  discrepancyType: DiscrepancyType
  details: Record<string, unknown>
}

export interface ReconciliationReport {
  runId: string
  runAt: string
  windowStart: string
  windowEnd: string
  fromXid?: string
  toXid?: string
  checkedChangeCount: number
  checkedEventCount: number
  discrepancyCount: number
  status: 'clean' | 'discrepancies_found' | 'failed'
  discrepancies: DiscrepancyRecord[]
}

export interface ReconcileOptions {
  pool?: Pool
  windowStart?: Date
  windowEnd?: Date
  fromXid?: string
  toXid?: string
  alerter?: Alerter
  alertOnZeroRecords?: boolean
}

interface ControlledColumnRow {
  schema_name: string
  table_name: string
  column_name: string
  regulated_event_type: string | null
  description: string
}

interface ChangeLogRow {
  id: string
  tx_id: string
  occurred_at: string
  schema_name: string
  table_name: string
  op: string
  row_id: string | null
  old_row: Record<string, unknown> | null
  new_row: Record<string, unknown> | null
  changed_cols: string[] | null
  actor_id: string | null
  db_role: string
  source: string
  reason: string | null
}

interface EventRow {
  id: string
  tx_id: string
  event_type: string
  outcome: string
  actor_id: string | null
  subject_type: string | null
  subject_id: string | null
  reason: string | null
}

/**
 * Executes Tier 2 daily event reconciliation.
 * Cross-references all changes to controlled columns in audit_trail.change_log against audit_trail.event.
 */
export async function reconcileAuditEvents(
  options: ReconcileOptions = {},
): Promise<ReconciliationReport> {
  let pool = options.pool ?? getSealerPool()
  let alerter = options.alerter ?? defaultAlerter
  let windowEnd = options.windowEnd ?? new Date()
  let windowStart = options.windowStart ?? new Date(windowEnd.getTime() - 24 * 60 * 60 * 1000)

  let client = await pool.connect()
  try {
    // Acquire advisory lock to prevent concurrent reconciliation runs
    let lockRes = await client.query<{ locked: boolean }>(
      `SELECT pg_try_advisory_lock(hashtext('mms_audit_reconciliation')) AS locked`,
    )
    if (!lockRes.rows[0].locked) {
      throw new Error('Another reconciliation run is already in progress.')
    }

    let fromXid = options.fromXid
    let toXid = options.toXid

    if (fromXid && !toXid) {
      let snapRes = await client.query<{ horizon_xid: string }>(
        'SELECT pg_snapshot_xmin(pg_current_snapshot())::text AS horizon_xid',
      )
      toXid = snapRes.rows[0].horizon_xid
    }

    // If neither horizon nor explicit windowStart was given, resume from last run to prevent time gaps
    if (!fromXid && !options.windowStart) {
      let lastRunRes = await client.query<{ window_end: string; to_xid: string | null }>(
        'SELECT window_end::text, to_xid::text FROM audit_trail.reconciliation_run ORDER BY id DESC LIMIT 1',
      )
      let snapRes = await client.query<{ horizon_xid: string }>(
        'SELECT pg_snapshot_xmin(pg_current_snapshot())::text AS horizon_xid',
      )
      if (lastRunRes.rows.length > 0) {
        windowStart = new Date(lastRunRes.rows[0].window_end)
        if (lastRunRes.rows[0].to_xid) {
          fromXid = lastRunRes.rows[0].to_xid
          toXid = snapRes.rows[0].horizon_xid
          if (BigInt(fromXid) > BigInt(toXid)) {
            toXid = fromXid
          }
        } else {
          let minRes = await client.query<{ min_xid: string | null }>(
            'SELECT COALESCE(MIN(tx_id), $1::xid8)::text AS min_xid FROM audit_trail.change_log WHERE occurred_at >= $2',
            [snapRes.rows[0].horizon_xid, windowStart.toISOString()],
          )
          fromXid = minRes.rows[0]?.min_xid ?? snapRes.rows[0].horizon_xid
          toXid = snapRes.rows[0].horizon_xid
        }
      } else {
        let minRes = await client.query<{ min_xid: string | null }>(
          'SELECT COALESCE(MIN(tx_id), $1::xid8)::text AS min_xid FROM audit_trail.change_log WHERE occurred_at >= $2',
          [snapRes.rows[0].horizon_xid, windowStart.toISOString()],
        )
        fromXid = minRes.rows[0]?.min_xid ?? snapRes.rows[0].horizon_xid
        toXid = snapRes.rows[0].horizon_xid
      }
    }

    // 1. Fetch catalog of controlled columns
    let controlledRes = await client.query<ControlledColumnRow>(
      `SELECT schema_name, table_name, column_name, regulated_event_type, description
       FROM audit_trail.controlled_column`,
    )
    let controlledColumns = controlledRes.rows

    // Map: "schema.table" -> Map<column_name, regulated_event_type>
    let controlledMap = new Map<string, Map<string, string | null>>()
    for (let col of controlledColumns) {
      let key = `${col.schema_name}.${col.table_name}`
      let colMap = controlledMap.get(key)
      if (!colMap) {
        colMap = new Map()
        controlledMap.set(key, colMap)
      }
      colMap.set(col.column_name, col.regulated_event_type)
    }

    // 2. Fetch change_log rows within window or horizon using bounded keyset
    // pagination inside a single REPEATABLE READ READ ONLY snapshot (B4-3).
    const RECONCILE_BATCH_SIZE = 2000
    let baseWhere = `WHERE c.op IN ('I', 'U', 'D')`
    let baseParams: unknown[] = []
    if (fromXid && toXid) {
      baseWhere += ` AND c.tx_id >= $1::xid8 AND c.tx_id < $2::xid8`
      baseParams.push(fromXid, toXid)
    } else {
      baseWhere += ` AND c.occurred_at >= $1 AND c.occurred_at <= $2`
      baseParams.push(windowStart.toISOString(), windowEnd.toISOString())
    }

    let discrepancies: DiscrepancyRecord[] = []
    let seenDiscrepancyKeys = new Set<string>()
    let seenEventIds = new Set<string>()
    let totalChangeCount = 0
    let checkedChangeCount = 0

    await client.query('BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY')
    try {
      let lastTxId: string | null = null
      let lastChangeId: string | null = null

      while (true) {
        let cursorClause = ''
        let pageParams: unknown[] = [...baseParams]
        if (lastTxId !== null && lastChangeId !== null) {
          cursorClause = ` AND (c.tx_id > $3::xid8 OR (c.tx_id = $3::xid8 AND c.id > $4::bigint))`
          pageParams.push(lastTxId, lastChangeId)
        }
        let limitParamIndex = pageParams.length + 1
        pageParams.push(RECONCILE_BATCH_SIZE)

        let pageSql = `
          SELECT c.id::text, c.tx_id::text, c.occurred_at::text, c.schema_name, c.table_name, c.op,
                 c.row_id::text, c.old_row, c.new_row, c.changed_cols, c.actor_id::text, c.db_role, c.source, c.reason
          FROM audit_trail.change_log c
          ${baseWhere}${cursorClause}
          ORDER BY c.tx_id, c.id
          LIMIT $${limitParamIndex}
        `
        let changeRes = await client.query<ChangeLogRow>(pageSql, pageParams)
        let batch = changeRes.rows
        if (batch.length === 0) break

        totalChangeCount += batch.length
        let lastRow = batch[batch.length - 1]
        lastTxId = lastRow.tx_id
        lastChangeId = lastRow.id

        let txIds = Array.from(new Set(batch.map((c) => c.tx_id)))
        let batchEventRes = txIds.length > 0
          ? await client.query<EventRow>(
              `SELECT id::text, tx_id::text, event_type, outcome, actor_id::text,
                      subject_type, subject_id::text, reason
               FROM audit_trail.event
               WHERE tx_id = ANY($1::xid8[])`,
              [txIds],
            )
          : { rows: [] as EventRow[] }

        let eventMap = new Map<string, EventRow[]>()
        for (let evt of batchEventRes.rows) {
          seenEventIds.add(evt.id)
          let list = eventMap.get(evt.tx_id)
          if (!list) {
            list = []
            eventMap.set(evt.tx_id, list)
          }
          list.push(evt)
        }

        // 3. Cross-reference batch changes against controlled columns and events
        for (let change of batch) {
      let tableKey = `${change.schema_name}.${change.table_name}`
      let tableControlled = controlledMap.get(tableKey)
      if (!tableControlled) continue

      let changedCols =
        change.changed_cols && change.changed_cols.length > 0
          ? change.changed_cols
          : change.new_row
            ? Object.keys(change.new_row)
            : change.old_row
              ? Object.keys(change.old_row)
              : []
      let modifiedControlledCols = changedCols.filter((col) => tableControlled.has(col))
      if (modifiedControlledCols.length === 0) continue

      checkedChangeCount++
      let txEvents = eventMap.get(change.tx_id) ?? []

      for (let col of modifiedControlledCols) {
        let expectedEventType = tableControlled.get(col)

        // Rule A: Missing event
        if (txEvents.length === 0) {
          let discKey = `${change.tx_id}:${change.id}:${col}:missing_event`
          if (!seenDiscrepancyKeys.has(discKey)) {
            seenDiscrepancyKeys.add(discKey)
            discrepancies.push({
              changeLogId: change.id,
              txId: change.tx_id,
              schemaName: change.schema_name,
              tableName: change.table_name,
              columnName: col,
              rowId: change.row_id ?? undefined,
              discrepancyType: 'missing_event',
              details: {
                reason: 'Controlled column modified without transactional audit_trail.event',
                op: change.op,
                db_role: change.db_role,
                source: change.source,
                actor_id: change.actor_id,
                change_reason: change.reason,
              },
            })
          }
          continue
        }

        // Rule B: Event outcome failure
        let successfulEvents = txEvents.filter((e) => e.outcome === 'success')
        if (successfulEvents.length === 0) {
          let discKey = `${change.tx_id}:${change.id}:${col}:event_failure_outcome`
          if (!seenDiscrepancyKeys.has(discKey)) {
            seenDiscrepancyKeys.add(discKey)
            discrepancies.push({
              changeLogId: change.id,
              txId: change.tx_id,
              schemaName: change.schema_name,
              tableName: change.table_name,
              columnName: col,
              rowId: change.row_id ?? undefined,
              discrepancyType: 'event_failure_outcome',
              details: {
                reason: 'Controlled column committed but all transactional events failed or were denied',
                op: change.op,
                events: txEvents.map((e) => ({ type: e.event_type, outcome: e.outcome })),
              },
            })
          }
          continue
        }

        // Rule C: Mismatched event type
        if (expectedEventType) {
          let expectedPatterns = expectedEventType.split(',').map((p) => p.trim())
          let hasMatchingEvent = successfulEvents.some((e) => {
            if (change.row_id && e.subject_id && e.subject_id !== change.row_id) {
              return false
            }
            return expectedPatterns.some((pattern) => {
              if (pattern.endsWith('.*')) {
                return e.event_type.startsWith(pattern.slice(0, -1))
              }
              if (pattern.endsWith('*')) {
                return e.event_type.startsWith(pattern.slice(0, -1))
              }
              return e.event_type === pattern
            })
          })

          if (!hasMatchingEvent) {
            let discKey = `${change.tx_id}:${change.id}:${col}:mismatched_event_type`
            if (!seenDiscrepancyKeys.has(discKey)) {
              seenDiscrepancyKeys.add(discKey)
              discrepancies.push({
                changeLogId: change.id,
                txId: change.tx_id,
                schemaName: change.schema_name,
                tableName: change.table_name,
                columnName: col,
                rowId: change.row_id ?? undefined,
                discrepancyType: 'mismatched_event_type',
                details: {
                  expected_event_type: expectedEventType,
                  actual_events: successfulEvents.map((e) => e.event_type),
                  op: change.op,
                },
              })
            }
          }
        } else {
          // If expectedEventType is null, require domain alignment
          let domainMatches = successfulEvents.some((e) => {
            return (
              e.event_type.startsWith(`${change.schema_name}.`) ||
              e.subject_type === change.table_name
            )
          })
          if (!domainMatches) {
            let discKey = `${change.tx_id}:${change.id}:${col}:mismatched_event_type`
            if (!seenDiscrepancyKeys.has(discKey)) {
              seenDiscrepancyKeys.add(discKey)
              discrepancies.push({
                changeLogId: change.id,
                txId: change.tx_id,
                schemaName: change.schema_name,
                tableName: change.table_name,
                columnName: col,
                rowId: change.row_id ?? undefined,
                discrepancyType: 'mismatched_event_type',
                details: {
                  reason: 'No event in transaction belongs to entity domain or schema',
                  actual_events: successfulEvents.map((e) => e.event_type),
                  op: change.op,
                },
              })
            }
          }
        }
      }
        }

        if (batch.length < RECONCILE_BATCH_SIZE) break
      }
      await client.query('COMMIT')
    } catch (readErr) {
      await client.query('ROLLBACK').catch(() => {})
      throw readErr
    }

    if (totalChangeCount === 0 && (options.alertOnZeroRecords ?? false)) {
      await alerter.emit(
        'ZERO_RECORD_ANOMALY',
        'WARNING',
        'AuditReconciler',
        `Audit reconciliation checked 0 changes and 0 events across window ${windowStart.toISOString()} .. ${windowEnd.toISOString()}.`,
        { windowStart: windowStart.toISOString(), windowEnd: windowEnd.toISOString() },
      )
    }

    let checkedEventCount = seenEventIds.size
    let status: 'clean' | 'discrepancies_found' =
      discrepancies.length === 0 ? 'clean' : 'discrepancies_found'

    // 4-5. Record run and discrepancies atomically so a failure never leaves a run without its rows
    let runId: string
    await client.query('BEGIN')
    try {
      let runRes = await client.query<{ id: string }>(
        `INSERT INTO audit_trail.reconciliation_run
          (window_start, window_end, from_xid, to_xid, checked_change_count, checked_event_count, discrepancy_count, status, detail)
         VALUES
          ($1, $2, $3::xid8, $4::xid8, $5, $6, $7, $8, $9)
         RETURNING id::text`,
        [
          windowStart.toISOString(),
          windowEnd.toISOString(),
          fromXid ?? null,
          toXid ?? null,
          checkedChangeCount,
          checkedEventCount,
          discrepancies.length,
          status,
          JSON.stringify({ controlled_column_count: controlledColumns.length }),
        ],
      )
      runId = runRes.rows[0].id

      for (let disc of discrepancies) {
        await client.query(
          `INSERT INTO audit_trail.reconciliation_discrepancy
            (run_id, change_log_id, tx_id, schema_name, table_name, column_name, row_id, discrepancy_type, details)
           VALUES
            ($1, $2, $3::xid8, $4, $5, $6, $7::uuid, $8, $9)`,
          [
            runId,
            disc.changeLogId,
            disc.txId,
            disc.schemaName,
            disc.tableName,
            disc.columnName,
            disc.rowId ?? null,
            disc.discrepancyType,
            JSON.stringify(disc.details),
          ],
        )
      }
      await client.query('COMMIT')
    } catch (persistErr) {
      await client.query('ROLLBACK').catch(() => {})
      throw persistErr
    }

    // 6. Security alerting
    if (discrepancies.length > 0) {
      await alerter.emit(
        'RECONCILIATION_DISCREPANCY',
        'CRITICAL',
        'EventReconciler',
        `Reconciliation detected ${discrepancies.length} discrepancy(ies) across ${checkedChangeCount} checked controlled-column changes.`,
        {
          runId,
          discrepancyCount: discrepancies.length,
          discrepancies: discrepancies.slice(0, 10),
        },
      )
    } else {
      log('info', 'audit_reconciliation_clean', {
        checkedChangeCount,
        eventCount: checkedEventCount,
        runId,
      })
    }

    return {
      runId,
      runAt: new Date().toISOString(),
      windowStart: windowStart.toISOString(),
      windowEnd: windowEnd.toISOString(),
      fromXid,
      toXid,
      checkedChangeCount,
      checkedEventCount,
      discrepancyCount: discrepancies.length,
      status,
      discrepancies,
    }
  } finally {
    await client.query(`SELECT pg_advisory_unlock(hashtext('mms_audit_reconciliation'))`).catch(() => {})
    client.release()
  }
}

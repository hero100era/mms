// Server-only. All BFF database access goes through the auth_gateway login role
// and the SECURITY DEFINER functions in the auth schema.
import type { QueryResultRow } from 'pg'

import { createRolePool, resolveRoleDatabaseUrl } from '../db/role-pool.ts'

function resolveAuthPoolMax(): number {
  let raw = process.env.MMS_AUTH_POOL_MAX?.trim()
  if (!raw) return 20
  let parsed = Number.parseInt(raw, 10)
  if (!Number.isFinite(parsed) || parsed < 1) return 20
  return Math.min(parsed, 100)
}

const gateway = createRolePool(
  () =>
    resolveRoleDatabaseUrl({
      role: 'auth_gateway',
      envVars: ['AUTH_GATEWAY_DATABASE_URL', 'MMS_GATEWAY_DATABASE_URL'],
      missingProdMessage: 'MMS_GATEWAY_DATABASE_URL is required',
      missingBaseMessage:
        'DATABASE_URL or AUTH_GATEWAY_DATABASE_URL is required. See docs/testing/native-environment.md',
    }),
  resolveAuthPoolMax(),
)

export async function authCall<T>(fn: string, args: unknown[]): Promise<T> {
  let placeholders = args.map((_, index) => `$${index + 1}`).join(', ')
  let result = await gateway.get().query<{ result: T }>(
    `select ${fn}(${placeholders}) as result`,
    args,
  )
  return result.rows[0]!.result
}

export async function authQuery<T extends QueryResultRow>(sql: string, args: unknown[] = []): Promise<T[]> {
  let result = await gateway.get().query<T>(sql, args)
  return result.rows
}

export async function closeGatewayPool(): Promise<void> {
  await gateway.close()
}

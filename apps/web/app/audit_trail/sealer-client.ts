// Server-only. All audit sealing operations execute under the dedicated audit_sealer login role.
import { createRolePool, resolveRoleDatabaseUrl } from '../db/role-pool.ts'

const sealer = createRolePool(
  () =>
    resolveRoleDatabaseUrl({
      role: 'audit_sealer',
      envVars: ['AUDIT_SEALER_DATABASE_URL', 'MMS_SEALER_DATABASE_URL'],
      allowBaseFallbackInProd: true,
      missingProdMessage: 'AUDIT_SEALER_DATABASE_URL is required in production',
      missingBaseMessage:
        'DATABASE_URL or AUDIT_SEALER_DATABASE_URL is required. See docs/testing/native-environment.md',
    }),
  3,
)

export function getSealerPool() {
  return sealer.get()
}

export async function closeSealerPool(): Promise<void> {
  await sealer.close()
}

// Single source of truth for production environment detection across web, worker,
// sealer, storage, and audit trail modules.
export function isProductionEnv(env: NodeJS.ProcessEnv = process.env): boolean {
  let appEnv = (env.APP_ENV ?? '').toLowerCase().trim()
  let nodeEnv = (env.NODE_ENV ?? '').toLowerCase().trim()
  return appEnv === 'production' || nodeEnv === 'production'
}

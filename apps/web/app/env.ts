// Single source of truth for production environment detection across web, worker,
// sealer, storage, and audit trail modules.
export function isProductionEnv(): boolean {
  let appEnv = (process.env.APP_ENV ?? '').toLowerCase().trim()
  let nodeEnv = (process.env.NODE_ENV ?? '').toLowerCase().trim()
  return appEnv === 'production' || nodeEnv === 'production'
}

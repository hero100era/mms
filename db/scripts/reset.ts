import {
  applyBootstrap,
  applyMigrations,
  parseDatabaseUrl,
  psql,
  recordReconciliationBaseline,
  recreateDatabase,
  requireDatabaseUrl,
  withDatabase,
} from './lib.ts'
import { seedTestDatabase } from './seed-test.ts'
import {
  isAllowedHost,
  isDisposableDatabase,
  isSafeAppEnv,
  setDisposableMarker,
} from './testenv-safety.ts'

let url = requireDatabaseUrl()
let parts = parseDatabaseUrl(url)
let database = parts.database
let isTestenvDb = database === 'mms_acceptance' || database === 'mms_test'
let force = process.argv.includes('--force') || process.env.ALLOW_DB_RESET === '1'
let isMarkedDisposableTarget =
  isTestenvDb &&
  isSafeAppEnv() &&
  isAllowedHost(parts.host) &&
  isDisposableDatabase(url, database, withDatabase(url, 'postgres'))

if (!force && !isMarkedDisposableTarget) {
  console.error(`Refusing to drop and recreate ${database}. Re-run with --force.`)
  process.exit(1)
}
recreateDatabase(url, database, { allowDevReset: true })
if (isTestenvDb) {
  let markerEnv = database === 'mms_test' ? 'test' : 'acceptance'
  setDisposableMarker(withDatabase(url, 'postgres'), url, database, markerEnv)
}
applyBootstrap(url)
applyMigrations(url)
if (isTestenvDb) {
  seedTestDatabase(url)
} else {
  recordReconciliationBaseline(url, 'db:reset')
  psql(url, ['-c', "NOTIFY pgrst, 'reload schema';"], { allowFailure: true })
}
console.log(`reset ${database}`)

import {
  applyBootstrap,
  applyMigrations,
  parseDatabaseUrl,
  recordReconciliationBaseline,
  recreateDatabase,
  requireDatabaseUrl,
  withDatabase,
} from './lib.ts'
import { setDisposableMarker } from './testenv-safety.ts'

let url = requireDatabaseUrl()
let database = parseDatabaseUrl(url).database
if (!process.argv.includes('--force') && process.env.ALLOW_DB_RESET !== '1') {
  console.error(`Refusing to drop and recreate ${database}. Re-run with --force.`)
  process.exit(1)
}
recreateDatabase(url, database, { allowDevReset: true })
if (database === 'mms_acceptance' || database === 'mms_test') {
  let markerEnv = database === 'mms_test' ? 'test' : 'acceptance'
  setDisposableMarker(withDatabase(url, 'postgres'), url, database, markerEnv)
}
applyBootstrap(url)
applyMigrations(url)
recordReconciliationBaseline(url, 'db:reset')
console.log(`reset ${database}`)

import {
  buildPlanDatabase,
  pgschemaPlan,
  requireDatabaseUrl,
  runPgTapTests,
  schemaNames,
  withDatabase,
} from './lib.ts'

let url = requireDatabaseUrl()
let planDb = process.env.PLAN_DB ?? 'mms_plan'
let planUrl = withDatabase(url, planDb)
buildPlanDatabase(url, planDb)

let failed = false
for (let schema of schemaNames()) {
  let plan = pgschemaPlan(url, planUrl, schema)
  if (plan.sql.trim().length > 0) {
    console.error(`drift in ${schema}:\n${plan.human}`)
    failed = true
  }
}

if (!runPgTapTests(url)) failed = true

if (failed) process.exit(1)
console.log('database verification passed')

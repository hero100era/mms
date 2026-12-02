// The migration gate has exactly one implementation. This entry point is used by
// `npm run db:check` on every change; `npm run release:check` calls the same function with
// the same options. Keeping two scans with different rules gave false greens on the
// cheaper gate (for example a destructive statement in post.sql).
import { runReleaseGateCheck } from '../../scripts/check-release-gate.ts'

let result = runReleaseGateCheck({ checkCandidateReviews: true })

if (result.errors.length > 0) {
  for (let error of result.errors) console.error(`migrations: ${error}`)
  process.exit(1)
}
console.log(`migration checks passed (${result.totalMigrations} migrations, ${result.lockedMigrations} locked)`)

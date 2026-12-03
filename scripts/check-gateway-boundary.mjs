import { readdirSync, readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'

const root = 'apps/web/app'
const ROLE_POOL_ALLOWLIST = [
  'apps/web/app/db/',
  'apps/web/app/jobs/',
  'apps/web/app/audit_trail/',
  'apps/web/app/auth/',
]
const offenders = []
function walk(dir) {
  for (let entry of readdirSync(dir)) {
    let path = join(dir, entry).replace(/\\/g, '/')
    if (statSync(path).isDirectory()) {
      walk(path)
      continue
    }
    if (!/\.(ts|tsx)$/.test(path)) continue
    let rawText = readFileSync(path, 'utf8')
    let text = rawText.replace(/\/\*[\s\S]*?\*\//g, ' ').replace(/(^|[^:])\/\/[^\n]*/g, '$1')
    let importsGateway =
      /(?:from\s+|import\s*\(\s*|require\s*\(\s*)['"][^'"]*gateway-client(\.ts)?['"]/.test(text)
    if (importsGateway && !path.startsWith('apps/web/app/auth/')) {
      offenders.push(`gateway-client in ${path}`)
    }
    let importsWorker =
      /(?:from\s+|import\s*\(\s*)['"][^'"]*worker-client(\.ts)?['"]/.test(text)
    if (
      importsWorker &&
      !path.startsWith('apps/web/app/jobs/') &&
      path !== 'apps/web/app/storage/upload-repository.ts' &&
      !path.endsWith('.test.ts')
    ) {
      offenders.push(`worker-client in ${path}`)
    }
    let importsSealer =
      /(?:from\s+|import\s*\(\s*)['"][^'"]*sealer-client(\.ts)?['"]/.test(text)
    if (importsSealer && !path.startsWith('apps/web/app/audit_trail/') && !path.endsWith('.test.ts')) {
      offenders.push(`sealer-client in ${path}`)
    }
    let isTestFile = path.endsWith('.test.ts') || path.endsWith('-test-helper.ts')
    let isRolePoolAllowed = ROLE_POOL_ALLOWLIST.some((prefix) => path.startsWith(prefix))
    if (!isTestFile && !isRolePoolAllowed) {
      let importsRolePool =
        /(?:from\s+|import\s*\(\s*)['"][^'"]*db\/role-pool(\.ts)?['"]/.test(text)
      if (importsRolePool) {
        offenders.push(`role-pool in ${path}`)
      }
      let importsPg =
        /(?:from\s+|import\s*\(\s*|require\s*\(\s*)['"]pg['"]/.test(text) ||
        /createRequire\s*\(/.test(text)
      if (importsPg) {
        offenders.push(`direct pg in ${path}`)
      }
    }
    if (
      (path.startsWith('apps/web/app/actions/') || path.startsWith('apps/web/app/middleware/')) &&
      !isTestFile
    ) {
      if (/oauth-test-helper/.test(text)) {
        offenders.push(`oauth-test-helper in ${path}`)
      }
      let importsUploadRepo =
        /(?:from\s+|import\s*\(\s*)['"][^'"]*upload-repository(\.ts)?['"]/.test(text)
      if (importsUploadRepo && !text.includes('runtimePlan().jobs')) {
        offenders.push(`unguarded upload-repository in ${path}`)
      }
    }
  }
}
walk(root)
if (offenders.length > 0) {
  console.error('restricted DB client imported outside allowed directory:')
  for (let path of offenders) console.error(`  ${path}`)
  process.exit(1)
}
console.log('gateway boundary passed')

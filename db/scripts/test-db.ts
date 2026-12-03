import { requireDatabaseUrl, runPgTapTests } from './lib.ts'

let url = requireDatabaseUrl()
if (!runPgTapTests(url)) process.exit(1)
console.log('database tests passed')

import * as path from 'node:path'

import { psql, recordReconciliationBaseline, repoRoot, requireDatabaseUrl } from './lib.ts'

let url = requireDatabaseUrl()
psql(url, ['-f', path.join(repoRoot, 'db', 'fixtures', 'org.sql')])
recordReconciliationBaseline(url, 'db:fixtures')
console.log('applied db/fixtures/org.sql')

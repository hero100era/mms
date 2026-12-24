import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'

import { checkBudgets, collectRefactorMetrics } from './refactor-metrics.ts'

test('collectRefactorMetrics counts patterns and excludes test files', () => {
  let tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'mms-metrics-'))
  try {
    let actionsDir = path.join(tmp, 'apps', 'web', 'app', 'actions', 'sample')
    fs.mkdirSync(actionsDir, { recursive: true })
    fs.writeFileSync(
      path.join(actionsDir, 'controller.tsx'),
      [
        'function handleMutation() {}',
        'function parseTab() {}',
        'function parseOptionalNumber() {}',
        'function formatDate() {}',
        'function statusBadgeStyle() {}',
        'requireRole(context, ["int_manager"])',
        'client.select("x").catch(() => [])',
        'client.select("y").catch(() => null)',
        'let v = x as any',
      ].join('\n'),
    )
    // Test files must be ignored
    fs.writeFileSync(
      path.join(actionsDir, 'controller.test.ts'),
      'client.select("x").catch(() => [])\nlet z = a as any\n',
    )

    let metrics = collectRefactorMetrics(tmp)
    assert.equal(metrics.catchEmptyArray, 1)
    assert.equal(metrics.catchNull, 1)
    assert.equal(metrics.totalSilentCatches, 2)
    assert.equal(metrics.inlineRequireRole, 1)
    assert.equal(metrics.asAnyNonTest, 1)
    assert.equal(metrics.handleMutationCopies, 1)
    assert.equal(metrics.parseTabCopies, 1)
    assert.equal(metrics.parseOptionalNumberCopies, 1)
    assert.equal(metrics.dateHelperCopies, 1)
    assert.equal(metrics.statusBadgeStyleCopies, 1)
    assert.equal(metrics.filesOver1000Lines, 0)

    assert.deepEqual(checkBudgets(metrics, { totalSilentCatches: 2, asAnyNonTest: 1 }), [])
    let failures = checkBudgets(metrics, { totalSilentCatches: 1 })
    assert.equal(failures.length, 1)
    assert.match(failures[0]!, /totalSilentCatches: 2 exceeds budget 1/)
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true })
  }
})

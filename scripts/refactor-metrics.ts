import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

export interface RefactorMetrics {
  catchEmptyArray: number
  catchNull: number
  totalSilentCatches: number
  softLoadCalls: number
  inlineRequireRole: number
  asAnyNonTest: number
  handleMutationCopies: number
  parseTabCopies: number
  parseOptionalNumberCopies: number
  dateHelperCopies: number
  statusBadgeStyleCopies: number
  filesOver1000Lines: number
  topFilesByLines: Array<{ file: string; lines: number }>
}

function walkFiles(dir: string, out: string[] = []): string[] {
  if (!fs.existsSync(dir)) return out
  for (let entry of fs.readdirSync(dir, { withFileTypes: true })) {
    let full = path.join(dir, entry.name)
    if (entry.isDirectory()) {
      if (entry.name === 'node_modules' || entry.name === '.git' || entry.name === 'dist') continue
      walkFiles(full, out)
    } else {
      out.push(full)
    }
  }
  return out
}

export function collectRefactorMetrics(rootDir: string): RefactorMetrics {
  let appDir = path.join(rootDir, 'apps', 'web', 'app')
  let files = walkFiles(appDir).filter(
    (f) => /\.(ts|tsx)$/.test(f) && !f.endsWith('.test.ts') && !f.endsWith('.test.tsx'),
  )

  let catchEmptyArray = 0
  let catchNull = 0
  let softLoadCalls = 0
  let inlineRequireRole = 0
  let asAnyNonTest = 0
  let handleMutationCopies = 0
  let parseTabCopies = 0
  let parseOptionalNumberCopies = 0
  let dateHelperCopies = 0
  let statusBadgeStyleCopies = 0
  let fileLineCounts: Array<{ file: string; lines: number }> = []

  for (let full of files) {
    let rel = path.relative(rootDir, full).replace(/\\/g, '/')
    let text = fs.readFileSync(full, 'utf8')
    let lines = text.split('\n').length
    fileLineCounts.push({ file: rel, lines })

    let inActions = rel.startsWith('apps/web/app/actions/')
    if (inActions) {
      catchEmptyArray += (text.match(/\.catch\(\(\)\s*=>\s*\[\]\)/g) || []).length
      catchNull += (text.match(/\.catch\(\(\)\s*=>\s*null\)/g) || []).length
    }
    softLoadCalls += (text.match(/\bsoftLoad\(/g) || []).length
    inlineRequireRole += (text.match(/requireRole\(context,\s*\[/g) || []).length
    asAnyNonTest += (text.match(/\bas any\b/g) || []).length
    handleMutationCopies += (text.match(/\bfunction handleMutation\b/g) || []).length
    parseTabCopies += (text.match(/\bfunction parseTab\b/g) || []).length
    parseOptionalNumberCopies += (text.match(/\bfunction parseOptionalNumber\b/g) || []).length
    dateHelperCopies += (
      text.match(/\bfunction (fmtDate|formatDate|formatDateShort|formatDateCell|fmtDateTime)\b/g) || []
    ).length
    statusBadgeStyleCopies += (text.match(/\bfunction statusBadgeStyle\b/g) || []).length
  }

  fileLineCounts.sort((a, b) => b.lines - a.lines)
  let filesOver1000Lines = fileLineCounts.filter((x) => x.lines > 1000).length

  return {
    catchEmptyArray,
    catchNull,
    totalSilentCatches: catchEmptyArray + catchNull,
    softLoadCalls,
    inlineRequireRole,
    asAnyNonTest,
    handleMutationCopies,
    parseTabCopies,
    parseOptionalNumberCopies,
    dateHelperCopies,
    statusBadgeStyleCopies,
    filesOver1000Lines,
    topFilesByLines: fileLineCounts.slice(0, 15),
  }
}

export function checkBudgets(
  metrics: RefactorMetrics,
  budgets: Partial<Record<keyof RefactorMetrics, number>>,
): string[] {
  let failures: string[] = []
  for (let [key, max] of Object.entries(budgets)) {
    if (typeof max !== 'number') continue
    let actual = metrics[key as keyof RefactorMetrics]
    if (typeof actual === 'number' && actual > max) {
      failures.push(`${key}: ${actual} exceeds budget ${max}`)
    }
  }
  return failures
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url))

if (isMain) {
  let rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
  let metrics = collectRefactorMetrics(rootDir)
  console.log(JSON.stringify(metrics, null, 2))

  let maxIdx = process.argv.indexOf('--max')
  if (maxIdx !== -1) {
    let raw = process.argv[maxIdx + 1]
    if (!raw) {
      console.error('Missing JSON argument after --max')
      process.exit(2)
    }
    let budgets = JSON.parse(raw) as Partial<Record<keyof RefactorMetrics, number>>
    let failures = checkBudgets(metrics, budgets)
    if (failures.length > 0) {
      console.error('Refactor metric budget exceeded:\n' + failures.map((f) => `  - ${f}`).join('\n'))
      process.exit(1)
    }
  }
}

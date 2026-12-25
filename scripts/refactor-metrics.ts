import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

export interface RefactorMetrics {
  catchEmptyArray: number
  catchNull: number
  totalSilentCatches: number
  softLoadCalls: number
  softLoadValueWithoutLabels: number
  degradedLabelsUnrendered: number
  identicalDuplicateFunctions: number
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

function countSoftLoadValueWithoutLabels(text: string): number {
  let count = 0
  let needle = 'softLoadValue('
  let idx = 0
  while (true) {
    idx = text.indexOf(needle, idx)
    if (idx === -1) break
    let prev = idx > 0 ? text[idx - 1] : ''
    if (/[A-Za-z0-9_$]/.test(prev)) {
      idx += needle.length
      continue
    }
    let pos = idx + needle.length
    let depth = 1
    let inStr: string | null = null
    let escape = false
    let commas = 0
    while (pos < text.length && depth > 0) {
      let ch = text[pos]!
      if (inStr) {
        if (escape) escape = false
        else if (ch === '\\') escape = true
        else if (ch === inStr) inStr = null
      } else {
        if (ch === "'" || ch === '"' || ch === '`') inStr = ch
        else if (ch === '(' || ch === '[' || ch === '{') depth += 1
        else if (ch === ')' || ch === ']' || ch === '}') {
          depth -= 1
          if (depth === 0) break
        } else if (ch === ',' && depth === 1) {
          commas += 1
        }
      }
      pos += 1
    }
    if (commas < 4) count += 1
    idx = pos + 1
  }
  return count
}

function extractTopLevelFunctions(text: string): Array<{ name: string; normBody: string }> {
  let out: Array<{ name: string; normBody: string }> = []
  let re = /^(?:export\s+)?(?:async\s+)?function\s+([A-Za-z0-9_]+)\s*\(/gm
  let m: RegExpExecArray | null
  while ((m = re.exec(text)) !== null) {
    let name = m[1]!
    // Find opening brace of function body after parameter list
    let pos = re.lastIndex
    let parenDepth = 1
    while (pos < text.length && parenDepth > 0) {
      let ch = text[pos]!
      if (ch === '(') parenDepth += 1
      else if (ch === ')') parenDepth -= 1
      pos += 1
    }
    let braceStart = text.indexOf('{', pos)
    if (braceStart === -1) continue
    let braceDepth = 1
    let p2 = braceStart + 1
    let inStr: string | null = null
    let escape = false
    while (p2 < text.length && braceDepth > 0) {
      let ch = text[p2]!
      if (inStr) {
        if (escape) escape = false
        else if (ch === '\\') escape = true
        else if (ch === inStr) inStr = null
      } else {
        if (ch === "'" || ch === '"' || ch === '`') inStr = ch
        else if (ch === '{') braceDepth += 1
        else if (ch === '}') braceDepth -= 1
      }
      p2 += 1
    }
    let body = text.slice(braceStart, p2)
    let normBody = body.replace(/\/\/.*$/gm, '').replace(/\s+/g, ' ').trim()
    if (normBody.length >= 80) {
      out.push({ name, normBody })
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
  let softLoadValueWithoutLabels = 0
  let degradedLabelsUnrendered = 0
  let fnBodies = new Map<string, Set<string>>()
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
    if (rel !== 'apps/web/app/lib/load.ts') {
      softLoadValueWithoutLabels += countSoftLoadValueWithoutLabels(text)
    }
    for (let fn of extractTopLevelFunctions(text)) {
      let key = `${fn.name}::${fn.normBody}`
      let set = fnBodies.get(key) ?? new Set<string>()
      set.add(rel)
      fnBodies.set(key, set)
    }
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
  // Verify shared Document shell renders DegradedBanner from request-scoped degraded labels
  let docPath = path.join(rootDir, 'apps', 'web', 'app', 'actions', 'document.tsx')
  let docHasBanner = fs.existsSync(docPath) && fs.readFileSync(docPath, 'utf8').includes('<DegradedBanner')
  if (!docHasBanner) {
    degradedLabelsUnrendered = files.filter((f) => fs.readFileSync(f, 'utf8').includes('softLoadValue(')).length
  }
  let identicalDuplicateFunctions = 0
  for (let filesSet of fnBodies.values()) {
    if (filesSet.size >= 2) identicalDuplicateFunctions += filesSet.size - 1
  }

  return {
    catchEmptyArray,
    catchNull,
    totalSilentCatches: catchEmptyArray + catchNull,
    softLoadCalls,
    softLoadValueWithoutLabels,
    degradedLabelsUnrendered,
    identicalDuplicateFunctions,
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

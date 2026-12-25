/**
 * Verifies that `packages/pgrst-client/src/types/{views,rpcs}.ts` do not drift
 * from the live PostgreSQL `api` schema (views, columns, RPCs, parameter names,
 * parameter types, all overloads, and reviewed optional-parameter omissions)
 * without overwriting hand-authored TypeScript union types or JSONB payload interfaces.
 *
 * Usage: DATABASE_URL=postgresql://... node scripts/check-pgrst-types.ts
 */
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

export interface DbRpcParam {
  name: string
  pgType: string
  required: boolean
}

export interface DbRpcOverload {
  params: DbRpcParam[]
}

export interface DbCatalog {
  views: Record<string, string[]>
  rpcs: Record<string, DbRpcOverload[]>
}

export interface TsRpcArg {
  name: string
  optional: boolean
  tsType: string
}

export interface TsRpcEntry {
  rpcName: string
  args: TsRpcArg[]
}

/**
 * Explicitly reviewed optional DB parameters intentionally omitted from ApiRpcs
 * (e.g., server-defaulted caller identity or legacy optional concurrency params).
 * Any omitted optional DB parameter NOT listed here fails the contract check so
 * accidental schema drift cannot hide behind warnings.
 */
export const REVIEWED_OMITTED_OPTIONAL_PARAMS: Readonly<Record<string, readonly string[]>> = {
  staff_assignments: ['p_user_id'],
  assignable_roles: ['p_user_id'],
  external_user_memberships: ['p_user_id'],
  org_unit_update: ['p_expected_row_version'],
  ship_set_responsible_office: ['p_expected_row_version'],
  organization_update: ['p_expected_row_version'],
  staff_matrix_save: ['p_expected_row_version'],
  training_module_upsert: ['p_prerequisite_module_codes'],
  job_checklist_entry_upsert: ['p_clear_finding'],
  job_checklist_section_batch_result: ['p_expected_row_version'],
  checklist_template_upsert: ['p_expected_row_version'],
  checklist_section_upsert: ['p_expected_row_version'],
  checklist_item_upsert: ['p_expected_row_version'],
  survey_extension_grant: ['p_expected_row_version'],
  survey_cycle_harmonise_apply: ['p_expected_row_version'],
}

function queryDbCatalog(databaseUrl: string): DbCatalog {
  let sql = `
    with view_cols as (
      select table_name, jsonb_agg(column_name order by ordinal_position) as cols
        from information_schema.columns
       where table_schema = 'api'
       group by table_name
    ),
    rpc_defs as (
      select
        p.proname as name,
        coalesce(
          (
            select jsonb_agg(
              jsonb_build_object(
                'name', arg_name,
                'pgType', format_type(
                  case
                    when p.proallargtypes is not null then p.proallargtypes[idx]
                    else p.proargtypes[idx - 1]
                  end,
                  null
                ),
                'required', (idx <= (p.pronargs - p.pronargdefaults))
              )
              order by idx
            )
              from unnest(p.proargnames) with ordinality as t(arg_name, idx)
             where (p.proargmodes is null or p.proargmodes[idx] in ('i', 'b', 'v'))
               and arg_name is not null and arg_name <> ''
          ),
          '[]'::jsonb
        ) as params
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'api'
       and p.prokind = 'f'
    )
    select jsonb_build_object(
      'views', coalesce((select jsonb_object_agg(table_name, cols) from view_cols), '{}'::jsonb),
      'rpcs', coalesce(
        (
          select jsonb_object_agg(name, overloads)
          from (
            select
              name,
              jsonb_agg(
                jsonb_build_object('params', params)
                order by jsonb_array_length(params) desc
              ) as overloads
              from rpc_defs
             group by name
          ) d
        ),
        '{}'::jsonb
      )
    )::text;
  `
  let out = execFileSync('psql', [databaseUrl, '-At', '-v', 'ON_ERROR_STOP=1', '-c', sql], {
    encoding: 'utf8',
    maxBuffer: 16 * 1024 * 1024,
  })
  return JSON.parse(out.trim()) as DbCatalog
}

function extractBraceBlock(source: string, headerRegex: RegExp): string {
  let match = headerRegex.exec(source)
  if (!match) {
    throw new Error(`Could not find block matching ${headerRegex}`)
  }
  let start = source.indexOf('{', match.index)
  let depth = 0
  for (let i = start; i < source.length; i++) {
    let ch = source[i]
    if (ch === '{') depth++
    else if (ch === '}') {
      depth--
      if (depth === 0) return source.slice(start + 1, i)
    }
  }
  throw new Error(`Unclosed brace block for ${headerRegex}`)
}

export function parseInterfaceFields(source: string, interfaceName: string): string[] | null {
  let re = new RegExp(`export\\s+interface\\s+${interfaceName}\\s*(?:extends\\s+[^{]+)?\\{`)
  let match = re.exec(source)
  if (!match) return null
  let block = extractBraceBlock(source, re)
  let fields: string[] = []
  let depth = 0
  for (let line of block.split('\n')) {
    let trimmed = line.trim()
    if (depth === 0) {
      let m = /^([a-zA-Z_][a-zA-Z0-9_]*)\??\s*:/.exec(trimmed)
      if (m) fields.push(m[1]!)
    }
    for (let ch of trimmed) {
      if (ch === '{') depth++
      else if (ch === '}') depth = Math.max(0, depth - 1)
    }
  }
  return fields
}

export function parseApiViews(viewsSource: string): Array<{ viewName: string; rowType: string }> {
  let block = extractBraceBlock(viewsSource, /export\s+interface\s+ApiViews\s*\{/)
  let entries: Array<{ viewName: string; rowType: string }> = []
  for (let line of block.split('\n')) {
    let m = /^\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*:\s*([A-Za-z0-9_]+)/.exec(line)
    if (m) entries.push({ viewName: m[1]!, rowType: m[2]! })
  }
  return entries
}

export function parseApiRpcs(rpcsSource: string): TsRpcEntry[] {
  let block = extractBraceBlock(rpcsSource, /export\s+interface\s+ApiRpcs\s*\{/)
  let entries: TsRpcEntry[] = []
  let lines = block.split('\n')
  let depth = 0
  let currentRpc: string | null = null
  let inArgs = false
  let argsDepth = 0
  let currentArgs: TsRpcArg[] = []

  const stripTrailingPunct = (raw: string): string =>
    raw.replace(/\/\/.*$/, '').trim().replace(/[;,]$/, '').trim()

  for (let rawLine of lines) {
    let line = rawLine.trim()
    if (!line || line.startsWith('//')) continue

    if (depth === 0) {
      let rpcMatch = /^([a-zA-Z_][a-zA-Z0-9_]*)\s*:\s*\{/.exec(line)
      if (rpcMatch) {
        currentRpc = rpcMatch[1]!
        currentArgs = []
        inArgs = false
      }
    } else if (currentRpc && depth === 1 && /^args\s*:\s*\{/.test(line)) {
      if (line.includes('}')) {
        let inside = line.slice(line.indexOf('{') + 1, line.lastIndexOf('}'))
        for (let part of inside.split(/[;,]/)) {
          let pm = /^\s*([a-zA-Z_][a-zA-Z0-9_]*)(\?)?\s*:\s*(.+)$/.exec(part.trim())
          if (pm) {
            currentArgs.push({
              name: pm[1]!,
              optional: Boolean(pm[2]),
              tsType: stripTrailingPunct(pm[3]!),
            })
          }
        }
      } else {
        inArgs = true
        argsDepth = 2
      }
    } else if (inArgs && depth === argsDepth) {
      let pm = /^([a-zA-Z_][a-zA-Z0-9_]*)(\?)?\s*:\s*(.*)$/.exec(line)
      if (pm) {
        currentArgs.push({
          name: pm[1]!,
          optional: Boolean(pm[2]),
          tsType: stripTrailingPunct(pm[3]!),
        })
      } else if (line.startsWith('|') && currentArgs.length > 0) {
        let prev = currentArgs[currentArgs.length - 1]!
        let cont = stripTrailingPunct(line.slice(1).trim())
        prev.tsType = prev.tsType ? `${prev.tsType} | ${cont}` : cont
      }
    }

    for (let ch of line) {
      if (ch === '{') depth++
      else if (ch === '}') {
        depth = Math.max(0, depth - 1)
        if (inArgs && depth < argsDepth) inArgs = false
        if (currentRpc && depth === 0) {
          entries.push({ rpcName: currentRpc, args: currentArgs })
          currentRpc = null
        }
      }
    }
  }
  return entries
}

function stripNullish(tsType: string): string {
  return tsType
    .split('|')
    .map((part) => part.trim())
    .filter((part) => part !== 'null' && part !== 'undefined' && part.length > 0)
    .join(' | ')
}

function isTsArrayType(base: string): boolean {
  return (
    base.endsWith('[]') ||
    /^readonly\s+.+\[\]$/.test(base) ||
    /^(?:Readonly)?Array<.+>$/.test(base) ||
    base === 'unknown' ||
    base === 'any'
  )
}

function isTsStringLike(base: string): boolean {
  if (base === 'string' || base === 'unknown' || base === 'any') return true
  // String literal unions like 'A' | 'B' | 'C' or named string enum aliases (PascalCase)
  let parts = base.split('|').map((p) => p.trim())
  return parts.every(
    (p) =>
      p === 'string' ||
      /^['"][^'"]*['"]$/.test(p) ||
      /^[A-Z][A-Za-z0-9_]*$/.test(p),
  )
}

function isTsNumberLike(base: string, allowString = false): boolean {
  if (base === 'number' || base === 'unknown' || base === 'any') return true
  let parts = base.split('|').map((p) => p.trim())
  return parts.every(
    (p) =>
      p === 'number' ||
      /^\d+$/.test(p) ||
      (allowString && p === 'string'),
  )
}

/**
 * Checks whether a PostgreSQL `format_type()` string is compatible with a
 * declared TypeScript argument type in `ApiRpcs`.
 */
export function isPgTypeCompatibleWithTsType(pgType: string, tsType: string): boolean {
  let pg = pgType.trim().toLowerCase()
  let base = stripNullish(tsType)
  if (!base || base === 'unknown' || base === 'any') return true

  // PostgreSQL array types (e.g. text[], uuid[], integer[], jsonb[])
  if (pg.endsWith('[]')) {
    if (!isTsArrayType(base)) return false
    let elemPg = pg.slice(0, -2)
    let elemTs = base
      .replace(/^readonly\s+/, '')
      .replace(/\[\]$/, '')
      .replace(/^(?:Readonly)?Array<(.+)>$/, '$1')
      .trim()
      .replace(/^\((.+)\)$/, '$1')
    return isPgTypeCompatibleWithTsType(elemPg, elemTs)
  }

  if (pg === 'boolean') {
    return base === 'boolean' || base === 'true' || base === 'false'
  }

  if (pg === 'integer' || pg === 'smallint' || pg === 'real' || pg === 'double precision') {
    return isTsNumberLike(base, false)
  }

  if (pg === 'bigint' || pg === 'numeric' || pg.startsWith('numeric(')) {
    return isTsNumberLike(base, true)
  }

  if (pg === 'json' || pg === 'jsonb') {
    // Reject bare primitives that cannot represent arbitrary JSONB objects/arrays unless explicitly unioned
    if (base === 'boolean' || base === 'number') return false
    return true
  }

  if (
    pg === 'text' ||
    pg === 'uuid' ||
    pg === 'date' ||
    pg === 'inet' ||
    pg === 'citext' ||
    pg === 'bytea' ||
    pg === 'character varying' ||
    pg.startsWith('character') ||
    pg.startsWith('timestamp') ||
    pg.startsWith('time ') ||
    pg === 'time' ||
    pg === 'tstzrange' ||
    pg === 'daterange' ||
    pg.includes('.') // schema-qualified enum/domain (e.g. core.*_enum)
  ) {
    return isTsStringLike(base)
  }

  return true
}

export function validateCatalog(
  catalog: DbCatalog,
  viewsSource: string,
  rpcsSource: string,
  reviewedOmittedOptional: Readonly<Record<string, readonly string[]>> = REVIEWED_OMITTED_OPTIONAL_PARAMS,
): { errors: string[]; viewCount: number; rpcCount: number } {
  let errors: string[] = []
  let apiViews = parseApiViews(viewsSource)
  for (let { viewName, rowType } of apiViews) {
    let dbCols = catalog.views[viewName]
    if (!dbCols) {
      errors.push(`View api.${viewName} is declared in ApiViews but does not exist in DB`)
      continue
    }
    let dbColSet = new Set(dbCols)
    let tsFields = parseInterfaceFields(viewsSource, rowType)
    if (tsFields) {
      let tsFieldSet = new Set(tsFields)
      for (let field of tsFields) {
        if (!dbColSet.has(field)) {
          errors.push(`View api.${viewName} (${rowType}) declares column '${field}' missing from DB`)
        }
      }
      for (let col of dbCols) {
        if (!tsFieldSet.has(col)) {
          errors.push(`View api.${viewName} (${rowType}) is missing DB column '${col}' in TypeScript`)
        }
      }
    }
  }

  let apiRpcs = parseApiRpcs(rpcsSource)
  for (let { rpcName, args } of apiRpcs) {
    let overloads = catalog.rpcs[rpcName]
    if (!overloads || overloads.length === 0) {
      errors.push(`RPC api.${rpcName} is declared in ApiRpcs but does not exist in DB`)
      continue
    }

    let tsArgMap = new Map(args.map((a) => [a.name, a]))
    let allowedOmitted = new Set(reviewedOmittedOptional[rpcName] ?? [])
    let allDbParamNames = new Set(overloads.flatMap((ov) => ov.params.map((p) => p.name)))

    // Every TS arg must exist on at least one DB overload
    for (let arg of args) {
      if (!allDbParamNames.has(arg.name)) {
        errors.push(`RPC api.${rpcName} declares arg '${arg.name}' missing from all DB overloads`)
      }
    }

    // Validate EVERY DB overload (required params, argument types, and reviewed optional omissions)
    overloads.forEach((ov, ovIdx) => {
      let ovLabel = overloads.length > 1 ? ` (overload #${ovIdx + 1})` : ''
      for (let param of ov.params) {
        let tsArg = tsArgMap.get(param.name)
        if (!tsArg) {
          if (param.required) {
            errors.push(
              `RPC api.${rpcName}${ovLabel} is missing required DB parameter '${param.name}' (${param.pgType}) in ApiRpcs`,
            )
          } else if (!allowedOmitted.has(param.name)) {
            errors.push(
              `RPC api.${rpcName}${ovLabel} omits optional DB parameter '${param.name}' (${param.pgType}) not listed in REVIEWED_OMITTED_OPTIONAL_PARAMS`,
            )
          }
          continue
        }
        if (!isPgTypeCompatibleWithTsType(param.pgType, tsArg.tsType)) {
          errors.push(
            `RPC api.${rpcName}${ovLabel} arg '${param.name}' has incompatible type: DB is '${param.pgType}' but ApiRpcs declares '${tsArg.tsType}'`,
          )
        }
      }
    })
  }

  // F-18: Reverse DB -> TS RPC validation so new api.* DB RPCs cannot escape ApiRpcs typing
  let tsRpcSet = new Set(apiRpcs.map((r) => r.rpcName))
  for (let dbRpcName of Object.keys(catalog.rpcs).sort()) {
    if (!tsRpcSet.has(dbRpcName)) {
      errors.push(
        `RPC api.${dbRpcName} exists in DB but is missing from ApiRpcs in packages/pgrst-client/src/types/rpcs.ts`,
      )
    }
  }

  return { errors, viewCount: apiViews.length, rpcCount: apiRpcs.length }
}

function main() {
  let databaseUrl = process.env.DATABASE_URL
  if (!databaseUrl) {
    console.error('DATABASE_URL is required to run check-pgrst-types.ts')
    process.exit(1)
  }

  let catalog = queryDbCatalog(databaseUrl)
  let viewsSource = readFileSync(resolve('packages/pgrst-client/src/types/views.ts'), 'utf8')
  let rpcsSource = readFileSync(resolve('packages/pgrst-client/src/types/rpcs.ts'), 'utf8')

  let { errors, viewCount, rpcCount } = validateCatalog(catalog, viewsSource, rpcsSource)
  if (errors.length > 0) {
    console.error(`PostgREST contract drift detected (${errors.length} error(s)):`)
    for (let err of errors) console.error(`  - ${err}`)
    process.exit(1)
  }

  console.log(`PostgREST contract check passed: ${viewCount} views and ${rpcCount} RPCs match live DB schema.`)
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  main()
}

/**
 * Verifies that `packages/pgrst-client/src/types/{views,rpcs}.ts` do not drift
 * from the live PostgreSQL `api` schema (views, columns, RPCs, and parameter names)
 * without overwriting hand-authored TypeScript union types or JSONB payload interfaces.
 *
 * Usage: DATABASE_URL=postgresql://... node scripts/check-pgrst-types.ts
 */
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'

interface DbRpcOverload {
  params: string[]
  requiredParams: string[]
}

interface DbCatalog {
  views: Record<string, string[]>
  rpcs: Record<string, DbRpcOverload[]>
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
            select jsonb_agg(arg_name order by idx)
              from unnest(p.proargnames) with ordinality as t(arg_name, idx)
             where (p.proargmodes is null or p.proargmodes[idx] in ('i', 'b', 'v'))
               and arg_name is not null and arg_name <> ''
          ),
          '[]'::jsonb
        ) as params,
        coalesce(
          (
            select jsonb_agg(arg_name order by idx)
              from unnest(p.proargnames) with ordinality as t(arg_name, idx)
             where (p.proargmodes is null or p.proargmodes[idx] in ('i', 'b', 'v'))
               and idx <= (p.pronargs - p.pronargdefaults)
               and arg_name is not null and arg_name <> ''
          ),
          '[]'::jsonb
        ) as required_params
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
                jsonb_build_object('params', params, 'requiredParams', required_params)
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

function parseInterfaceFields(source: string, interfaceName: string): string[] | null {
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
      if (m) fields.push(m[1])
    }
    for (let ch of trimmed) {
      if (ch === '{') depth++
      else if (ch === '}') depth = Math.max(0, depth - 1)
    }
  }
  return fields
}

function parseApiViews(viewsSource: string): Array<{ viewName: string; rowType: string }> {
  let block = extractBraceBlock(viewsSource, /export\s+interface\s+ApiViews\s*\{/)
  let entries: Array<{ viewName: string; rowType: string }> = []
  for (let line of block.split('\n')) {
    let m = /^\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*:\s*([A-Za-z0-9_]+)/.exec(line)
    if (m) entries.push({ viewName: m[1], rowType: m[2] })
  }
  return entries
}

function parseApiRpcs(rpcsSource: string): Array<{ rpcName: string; args: string[] }> {
  let block = extractBraceBlock(rpcsSource, /export\s+interface\s+ApiRpcs\s*\{/)
  let entries: Array<{ rpcName: string; args: string[] }> = []
  let lines = block.split('\n')
  let depth = 0
  let currentRpc: string | null = null
  let inArgs = false
  let argsDepth = 0
  let currentArgs: string[] = []

  for (let rawLine of lines) {
    let line = rawLine.trim()
    if (!line || line.startsWith('//')) continue

    if (depth === 0) {
      let rpcMatch = /^([a-zA-Z_][a-zA-Z0-9_]*)\s*:\s*\{/.exec(line)
      if (rpcMatch) {
        currentRpc = rpcMatch[1]
        currentArgs = []
        inArgs = false
      }
    } else if (currentRpc && depth === 1 && /^args\s*:\s*\{/.test(line)) {
      if (line.includes('}')) {
        // Inline args: { p_a: string; p_b?: number } or Record<string, never>
        let inside = line.slice(line.indexOf('{') + 1, line.lastIndexOf('}'))
        for (let part of inside.split(/[;,]/)) {
          let pm = /^\s*([a-zA-Z_][a-zA-Z0-9_]*)\??\s*:/.exec(part)
          if (pm) currentArgs.push(pm[1])
        }
      } else {
        inArgs = true
        argsDepth = 2
      }
    } else if (inArgs && depth === argsDepth) {
      let pm = /^([a-zA-Z_][a-zA-Z0-9_]*)\??\s*:/.exec(line)
      if (pm) currentArgs.push(pm[1])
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

function main() {
  let databaseUrl = process.env.DATABASE_URL
  if (!databaseUrl) {
    console.error('DATABASE_URL is required to run check-pgrst-types.ts')
    process.exit(1)
  }

  let catalog = queryDbCatalog(databaseUrl)
  let viewsSource = readFileSync(resolve('packages/pgrst-client/src/types/views.ts'), 'utf8')
  let rpcsSource = readFileSync(resolve('packages/pgrst-client/src/types/rpcs.ts'), 'utf8')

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
    let tsArgSet = new Set(args)
    let matchesOverload = overloads.some((ov) => {
      let dbParamSet = new Set(ov.params)
      return (
        args.every((arg) => dbParamSet.has(arg)) &&
        ov.requiredParams.every((req) => tsArgSet.has(req))
      )
    })
    if (!matchesOverload) {
      let primary = overloads[0]!
      let dbParamSet = new Set(primary.params)
      for (let arg of args) {
        if (!dbParamSet.has(arg)) {
          errors.push(`RPC api.${rpcName} declares arg '${arg}' missing from DB function`)
        }
      }
      for (let reqParam of primary.requiredParams) {
        if (!tsArgSet.has(reqParam)) {
          errors.push(`RPC api.${rpcName} is missing required DB parameter '${reqParam}' in ApiRpcs`)
        }
      }
    } else {
      let allDbParams = new Set(overloads.flatMap((ov) => ov.params))
      for (let dbParam of allDbParams) {
        if (!tsArgSet.has(dbParam)) {
          console.warn(`  [warn] RPC api.${rpcName} omits optional DB parameter '${dbParam}' in ApiRpcs`)
        }
      }
    }
  }

  if (errors.length > 0) {
    console.error(`PostgREST contract drift detected (${errors.length} issue(s)):`)
    for (let err of errors) console.error(`  - ${err}`)
    process.exit(1)
  }

  console.log(
    `PostgREST contract check passed: ${apiViews.length} views and ${apiRpcs.length} RPCs match live DB schema.`,
  )
}

main()

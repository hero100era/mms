import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import * as fs from 'node:fs'
import * as os from 'node:os'
import * as path from 'node:path'
import { describe, it } from 'node:test'

const repoRoot = path.resolve(import.meta.dirname, '..')

function fixture(): string {
  let root = fs.mkdtempSync(path.join(os.tmpdir(), 'mms-lint-'))
  let db = path.join(root, 'db')
  fs.mkdirSync(path.join(db, 'bootstrap'), { recursive: true })
  fs.mkdirSync(path.join(db, 'src'), { recursive: true })
  fs.mkdirSync(path.join(db, 'migrations', '20260101T000000Z_fixture'), { recursive: true })
  fs.copyFileSync(
    path.join(repoRoot, 'db', 'bootstrap', '02_schemas.sql'),
    path.join(db, 'bootstrap', '02_schemas.sql'),
  )
  fs.copyFileSync(path.join(repoRoot, 'db', 'schemas.txt'), path.join(db, 'schemas.txt'))
  for (let schema of fs.readdirSync(path.join(repoRoot, 'db', 'src'))) {
    let source = path.join(repoRoot, 'db', 'src', schema)
    let target = path.join(db, 'src', schema)
    if (fs.statSync(source).isDirectory()) fs.cpSync(source, target, { recursive: true })
    else fs.copyFileSync(source, target)
  }
  return db
}

function lint(dbDir: string): { status: number | null; output: string } {
  let res = spawnSync(
    process.execPath,
    [path.join(repoRoot, 'db', 'scripts', 'lint-schema.ts')],
    {
      cwd: repoRoot,
      env: { ...process.env, MMS_LINT_DB_DIR: dbDir },
      encoding: 'utf8',
    },
  )
  return { status: res.status, output: `${res.stdout}${res.stderr}` }
}

describe('schema lint covers the reviewed migration history', () => {
  it('passes an unchanged fixture', () => {
    let db = fixture()
    try {
      let result = lint(db)
      assert.equal(result.status, 0, result.output)
    } finally {
      fs.rmSync(path.dirname(db), { recursive: true, force: true })
    }
  })

  it('rejects SERIAL introduced by a migration', () => {
    let db = fixture()
    try {
      fs.writeFileSync(
        path.join(db, 'migrations', '20260101T000000Z_fixture', 'schema.sql'),
        'create table public.bad (id serial primary key);\n',
      )
      let result = lint(db)
      assert.equal(result.status, 1)
      assert.match(result.output, /forbidden SERIAL/)
    } finally {
      fs.rmSync(path.dirname(db), { recursive: true, force: true })
    }
  })

  it('rejects a SECURITY DEFINER function without SET search_path', () => {
    let db = fixture()
    try {
      fs.writeFileSync(
        path.join(db, 'migrations', '20260101T000000Z_fixture', 'schema.sql'),
        `create function public.bad() returns boolean language plpgsql security definer as $$
begin return true; end;
$$;\n`,
      )
      let result = lint(db)
      assert.equal(result.status, 1)
      assert.match(result.output, /SECURITY DEFINER without SET search_path/)
    } finally {
      fs.rmSync(path.dirname(db), { recursive: true, force: true })
    }
  })
})

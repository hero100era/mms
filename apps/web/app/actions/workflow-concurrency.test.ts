import assert from 'node:assert/strict'
import { after, before, describe, it } from 'remix/test'
import { createHash, randomUUID } from 'node:crypto'
import { Pool } from 'pg'

// R2.2 required test: two independent PostgreSQL connections attempt the first
// revision of the SAME logical document concurrently. The unique logical-document
// constraint plus the row lock must produce one document with revisions 1 and 2,
// never two documents or a duplicate revision.
const adminUrl =
  process.env.MMS_TEST_DATABASE_URL ??
  process.env.DATABASE_URL ??
  'postgresql://postgres@127.0.0.1:5432/mms_acceptance'

const ORG = 'f3333333-0000-0000-0000-000000000001'
const SHIP = 'f3333333-0000-0000-0000-000000000010'
const USER = 'f3333333-0000-0000-0000-000000000031'
const REQUEST = 'f3333333-0000-0000-0000-000000000020'

function digest(text: string): Buffer {
  return createHash('sha256').update(text).digest()
}

describe('R2.2 concurrent first revision', () => {
  let pool: Pool

  before(async () => {
    pool = new Pool({ connectionString: adminUrl, max: 8 })
    // Committed fixtures: both connections must see the same request row.
    await pool.query(
      `insert into party.organization (id, name, org_type, status)
       values ($1, 'Concurrency Shipping', 'company', 'active')
       on conflict (id) do nothing`,
      [ORG],
    )
    await pool.query(
      `with ins_ship as (
  insert into fleet.ship (id, imo_number, name, flag_code, gross_tonnage, build_year, status)
  values
    ($1, '9123776', 'MV Concurrency', 'PA', 30000, 2020, 'in_service')
       on conflict (id) do nothing
  returning id
)
insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary)
select id, 'BC', 'BC', true from ins_ship
on conflict (ship_id, type_iacs, type_mms) do nothing`,
      [SHIP],
    )
    await pool.query(
      `insert into iam.app_user (id, kind, display_name, email, status)
       values ($1, 'external', 'Concurrency Requester', 'concurrency@example.com', 'active')
       on conflict (id) do nothing`,
      [USER],
    )
    await pool.query(
      `insert into iam.org_membership (user_id, user_kind, org_id, member_role, granted_by)
       values ($1, 'external', $2, 'requester', '00000000-0000-0000-0000-000000000001')
       on conflict do nothing`,
      [USER, ORG],
    )
    await pool.query('delete from core.upload where entity_id = $1', [REQUEST])
    await pool.query(
      `delete from core.document_version
        where document_id in (select id from core.document where entity_id = $1)`,
      [REQUEST],
    )
    await pool.query('delete from core.document where entity_id = $1', [REQUEST])
    await pool.query('delete from survey.survey_request where id = $1', [REQUEST])
    await pool.query(
      `insert into survey.survey_request (id, request_no, ship_id, org_id, office_unit_id, port_name, survey_types)
       values ($1, 'CONC-1', $2, $3, (select id from core.org_unit where code = 'SHA'), 'Shanghai', array['annual_hull'])`,
      [REQUEST, SHIP, ORG],
    )
  })

  after(async () => {
    await pool.query('delete from core.upload where entity_id = $1', [REQUEST])
    await pool.query(
      `delete from core.document_version
        where document_id in (select id from core.document where entity_id = $1)`,
      [REQUEST],
    )
    await pool.query('delete from core.document where entity_id = $1', [REQUEST])
    await pool.query('delete from survey.survey_request where id = $1', [REQUEST])
    await pool.query('delete from iam.org_membership where user_id = $1', [USER])
    await pool.query('delete from iam.app_user where id = $1', [USER])
    await pool.query('delete from fleet.ship where id = $1', [SHIP])
    await pool.query('delete from party.organization where id = $1', [ORG])
    await pool.end()
  })

  it('two independent connections create one logical document with revisions 1 and 2', async () => {
    let a = await pool.connect()
    let b = await pool.connect()
    try {
      let run = async (client: typeof a, label: string) => {
        await client.query('begin')
        try {
          await client.query(
            `select set_config('request.jwt.claims', jsonb_build_object(
               'sub', $1::text, 'role', 'ext_user',
               'sid', 'f3333333-0000-0000-0000-000000000099')::text, true)`,
            [USER],
          )
          let uploadId = randomUUID()
          let quarantinePath = `quarantine/concurrency/${uploadId}/${label}.pdf`
          await client.query(
            `insert into core.upload (
               id, entity_type, entity_id, doc_type, file_name, mime_type,
               byte_size, sha256, quarantine_path, upload_state, expires_at, finalize_lease_expires_at, created_by
             ) values (
               $1, 'survey_request', $2, 'specification', $3, 'application/pdf',
               1024, $4, $5, 'finalizing', now() + interval '1 hour', now() + interval '15 minutes', $6
             )`,
            [uploadId, REQUEST, `${label}.pdf`, digest(label), quarantinePath, USER],
          )
          let result = await client.query<{ id: string }>(
            `select api.document_create_version(
               'survey_request', $1, 'specification', 'Concurrent spec', $2,
               'application/pdf', 1024, $3, $4, $5) as id`,
            [REQUEST, `${label}.pdf`, digest(label), quarantinePath, uploadId],
          )
          await client.query('commit')
          return result.rows[0]!.id
        } catch (error) {
          await client.query('rollback')
          throw error
        }
      }

      // No artificial delay: both transactions start together and the database
      // must serialize them via the logical-document row lock.
      let [first, second] = await Promise.all([run(a, 'first'), run(b, 'second')])
      assert.notEqual(first, second, 'each caller receives its own version id')

      let docs = await pool.query<{ id: string; title: string }>(
        `select id, title from core.document
          where entity_type = 'survey_request' and entity_id = $1 and doc_type = 'specification'`,
        [REQUEST],
      )
      assert.equal(docs.rows.length, 1, 'exactly one logical document exists')

      let revisions = await pool.query<{ revision_no: number }>(
        `select revision_no from core.document_version
          where document_id = $1 order by revision_no`,
        [docs.rows[0]!.id],
      )
      assert.deepEqual(
        revisions.rows.map((row) => row.revision_no),
        [1, 2],
        'revisions are distinct and sequential',
      )
    } finally {
      a.release()
      b.release()
    }
  })

  it('F-03 concurrent upload_prepare enforces the 20-upload quota under contention', async () => {
    await pool.query('delete from core.upload where created_by = $1', [USER])

    // Seed 18 active nonterminal uploads across prepared/uploaded/pending_scan states
    await pool.query(
      `insert into core.upload (
         id, entity_type, entity_id, doc_type, file_name, quarantine_path,
         upload_state, expires_at, created_by
       )
       select
         gen_random_uuid(),
         'survey_request',
         $1,
         'specification',
         'seed_' || g || '.pdf',
         'quarantine/conc-seed-' || g || '/seed_' || g || '.pdf',
         (array['prepared', 'uploaded', 'pending_scan'])[(g % 3) + 1],
         now() + interval '30 minutes',
         $2
       from generate_series(1, 18) as g`,
      [REQUEST, USER],
    )

    // Fire 6 concurrent api.upload_prepare calls across 6 independent connections;
    // the per-user advisory lock must admit exactly 2 (18 + 2 = 20) and reject 4 with SQLSTATE 54000.
    let clients = await Promise.all(Array.from({ length: 6 }, () => pool.connect()))
    try {
      let results = await Promise.allSettled(
        clients.map(async (client, idx) => {
          await client.query('begin')
          try {
            await client.query(
              `select set_config('request.jwt.claims', jsonb_build_object(
                 'sub', $1::text, 'role', 'ext_user',
                 'sid', 'f3333333-0000-0000-0000-000000000099')::text, true)`,
              [USER],
            )
            await client.query('set local role ext_user')
            let uploadId = randomUUID()
            let quarantinePath = `quarantine/${uploadId}/conc_${idx}.pdf`
            await client.query(
              `select api.upload_prepare(
                 $1, 'survey_request', $2, 'specification', $3, $4, now() + interval '15 minutes'
               )`,
              [uploadId, REQUEST, `conc_${idx}.pdf`, quarantinePath],
            )
            await client.query('commit')
            return uploadId
          } catch (error) {
            await client.query('rollback')
            throw error
          }
        }),
      )

      let succeeded = results.filter((r) => r.status === 'fulfilled')
      let rejected = results.filter((r): r is PromiseRejectedResult => r.status === 'rejected')

      assert.equal(succeeded.length, 2, `expected exactly 2 admitted uploads, got ${succeeded.length}`)
      assert.equal(rejected.length, 4, `expected exactly 4 quota rejections, got ${rejected.length}`)
      for (let failure of rejected) {
        let err = failure.reason as { code?: string; message?: string }
        assert.equal(err?.code, '54000', `expected SQLSTATE 54000, got ${err?.code}: ${err?.message}`)
      }

      let countRes = await pool.query<{ total: string }>(
        `select count(*)::text as total
           from core.upload
          where created_by = $1
            and upload_state in ('prepared', 'uploaded', 'finalizing', 'pending_scan', 'error')`,
        [USER],
      )
      assert.equal(Number(countRes.rows[0]!.total), 20, 'total active uploads must never exceed 20')
    } finally {
      for (let client of clients) client.release()
      await pool.query('delete from core.upload where created_by = $1', [USER])
    }
  })
})

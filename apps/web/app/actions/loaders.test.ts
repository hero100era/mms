import * as assert from 'remix/assert'
import { describe, it } from 'remix/test'
import { PgrstClient } from '@mms/pgrst-client'

import { loadShipDetail, loadShipSchedulePermissions, loadShipsList } from './ships/loaders.ts'
import { loadSurveyDetail } from './requests/loaders.ts'

function failingClient(status = 503): PgrstClient {
  return new PgrstClient({
    baseUrl: 'http://postgrest.test',
    token: 'test-token',
    fetch: async () =>
      new Response(JSON.stringify({ message: 'dependency unavailable' }), {
        status,
        headers: { 'Content-Type': 'application/json' },
      }),
  })
}

function emptyClient(): PgrstClient {
  return new PgrstClient({
    baseUrl: 'http://postgrest.test',
    token: 'test-token',
    fetch: async (input) => {
      let url = String(input)
      let body = url.includes('/rpc/ship_detail') || url.includes('/rpc/survey_request_detail') ? 'null' : '[]'
      return new Response(body, {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      })
    },
  })
}

describe('read model loader failure semantics', () => {
  it('does not turn a ship list dependency failure into an empty list', async () => {
    await assert.rejects(
      loadShipsList(failingClient(), {
        q: '',
        status: 'all',
        typeIacs: 'all',
        limit: 25,
        offset: 0,
      }),
      /dependency unavailable/,
    )
  })

  it('propagates ship detail dependency failures instead of reporting 404', async () => {
    await assert.rejects(
      loadShipDetail(failingClient(), '00000000-0000-4000-8000-000000000001'),
      /dependency unavailable/,
    )
  })

  it('returns null only when a ship or survey entity is genuinely absent', async () => {
    let shipId = '00000000-0000-4000-8000-000000000001'
    assert.equal(await loadShipDetail(emptyClient(), shipId), null)
    assert.equal(await loadSurveyDetail(emptyClient(), shipId), null)
  })

  it('propagates survey detail dependency failures instead of reporting 404', async () => {
    await assert.rejects(
      loadSurveyDetail(failingClient(), '00000000-0000-4000-8000-000000000001'),
      /dependency unavailable/,
    )
  })
})

describe('ship schedule permission gating', () => {
  it('denies all schedule forms immediately for non-fleet-manager roles', async () => {
    let called = false
    let client = new PgrstClient({
      baseUrl: 'http://postgrest.test',
      token: 'test-token',
      fetch: async () => {
        called = true
        return new Response('[]', { status: 200 })
      },
    })

    let perms = await loadShipSchedulePermissions(
      client,
      { responsible_office_unit_id: null },
      'ext_user',
    )
    assert.deepEqual(perms, {
      canSetResponsibleOffice: false,
      canSetClassificationSociety: false,
      canAddCertificate: false,
      canAddSurveyAudit: false,
      canRequestNotation: false,
      canAssignNotation: false,
      canSuspendNotation: false,
      canReinstateNotation: false,
      canWithdrawNotation: false,
    })
    assert.equal(called, false)
  })

  it('evaluates explain_authority against responsible_office_unit_id and hides out-of-scope forms', async () => {
    let seenUnitIds: Array<string | null> = []
    let client = new PgrstClient({
      baseUrl: 'http://postgrest.test',
      token: 'test-token',
      fetch: async (_input, init) => {
        let body = JSON.parse(String(init?.body ?? '{}')) as {
          p_action_code?: string
          p_unit_id?: string | null
        }
        seenUnitIds.push(body.p_unit_id ?? null)
        return new Response(
          JSON.stringify([{ allowed: false, reason_code: 'out_of_scope' }]),
          { status: 200, headers: { 'Content-Type': 'application/json' } },
        )
      },
    })

    let perms = await loadShipSchedulePermissions(
      client,
      {
        responsible_office_unit_id: '00000000-0000-4000-8000-000000000999',
      },
      'int_surveyor',
    )
    assert.deepEqual(perms, {
      canSetResponsibleOffice: false,
      canSetClassificationSociety: false,
      canAddCertificate: false,
      canAddSurveyAudit: false,
      canRequestNotation: false,
      canAssignNotation: false,
      canSuspendNotation: false,
      canReinstateNotation: false,
      canWithdrawNotation: false,
    })
    assert.deepEqual(seenUnitIds, [
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
      '00000000-0000-4000-8000-000000000999',
    ])
  })

  it('requires global scope when a ship has no responsible office assigned', async () => {
    let makeClient = (scopeType: 'unit' | 'global') =>
      new PgrstClient({
        baseUrl: 'http://postgrest.test',
        token: 'test-token',
        fetch: async (input) => {
          let url = String(input)
          if (url.includes('/rpc/my_assignments')) {
            return new Response(
              JSON.stringify([{ id: '1', db_role: 'int_surveyor', scope_type: scopeType }]),
              { status: 200, headers: { 'Content-Type': 'application/json' } },
            )
          }
          return new Response(
            JSON.stringify([{ allowed: true, reason_code: 'ok' }]),
            { status: 200, headers: { 'Content-Type': 'application/json' } },
          )
        },
      })

    let unitScoped = await loadShipSchedulePermissions(
      makeClient('unit'),
      { responsible_office_unit_id: null },
      'int_surveyor',
    )
    assert.deepEqual(unitScoped, {
      canSetResponsibleOffice: false,
      canSetClassificationSociety: false,
      canAddCertificate: false,
      canAddSurveyAudit: false,
      canRequestNotation: false,
      canAssignNotation: false,
      canSuspendNotation: false,
      canReinstateNotation: false,
      canWithdrawNotation: false,
    })

    let globalScoped = await loadShipSchedulePermissions(
      makeClient('global'),
      { responsible_office_unit_id: null },
      'int_surveyor',
    )
    assert.deepEqual(globalScoped, {
      canSetResponsibleOffice: true,
      canSetClassificationSociety: true,
      canAddCertificate: true,
      canAddSurveyAudit: true,
      canRequestNotation: true,
      canAssignNotation: true,
      canSuspendNotation: true,
      canReinstateNotation: true,
      canWithdrawNotation: true,
    })
  })
})

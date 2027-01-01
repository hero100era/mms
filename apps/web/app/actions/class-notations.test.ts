import * as assert from 'remix/assert'
import { after, before, describe, it } from 'remix/test'
import { Pool } from 'pg'
import { ensureTestJwtKey, getTestDbUrl } from '@mms/test-utils'

import { sessionStorage } from '../auth/session-cookie.ts'
import { sessionCreate } from '../auth/service.ts'
import { router } from '../router.ts'
import { makeSignedSessionCookie } from './test-helpers.ts'
import { routes } from '../routes.ts'

const adminUrl = getTestDbUrl()

interface TestUserSession {
  userId: string
  cookie: string
  csrf: string
}

async function postForm(
  user: TestUserSession,
  urlPath: string,
  fields: Record<string, string | string[]>,
  extraHeaders?: Record<string, string>,
): Promise<Response> {
  let body = new URLSearchParams()
  body.set('_csrf', user.csrf)
  for (let [k, v] of Object.entries(fields)) {
    if (Array.isArray(v)) {
      for (let item of v) body.append(k, item)
    } else {
      body.set(k, v)
    }
  }
  return router.fetch(`http://localhost${urlPath}`, {
    method: 'POST',
    headers: {
      Cookie: user.cookie,
      'Content-Type': 'application/x-www-form-urlencoded',
      ...extraHeaders,
    },
    body: body.toString(),
  })
}

describe('Class Notation Lifecycle, Catalog Admin, Integration & Governance (Phases 1-5)', () => {
  let adminPool: Pool

  // Dedicated UUIDs (e9000000 prefix)
  const orgId = 'e9000000-0000-0000-0000-000000000001'
  const shipId = 'e9000000-0000-0000-0000-000000000010'
  const shipBulkId = 'e9000000-0000-0000-0000-000000000011'
  const extUserId = 'e9000000-0000-0000-0000-000000000031'
  const surveyorId = 'e9000000-0000-0000-0000-000000000041'
  const managerId = 'e9000000-0000-0000-0000-000000000042'

  let extUser: TestUserSession
  let surveyor: TestUserSession
  let manager: TestUserSession

  let hullNotationId: number
  let lmcNotationId: number
  let umsNotationId: number
  let iceNotationId: number
  let espNotationId: number

  async function cleanup() {
    let userIds = [extUserId, surveyorId, managerId]
    await adminPool.query(`
      alter table fleet.survey_schedule_event disable trigger user;
      delete from fleet.survey_schedule_event where ship_id in ('${shipId}', '${shipBulkId}');
      alter table fleet.survey_schedule_event enable trigger user;
    `)
    await adminPool.query(`delete from fleet.survey_audit where ship_id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`delete from fleet.survey_cycle where ship_id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`delete from fleet.certificate where ship_id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`delete from fleet.finding_comment where ship_id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`
      alter table fleet.ship_class_notation_event disable trigger user;
      delete from fleet.ship_class_notation_event where ship_id in ('${shipId}', '${shipBulkId}');
      alter table fleet.ship_class_notation_event enable trigger user;
    `)
    await adminPool.query(`delete from fleet.ship_class_notation where ship_id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`delete from survey.survey_line where job_id in (select id from survey.job where ship_id in ($1, $2))`, [shipId, shipBulkId])
    await adminPool.query(`delete from survey.job where ship_id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`delete from fleet.ship_party where ship_id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`delete from fleet.ship where id in ($1, $2)`, [shipId, shipBulkId])
    await adminPool.query(`delete from core.class_notation_survey_requirement where remarks = 'TEST_AUT_UMS_REQ'`)
    await adminPool.query(`delete from core.class_notation where notation_code in ('TEST_ICE_X', 'TEST_QUAL_X', 'TEST_CUSTOM_X', 'TEMP_DELETE_ME')`)
    await adminPool.query(`delete from iam.session where user_id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.role_assignment where user_id = any($1::uuid[]) or granted_by = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.staff_position where user_id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.org_membership where user_id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from iam.app_user where id = any($1::uuid[])`, [userIds])
    await adminPool.query(`delete from party.organization where id = $1`, [orgId])
  }

  before(async () => {
    ensureTestJwtKey(import.meta.url)
    adminPool = new Pool({ connectionString: adminUrl })
    await cleanup()

    await adminPool.query(`
      insert into party.organization (id, name, org_type, status, responsible_office_unit_id) values
        ('${orgId}', 'NotationTest Shipping Ltd', 'company', 'active', (select id from core.org_unit where code = 'SHA'));

      insert into fleet.ship (id, imo_number, name, flag_code, gross_tonnage, build_year, status, classed_by, class_status, responsible_office_unit_id)
      values
        ('${shipId}', '9888003', 'MV Notation Alpha', 'PA', 52000, 2022, 'in_service', 'RINA', 'V', (select id from core.org_unit where code = 'SHA')),
        ('${shipBulkId}', '9888015', 'MV Notation Transfer', 'SG', 48000, 2021, 'in_service', 'RINA', 'V', (select id from core.org_unit where code = 'SHA'));
      insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
        ('${shipId}', 'BC', 'BC', true),
        ('${shipBulkId}', 'BC', 'BC', true)
      on conflict (ship_id, type_iacs, type_mms) do nothing;

      insert into fleet.ship_party (ship_id, org_id, party_role, valid) values
        ('${shipId}', '${orgId}', 'registered_owner', tstzrange(now() - interval '1 year', null));

      insert into iam.app_user (id, kind, display_name, email, status, email_verified_at, entra_tenant_id, entra_object_id) values
        ('${extUserId}', 'external', 'External Client', 'ext.notations@example.test', 'active', now(), null, null),
        ('${surveyorId}', 'internal', 'Surveyor Alice', 'surv.notations@example.test', 'active', now(), '11111111-1111-1111-1111-111111111111', '${surveyorId}'),
        ('${managerId}', 'internal', 'Manager Bob', 'mgr.notations@example.test', 'active', now(), '11111111-1111-1111-1111-111111111111', '${managerId}')
      on conflict (id) do update set status = 'active';

      insert into iam.org_membership (user_id, user_kind, org_id, member_role, granted_by) values
        ('${extUserId}', 'external', '${orgId}', 'requester', '00000000-0000-0000-0000-000000000001')
      on conflict do nothing;

      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${surveyorId}', 'internal', 'senior_surveyors', 'survey', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${managerId}', 'internal', 'managers', 'management', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';

      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${surveyorId}', 'internal', 'int_surveyor', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001', 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason) values
        ('${managerId}', 'internal', 'int_manager', 'global', 'manual', '00000000-0000-0000-0000-000000000001', 'fixture');
    `)

    async function createSession(userId: string, role: string, kind: 'internal' | 'external'): Promise<TestUserSession> {
      let created = await sessionCreate(userId, kind === 'internal' ? 'entra' : 'pwd', role, '127.0.0.1', 'test-agent')
      let session = await sessionStorage.read(created.session_id)
      let csrf = `csrf-${userId}`
      session.set('_csrf', csrf)
      session.set('auth', {
        userId,
        kind,
        activeRole: role,
        authMethod: kind === 'internal' ? 'entra' : 'pwd',
        mfaVerifiedAt: kind === 'internal' ? undefined : new Date().toISOString(),
        authTime: new Date().toISOString(),
        assignableRoles: [role],
      })
      await sessionStorage.save(session)
      return { userId, cookie: await makeSignedSessionCookie(created.session_id), csrf }
    }

    extUser = await createSession(extUserId, 'ext_user', 'external')
    surveyor = await createSession(surveyorId, 'int_surveyor', 'internal')
    manager = await createSession(managerId, 'int_manager', 'internal')

    let seeded = await adminPool.query<{ id: number; notation_code: string }>(
      `select id, notation_code from core.class_notation`,
    )
    let byCode = new Map(seeded.rows.map((r) => [r.notation_code, r.id]))
    hullNotationId = byCode.get('C')!
    lmcNotationId = byCode.get('CMARK_BOTH_MALTESE')!
    umsNotationId = byCode.get('AUT_UMS')!
    iceNotationId = byCode.get('COMF_NOISE')!
    espNotationId = byCode.get('ESP')!
    assert.ok(hullNotationId && lmcNotationId && umsNotationId && iceNotationId && espNotationId, 'Seeded RINA 2026 notations must exist')
    await adminPool.query(
      `insert into core.class_notation_survey_requirement (
         notation_id, survey_catalog_id, is_prerequisite_for_assignment, period_months, remarks, is_active
       )
       select $1, id, true, 12, 'TEST_AUT_UMS_REQ', true
         from core.survey_audit_catalog where code = 'CL-A' limit 1
       on conflict (notation_id, survey_catalog_id) do update
         set is_prerequisite_for_assignment = true, period_months = 12, remarks = 'TEST_AUT_UMS_REQ', is_active = true`,
      [umsNotationId],
    )
  })

  after(async () => {
    await cleanup()
    await adminPool.end()
  })

  it('enforces RBAC on /admin/class-notations and allows int_manager to manage notations & parameters', async () => {
    let extRes = await router.fetch(`http://localhost${routes.admin.classNotations.index.href()}`, {
      headers: { Cookie: extUser.cookie },
    })
    assert.equal(extRes.status, 403)

    let survRes = await router.fetch(`http://localhost${routes.admin.classNotations.index.href()}`, {
      headers: { Cookie: surveyor.cookie },
    })
    assert.equal(survRes.status, 403)

    let mgrRes = await router.fetch(`http://localhost${routes.admin.classNotations.index.href()}`, {
      headers: { Cookie: manager.cookie },
    })
    assert.equal(mgrRes.status, 200)
    let html = await mgrRes.text()
    assert.ok(html.includes('Class Notations Catalogue'))
    assert.ok(html.includes('AUT_UMS'))

    let groupRow = await adminPool.query<{ id: number }>(`select id from core.notation_group order by display_order desc limit 1`)
    let groupId = groupRow.rows[0]!.id

    // Create a custom notation via Admin UI
    let createRes = await postForm(manager, routes.admin.classNotations.notationUpsert.href(), {
      group_id: String(groupId),
      notation_code: 'TEST_CUSTOM_X',
      notation_symbol: 'TEST_CUSTOM_X',
      notation_name: 'Custom Test Notation',
      is_active: 'true',
      display_order: '99',
    }, { Accept: 'application/json' })
    assert.ok(createRes.status === 200 || createRes.status === 201, `Expected 200/201, got ${createRes.status}`)
    let createdBody = (await createRes.json()) as { id: number }
    assert.ok(createdBody.id > 0)

    // Create a temporary unreferenced notation and delete it cleanly
    let tempRes = await postForm(manager, routes.admin.classNotations.notationUpsert.href(), {
      group_id: String(groupId),
      notation_code: 'TEMP_DELETE_ME',
      notation_symbol: 'TEMP_DEL',
      notation_name: 'Temporary Wrongly Registered Notation',
      is_active: 'true',
      display_order: '100',
    }, { Accept: 'application/json' })
    assert.equal(tempRes.status, 200)
    let tempBody = (await tempRes.json()) as { id: number }
    let delTempRes = await postForm(manager, routes.admin.classNotations.notationDelete.href(), {
      id: String(tempBody.id),
    }, { Accept: 'application/json' })
    assert.equal(delTempRes.status, 200)

    // Attempting to delete a notation referenced by compatibility rules (UMS -> requires LMC) must fail
    let delInUseRes = await postForm(manager, routes.admin.classNotations.notationDelete.href(), {
      id: String(umsNotationId),
    }, { Accept: 'application/json' })
    assert.ok(delInUseRes.status === 409 || delInUseRes.status === 400 || delInUseRes.status === 422, `Expected conflict when deleting referenced notation, got ${delInUseRes.status}`)

    // Upsert and delete a group rendering rule cleanly, then restore it
    let renderSaveRes = await postForm(manager, routes.admin.classNotations.renderingUpsert.href(), {
      group_id: String(groupId),
      separator_before: ' | ',
      separator_within: ', ',
      display_order: '13',
    }, { Accept: 'application/json' })
    assert.equal(renderSaveRes.status, 200)
    let renderBody = (await renderSaveRes.json()) as { id: number }
    let renderDelRes = await postForm(manager, routes.admin.classNotations.renderingDelete.href(), {
      id: String(renderBody.id),
    }, { Accept: 'application/json' })
    assert.equal(renderDelRes.status, 200)
    // Restore default rendering rule for group
    let restoreRes = await postForm(manager, routes.admin.classNotations.renderingUpsert.href(), {
      group_id: String(groupId),
      separator_before: ', ',
      separator_within: ', ',
      display_order: '13',
    }, { Accept: 'application/json' })
    assert.equal(restoreRes.status, 200)
  })

  it('executes full 5-state lifecycle with 4-eyes SoD, parameter validation, survey auto-scheduling, CL cert reissue flag, and optimistic concurrency', async () => {
    // Seed an existing valid CL certificate so we can verify notation_reissue_required gets set on assignment
    await adminPool.query(`
      insert into fleet.certificate (
        ship_id, cert_code, issuing_society_code, status, validity_type, category, internal_category,
        issue_date, expiry_date, description, version
      ) values (
        $1, 'CL', 'RINA', 'V', 'F', 'IC', 'CL', current_date - interval '30 days', current_date + interval '4 years',
        'Classification Certificate', 1
      )
    `, [shipId])

    // 1. Parameter validation: requesting ICE with invalid enum grade fails (400/422)
    let badParamRes = await postForm(
      surveyor,
      routes.ships.notationRequest.href({ id: shipId }),
      { notation_id: String(iceNotationId), parameter_values_json: JSON.stringify({ grade: 'INVALID_GRADE' }) },
      { Accept: 'application/json' },
    )
    assert.ok(badParamRes.status === 400 || badParamRes.status === 422, `Expected 400/422, got ${badParamRes.status}`)

    // 2. Request C and CMARK_BOTH_MALTESE first (AUT_UMS requires C)
    let reqHull = await postForm(
      surveyor,
      routes.ships.notationRequest.href({ id: shipId }),
      { notation_id: String(hullNotationId), remarks: 'Initial class entry' },
      { Accept: 'application/json' },
    )
    assert.equal(reqHull.status, 201)
    let hullShipNotId = ((await reqHull.json()) as { id: string }).id

    let reqLmc = await postForm(
      surveyor,
      routes.ships.notationRequest.href({ id: shipId }),
      { notation_id: String(lmcNotationId) },
      { Accept: 'application/json' },
    )
    assert.equal(reqLmc.status, 201)
    let lmcShipNotId = ((await reqLmc.json()) as { id: string }).id

    // 3. 4-eyes SoD: surveyor cannot assign their own requested notation
    let selfAssign = await postForm(
      surveyor,
      routes.ships.notationAssign.href({ id: shipId, notationId: hullShipNotId }),
      { expected_row_version: '1', approval_reference: 'SELF-001' },
      { Accept: 'application/json' },
    )
    assert.ok(selfAssign.status === 403 || selfAssign.status === 409, `Expected 403/409 for 4-eyes, got ${selfAssign.status}`)

    // Seed an assignment survey job (with CL-A completed for AUT_UMS test prerequisite) per N-06
    let asgJobRes = await adminPool.query<{ id: string }>(
      `insert into survey.job (job_type, ship_id, office_unit_id, job_status, description)
       values ('survey', $1, (select id from core.org_unit where code = 'SHA'), 'draft', 'Notation Assignment Survey')
       returning id`,
      [shipId],
    )
    let asgJobId = asgJobRes.rows[0]!.id
    await adminPool.query(
      `insert into survey.survey_line (job_id, survey_catalog_id, description, execution_status)
       select $1, id, 'UMS Assignment Survey', 'completed'
         from core.survey_audit_catalog where code = 'CL-A' limit 1`,
      [asgJobId],
    )

    // 4. Manager (second user) assigns C and CMARK_BOTH_MALTESE
    let assignHull = await postForm(
      manager,
      routes.ships.notationAssign.href({ id: shipId, notationId: hullShipNotId }),
      { expected_row_version: '1', approval_reference: 'CLS-2026-001', job_id: asgJobId },
      { Accept: 'application/json' },
    )
    assert.equal(assignHull.status, 200)

    let assignLmc = await postForm(
      manager,
      routes.ships.notationAssign.href({ id: shipId, notationId: lmcShipNotId }),
      { expected_row_version: '1', approval_reference: 'CLS-2026-002', job_id: asgJobId },
      { Accept: 'application/json' },
    )
    assert.equal(assignLmc.status, 200)

    // Verify CL certificate was flagged for reissue
    let certCheck = await adminPool.query<{ notation_reissue_required: boolean }>(
      `select notation_reissue_required from fleet.certificate where ship_id = $1 and cert_code = 'CL'`,
      [shipId],
    )
    assert.equal(certCheck.rows[0]?.notation_reissue_required, true)

    // 5. Request & assign AUT_UMS (supports construction mark ✠, requires C, test CL-A prerequisite) and COMF_NOISE (grade=B)
    let reqUms = await postForm(
      surveyor,
      routes.ships.notationRequest.href({ id: shipId }),
      { notation_id: String(umsNotationId), construction_mark: '✠' },
      { Accept: 'application/json' },
    )
    assert.equal(reqUms.status, 201)
    let umsShipNotId = ((await reqUms.json()) as { id: string }).id

    let assignUms = await postForm(
      manager,
      routes.ships.notationAssign.href({ id: shipId, notationId: umsShipNotId }),
      { expected_row_version: '1', approval_reference: 'CLS-2026-003', job_id: asgJobId },
      { Accept: 'application/json' },
    )
    assert.equal(assignUms.status, 200)

    // Verify auto-scheduled periodic survey_audit row linked to UMS
    let autoSa = await adminPool.query<{ id: string; is_active: boolean }>(
      `select id, is_active from fleet.survey_audit where ship_class_notation_id = $1`,
      [umsShipNotId],
    )
    assert.ok(autoSa.rows.length >= 1, 'Expected auto-scheduled survey_audit for UMS')
    assert.equal(autoSa.rows[0]?.is_active, true)

    // Request & assign parameterized COMF_NOISE (grade=B)
    let reqIce = await postForm(
      surveyor,
      routes.ships.notationRequest.href({ id: shipId }),
      { notation_id: String(iceNotationId), parameter_values_json: JSON.stringify({ grade: 'B' }) },
      { Accept: 'application/json' },
    )
    assert.equal(reqIce.status, 201)
    let iceShipNotId = ((await reqIce.json()) as { id: string }).id

    let assignIce = await postForm(
      manager,
      routes.ships.notationAssign.href({ id: shipId, notationId: iceShipNotId }),
      { expected_row_version: '1', approval_reference: 'CLS-2026-004', job_id: asgJobId },
      { Accept: 'application/json' },
    )
    assert.equal(assignIce.status, 200)

    // 6. Optimistic concurrency: stale row_version=1 on COMF_NOISE (now version 2) returns 409
    let staleAmend = await postForm(
      manager,
      routes.ships.notationAmend.href({ id: shipId, notationId: iceShipNotId }),
      { expected_row_version: '1', param_grade: 'A', reason_code: 'TECHNICAL_UPDATE' },
      { Accept: 'application/json' },
    )
    assert.ok(staleAmend.status === 409 || staleAmend.status === 400, `Expected 409/400 for stale version, got ${staleAmend.status}`)

    // 7. Amend COMF_NOISE parameter B -> A with correct row_version=2
    let amendIce = await postForm(
      manager,
      routes.ships.notationAmend.href({ id: shipId, notationId: iceShipNotId }),
      { expected_row_version: '2', param_grade: 'A', reason_code: 'TECHNICAL_UPDATE' },
      { Accept: 'application/json' },
    )
    assert.equal(amendIce.status, 200)

    // 8. Suspend UMS with internal_note, verify ext_user redaction, then reinstate
    let suspendRes = await postForm(
      manager,
      routes.ships.notationSuspend.href({ id: shipId, notationId: umsShipNotId }),
      {
        expected_row_version: '2',
        reason_code: 'SURVEY_OVERDUE',
        reason_text: 'Annual UMS survey overdue',
        internal_note: 'SECRET_STAFF_ONLY_NOTE_999',
      },
      { Accept: 'application/json' },
    )
    assert.equal(suspendRes.status, 200)

    // Verify ext_user sees public events without internal_note and sees Ice Class 1AS
    let extDetailRes = await router.fetch(`http://localhost${routes.ships.detail.href({ id: shipId })}`, {
      headers: { Cookie: extUser.cookie, Accept: 'application/json' },
    })
    assert.equal(extDetailRes.status, 200)
    let extDetail = (await extDetailRes.json()) as {
      composedClassString: string
      notations: Array<{ resolved_notation: string; status: string }>
      notationEvents: Array<{ internal_note?: string | null }>
    }
    assert.ok(extDetail.composedClassString.includes('COMF-NOISE A'), `Expected COMF-NOISE A in "${extDetail.composedClassString}"`)
    assert.ok(!JSON.stringify(extDetail.notationEvents).includes('SECRET_STAFF_ONLY_NOTE_999'), 'ext_user must not see internal_note')

    // Reinstate UMS (now row_version=3)
    let reinstateRes = await postForm(
      manager,
      routes.ships.notationReinstate.href({ id: shipId, notationId: umsShipNotId }),
      { expected_row_version: '3', reason_code: 'SURVEY_COMPLETED', approval_reference: 'REIN-001' },
      { Accept: 'application/json' },
    )
    assert.equal(reinstateRes.status, 200)

    // 9. Dependency guard: cannot withdraw C while AUT_UMS (which requires C) is active
    let blockedWithdraw = await postForm(
      manager,
      routes.ships.notationWithdraw.href({ id: shipId, notationId: hullShipNotId }),
      { expected_row_version: '2', reason_code: 'OWNER_REQUEST_WD' },
      { Accept: 'application/json' },
    )
    assert.ok(blockedWithdraw.status === 409 || blockedWithdraw.status === 422 || blockedWithdraw.status === 400, `Expected 409/422/400 for dependency guard, got ${blockedWithdraw.status}`)

    // 10. Make UMS's linked survey_audit overdue (past window_to as well as due_date) and verify suspension candidate appears on /ships
    await adminPool.query(
      `update fleet.survey_audit
          set window_from = current_date - interval '105 days',
              due_date = current_date - interval '15 days',
              window_to = current_date - interval '15 days'
        where ship_class_notation_id = $1`,
      [umsShipNotId],
    )
    let listRes = await router.fetch(`http://localhost${routes.ships.index.href()}?notation=COMF-NOISE`, {
      headers: { Cookie: manager.cookie, Accept: 'application/json' },
    })
    assert.equal(listRes.status, 200)
    let listJson = (await listRes.json()) as {
      ships: Array<{ id: string; composed_class_string: string | null }>
      suspensionCandidates: Array<{ ship_class_notation_id: string; overdue_days: number }>
    }
    assert.ok(listJson.ships.some((s) => s.id === shipId), 'Notation filter should match MV Notation Alpha')
    assert.ok(
      listJson.suspensionCandidates.some((c) => c.ship_class_notation_id === umsShipNotId && c.overdue_days >= 15),
      'Overdue UMS survey should appear in suspensionCandidates',
    )

    // 11. Derived effective_status = 'suspended_by_class' when ship class_status = 'S'
    await adminPool.query(`update fleet.ship set class_status = 'S' where id = $1`, [shipId])
    let suspendedClassRes = await router.fetch(`http://localhost${routes.ships.detail.href({ id: shipId })}`, {
      headers: { Cookie: manager.cookie, Accept: 'application/json' },
    })
    let suspendedClassDetail = (await suspendedClassRes.json()) as {
      notations: Array<{ id: string; status: string; effective_status: string }>
    }
    let hullRow = suspendedClassDetail.notations.find((n) => n.id === hullShipNotId)
    assert.equal(hullRow?.status, 'active')
    assert.equal(hullRow?.effective_status, 'suspended_by_class')
    await adminPool.query(`update fleet.ship set class_status = 'V' where id = $1`, [shipId])

    // 12. Withdraw UMS (row_version=4) and verify auto-scheduled survey_audit is deactivated
    let withdrawUms = await postForm(
      manager,
      routes.ships.notationWithdraw.href({ id: shipId, notationId: umsShipNotId }),
      { expected_row_version: '4', reason_code: 'OWNER_REQUEST_WD' },
      { Accept: 'application/json' },
    )
    assert.equal(withdrawUms.status, 200)

    let deactivatedSa = await adminPool.query<{ is_active: boolean }>(
      `select is_active from fleet.survey_audit where ship_class_notation_id = $1`,
      [umsShipNotId],
    )
    assert.equal(deactivatedSa.rows[0]?.is_active, false)
  })

  it('supports Phase 5 Transfer of Class bulk request', async () => {
    // Bulk transfer C, CMARK_BOTH_MALTESE, ESP atomically
    let bulkRes = await postForm(
      surveyor,
      routes.ships.notationBulkTransfer.href({ id: shipBulkId }),
      {
        notation_ids: [String(hullNotationId), String(lmcNotationId), String(espNotationId)],
        remarks: 'ToC from LR',
      },
      { Accept: 'application/json' },
    )
    assert.equal(bulkRes.status, 201)
    let bulkJson = (await bulkRes.json()) as { createdIds: string[]; count: number }
    assert.equal(bulkJson.count, 3)
  })
})

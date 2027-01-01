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

describe('Ship Breakdown Lifecycle, Templates, CMS/CHS & ESP Advisories (Phases 1-5)', () => {
  let adminPool: Pool

  // Dedicated UUIDs (ea000000 prefix)
  const orgId = 'ea000000-0000-0000-0000-000000000001'
  const shipAlphaId = 'ea000000-0000-0000-0000-000000000010'
  const shipSisterId = 'ea000000-0000-0000-0000-000000000011'
  const extUserId = 'ea000000-0000-0000-0000-000000000031'
  const surveyorId = 'ea000000-0000-0000-0000-000000000041'
  const managerId = 'ea000000-0000-0000-0000-000000000042'

  let extUser: TestUserSession
  let surveyor: TestUserSession
  let manager: TestUserSession

  let bcTemplateId: number
  let otTemplateId: number

  async function cleanup() {
    let userIds = [extUserId, surveyorId, managerId]
    let shipIds = [shipAlphaId, shipSisterId]

    let jobWhere = `select id from survey.job where ship_id = any($1::uuid[])`
    {
      let c = await adminPool.connect()
      try {
        await c.query('begin')
        await c.query("set local session_replication_role = 'replica'")
        await c.query(`delete from survey.job_report_event where job_report_id in (select id from survey.job_report where job_id in (${jobWhere}))`, [shipIds])
        await c.query(`delete from survey.job_review where job_id in (${jobWhere})`, [shipIds])
        await c.query('commit')
      } finally {
        c.release()
      }
    }
    await adminPool.query(`delete from survey.job_report where job_id in (${jobWhere}) and supersedes_report_id is not null`, [shipIds])
    await adminPool.query(`delete from survey.job_report where job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(
      `delete from survey.checklist_entry
        where ship_breakdown_node_id in (select id from fleet.ship_breakdown_node where ship_id = any($1::uuid[]))
           or job_id in (${jobWhere})`,
      [shipIds],
    )
    await adminPool.query(`delete from survey.survey_line where job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(`delete from survey.finding_line where job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(`delete from survey.certificate_line where job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(`delete from survey.attendance_record where job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(`delete from survey.billing_milestone where job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(`delete from survey.job_participant where job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(`delete from survey.job where parent_job_id in (${jobWhere})`, [shipIds])
    await adminPool.query(`delete from survey.job where ship_id = any($1::uuid[])`, [shipIds])
    await adminPool.query(`delete from fleet.finding_comment where ship_id = any($1::uuid[])`, [shipIds])
    await adminPool.query(
      `delete from fleet.ship_breakdown_condition where ship_breakdown_node_id in (select id from fleet.ship_breakdown_node where ship_id = any($1::uuid[]))`,
      [shipIds],
    )
    await adminPool.query(
      `delete from fleet.ship_breakdown_survey_item where ship_breakdown_node_id in (select id from fleet.ship_breakdown_node where ship_id = any($1::uuid[]))`,
      [shipIds],
    )
    await adminPool.query(`
      alter table fleet.ship_breakdown_event disable trigger user;
      delete from fleet.ship_breakdown_event where ship_id in ('${shipAlphaId}', '${shipSisterId}');
      alter table fleet.ship_breakdown_event enable trigger user;
    `)
    await adminPool.query(`delete from fleet.ship_breakdown_node where ship_id = any($1::uuid[])`, [shipIds])
    await adminPool.query(`delete from fleet.ship_breakdown where ship_id = any($1::uuid[])`, [shipIds])
    await adminPool.query(`delete from fleet.ship_party where ship_id = any($1::uuid[])`, [shipIds])
    await adminPool.query(`delete from fleet.ship where id = any($1::uuid[])`, [shipIds])
    await adminPool.query(`
      alter table core.breakdown_template disable trigger user;
      alter table core.breakdown_template_node disable trigger user;
      delete from core.breakdown_template where code in ('TEST-BD', 'TEST-DEL');
      alter table core.breakdown_template enable trigger user;
      alter table core.breakdown_template_node enable trigger user;
    `)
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
        ('${orgId}', 'BreakdownTest Shipping Ltd', 'company', 'active', (select id from core.org_unit where code = 'SHA'));

      insert into fleet.ship (id, imo_number, name, flag_code, gross_tonnage, build_year, status, classed_by, class_status, responsible_office_unit_id)
      values
        ('${shipAlphaId}', '9899014', 'MV Breakdown Alpha', 'PA', 58000, 2023, 'in_service', 'RINA', 'V', (select id from core.org_unit where code = 'SHA')),
        ('${shipSisterId}', '9899002', 'MV Breakdown Sister', 'PA', 58000, 2024, 'in_service', 'RINA', 'V', (select id from core.org_unit where code = 'SHA'));
      insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
        ('${shipAlphaId}', 'BC', 'BC', true),
        ('${shipSisterId}', 'BC', 'BC', true)
      on conflict (ship_id, type_iacs, type_mms) do nothing;

      insert into fleet.ship_party (ship_id, org_id, party_role, valid) values
        ('${shipAlphaId}', '${orgId}', 'registered_owner', tstzrange(now() - interval '1 year', null)),
        ('${shipSisterId}', '${orgId}', 'registered_owner', tstzrange(now() - interval '1 year', null));

      insert into iam.app_user (id, kind, display_name, email, status, email_verified_at, entra_tenant_id, entra_object_id) values
        ('${extUserId}', 'external', 'External Client', 'ext.breakdown@example.test', 'active', now(), null, null),
        ('${surveyorId}', 'internal', 'Surveyor Carol', 'surv.breakdown@example.test', 'active', now(), '11111111-1111-1111-1111-111111111111', '${surveyorId}'),
        ('${managerId}', 'internal', 'Manager Dave', 'mgr.breakdown@example.test', 'active', now(), '11111111-1111-1111-1111-111111111111', '${managerId}')
      on conflict (id) do update set status = 'active';

      insert into iam.org_membership (user_id, user_kind, org_id, member_role, granted_by) values
        ('${extUserId}', 'external', '${orgId}', 'requester', '00000000-0000-0000-0000-000000000001'::uuid)
      on conflict do nothing;

      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${surveyorId}'::uuid, 'internal', 'senior_surveyors', 'survey', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001'::uuid, 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.staff_position (user_id, user_kind, job_title_code, job_family, unit_id, valid, set_by, reason)
      select '${managerId}'::uuid, 'internal', 'managers', 'management', u.id, tstzrange(now() - interval '1 day', null), '00000000-0000-0000-0000-000000000001'::uuid, 'fixture'
        from core.org_unit u where u.code = 'SHA';

      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, scope_unit_id, source, granted_by, grant_reason)
      select '${surveyorId}'::uuid, 'internal', 'int_surveyor', 'unit', u.id, 'manual', '00000000-0000-0000-0000-000000000001'::uuid, 'fixture'
        from core.org_unit u where u.code = 'SHA';
      insert into iam.role_assignment (user_id, user_kind, db_role, scope_type, source, granted_by, grant_reason) values
        ('${managerId}'::uuid, 'internal', 'int_manager', 'global', 'manual', '00000000-0000-0000-0000-000000000001'::uuid, 'fixture');
    `)

    let tplRes = await adminPool.query<{ id: number; code: string }>(
      `select id, code from core.breakdown_template where code in ('BC-STD', 'OT-STD') and status = 'published'`,
    )
    bcTemplateId = tplRes.rows.find((r) => r.code === 'BC-STD')!.id
    otTemplateId = tplRes.rows.find((r) => r.code === 'OT-STD')!.id

    async function makeSession(userId: string, kind: 'internal' | 'external', role: string): Promise<TestUserSession> {
      let created = await sessionCreate(userId, kind === 'internal' ? 'entra' : 'pwd', role, '127.0.0.1', 'ships-breakdown-test')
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

    extUser = await makeSession(extUserId, 'external', 'ext_user')
    surveyor = await makeSession(surveyorId, 'internal', 'int_surveyor')
    manager = await makeSession(managerId, 'internal', 'int_manager')
  })

  after(async () => {
    await cleanup()
    await adminPool.end()
  })

  it('Phase 1-3 Admin Catalog: RBAC, draft create/publish immutability, and safe delete', async () => {
    // External user and surveyor cannot access /admin/breakdown-templates
    let extRes = await router.fetch('http://localhost/admin/breakdown-templates', {
      headers: { Cookie: extUser.cookie },
    })
    assert.equal(extRes.status, 403)

    let survRes = await router.fetch('http://localhost/admin/breakdown-templates', {
      headers: { Cookie: surveyor.cookie },
    })
    assert.equal(survRes.status, 403)

    // Manager accesses catalog and sees seeded published templates
    let mgrRes = await router.fetch('http://localhost/admin/breakdown-templates', {
      headers: { Cookie: manager.cookie },
    })
    assert.equal(mgrRes.status, 200)
    let html = await mgrRes.text()
    assert.ok(html.includes('BC-STD'), 'Seeded BC-STD template should be listed')
    assert.ok(html.includes('OT-STD'), 'Seeded OT-STD template should be listed')
    assert.ok(!/\sstyle\s*=/i.test(html), 'Admin template page must not contain inline style attributes')
    assert.ok(html.includes('role="tree"'), 'Admin template page must render collapsible tree menu')
    assert.ok(html.includes('role="treeitem"'), 'Admin template page must render WAI-ARIA treeitem nodes')

    // Create a new draft template TEST-BD v1.0
    let createRes = await postForm(manager, routes.admin.breakdownTemplates.templateCreate.href(), {
      code: 'TEST-BD',
      name: 'Test Breakdown Template',
      version: '1.0',
      vessel_type_codes: 'BC',
      description: 'Draft for automated testing',
    })
    assert.equal(createRes.status, 303, 'create loc=' + createRes.headers.get('location'))
    assert.ok((createRes.headers.get('location') ?? '').includes('message='), 'create loc=' + createRes.headers.get('location'))

    let draftRow = await adminPool.query<{ id: number; status: string }>(
      `select id, status from core.breakdown_template where code = 'TEST-BD' and version = '1.0'`,
    )
    assert.equal(draftRow.rows.length, 1)
    assert.equal(draftRow.rows[0]!.status, 'draft')
    let draftId = draftRow.rows[0]!.id

    // Add a node to the draft
    let addNodeRes = await postForm(manager, routes.admin.breakdownTemplates.nodeUpsert.href(), {
      template_id: String(draftId),
      code: 'ENG',
      name: 'Test Engine',
      node_kind: 'equipment',
      default_quantity: '1',
      sort_order: '10',
    })
    assert.equal(addNodeRes.status, 303)

    // Publish the draft
    let pubRes = await postForm(manager, routes.admin.breakdownTemplates.templatePublish.href(), { template_id: String(draftId) })
    assert.equal(pubRes.status, 303)
    let pubRow = await adminPool.query<{ status: string }>(
      `select status from core.breakdown_template where id = $1`,
      [draftId],
    )
    assert.equal(pubRow.rows[0]!.status, 'published')

    // Published template is immutable: cannot add node or delete
    let immutRes = await postForm(manager, routes.admin.breakdownTemplates.nodeUpsert.href(), {
      template_id: String(draftId),
      code: 'BAD',
      name: 'Should Fail',
      node_kind: 'equipment',
    })
    assert.equal(immutRes.status, 303)
    assert.ok((immutRes.headers.get('location') ?? '').includes('error='), 'Adding node to published template must redirect with error')

    let delPubRes = await postForm(manager, routes.admin.breakdownTemplates.templateDelete.href(), { template_id: String(draftId) })
    assert.equal(delPubRes.status, 303)
    assert.ok((delPubRes.headers.get('location') ?? '').includes('error='), 'Deleting published template must be rejected')

    // Safe delete of an unreferenced draft template
    let createDelRes = await postForm(manager, routes.admin.breakdownTemplates.templateCreate.href(), {
      code: 'TEST-DEL',
      name: 'Disposable Draft',
      version: '1.0',
      vessel_type_codes: 'BC',
    })
    assert.equal(createDelRes.status, 303)
    let delRow = await adminPool.query<{ id: number }>(
      `select id from core.breakdown_template where code = 'TEST-DEL'`,
    )
    assert.equal(delRow.rows.length, 1)

    let delDraftRes = await postForm(manager, routes.admin.breakdownTemplates.templateDelete.href(), { template_id: String(delRow.rows[0]!.id) })
    assert.equal(delDraftRes.status, 303)
    assert.ok((delDraftRes.headers.get('location') ?? '').includes('message='), 'Deleting unreferenced draft must succeed')

    let checkGone = await adminPool.query(`select 1 from core.breakdown_template where code = 'TEST-DEL'`)
    assert.equal(checkGone.rows.length, 0)
  })

  it('Phase 2-3 Ship Instantiation, Vessel-Type Guard, Quantity Expansion, and Sister-Ship Clone', async () => {
    // External user cannot instantiate
    let extInst = await postForm(extUser, routes.shipBreakdown.instantiate.href({ id: shipAlphaId }), {
      template_id: String(bcTemplateId),
    })
    assert.equal(extInst.status, 303)
    assert.ok((extInst.headers.get('location') ?? '').includes('error='), 'External user must not instantiate breakdown')

    // Vessel-type mismatch: OT-STD on a BC vessel must be rejected
    let mismatchRes = await postForm(surveyor, routes.shipBreakdown.instantiate.href({ id: shipAlphaId }), {
      template_id: String(otTemplateId),
    })
    assert.equal(mismatchRes.status, 303)
    assert.ok((mismatchRes.headers.get('location') ?? '').includes('error='), 'Mismatched vessel type template must be rejected')

    // Instantiate BC-STD v1.0 on shipAlpha
    let instRes = await postForm(surveyor, routes.shipBreakdown.instantiate.href({ id: shipAlphaId }), {
      template_id: String(bcTemplateId),
    })
    assert.equal(instRes.status, 303)
    assert.ok((instRes.headers.get('location') ?? '').includes('message='), 'Instantiation must succeed: ' + instRes.headers.get('location'))

    // Verify quantity expansion (CH-01..05, WBT-01..04, DG-01..03, ME)
    let nodesRes = await adminPool.query<{ id: string; code: string; name: string }>(
      `select id, code, name from fleet.ship_breakdown_node where ship_id = $1 and status = 'active' order by code`,
      [shipAlphaId],
    )
    let codes = new Set(nodesRes.rows.map((r) => r.code))
    assert.ok(codes.has('CH-01') && codes.has('CH-05'), 'Cargo Holds 1-5 must be expanded')
    assert.ok(codes.has('WBT-01') && codes.has('WBT-04'), 'Water Ballast Tanks 1-4 must be expanded')
    assert.ok(codes.has('DG-01') && codes.has('DG-03'), 'Diesel Generators 1-3 must be expanded')
    assert.ok(codes.has('ME'), 'Main Engine ME must exist')

    // Set maker and serial_no on shipAlpha's ME, then clone to shipSister
    let meNodeId = nodesRes.rows.find((r) => r.code === 'ME')!.id
    await adminPool.query(
      `update fleet.ship_breakdown_node_particular
          set attr_value = case attr_key
            when 'maker' then 'MAN Energy Solutions'
            when 'serial_no' then 'SN-ALPHA-999'
            when 'surveyor_note' then 'CONFIDENTIAL_SURVEYOR_REMARK'
            else attr_value
          end
        where ship_breakdown_node_id = $1`,
      [meNodeId],
    )

    let cloneRes = await postForm(surveyor, routes.shipBreakdown.clone.href({ id: shipSisterId }), {
      source_ship_id: shipAlphaId,
    })
    assert.equal(cloneRes.status, 303)
    assert.ok((cloneRes.headers.get('location') ?? '').includes('message='), 'Sister-ship clone must succeed')

    // Verify sister ship copied maker but blanked serial_no
    let sisterParts = await adminPool.query<{ attr_key: string; attr_value: string | null }>(
      `select p.attr_key, p.attr_value
         from fleet.ship_breakdown_node n
         join fleet.ship_breakdown_node_particular p on p.ship_breakdown_node_id = n.id
        where n.ship_id = $1 and n.code = 'ME'`,
      [shipSisterId],
    )
    let partMap = new Map(sisterParts.rows.map((r) => [r.attr_key, r.attr_value]))
    assert.equal(partMap.get('maker'), 'MAN Energy Solutions', 'Non-serial particular must be cloned')
    assert.equal(partMap.get('serial_no'), null, 'Serial number must be blanked on sister-ship clone')
  })

  it('Phase 2-3 Node Lifecycle: Add, Optimistic Concurrency, Typed Particular Validation, Cycle Guard & Ext Redaction', async () => {
    let machRow = await adminPool.query<{ id: string }>(
      `select id from fleet.ship_breakdown_node where ship_id = $1 and code = 'MACH'`,
      [shipAlphaId],
    )
    let meRow = await adminPool.query<{ id: string; row_version: number }>(
      `select id, row_version from fleet.ship_breakdown_node where ship_id = $1 and code = 'ME'`,
      [shipAlphaId],
    )
    let machId = machRow.rows[0]!.id
    let meId = meRow.rows[0]!.id

    // Add custom node BWTS-01 under MACH
    let addRes = await postForm(surveyor, routes.shipBreakdown.nodeAdd.href({ id: shipAlphaId }), {
      parent_node_id: machId,
      code: 'BWTS-01',
      name: 'Ballast Water Treatment System',
      node_kind: 'equipment',
      reason_code: 'retrofit_addition',
    })
    assert.equal(addRes.status, 303)
    assert.ok((addRes.headers.get('location') ?? '').includes('message='), 'Adding custom node must succeed')

    // Update ME with stale row_version fails; current row_version succeeds
    let staleRes = await postForm(
      surveyor,
      routes.shipBreakdown.nodeUpdate.href({ id: shipAlphaId, nodeId: meId }),
      {
        expected_row_version: String(meRow.rows[0]!.row_version + 99),
        name: 'Should Conflict',
        reason_code: 'data_correction',
      },
    )
    assert.equal(staleRes.status, 303)
    assert.ok((staleRes.headers.get('location') ?? '').includes('error='), 'Stale row_version must be rejected')

    let okUpdate = await postForm(
      surveyor,
      routes.shipBreakdown.nodeUpdate.href({ id: shipAlphaId, nodeId: meId }),
      {
        expected_row_version: String(meRow.rows[0]!.row_version),
        name: 'Main Propulsion Engine No. 1',
        reason_code: 'data_correction',
        internal_note: 'INTERNAL_ONLY_EVENT_NOTE',
      },
    )
    assert.equal(okUpdate.status, 303)
    assert.ok((okUpdate.headers.get('location') ?? '').includes('message='), 'Valid node update must succeed')

    // Typed particular validation: invalid decimal rejected, valid decimal accepted
    let badPart = await postForm(
      surveyor,
      routes.shipBreakdown.nodeParticularsSave.href({ id: shipAlphaId, nodeId: meId }),
      {
        particular_mcr_kw: 'not-a-number',
        reason_code: 'data_correction',
      },
    )
    assert.equal(badPart.status, 303)
    assert.ok((badPart.headers.get('location') ?? '').includes('error='), 'Invalid decimal particular must be rejected')

    let goodPart = await postForm(
      surveyor,
      routes.shipBreakdown.nodeParticularsSave.href({ id: shipAlphaId, nodeId: meId }),
      {
        particular_mcr_kw: '12500',
        reason_code: 'data_correction',
      },
    )
    assert.equal(goodPart.status, 303)
    assert.ok((goodPart.headers.get('location') ?? '').includes('message='), 'Valid decimal particular must succeed')

    // Cycle rejection: moving MACH under its own child ME must fail
    let machVer = await adminPool.query<{ row_version: number }>(
      `select row_version from fleet.ship_breakdown_node where id = $1`,
      [machId],
    )
    let cycleRes = await postForm(
      surveyor,
      routes.shipBreakdown.nodeMove.href({ id: shipAlphaId, nodeId: machId }),
      {
        expected_row_version: String(machVer.rows[0]!.row_version),
        new_parent_node_id: meId,
        reason_code: 'data_correction',
      },
    )
    assert.equal(cycleRes.status, 303)
    assert.ok((cycleRes.headers.get('location') ?? '').includes('error='), 'Moving parent under descendant must be rejected')

    // External user redaction: surveyor sees internal particular & internal_note, external user does NOT
    let survView = await router.fetch(
      `http://localhost${routes.shipBreakdown.index.href({ id: shipAlphaId })}?node=${meId}`,
      { headers: { Cookie: surveyor.cookie } },
    )
    assert.equal(survView.status, 200)
    let survHtml = await survView.text()
    assert.ok(survHtml.includes('CONFIDENTIAL_SURVEYOR_REMARK'), 'Internal surveyor must see is_internal particular')
        assert.ok(!/\sstyle\s*=/i.test(survHtml), 'Breakdown workspace must not contain inline style attributes')
    assert.ok(survHtml.includes('role="tree"'), 'Breakdown workspace must render collapsible tree menu')
    assert.ok(survHtml.includes('role="treeitem"'), 'Breakdown workspace must render WAI-ARIA treeitem nodes')

    // Verify lazy JSON subtree endpoint (/ships/:id/breakdown/tree)
    let rootTreeRes = await router.fetch(`http://localhost${routes.shipBreakdown.tree.href({ id: shipAlphaId })}`, { headers: { Cookie: surveyor.cookie, Accept: 'application/json' } })
    assert.equal(rootTreeRes.status, 200)
    let rootTreeJson = (await rootTreeRes.json()) as { items: Array<{ id: string; code: string; hasChildren?: boolean }> }
    assert.ok(rootTreeJson.items.some((i) => i.code === 'MACH' && i.hasChildren), 'Root tree JSON must include MACH with hasChildren=true')
    let childTreeRes = await router.fetch(`http://localhost${routes.shipBreakdown.tree.href({ id: shipAlphaId })}?parent=${machId}`, { headers: { Cookie: surveyor.cookie, Accept: 'application/json' } })
    assert.equal(childTreeRes.status, 200)
    let childTreeJson = (await childTreeRes.json()) as { items: Array<{ id: string; code: string }> }
    assert.ok(childTreeJson.items.some((i) => i.code === 'ME'), 'Child tree JSON under MACH must include ME')

    let extView = await router.fetch(
      `http://localhost${routes.shipBreakdown.index.href({ id: shipAlphaId })}?node=${meId}`,
      { headers: { Cookie: extUser.cookie } },
    )
    assert.equal(extView.status, 200)
    let extHtml = await extView.text()
    assert.ok(extHtml.includes('Main Propulsion Engine No. 1'), 'External user must see public node name')
    assert.ok(extHtml.includes('12500'), 'External user must see public particular')
    assert.ok(!extHtml.includes('CONFIDENTIAL_SURVEYOR_REMARK'), 'External user must NOT see is_internal particular')
    assert.ok(!extHtml.includes('INTERNAL_ONLY_EVENT_NOTE'), 'External user must NOT see internal_note')
  })

  it('Phase 2-5 Remove Guard & Replace with Automatic Open-Finding Transfer', async () => {
    let dgRow = await adminPool.query<{ id: string; row_version: number }>(
      `select id, row_version from fleet.ship_breakdown_node where ship_id = $1 and code = 'DG-01' and status = 'active'`,
      [shipAlphaId],
    )
    let dgId = dgRow.rows[0]!.id

    // Attach an open finding to DG-01
    await adminPool.query(`
      insert into core.finding_type (code, name) values ('CO', 'Condition of Class') on conflict (code) do nothing;
      insert into core.finding_status (code, name) values ('O', 'Open') on conflict (code) do nothing;
      insert into fleet.finding_comment (
        ship_id, finding_type, is_private, date_issued, place_issued, status, mms_reference, subject, body, ship_breakdown_node_id
      ) values (
        '${shipAlphaId}', 'CO', false, current_date, 'Shanghai', 'O', 'CC-BD-001', 'DG-01 Governor Vibration', 'Verify governor linkage', '${dgId}'
      );
    `)

    // Removing DG-01 while open finding exists must be blocked (manager has fleet.ship.breakdown.remove)
    let remRes = await postForm(
      manager,
      routes.shipBreakdown.nodeRemove.href({ id: shipAlphaId, nodeId: dgId }),
      {
        expected_row_version: String(dgRow.rows[0]!.row_version),
        reason_code: 'decommissioned',
      },
    )
    assert.equal(remRes.status, 303)
    assert.ok((remRes.headers.get('location') ?? '').includes('error='), 'Removing node with open finding must be blocked')

    // Replacing DG-01 must mark old DG-01 removed, create new DG-01, and transfer the open finding
    let repRes = await postForm(
      surveyor,
      routes.shipBreakdown.nodeReplace.href({ id: shipAlphaId, nodeId: dgId }),
      {
        expected_row_version: String(dgRow.rows[0]!.row_version),
        new_code: 'DG-01',
        new_name: 'Diesel Generator No. 1 (Replacement)',
        public_summary: 'Replaced worn auxiliary engine',
      },
    )
    assert.equal(repRes.status, 303)
    assert.ok((repRes.headers.get('location') ?? '').includes('message='), 'Replacing node must succeed')

    let oldCheck = await adminPool.query<{ status: string }>(
      `select status from fleet.ship_breakdown_node where id = $1`,
      [dgId],
    )
    assert.equal(oldCheck.rows[0]!.status, 'removed')

    let newCheck = await adminPool.query<{ id: string; replaces_node_id: string }>(
      `select id, replaces_node_id from fleet.ship_breakdown_node where ship_id = $1 and code = 'DG-01' and status = 'active'`,
      [shipAlphaId],
    )
    assert.equal(newCheck.rows.length, 1)
    assert.equal(newCheck.rows[0]!.replaces_node_id, dgId)

    let findingCheck = await adminPool.query<{ ship_breakdown_node_id: string }>(
      `select ship_breakdown_node_id from fleet.finding_comment where mms_reference = 'CC-BD-001'`,
    )
    assert.equal(findingCheck.rows[0]!.ship_breakdown_node_id, newCheck.rows[0]!.id, 'Open finding must transfer to replacement node')
  })

  it('Phase 4 CMS/CHS Auto-Crediting & Phase 5 ESP Condition Logging + Non-Blocking Advisories', async () => {
    let meRow = await adminPool.query<{ id: string }>(
      `select id from fleet.ship_breakdown_node where ship_id = $1 and code = 'ME' and status = 'active'`,
      [shipAlphaId],
    )
    let wbtRow = await adminPool.query<{ id: string }>(
      `select id from fleet.ship_breakdown_node where ship_id = $1 and code = 'WBT-01' and status = 'active'`,
      [shipAlphaId],
    )
    let meId = meRow.rows[0]!.id
    let wbtId = wbtRow.rows[0]!.id

    // Phase 4: Verify CL-R (CMS scheme) item exists on ME and test crediting via private.credit_ship_breakdown_items_for_job
    let cmsBefore = await adminPool.query<{ id: string; last_credited_date: string | null; interval_months: number }>(
      `select si.id, si.last_credited_date, si.interval_months
         from fleet.ship_breakdown_survey_item si
         join core.survey_audit_catalog c on c.id = si.survey_catalog_id
        where si.ship_breakdown_node_id = $1 and c.code = 'CL-R'`,
      [meId],
    )
    assert.equal(cmsBefore.rows.length, 1, 'ME should have seeded CL-R survey item')
    assert.equal(cmsBefore.rows[0]!.last_credited_date, null)

    let jobRes = await adminPool.query<{ id: string }>(`
      insert into survey.job (
        job_type, ship_id, office_unit_id, job_status, description, created_by, updated_by
      ) values (
        'survey', '${shipAlphaId}', (select id from core.org_unit where code = 'SHA'),
        'draft', 'CMS Main Engine Inspection', '${surveyorId}', '${surveyorId}'
      ) returning id
    `)
    let jobId = jobRes.rows[0]!.id

    let lineRes = await adminPool.query<{ id: string }>(`
      insert into survey.survey_line (
        job_id, survey_catalog_id, description, created_by, updated_by
      ) values (
        '${jobId}', (select id from core.survey_audit_catalog where code = 'CL-R'), 'CL-R Line', '${surveyorId}', '${surveyorId}'
      ) returning id
    `)
    let lineId = lineRes.rows[0]!.id

    await adminPool.query(`
      insert into core.checklist_result (code, description, outcome, credits_breakdown_item)
      values ('X', 'Inspected and found in order', 'satisfactory', true)
      on conflict (code) do update set outcome = excluded.outcome, credits_breakdown_item = excluded.credits_breakdown_item;
      insert into survey.checklist_entry (
        job_id, survey_line_id, ship_breakdown_node_id, result, recorded_by
      ) values (
        '${jobId}', '${lineId}', '${meId}', 'X', '${surveyorId}'
      )
    `)

    let creditedRes = await adminPool.query<{ credited: number }>(
      `select private.credit_ship_breakdown_items_for_job($1) as credited`,
      [jobId],
    )
    assert.equal(creditedRes.rows[0]!.credited, 1, 'Satisfactory checklist entry on ME must credit its CL-R item')

    let cmsAfter = await adminPool.query<{ last_credited_date: string | null; next_due_date: string | null; last_credited_job_id: string | null }>(
      `select last_credited_date::text, next_due_date::text, last_credited_job_id from fleet.ship_breakdown_survey_item where id = $1`,
      [cmsBefore.rows[0]!.id],
    )
    assert.ok(cmsAfter.rows[0]!.last_credited_date !== null, 'last_credited_date must be populated')
    assert.ok(cmsAfter.rows[0]!.next_due_date !== null, 'next_due_date must be advanced')
    assert.equal(cmsAfter.rows[0]!.last_credited_job_id, jobId)

    // Phase 5: Record poor coating condition on WBT-01 (ballast tank) -> produces ESP advisory
    let condRes = await postForm(
      surveyor,
      routes.shipBreakdown.conditionRecord.href({ id: shipAlphaId, nodeId: wbtId }),
      {
        assessed_date: '2026-12-10',
        coating_condition: 'poor',
        coating_type: 'hard',
        corrosion_level: 'substantial',
        wastage_pct: '12.5',
        remarks: 'Localized breakdown on aft bulkhead',
      },
    )
    assert.equal(condRes.status, 303)
    assert.ok((condRes.headers.get('location') ?? '').includes('message='), 'Condition recording must succeed')

    // Verify ESP advisory surfaces on /ships/:id JSON and HTML, and on /ships/:id/breakdown
    let shipDetailJson = await router.fetch(new URL(routes.ships.detail.href({ id: shipAlphaId }), 'http://localhost'), {
      headers: { Cookie: surveyor.cookie, Accept: 'application/json' },
    })
    assert.equal(shipDetailJson.status, 200)
    let detailPayload = (await shipDetailJson.json()) as {
      espAdvisories: Array<{ kind: string; code: string }>
    }
    assert.ok(
      detailPayload.espAdvisories.some((a) => a.kind === 'esp_annual_examination_candidate' && a.code === 'WBT-01'),
      'Poor coating on ballast tank must produce esp_annual_examination_candidate advisory',
    )

    let shipDetailHtml = await router.fetch(new URL(routes.ships.detail.href({ id: shipAlphaId }), 'http://localhost'), {
      headers: { Cookie: surveyor.cookie },
    })
    assert.equal(shipDetailHtml.status, 200)
    let detailHtml = await shipDetailHtml.text()
    assert.ok(detailHtml.includes('ESP advisories:'), 'Ship detail page must surface ESP advisory banner')
    assert.ok(detailHtml.includes('WBT-01'), 'ESP advisory must identify WBT-01')
  })
})

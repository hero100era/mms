-- =============================================================================
-- pgTAP suite: ADR-0041 Flag Delegation 3-Grid Matrix Governance & Security
-- =============================================================================
begin;
set search_path = extensions, public;

select plan(36);

-- 1. All obsolete legacy & superseded ADR-0041 tables are dropped
select ok(
  to_regclass('core.flag_ro_agreement') is null
  and to_regclass('core.flag_cert_authorization') is null
  and to_regclass('core.flag_survey_authorization') is null
  and to_regclass('core.ro_capability') is null
  and to_regclass('core.ro_delegation_clause') is null
  and to_regclass('core.ro_delegation_condition') is null
  and to_regclass('core.flag_certificate_issuance_policy') is null
  and to_regclass('core.certificate_issuance_route') is null,
  'all obsolete flag authorization and capability/clause/policy tables are removed'
);

-- 2. Reference catalogs populated with codes ONLY (including plan_approval_type)
select ok(
  (select count(*) from core.certificate_document_outcome) >= 5
  and (select count(*) from core.maritime_convention) >= 23
  and (select count(*) from core.plan_approval_type) >= 20,
  'reference catalogs (outcomes, conventions, plan_approval_type) are populated'
);

-- 3a-3r. Individual assertions for default RO agreements, IMO GISIS, ILO ratifications, and HSSC
-- Note: exclude the deterministic synthetic testenv fixture RO agreement (00000000-0000-4000-8500-000000000001)
-- seeded by db/fixtures/testenv-fixtures.sql when running after npm run db:seed:test.
select is(
  (select count(*)::int from core.ro_delegation_instrument where id <> '00000000-0000-4000-8500-000000000001'::uuid),
  0,
  'zero default RO delegation instruments are seeded (excluding testenv fixture)'
);
select is(
  (select count(*)::int from core.flag_cert_matrix where instrument_id <> '00000000-0000-4000-8500-000000000001'::uuid),
  0,
  'zero default flag_cert_matrix rows are seeded (excluding testenv fixture)'
);
select is(
  (select count(*)::int from core.flag_survey_matrix where instrument_id <> '00000000-0000-4000-8500-000000000001'::uuid),
  0,
  'zero default flag_survey_matrix rows are seeded (excluding testenv fixture)'
);
select is(
  (select count(*)::int from core.flag_plan_matrix where instrument_id <> '00000000-0000-4000-8500-000000000001'::uuid),
  0,
  'zero default flag_plan_matrix rows are seeded (excluding testenv fixture)'
);
select ok(
  (select count(*)::int from core.flag) >= 199,
  'core.flag contains at least 199 flag states'
);
select ok(
  (select count(*)::int from core.flag_convention_applicability where status = 'active') >= 4378,
  'at least 4378 active flag_convention_applicability records are seeded'
);
select ok(
  exists (
    select 1 from core.flag_convention_applicability
     where flag_code = 'PA' and convention_code = 'SOLAS' and party_status = 'party' and status = 'active'
  ),
  'PA is an active party to SOLAS'
);
select ok(
  exists (
    select 1 from core.flag_convention_applicability
     where flag_code = 'HK' and convention_code = 'SOLAS' and party_status = 'territorial_extension' and status = 'active'
  ),
  'HK has active territorial_extension for SOLAS'
);
select ok(
  exists (
    select 1 from core.flag_convention_applicability
     where flag_code = 'SM' and convention_code = 'SOLAS_PROT_88' and party_status = 'party' and status = 'active'
  ) and exists (
    select 1 from core.flag_convention_applicability
     where flag_code = 'SM' and convention_code = 'LL_PROT_88' and party_status = 'non_party' and status = 'active'
  ),
  'SM has per-protocol SOLAS_PROT_88=party and LL_PROT_88=non_party'
);
select is(
  private.is_cert_hssc_eligible('SM', 'SC', null),
  true,
  'SM SC certificate is HSSC eligible'
);
select is(
  private.is_cert_hssc_eligible('SM', 'ILL', 'LL-A'),
  false,
  'SM ILL certificate is not HSSC eligible without LL_PROT_88'
);
select is(
  (select count(distinct flag_code)::int from core.flag_convention_applicability where convention_code = 'MLC_2006' and status = 'active'),
  199,
  'MLC_2006 has active ratification records for all 199 flags'
);
select ok(
  exists (select 1 from core.flag_convention_applicability where flag_code = 'PA' and convention_code = 'MLC_2006' and party_status = 'party' and status = 'active')
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'HK' and convention_code = 'MLC_2006' and party_status = 'territorial_extension' and status = 'active')
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'FO' and convention_code = 'MLC_2006' and party_status = 'territorial_extension' and status = 'active')
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'US' and convention_code = 'MLC_2006' and party_status = 'non_party' and status = 'active'),
  'MLC_2006 representative flags (PA, HK, FO, US) match expected statuses'
);
select ok(
  exists (
    select 1 from core.flag_convention_applicability
     where flag_code = 'CU' and convention_code = 'MLC_2006' and party_status = 'non_party' and status = 'active'
       and effective_period @> '2026-12-22T00:00:00Z'::timestamptz
  ) and exists (
    select 1 from core.flag_convention_applicability
     where flag_code = 'CU' and convention_code = 'MLC_2006' and party_status = 'party' and status = 'active'
       and effective_period @> '2027-06-12T00:00:00Z'::timestamptz
  ),
  'CU MLC_2006 transitions from non_party to party on effective window'
);
select is(
  (select count(distinct flag_code)::int from core.flag_convention_applicability where convention_code = 'ILO92' and status = 'active'),
  199,
  'ILO92 has active ratification records for all 199 flags'
);
select is(
  (select count(distinct flag_code)::int from core.flag_convention_applicability where convention_code = 'ILO133' and status = 'active'),
  199,
  'ILO133 has active ratification records for all 199 flags'
);
select is(
  (select count(distinct flag_code)::int from core.flag_convention_applicability where convention_code = 'ILO152' and status = 'active'),
  199,
  'ILO152 has active ratification records for all 199 flags'
);
select ok(
  exists (select 1 from core.flag_convention_applicability where flag_code = 'PA' and convention_code = 'ILO92' and party_status = 'denounced' and status = 'active')
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'CU' and convention_code = 'ILO92' and party_status = 'party' and status = 'active' and effective_period @> '2026-12-22T00:00:00Z'::timestamptz)
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'CU' and convention_code = 'ILO92' and party_status = 'denounced' and status = 'active' and effective_period @> '2027-06-12T00:00:00Z'::timestamptz)
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'UY' and convention_code = 'ILO133' and party_status = 'party' and status = 'active')
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'GB' and convention_code = 'ILO133' and party_status = 'denounced' and status = 'active')
  and exists (select 1 from core.flag_convention_applicability where flag_code = 'DK' and convention_code = 'ILO152' and party_status = 'party' and status = 'active'),
  'ILO92/ILO133/ILO152 representative flags match expected statuses'
);

create temp table _tf (k text primary key, v text) on commit drop;
grant all on _tf to public;

do $$
declare
  v_comp_id uuid;
  v_mgr_id uuid;
  v_surv_id uuid;
  v_ship_id uuid;
  v_unscanned_doc uuid;
  v_clean_doc uuid;
  v_survey_cat_id integer;
begin
  select id into v_comp_id from iam.app_user where email = 'compliance.ho@test.mms.local';
  select id into v_mgr_id from iam.app_user where email = 'manager.shanghai@test.mms.local';
  select id into v_surv_id from iam.app_user where email = 'surveyor.shanghai@test.mms.local';
  select id into v_survey_cat_id from core.survey_audit_catalog where code = 'SC-A' limit 1;

  insert into core.flag (code, name, fullname, is_hssc)
  values ('T1', 'TestFlag1', 'Test Flag Administration 1', true)
  on conflict (code) do nothing;

  insert into fleet.ship (imo_number, name, gross_tonnage, flag_code)
  values
    ('9100009', 'MV TEST DELEGATION', 12000, 'T1')
  returning id into v_ship_id;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_id, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into core.document (entity_type, entity_id, doc_type, title, status, created_by)
  values ('ship', v_ship_id, 'ro_unscanned', 'Unscanned RO Agreement', 'active', v_comp_id)
  returning id into v_unscanned_doc;

  insert into core.document_version (
    document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status, created_by
  ) values (
    v_unscanned_doc, 1, 'test/unscanned-ro.pdf', 'unscanned-ro.pdf', 'application/pdf', 1024,
    decode(repeat('aa', 32), 'hex'), 'pending', v_comp_id
  );

  insert into core.document (entity_type, entity_id, doc_type, title, status, created_by)
  values ('ship', v_ship_id, 'ro_clean', 'Clean RO Agreement', 'active', v_comp_id)
  returning id into v_clean_doc;

  insert into core.document_version (
    document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256, scan_status, created_by
  ) values (
    v_clean_doc, 1, 'test/clean-ro.pdf', 'clean-ro.pdf', 'application/pdf', 2048,
    decode(repeat('bb', 32), 'hex'), 'clean', v_comp_id
  );

  insert into _tf values
    ('comp_id', v_comp_id::text),
    ('mgr_id', v_mgr_id::text),
    ('surv_id', v_surv_id::text),
    ('ship_id', v_ship_id::text),
    ('unscanned_doc', v_unscanned_doc::text),
    ('clean_doc', v_clean_doc::text),
    ('survey_cat_id', v_survey_cat_id::text);
end $$;

-- 4. RBAC: surveyor cannot create RO instruments
set local role int_surveyor;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tf where k = 'surv_id'), 'role', 'int_surveyor')::text, true);

select throws_ok(
  $$select api.ro_delegation_instrument_create('T1', 'ro_agreement', 'RO-T1-DENY', 'Unauthorized')$$,
  '42501',
  null,
  'int_surveyor is denied permission to create RO delegation instruments'
);

-- 5. Clean-document guard: unscanned source document rejected
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tf where k = 'comp_id'), 'role', 'int_compliance')::text, true);

select throws_ok(
  $$select api.ro_delegation_instrument_create(
      'T1', 'ro_agreement', 'RO-T1-UNSCANNED', 'Unscanned Doc',
      now(), null, null, null, null, null,
      (select v::uuid from _tf where k = 'unscanned_doc')
    )$$,
  '42501',
  null,
  'instrument creation rejects unscanned source documents'
);

-- 6. Compliance creates instrument with clean document + populates all 3 matrices in batch
do $$
declare
  v_inst_id uuid;
  v_c integer;
  v_s integer;
  v_p integer;
begin
  v_inst_id := api.ro_delegation_instrument_create(
    'T1', 'ro_agreement', 'RO-T1-2026', 'Test Flag 1 RO Agreement',
    now() - interval '1 day', null, current_date,
    'Flag Officer', 'flag@t1.example', '+1-555-0100',
    (select v::uuid from _tf where k = 'clean_doc')
  );
  insert into _tf values ('inst_id', v_inst_id::text);

  v_c := api.flag_cert_matrix_save_batch(
    v_inst_id,
    jsonb_build_array(
      jsonb_build_object(
        'cert_code', 'SC',
        'document_outcome_code', 'CONVENTION_CERT',
        'full_term_auth', 'full',
        'short_term_auth', 'full',
        'endorse_auth', 'full',
        'extend_auth', 'case_by_case',
        'exemption_auth', 'admin_only',
        'max_validity_months', 60
      )
    )
  );
  v_s := api.flag_survey_matrix_save_batch(
    v_inst_id,
    jsonb_build_array(
      jsonb_build_object(
        'survey_catalog_id', (select v::integer from _tf where k = 'survey_cat_id'),
        'auth_level', 'full'
      )
    )
  );
  v_p := api.flag_plan_matrix_save_batch(
    v_inst_id,
    jsonb_build_array(
      jsonb_build_object(
        'plan_type_code', 'SSP',
        'auth_level', 'review_and_recommend'
      )
    )
  );
end $$;

select ok(
  (select cert_matrix_count = 1 and survey_matrix_count = 1 and plan_matrix_count = 1
     from api.ro_delegation_instruments
    where id = (select v::uuid from _tf where k = 'inst_id')),
  'batch save populates cert, survey, and plan matrices on draft instrument'
);

-- 7. Four-eyes: submitter cannot self-approve instrument
select lives_ok(
  $$select api.ro_delegation_instrument_submit((select v::uuid from _tf where k = 'inst_id'))$$,
  'compliance submits draft RO instrument for review'
);

select throws_ok(
  $$select api.ro_delegation_instrument_approve((select v::uuid from _tf where k = 'inst_id'))$$,
  '42501',
  null,
  'four-eyes violation: submitter cannot self-approve RO instrument'
);

-- 8. Matrix edits blocked once instrument is pending_review
select throws_ok(
  $$select api.flag_cert_matrix_upsert((select v::uuid from _tf where k = 'inst_id'), 'SE', 'CONVENTION_CERT', 'full')$$,
  '22023',
  null,
  'matrix edits are blocked once instrument leaves draft status'
);

-- 9. Manager approves instrument (four-eyes satisfied)
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tf where k = 'mgr_id'), 'role', 'int_manager')::text, true);

select lives_ok(
  $$select api.ro_delegation_instrument_approve((select v::uuid from _tf where k = 'inst_id'))$$,
  'manager approves pending_review RO instrument under four-eyes control'
);

-- 10. Cloning via supersedes_id copies all 3 matrices into new draft revision
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tf where k = 'comp_id'), 'role', 'int_compliance')::text, true);

do $$
declare
  v_inst2 uuid;
begin
  v_inst2 := api.ro_delegation_instrument_create(
    'T1', 'addendum', 'RO-T1-2026-R2', 'Test Flag 1 Addendum Rev 2',
    now(), null, current_date, null, null, null, null,
    (select v::uuid from _tf where k = 'inst_id')
  );
  insert into _tf values ('inst2_id', v_inst2::text);
end $$;

select ok(
  (select version_no = 2 and cert_matrix_count = 1 and survey_matrix_count = 1 and plan_matrix_count = 1
     from api.ro_delegation_instruments
    where id = (select v::uuid from _tf where k = 'inst2_id')),
  'superseding draft revision automatically clones all 3 matrices and increments version_no'
);

-- 11. Suspension requires non-empty reason and suspends active instrument
select throws_ok(
  $$select api.ro_delegation_instrument_suspend((select v::uuid from _tf where k = 'inst_id'), '   ')$$,
  '22023',
  null,
  'suspending an active RO instrument requires a non-empty reason'
);

select lives_ok(
  $$select api.ro_delegation_instrument_suspend((select v::uuid from _tf where k = 'inst_id'), 'Temporary suspension notice')$$,
  'active RO instrument can be suspended with reason'
);

-- 12. Immutable evaluation ledger blocks UPDATE and DELETE
reset role;
do $$
declare
  v_eval_id uuid;
begin
  v_eval_id := private.record_flag_authorization_evaluation(
    jsonb_build_object(
      'eval_scope', 'certificate',
      'ship_id', (select v from _tf where k = 'ship_id'),
      'flag_code', 'T1',
      'cert_code', 'SC',
      'operation_code', 'full_term',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'no_active_delegation_instrument',
      'reason_detail', 'Test immutability'
    ),
    null, null
  );
  insert into _tf values ('eval_id', v_eval_id::text);
end $$;

select throws_ok(
  $$update fleet.flag_authorization_evaluation set decision = 'AUTHORIZED' where id = (select v::uuid from _tf where k = 'eval_id')$$,
  '42501',
  null,
  'flag_authorization_evaluation ledger blocks UPDATE'
);

select throws_ok(
  $$delete from fleet.flag_authorization_evaluation where id = (select v::uuid from _tf where k = 'eval_id')$$,
  '42501',
  null,
  'flag_authorization_evaluation ledger blocks DELETE'
);

-- 13. Flag-specific national certificate, survey, and plan items on draft instrument
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tf where k = 'comp_id'), 'role', 'int_compliance')::text, true);

select is(
  api.flag_national_cert_add(
    (select v::uuid from _tf where k = 'inst2_id'),
    'T1-NSC',
    'Test Flag 1 National Safety Certificate',
    'annual_4',
    'NATIONAL_CERT',
    'full', 'full', 'case_by_case', 'full', 'none', 'none', 60, 'National rule'
  ),
  'T1-NSC',
  'flag_national_cert_add creates flag-specific national certificate and matrix row'
);

select ok(
  exists (
    select 1 from api.certificate_types
     where code = 'T1-NSC' and flag_code = 'T1'
  ) and exists (
    select 1 from api.flag_cert_matrices
     where instrument_id = (select v::uuid from _tf where k = 'inst2_id')
       and cert_code = 'T1-NSC'
       and document_outcome_code = 'NATIONAL_CERT'
       and conditional_auth = 'case_by_case'
  ),
  'national certificate is visible in api.certificate_types with flag_code and in flag_cert_matrices'
);

do $$
declare
  v_sid integer;
  v_pcode text;
begin
  v_sid := api.flag_national_survey_add(
    (select v::uuid from _tf where k = 'inst2_id'),
    'T1-NSC-I',
    'Test Flag 1 National Safety Initial Survey',
    'survey',
    'T1-NSC',
    'I',
    'full',
    'National initial survey',
    null
  );
  v_pcode := api.flag_national_plan_add(
    (select v::uuid from _tf where k = 'inst2_id'),
    'T1-NAT-STAB',
    'Test Flag 1 National Stability Booklet',
    'stability',
    null,
    'full_approval',
    'Domestic stability requirement',
    null
  );
  if v_sid <= 0 or v_pcode <> 'T1-NAT-STAB' then
    raise exception 'unexpected return values from national survey/plan add';
  end if;
end $$;

select ok(
  exists (
    select 1 from api.survey_audit_catalog where code = 'T1-NSC-I' and flag_code = 'T1'
  )
  and exists (
    select 1 from api.flag_survey_matrices
     where instrument_id = (select v::uuid from _tf where k = 'inst2_id')
       and survey_catalog_code = 'T1-NSC-I'
       and auth_level = 'full'
  )
  and exists (
    select 1 from api.plan_approval_types where code = 'T1-NAT-STAB' and flag_code = 'T1' and certificate_type_code is null
  )
  and exists (
    select 1 from api.flag_plan_matrices
     where instrument_id = (select v::uuid from _tf where k = 'inst2_id')
       and plan_type_code = 'T1-NAT-STAB'
       and auth_level = 'full_approval'
  ),
  'flag_national_survey_add and flag_national_plan_add create flag-scoped catalog items and matrix rows'
);

-- Cross-flag isolation: PA cannot add T1's national cert to PA's matrix
do $$
declare
  v_t2_inst uuid;
begin
  v_t2_inst := api.ro_delegation_instrument_create(
    'PA', 'ro_agreement', 'RO-PA-TEST-2026', 'Panama Isolation Test RO Agreement', now()
  );
  insert into _tf values ('t2_inst_id', v_t2_inst::text);
end $$;

select throws_ok(
  $$select api.flag_cert_matrix_upsert(
      (select v::uuid from _tf where k = 't2_inst_id'),
      'T1-NSC', 'NATIONAL_CERT', 'full'
    )$$,
  '22023',
  null,
  'cross-flag guard blocks referencing another flag national certificate in matrix'
);

select * from finish();
rollback;

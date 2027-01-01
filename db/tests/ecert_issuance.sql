-- =============================================================================
-- pgTAP suite: e-Certificate Issuance, Storage Key Persistence, Write-Once
-- Immutability Trigger, Onboard Public Verification, & Template Content Four-Eyes
-- (EC-1, EC-2, EC-3, EC-7, EC-8)
-- =============================================================================
begin;
set search_path = extensions, public;

select plan(18);

create temp table _et (k text primary key, v text) on commit drop;
grant all on _et to public;

do $$
declare
  v_comp_id uuid;
  v_mgr_id uuid;
  v_ship_a uuid;
  v_ship_b uuid;
  v_cert_valid uuid;
  v_cert_withdrawn uuid;
  v_cert_expired uuid;
  v_job_id uuid;
  v_line_draft uuid;
  v_line_onboard uuid;
  v_org_id uuid;
  v_unit_id uuid;
begin
  select id into v_comp_id from iam.app_user where email = 'compliance.ho@test.mms.local';
  select id into v_mgr_id from iam.app_user where email = 'manager.shanghai@test.mms.local';
  select id into v_org_id from party.organization limit 1;
  select id into v_unit_id from core.org_unit where name ilike '%shanghai%' limit 1;

  insert into fleet.ship (imo_number, name, gross_tonnage, flag_code, responsible_office_unit_id)
  values
    ('9876505', 'MV ECERT ALPHA', 32000, 'PA', v_unit_id)
  returning id into v_ship_a;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_a, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship (imo_number, name, gross_tonnage, flag_code, responsible_office_unit_id)
  values
    ('9876517', 'MV ECERT BETA', 18000, 'PA', v_unit_id)
  returning id into v_ship_b;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_b, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.certificate (
    certificate_no, version, ship_id, org_id, status, issuing_society_code,
    cert_code, validity_type, category, internal_category, issue_date, expiry_date, is_active
  ) values (
    900001, 1, v_ship_a, v_org_id, 'V', 'RINA',
    'SC', 'F', (select code from core.certificate_category limit 1), (select code from core.certificate_internal_category limit 1), current_date, current_date + interval '5 years', true
  ) returning id into v_cert_valid;

  insert into fleet.certificate (
    certificate_no, version, ship_id, org_id, status, issuing_society_code,
    cert_code, validity_type, category, internal_category, issue_date, expiry_date, is_active
  ) values (
    900002, 1, v_ship_a, v_org_id, 'W', 'RINA',
    'SC', 'F', (select code from core.certificate_category limit 1), (select code from core.certificate_internal_category limit 1), current_date, current_date + interval '5 years', true
  ) returning id into v_cert_withdrawn;

  insert into fleet.certificate (
    certificate_no, version, ship_id, org_id, status, issuing_society_code,
    cert_code, validity_type, category, internal_category, issue_date, expiry_date, is_active
  ) values (
    900003, 1, v_ship_a, v_org_id, 'V', 'RINA',
    'SC', 'F', (select code from core.certificate_category limit 1), (select code from core.certificate_internal_category limit 1), current_date - interval '6 years', current_date - interval '10 days', true
  ) returning id into v_cert_expired;

  insert into survey.job (
    job_type, ship_id, org_id, office_unit_id, lead_user_id, job_status
  ) values (
    'survey', v_ship_a, v_org_id, v_unit_id, v_comp_id, 'draft'
  ) returning id into v_job_id;

  insert into survey.certificate_line (
    job_id, action_code, cert_code, validity_type, category, internal_category,
    certificate_no, version, expiry_date, line_status
  ) values (
    v_job_id, (select code from core.certificate_action limit 1), 'SC', 'S',
    (select code from core.certificate_category limit 1),
    (select code from core.certificate_internal_category limit 1),
    900004, 1, current_date + interval '5 months', 'active'
  ) returning id into v_line_draft;

  insert into survey.certificate_line (
    job_id, action_code, cert_code, validity_type, category, internal_category,
    certificate_no, version, expiry_date, line_status, onboard_locked_at, issued_onboard_at
  ) values (
    v_job_id, (select code from core.certificate_action limit 1), 'SC', 'S',
    (select code from core.certificate_category limit 1),
    (select code from core.certificate_internal_category limit 1),
    900005, 1, current_date + interval '5 months', 'active', now(), now()
  ) returning id into v_line_onboard;

  insert into _et values
    ('comp_id', v_comp_id::text),
    ('mgr_id', v_mgr_id::text),
    ('ship_a', v_ship_a::text),
    ('ship_b', v_ship_b::text),
    ('cert_valid', v_cert_valid::text),
    ('cert_withdrawn', v_cert_withdrawn::text),
    ('cert_expired', v_cert_expired::text),
    ('line_draft', v_line_draft::text),
    ('line_onboard', v_line_onboard::text);
end $$;

set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'mgr_id'), 'role', 'int_manager')::text, true);

-- 1. Allocate UTN returns 64-bit hex format (MMS-YYYY-<16 HEX>)
do $$
declare
  v_res jsonb;
  v_res2 jsonb;
begin
  v_res := api.certificate_allocate_utn(
    p_certificate_id => (select v::uuid from _et where k = 'cert_valid'),
    p_ship_id => (select v::uuid from _et where k = 'ship_a')
  );
  v_res2 := api.certificate_allocate_utn(
    p_certificate_id => (select v::uuid from _et where k = 'cert_valid'),
    p_ship_id => (select v::uuid from _et where k = 'ship_a')
  );
  insert into _et values
    ('utn1', v_res->>'utn'),
    ('utn2', v_res2->>'utn');
end $$;

select matches(
  (select v from _et where k = 'utn1'),
  '^MMS-[0-9]{4}-[0-9A-F]{16}$',
  'EC-6: allocated UTN has 64-bit (16 hex char) suffix'
);

-- 2. Allocation is idempotent before issuance
select is(
  (select v from _et where k = 'utn2'),
  (select v from _et where k = 'utn1'),
  'EC-5: repeated allocate_utn returns identical UTN before recording'
);

-- 3. Mismatched ship_id is rejected (EC-8)
select throws_ok(
  $$select api.certificate_allocate_utn(
      p_certificate_id => (select v::uuid from _et where k = 'cert_valid'),
      p_ship_id => (select v::uuid from _et where k = 'ship_b')
    )$$,
  'P0002',
  'certificate_not_found',
  'EC-8: allocate_utn rejects mismatched ship_id'
);

-- 4. Withdrawn certificate rejected (CE-3)
select throws_ok(
  $$select api.certificate_allocate_utn(p_certificate_id => (select v::uuid from _et where k = 'cert_withdrawn'))$$,
  '22023',
  null,
  'CE-3: allocate_utn rejects withdrawn certificate'
);

-- 5. Expired certificate rejected (CE-3)
select throws_ok(
  $$select api.certificate_allocate_utn(p_certificate_id => (select v::uuid from _et where k = 'cert_expired'))$$,
  '22023',
  null,
  'CE-3: allocate_utn rejects expired certificate'
);

-- 6. Draft (not onboard-locked/posted) certificate_line rejected (CE-3)
select throws_ok(
  $$select api.certificate_allocate_utn(p_certificate_line_id => (select v::uuid from _et where k = 'line_draft'))$$,
  '22023',
  null,
  'CE-3: allocate_utn rejects un-locked draft certificate line'
);

-- 7. Record issued PDF stores issued_pdf_storage_key (EC-1) and returns it
select is(
  (api.certificate_record_issued_pdf(
    p_certificate_id => (select v::uuid from _et where k = 'cert_valid'),
    p_utn => (select v from _et where k = 'utn1'),
    p_data_snapshot => jsonb_build_object('ship', jsonb_build_object('name', 'MV ECERT ALPHA', 'imoNumber', '9876505')),
    p_pdf_sha256 => repeat('a', 64),
    p_signed_at => now(),
    p_signer_subject => 'CN=Test CA',
    p_signature_level => 'PAdES-B-B',
    p_issued_pdf_storage_key => 'ecerts/' || (select v from _et where k = 'utn1') || '/' || repeat('a', 64) || '.pdf'
  )->>'issuedPdfStorageKey'),
  'ecerts/' || (select v from _et where k = 'utn1') || '/' || repeat('a', 64) || '.pdf',
  'EC-1: certificate_record_issued_pdf persists and returns issuedPdfStorageKey'
);

-- 8. Write-once RPC rejects second recording attempt (CE-2 / EC-6)
select throws_ok(
  $$select api.certificate_record_issued_pdf(
      p_certificate_id => (select v::uuid from _et where k = 'cert_valid'),
      p_utn => (select v from _et where k = 'utn1'),
      p_data_snapshot => '{}'::jsonb,
      p_pdf_sha256 => repeat('b', 64),
      p_signed_at => now(),
      p_signature_level => 'PAdES-B-B'
    )$$,
  '22023',
  null,
  'CE-2: certificate_record_issued_pdf rejects second issuance attempt'
);

-- 9. Direct table UPDATE on issued_pdf_storage_key or pdf_sha256 blocked by immutability trigger
reset role;
select throws_ok(
  $$update fleet.certificate set issued_pdf_storage_key = 'ecerts/tampered.pdf' where id = (select v::uuid from _et where k = 'cert_valid')$$,
  '22023',
  null,
  'EC-1/CE-2: immutability trigger blocks mutation of issued_pdf_storage_key'
);

-- 10 & 11. Public verify minimization (without IMO vs with IMO)
set local role web_anon;
select is(
  (api.certificate_verify_public((select v from _et where k = 'utn1'), null)->>'detailsRestricted'),
  'true',
  'CE-6: verify_public without IMO returns detailsRestricted=true'
);

select is(
  (api.certificate_verify_public((select v from _et where k = 'utn1'), '9876505')->>'shipName'),
  'MV ECERT ALPHA',
  'CE-6: verify_public with matching IMO returns vessel particulars'
);

-- 12. Onboard-issued certificate_line is verifiable prior to office release (EC-2)
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'mgr_id'), 'role', 'int_manager')::text, true);
do $$
declare
  v_onb_alloc jsonb;
begin
  v_onb_alloc := api.certificate_allocate_utn(p_certificate_line_id => (select v::uuid from _et where k = 'line_onboard'));
  perform api.certificate_record_issued_pdf(
    p_certificate_line_id => (select v::uuid from _et where k = 'line_onboard'),
    p_utn => v_onb_alloc->>'utn',
    p_data_snapshot => jsonb_build_object('ship', jsonb_build_object('name', 'MV ECERT ALPHA', 'imoNumber', '9876505')),
    p_pdf_sha256 => repeat('c', 64),
    p_signed_at => now(),
    p_signer_subject => 'CN=Test CA',
    p_signature_level => 'PAdES-B-B',
    p_issued_pdf_storage_key => 'ecerts/' || (v_onb_alloc->>'utn') || '/' || repeat('c', 64) || '.pdf'
  );
  insert into _et values ('utn_onboard', v_onb_alloc->>'utn');
end $$;

set local role web_anon;
select is(
  (api.certificate_verify_public((select v from _et where k = 'utn_onboard'), '9876505')->>'issuanceStage'),
  'onboard_pending_release',
  'EC-2: onboard-issued certificate_line UTN is publicly verifiable before office release'
);

-- 13, 14, 15. Template content-author four-eyes (EC-7)
-- Author A (compliance) creates template with RML
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'comp_id'), 'role', 'int_compliance')::text, true);
select api.certificate_template_upsert(
  p_code => 'TPL_EC7_TEST',
  p_name => 'EC7 Four Eyes Test',
  p_version => '1.0',
  p_cert_code => 'SC',
  p_rml_content => '<document><story><para>Test</para></story></document>'
);

-- Colleague B (manager) makes a trivial metadata-only edit (no RML change)
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'mgr_id'), 'role', 'int_manager')::text, true);
select api.certificate_template_upsert(
  p_code => 'TPL_EC7_TEST',
  p_name => 'EC7 Four Eyes Test (metadata edit)',
  p_version => '1.0',
  p_cert_code => 'SC'
);

-- Author A still cannot publish despite updated_by now being B (EC-7)
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'comp_id'), 'role', 'int_compliance')::text, true);
select throws_ok(
  $$select api.certificate_template_publish('TPL_EC7_TEST')$$,
  '42501',
  null,
  'EC-7: original RML content author cannot publish after another user makes a metadata-only edit'
);

-- Colleague B (who did not edit RML, only metadata) cannot publish either because updated_by = B
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'mgr_id'), 'role', 'int_manager')::text, true);
select throws_ok(
  $$select api.certificate_template_publish('TPL_EC7_TEST')$$,
  '42501',
  null,
  'EC-7: last updater also cannot self-publish'
);

-- Fresh template created by A can be published directly by independent publisher B
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'comp_id'), 'role', 'int_compliance')::text, true);
select api.certificate_template_upsert(
  p_code => 'TPL_EC7_OK',
  p_name => 'EC7 Independent Publish',
  p_version => '1.0',
  p_cert_code => 'SC',
  p_rml_content => '<document><story><para>OK</para></story></document>'
);

set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'mgr_id'), 'role', 'int_manager')::text, true);
select is(
  api.certificate_template_publish('TPL_EC7_OK'),
  'TPL_EC7_OK',
  'EC-7: independent publisher can publish draft template'
);

-- 16 & 17. EC-12: Allocated-but-unsigned UTNs must NOT verify publicly (both fleet.certificate and survey.certificate_line)
reset role;
do $$
declare
  v_ship_a uuid := (select v::uuid from _et where k = 'ship_a');
  v_org_id uuid := (select id from party.organization limit 1);
  v_job_id uuid := (select job_id from survey.certificate_line where id = (select v::uuid from _et where k = 'line_onboard'));
  v_cert_unsigned uuid;
  v_line_unsigned uuid;
begin
  insert into fleet.certificate (
    certificate_no, version, ship_id, org_id, status, issuing_society_code,
    cert_code, validity_type, category, internal_category, issue_date, expiry_date, is_active
  ) values (
    900006, 1, v_ship_a, v_org_id, 'V', 'RINA',
    'SC', 'F', (select code from core.certificate_category limit 1), (select code from core.certificate_internal_category limit 1), current_date, current_date + interval '5 years', true
  ) returning id into v_cert_unsigned;

  insert into survey.certificate_line (
    job_id, action_code, cert_code, validity_type, category, internal_category,
    certificate_no, version, expiry_date, line_status, onboard_locked_at, issued_onboard_at
  ) values (
    v_job_id, (select code from core.certificate_action limit 1), 'SC', 'S',
    (select code from core.certificate_category limit 1),
    (select code from core.certificate_internal_category limit 1),
    900007, 1, current_date + interval '5 months', 'active', now(), now()
  ) returning id into v_line_unsigned;

  insert into _et values
    ('cert_unsigned', v_cert_unsigned::text),
    ('line_unsigned', v_line_unsigned::text);
end $$;

set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _et where k = 'mgr_id'), 'role', 'int_manager')::text, true);
do $$
declare
  v_u1 text;
  v_u2 text;
begin
  v_u1 := api.certificate_allocate_utn(p_certificate_id => (select v::uuid from _et where k = 'cert_unsigned'))->>'utn';
  v_u2 := api.certificate_allocate_utn(p_certificate_line_id => (select v::uuid from _et where k = 'line_unsigned'))->>'utn';
  insert into _et values ('utn_cert_unsigned', v_u1), ('utn_line_unsigned', v_u2);
end $$;

set local role web_anon;
select is(
  (api.certificate_verify_public((select v from _et where k = 'utn_cert_unsigned'), '9876505')->>'found')::boolean,
  false,
  'EC-12: fleet.certificate UTN allocated without signed PDF digest returns found=false'
);
select is(
  (api.certificate_verify_public((select v from _et where k = 'utn_line_unsigned'), '9876505')->>'found')::boolean,
  false,
  'EC-12: survey.certificate_line UTN allocated without signed PDF digest returns found=false'
);

-- 18. EC-17: Withdrawn signed onboard certificate_line verifies as found=true, isValid=false, statusLabel=Withdrawn
reset role;
update survey.certificate_line
   set line_status = 'withdrawn'
 where id = (select v::uuid from _et where k = 'line_onboard');

set local role web_anon;
select ok(
  (api.certificate_verify_public((select v from _et where k = 'utn_onboard'), '9876505')->>'found')::boolean is true
  and (api.certificate_verify_public((select v from _et where k = 'utn_onboard'), '9876505')->>'isValid')::boolean is false
  and (api.certificate_verify_public((select v from _et where k = 'utn_onboard'), '9876505')->>'statusLabel') = 'Withdrawn',
  'EC-17: withdrawn signed onboard certificate_line verifies explicitly as Withdrawn (isValid=false)'
);

select * from finish();
rollback;

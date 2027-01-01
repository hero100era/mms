-- =============================================================================
-- pgTAP suite: ADR-0041 3-Grid Matrix Evaluation (Certificates, Surveys, Plans)
-- & Fail-Closed post_job_report Enforcement
-- =============================================================================
begin;
set search_path = extensions, public;

select plan(23);

create temp table _tp (k text primary key, v text) on commit drop;
grant all on _tp to public;

do $$
declare
  v_comp_id uuid;
  v_mgr_id uuid;
  v_surv_id uuid;
  v_ship_p uuid;
  v_ship_np uuid;
  v_sc_a_id integer;
  v_sc_i_id integer;
begin
  select id into v_comp_id from iam.app_user where email = 'compliance.ho@test.mms.local';
  select id into v_mgr_id from iam.app_user where email = 'manager.shanghai@test.mms.local';
  select id into v_surv_id from iam.app_user where email = 'surveyor.shanghai@test.mms.local';
  select id into v_sc_a_id from core.survey_audit_catalog where code = 'SC-A' limit 1;
  select id into v_sc_i_id from core.survey_audit_catalog where code = 'SC-I' limit 1;

  -- Synthetic flags: P1 (SOLAS party), N1 (SOLAS non-party)
  insert into core.flag (code, name, fullname, is_hssc) values
    ('QP', 'PartyFlag', 'Synthetic Party Flag P1', true),
    ('N1', 'NonPartyFlag', 'Synthetic Non-Party Flag N1', false)
  on conflict (code) do nothing;

  insert into fleet.ship (imo_number, name, gross_tonnage, flag_code)
  values
    ('9200005', 'MV MATRIX PARTY', 25000, 'QP')
  returning id into v_ship_p;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_p, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into fleet.ship (imo_number, name, gross_tonnage, flag_code)
  values
    ('9200017', 'MV MATRIX NONPARTY', 15000, 'N1')
  returning id into v_ship_np;
  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary) values
    (v_ship_np, 'BC', 'BC', true)
  on conflict (ship_id, type_iacs, type_mms) do nothing;

  insert into _tp values
    ('comp_id', v_comp_id::text),
    ('mgr_id', v_mgr_id::text),
    ('surv_id', v_surv_id::text),
    ('ship_p', v_ship_p::text),
    ('ship_np', v_ship_np::text),
    ('sc_a_id', v_sc_a_id::text),
    ('sc_i_id', v_sc_i_id::text);
end $$;

-- 1. Fail-closed: no active agreement -> NOT_AUTHORIZED
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tp where k = 'comp_id'), 'role', 'int_compliance')::text, true);

select is(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term')->>'decision'),
  'NOT_AUTHORIZED',
  'fail-closed: certificate evaluation returns NOT_AUTHORIZED when no active agreement exists'
);

-- Seed active IMO convention applicability for P1 (party) and N1 (non_party)
do $$
declare
  v_c1 uuid;
  v_c2 uuid;
begin
  v_c1 := api.flag_convention_applicability_create('QP', 'SOLAS', 'party', now() - interval '10 days');
  perform api.flag_convention_applicability_submit(v_c1);
  v_c2 := api.flag_convention_applicability_create('N1', 'SOLAS', 'non_party', now() - interval '10 days');
  perform api.flag_convention_applicability_submit(v_c2);
  insert into _tp values ('conv_p1', v_c1::text), ('conv_n1', v_c2::text);
end $$;

-- Create draft agreements & populate all 3 matrices for P1 and N1
do $$
declare
  v_ip uuid;
  v_in uuid;
begin
  -- P1 Agreement
  v_ip := api.ro_delegation_instrument_create('QP', 'ro_agreement', 'RO-P1-2026', 'P1 RO Agreement', now() - interval '5 days');
  -- Grid 1: Certificates
  perform api.flag_cert_matrix_upsert(v_ip, 'SC', 'CONVENTION_CERT', 'full', 'full', 'case_by_case', 'full', 'case_by_case', 'admin_only', 'SOLAS', null, 60, null, 500, 100000, 'Standard cargo ships');
  perform api.flag_cert_matrix_upsert(v_ip, 'SE', 'CONVENTION_CERT', 'admin_only', 'full', 'none', 'full', 'none', 'none', 'SOLAS', null, 60);
  -- Grid 2: Surveys
  perform api.flag_survey_matrix_upsert(v_ip, (select v::integer from _tp where k = 'sc_a_id'), 'full', 'Annual survey delegated');
  perform api.flag_survey_matrix_upsert(v_ip, (select v::integer from _tp where k = 'sc_i_id'), 'case_by_case', 'Initial survey requires Flag letter');
  -- Grid 3: Plans
  perform api.flag_plan_matrix_upsert(v_ip, 'FIRE_CONTROL_PLAN', 'full_approval', 'Full approval delegated');
  perform api.flag_plan_matrix_upsert(v_ip, 'SOPEP', 'review_and_recommend', 'RO reviews, Flag stamps');
  perform api.flag_plan_matrix_upsert(v_ip, 'SSP', 'case_by_case', 'Case-by-case security plan');
  perform api.ro_delegation_instrument_submit(v_ip);

  -- N1 Agreement (non-party flag: SC misconfigured as CONVENTION_CERT, SE properly configured as SOC)
  v_in := api.ro_delegation_instrument_create('N1', 'ro_agreement', 'RO-N1-2026', 'N1 RO Agreement', now() - interval '5 days');
  perform api.flag_cert_matrix_upsert(v_in, 'SC', 'CONVENTION_CERT', 'full', 'full', 'none', 'none', 'none', 'none', 'SOLAS');
  perform api.flag_cert_matrix_upsert(v_in, 'SE', 'SOC', 'full', 'full', 'none', 'none', 'none', 'none', 'SOLAS');
  perform api.ro_delegation_instrument_submit(v_in);

  insert into _tp values ('inst_p1', v_ip::text), ('inst_n1', v_in::text);
end $$;

-- Manager approves conventions & both agreements (single four-eyes approval per agreement!)
set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tp where k = 'mgr_id'), 'role', 'int_manager')::text, true);

do $$
begin
  perform api.flag_convention_applicability_approve((select v::uuid from _tp where k = 'conv_p1'));
  perform api.flag_convention_applicability_approve((select v::uuid from _tp where k = 'conv_n1'));
  perform api.ro_delegation_instrument_approve((select v::uuid from _tp where k = 'inst_p1'));
  perform api.ro_delegation_instrument_approve((select v::uuid from _tp where k = 'inst_n1'));
end $$;

-- 2. Grid 1: Party flag + full -> AUTHORIZED (CONVENTION_CERT)
select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term')->>'decision') = 'AUTHORIZED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term')->>'document_outcome_code') = 'CONVENTION_CERT',
  'Grid 1: party flag with full_term_auth=full returns AUTHORIZED + CONVENTION_CERT'
);

-- 3. Grid 1: Non-party flag blocks CONVENTION_CERT via silent IMO guardrail
select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_np'), 'SC', 'full_term')->>'decision') = 'NOT_AUTHORIZED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_np'), 'SC', 'full_term')->>'reason_code') = 'flag_not_convention_party',
  'Grid 1: silent IMO guardrail blocks CONVENTION_CERT on non_party flag'
);

-- 4. Grid 1: Non-party flag configured with SOC -> AUTHORIZED (SOC)
select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_np'), 'SE', 'full_term')->>'decision') = 'AUTHORIZED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_np'), 'SE', 'full_term')->>'document_outcome_code') = 'SOC',
  'Grid 1: non_party flag configured with SOC returns AUTHORIZED + SOC'
);

-- 5. Grid 1: admin_only -> AUTHORIZED with SURVEY_RECOMMENDATION
select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SE', 'full_term')->>'decision') = 'AUTHORIZED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SE', 'full_term')->>'document_outcome_code') = 'SURVEY_RECOMMENDATION'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SE', 'full_term')->>'auth_level') = 'admin_only',
  'Grid 1: admin_only returns AUTHORIZED with SURVEY_RECOMMENDATION'
);

-- 6. Grid 1: none -> NOT_AUTHORIZED
select is(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SE', 'extend')->>'decision'),
  'NOT_AUTHORIZED',
  'Grid 1: action set to none returns NOT_AUTHORIZED'
);

-- 6b. Grid 1: conditional certificate with case_by_case -> APPROVAL_REQUIRED
select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'conditional')->>'decision') = 'APPROVAL_REQUIRED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SE', 'conditional')->>'decision') = 'NOT_AUTHORIZED',
  'Grid 1: conditional certificate enforces conditional_auth (case_by_case -> APPROVAL_REQUIRED, none -> NOT_AUTHORIZED)'
);

-- 7. Grid 1: case_by_case without vessel authorization -> APPROVAL_REQUIRED
select is(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'extend')->>'decision'),
  'APPROVAL_REQUIRED',
  'Grid 1: case_by_case without vessel authorization returns APPROVAL_REQUIRED'
);

-- 8. Grid 1: case_by_case with approved vessel authorization -> AUTHORIZED & caps validity
set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tp where k = 'comp_id'), 'role', 'int_compliance')::text, true);

do $$
declare
  v_ca_cert uuid;
  v_ca_surv uuid;
  v_ca_plan uuid;
begin
  v_ca_cert := api.flag_case_authorization_create(
    (select v::uuid from _tp where k = 'ship_p'), 'certificate', 'CASE-CERT-01',
    'SC', null, null, 'extend', now() - interval '1 hour', now() + interval '30 days', 3, '3-month extension letter'
  );
  perform api.flag_case_authorization_submit(v_ca_cert);

  v_ca_surv := api.flag_case_authorization_create(
    (select v::uuid from _tp where k = 'ship_p'), 'survey', 'CASE-SURV-01',
    null, (select v::integer from _tp where k = 'sc_i_id'), null, null, now() - interval '1 hour', now() + interval '30 days'
  );
  perform api.flag_case_authorization_submit(v_ca_surv);

  v_ca_plan := api.flag_case_authorization_create(
    (select v::uuid from _tp where k = 'ship_p'), 'plan', 'CASE-PLAN-01',
    null, null, 'SSP', null, now() - interval '1 hour', now() + interval '30 days'
  );
  perform api.flag_case_authorization_submit(v_ca_plan);

  insert into _tp values ('ca_cert', v_ca_cert::text), ('ca_surv', v_ca_surv::text), ('ca_plan', v_ca_plan::text);
end $$;

set local role int_manager;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tp where k = 'mgr_id'), 'role', 'int_manager')::text, true);

do $$
begin
  perform api.flag_case_authorization_approve((select v::uuid from _tp where k = 'ca_cert'));
  perform api.flag_case_authorization_approve((select v::uuid from _tp where k = 'ca_surv'));
  perform api.flag_case_authorization_approve((select v::uuid from _tp where k = 'ca_plan'));
end $$;

select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'extend')->>'decision') = 'AUTHORIZED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'extend')->>'max_validity_months')::int = 3,
  'Grid 1: approved vessel case authorization unlocks case_by_case and enforces lower max_validity_months'
);

-- 9. Independent personnel flag authorization check (including scope_codes & suspension enforcement)
select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term', now(), (select v::uuid from _tp where k = 'surv_id'))->>'decision') = 'NOT_AUTHORIZED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term', now(), (select v::uuid from _tp where k = 'surv_id'))->>'reason_code') = 'personnel_not_authorized_for_flag',
  'personnel without active qual.flag_authorization for the flag is denied even when RO is delegated'
);

-- 9b. Grant scoped authorization for YACHT_COM only on flag P1: SC must be denied
reset role;
insert into qual.flag_authorization (user_id, authority_kind, flag_code, scope_codes, status, valid, granted_by, grant_reason)
values (
  (select v::uuid from _tp where k = 'surv_id'),
  'flag_state',
  'QP',
  array['YACHT_COM'],
  'active',
  tstzrange(now() - interval '1 hour', now() + interval '30 days'),
  (select v::uuid from _tp where k = 'comp_id'),
  'Scoped yacht-only delegation for P1'
);
set local role int_manager;

select ok(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term', now(), (select v::uuid from _tp where k = 'surv_id'))->>'decision') = 'NOT_AUTHORIZED'
  and (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term', now(), (select v::uuid from _tp where k = 'surv_id'))->>'reason_code') = 'personnel_not_authorized_for_flag',
  'personnel restricted to YACHT_COM scope on flag P1 is denied SC certificate issuance'
);

-- 9c. Expand scope_codes to include SC and SE: SC cert, SC-A survey, and FIRE_CONTROL_PLAN (SE) are AUTHORIZED
reset role;
update qual.flag_authorization
   set scope_codes = array['SC', 'SE']
 where user_id = (select v::uuid from _tp where k = 'surv_id')
   and flag_code = 'QP';
set local role int_manager;

select is(
  (api.certificate_issuance_route_preview((select v::uuid from _tp where k = 'ship_p'), 'SC', 'full_term', now(), (select v::uuid from _tp where k = 'surv_id'))->>'decision'),
  'AUTHORIZED',
  'personnel with SC in scope_codes is AUTHORIZED for SC certificate issuance on flag P1'
);

select is(
  (api.survey_authorization_preview((select v::uuid from _tp where k = 'ship_p'), (select v::integer from _tp where k = 'sc_a_id'), now(), (select v::uuid from _tp where k = 'surv_id'))->>'decision'),
  'AUTHORIZED',
  'personnel with SC in scope_codes is AUTHORIZED for SC-A survey on flag P1'
);

select is(
  (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'FIRE_CONTROL_PLAN', now(), (select v::uuid from _tp where k = 'surv_id'))->>'decision'),
  'AUTHORIZED',
  'personnel with SE in scope_codes is AUTHORIZED for FIRE_CONTROL_PLAN (cert SE) on flag P1'
);

-- 9d. SOPEP (cert OPP -> matrix row IOPP) is still denied when scope_codes is only SC/SE
select is(
  (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'SOPEP', now(), (select v::uuid from _tp where k = 'surv_id'))->>'decision'),
  'NOT_AUTHORIZED',
  'personnel with SC/SE scope_codes is denied SOPEP (OPP/IOPP) plan approval on flag P1'
);

reset role;
delete from qual.flag_authorization
 where user_id = (select v::uuid from _tp where k = 'surv_id')
   and flag_code = 'QP';
set local role int_manager;

-- 10. Grid 2 (Surveys): full -> AUTHORIZED
select is(
  (api.survey_authorization_preview((select v::uuid from _tp where k = 'ship_p'), (select v::integer from _tp where k = 'sc_a_id'))->>'decision'),
  'AUTHORIZED',
  'Grid 2: survey with auth_level=full returns AUTHORIZED'
);

-- 11. Grid 2 (Surveys): case_by_case unlocked by approved survey case authorization
select ok(
  (api.survey_authorization_preview((select v::uuid from _tp where k = 'ship_p'), (select v::integer from _tp where k = 'sc_i_id'))->>'decision') = 'AUTHORIZED'
  and (api.survey_authorization_preview((select v::uuid from _tp where k = 'ship_p'), (select v::integer from _tp where k = 'sc_i_id'))->>'reason_code') = 'authorized_by_case_authorization',
  'Grid 2: survey with case_by_case is AUTHORIZED when vessel survey case authorization is active'
);

-- 12. Grid 2 (Surveys): unconfigured survey -> NOT_AUTHORIZED
select is(
  (api.survey_authorization_preview((select v::uuid from _tp where k = 'ship_np'), (select v::integer from _tp where k = 'sc_a_id'))->>'decision'),
  'NOT_AUTHORIZED',
  'Grid 2: unconfigured survey returns NOT_AUTHORIZED'
);

-- 13. Grid 3 (Plans): full_approval -> AUTHORIZED
select ok(
  (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'FIRE_CONTROL_PLAN')->>'decision') = 'AUTHORIZED'
  and (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'FIRE_CONTROL_PLAN')->>'auth_level') = 'full_approval',
  'Grid 3: plan with full_approval returns AUTHORIZED'
);

-- 14. Grid 3 (Plans): review_and_recommend -> AUTHORIZED with review_and_recommend
select ok(
  (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'SOPEP')->>'decision') = 'AUTHORIZED'
  and (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'SOPEP')->>'reason_code') = 'authorized_review_and_recommend',
  'Grid 3: plan with review_and_recommend returns AUTHORIZED (review_and_recommend)'
);

-- 15. Grid 3 (Plans): case_by_case unlocked by approved plan case authorization
select ok(
  (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'SSP')->>'decision') = 'AUTHORIZED'
  and (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'SSP')->>'reason_code') = 'authorized_by_case_authorization',
  'Grid 3: plan with case_by_case is AUTHORIZED when vessel plan case authorization is active'
);

-- 16. Grid 3 (Plans): unconfigured plan -> NOT_AUTHORIZED
select is(
  (api.plan_authorization_preview((select v::uuid from _tp where k = 'ship_p'), 'BWMP')->>'decision'),
  'NOT_AUTHORIZED',
  'Grid 3: unconfigured plan returns NOT_AUTHORIZED'
);

-- 17. External admin certificate follow-up lifecycle (submit + record issuance)
reset role;
do $$
declare
  v_ext_id uuid;
begin
  insert into fleet.external_admin_certificate (ship_id, flag_code, cert_code, status)
  values ((select v::uuid from _tp where k = 'ship_p'), 'QP', 'SE', 'pending_submission')
  returning id into v_ext_id;
  insert into _tp values ('ext_id', v_ext_id::text);
end $$;

set local role int_compliance;
select set_config('request.jwt.claims', jsonb_build_object('sub', (select v from _tp where k = 'comp_id'), 'role', 'int_compliance')::text, true);

do $$
begin
  perform api.external_admin_certificate_submit((select v::uuid from _tp where k = 'ext_id'), 'SUB-P1-001', 'Sent to Flag');
  perform api.external_admin_certificate_record_issuance((select v::uuid from _tp where k = 'ext_id'), 'P1-SE-2026-999', current_date, current_date + 365);
end $$;

select is(
  (select status from api.external_admin_certificates where id = (select v::uuid from _tp where k = 'ext_id')),
  'admin_issued',
  'external_admin_certificate lifecycle transitions cleanly from pending_submission -> submitted_to_admin -> admin_issued'
);

select * from finish();
rollback;

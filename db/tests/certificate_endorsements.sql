begin;
set search_path = extensions, public;

select plan(15);

-- 1. Seeded endorsement profiles across all 6 HSSC patterns + CL-EXT-A catalog entry
select is(
  (select endorsement_profile from core.certificate_type where code = 'CL'),
  'annual_3_intermediate_1',
  'CL certificate type has annual_3_intermediate_1 profile'
);
select is(
  (select endorsement_profile from core.certificate_type where code = 'SE'),
  'annual_3_periodical_1',
  'SE certificate type has annual_3_periodical_1 profile'
);
select is(
  (select endorsement_profile from core.certificate_type where code = 'LL'),
  'annual_4',
  'LL certificate type has annual_4 profile'
);
select is(
  (select endorsement_profile from core.certificate_type where code = 'SMC'),
  'intermediate_1',
  'SMC certificate type has intermediate_1 profile'
);
select ok(
  exists (select 1 from core.survey_audit_catalog where code = 'CL-EXT-A' and is_periodical is false),
  'CL-EXT-A renewal extension (annual scope, IACS PR1C) catalog item is seeded as non-periodical'
);

-- Fixture setup: ship, Full-Term CL cert, Interim CL cert, Full-Term PSS cert, job + draft report
create temp table _t41 (k text primary key, v text) on commit drop;
grant all on _t41 to public;

do $$
declare
  v_org_id uuid;
  v_unit_id uuid;
  v_ship_id uuid;
  v_surv_id uuid;
  v_mgr_id uuid;
  v_cert_cl_ft uuid;
  v_cert_cl_int uuid;
  v_cert_pss uuid;
  v_job_id uuid;
  v_report_id uuid;
begin
  select id into v_org_id from party.organization limit 1;
  select id into v_unit_id from core.org_unit where active is true limit 1;
  select id into v_ship_id from fleet.ship where status = 'in_service' limit 1;
  select u.id, coalesce(ra.scope_unit_id, v_unit_id) into v_surv_id, v_unit_id
    from iam.app_user u
    join iam.role_assignment ra on ra.user_id = u.id and ra.db_role = 'int_surveyor' and ra.valid @> now()
   where u.status = 'active'
   limit 1;
  select u.id into v_mgr_id
    from iam.app_user u
    join iam.role_assignment ra on ra.user_id = u.id and ra.db_role = 'int_manager' and ra.valid @> now()
   where u.status = 'active' and u.id <> v_surv_id
   limit 1;

  insert into fleet.certificate (
    ship_id, org_id, status, remarks, issuing_society_code, cert_code,
    validity_type, category, internal_category, description,
    issue_date, expiry_date, is_active, created_by, updated_by
  ) values (
    v_ship_id, v_org_id, 'V', 'Original class remarks', 'RINA', 'CL',
    'F', 'IC', 'CL', 'Full-Term Classification Certificate',
    date '2024-01-15', date '2029-01-15', true, v_surv_id, v_surv_id
  ) returning id into v_cert_cl_ft;

  insert into fleet.certificate (
    ship_id, org_id, status, issuing_society_code, cert_code,
    validity_type, category, internal_category, description,
    issue_date, expiry_date, is_active, created_by, updated_by
  ) values (
    v_ship_id, v_org_id, 'V', 'RINA', 'CL',
    'I', 'IC', 'CL', 'Interim Classification Certificate',
    date '2026-01-15', date '2026-06-15', true, v_surv_id, v_surv_id
  ) returning id into v_cert_cl_int;

  insert into fleet.certificate (
    ship_id, org_id, status, issuing_society_code, cert_code,
    validity_type, category, internal_category, description,
    issue_date, expiry_date, is_active, created_by, updated_by
  ) values (
    v_ship_id, v_org_id, 'V', 'RINA', 'PSS',
    'F', 'IC', 'ST', 'Passenger Ship Safety Certificate',
    date '2026-01-15', date '2027-01-15', true, v_surv_id, v_surv_id
  ) returning id into v_cert_pss;

  insert into survey.job (
    job_type, report_workflow_type_code, ship_id, org_id, office_unit_id,
    handling_unit_id, lead_user_id, reviewer_user_id, job_status,
    description, location, commenced_date, completed_date,
    created_by, updated_by
  ) values (
    'survey', 'class_periodical', v_ship_id, v_org_id, v_unit_id,
    v_unit_id, v_surv_id, v_mgr_id, 'draft',
    'ADR-0041 Endorsement Test Job', 'Singapore', date '2026-12-10', date '2026-12-15',
    v_surv_id, v_surv_id
  ) returning id into v_job_id;

  insert into survey.job_report (
    job_id, revision_no, workflow_type_code, status, prepared_by, created_by, updated_by
  ) values (
    v_job_id, 1, 'class_periodical', 'draft', v_surv_id, v_surv_id, v_surv_id
  ) returning id into v_report_id;

  insert into _t41 (k, v) values
    ('surv_id', v_surv_id::text),
    ('mgr_id', v_mgr_id::text),
    ('cert_cl_ft', v_cert_cl_ft::text),
    ('cert_cl_int', v_cert_cl_int::text),
    ('cert_pss', v_cert_pss::text),
    ('job_id', v_job_id::text),
    ('report_id', v_report_id::text);
end $$;

-- Act as surveyor for API calls
do $$
declare
  v_surv text := (select v from _t41 where k = 'surv_id');
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', v_surv, 'role', 'int_surveyor', 'active_role', 'int_surveyor'
  )::text, true);
end $$;
set local role int_surveyor;

-- 6. Reject EN on Interim certificate
select throws_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      '%s'::uuid, null, '%s'::uuid, 'EN', 'CL', 'I', 'IC', 'CL',
      'Bad interim endorsement', null, null, null, 'annual', 1::smallint, null
    )$q$,
    (select v from _t41 where k = 'job_id'),
    (select v from _t41 where k = 'cert_cl_int')
  ),
  '22023',
  'endorsement_requires_full_term',
  'EN endorsement is rejected on an Interim certificate'
);

-- 7. Reject EN on renewal-only (none profile) certificate (PSS)
select throws_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      '%s'::uuid, null, '%s'::uuid, 'EN', 'PSS', 'F', 'IC', 'ST',
      'Bad PSS endorsement', null, null, null, 'annual', 1::smallint, null
    )$q$,
    (select v from _t41 where k = 'job_id'),
    (select v from _t41 where k = 'cert_pss')
  ),
  '22023',
  'certificate_type_not_endorsable',
  'EN endorsement is rejected on a certificate type with none profile (PSS)'
);

-- 8. Mid-cycle vessel: Year 2 Annual succeeds even with no Year 1 record
insert into _t41 (k, v)
select 'cl_y2_ann', api.job_report_certificate_line_upsert(
  (select v::uuid from _t41 where k = 'job_id'),
  null,
  (select v::uuid from _t41 where k = 'cert_cl_ft'),
  'EN', 'CL', 'F', 'IC', 'CL',
  '2nd Annual Survey endorsed', null, null, null,
  'annual', 2::smallint, null
)::text;

select ok(
  (select v is not null from _t41 where k = 'cl_y2_ann'),
  'Mid-cycle Year 2 Annual endorsement stages cleanly without requiring Year 1 history'
);

-- 9. Duplicate Year 2 slot on same job is rejected
select throws_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      '%s'::uuid, null, '%s'::uuid, 'EN', 'CL', 'F', 'IC', 'CL',
      'Duplicate Y2', null, null, null, 'intermediate', 2::smallint, null
    )$q$,
    (select v from _t41 where k = 'job_id'),
    (select v from _t41 where k = 'cert_cl_ft')
  ),
  '22023',
  'endorsement_slot_already_filled',
  'Duplicate Year 2 endorsement slot on same job is rejected'
);

-- 10. HSSC Year 2/3 rule: when Year 2 is Annual, Year 3 Annual is rejected (must be Intermediate)
select throws_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      '%s'::uuid, null, '%s'::uuid, 'EN', 'CL', 'F', 'IC', 'CL',
      'Invalid Y3 annual', null, null, null, 'annual', 3::smallint, null
    )$q$,
    (select v from _t41 where k = 'job_id'),
    (select v from _t41 where k = 'cert_cl_ft')
  ),
  '22023',
  'endorsement_y3_requires_intermediate_or_periodical',
  'Year 3 Annual is rejected when Year 2 is already Annual (must hold Intermediate by Year 3)'
);

-- 11. Year 3 Intermediate succeeds when Year 2 is Annual
insert into _t41 (k, v)
select 'cl_y3_int', api.job_report_certificate_line_upsert(
  (select v::uuid from _t41 where k = 'job_id'),
  null,
  (select v::uuid from _t41 where k = 'cert_cl_ft'),
  'EN', 'CL', 'F', 'IC', 'CL',
  'Intermediate Survey endorsed at Year 3', null, null, null,
  'intermediate', 3::smallint, null
)::text;

select ok(
  (select v is not null from _t41 where k = 'cl_y3_int'),
  'Year 3 Intermediate endorsement succeeds when Year 2 is Annual'
);

-- 12. IACS PR1C: Class renewal extension > 3 months is rejected at upsert
select throws_ok(
  format(
    $q$select api.job_report_certificate_line_upsert(
      '%s'::uuid, null, '%s'::uuid, 'EX', 'CL', 'F', 'IC', 'CL',
      'Too long extension', null, date '2029-05-01', null, 'extension', null, null
    )$q$,
    (select v from _t41 where k = 'job_id'),
    (select v from _t41 where k = 'cert_cl_ft')
  ),
  '22023',
  'extension_exceeds_3_months_pr1c: Class renewal extension cannot exceed 3 months beyond expiry under IACS PR1C',
  'IACS PR1C rejects Class renewal extension exceeding 3 months beyond expiry'
);

-- 13. Gate 7m blocks valid 3-month Class EX when no completed Annual-scope survey is on the job, and clears once CL-EXT-A is completed
insert into _t41 (k, v)
select 'cl_ex_pr1c', api.job_report_certificate_line_upsert(
  (select v::uuid from _t41 where k = 'job_id'),
  null,
  (select v::uuid from _t41 where k = 'cert_cl_ft'),
  'EX', 'CL', 'F', 'IC', 'CL',
  'IACS PR1C 3-month extension due to dry-dock unavailability', null, date '2029-04-15', null,
  'extension', null, null
)::text;

reset role;

select ok(
  exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues((select v::uuid from _t41 where k = 'report_id'))) elem
     where elem->>'code' = 'renewal_extension_requires_annual_scope_survey'
  ),
  'Gate 7m blocks Class EX extension when no completed Annual-scope survey (CL-EXT-A / CL-A) is on the job'
);

insert into survey.survey_line (
  job_id, survey_catalog_id, description, execution_status, credit_periodical,
  completed_date, created_by, updated_by
) values (
  (select v::uuid from _t41 where k = 'job_id'),
  (select id from core.survey_audit_catalog where code = 'CL-EXT-A'),
  'IACS PR1C Annual-scope examination',
  'completed',
  false,
  date '2026-12-15',
  (select v::uuid from _t41 where k = 'surv_id'),
  (select v::uuid from _t41 where k = 'surv_id')
);

select ok(
  not exists (
    select 1
      from jsonb_array_elements(private.report_completeness_issues((select v::uuid from _t41 where k = 'report_id'))) elem
     where elem->>'code' = 'renewal_extension_requires_annual_scope_survey'
  ),
  'Gate 7m clears once CL-EXT-A Annual-scope survey is completed on the job'
);

-- 14. Release posting writes EN + EX into fleet.certificate_endorsement without overwriting fleet.certificate.remarks, and api.ship_certificates exposes them
do $$
begin
  perform private.post_released_report((select v::uuid from _t41 where k = 'report_id'));
end $$;

select ok(
  (select count(*) from fleet.certificate_endorsement where certificate_id = (select v::uuid from _t41 where k = 'cert_cl_ft')) = 3
  and (select remarks from fleet.certificate where id = (select v::uuid from _t41 where k = 'cert_cl_ft')) = 'Original class remarks'
  and (select jsonb_array_length(endorsements) from api.ship_certificates where id = (select v::uuid from _t41 where k = 'cert_cl_ft')) = 3
  and (select endorsement_profile from api.ship_certificates where id = (select v::uuid from _t41 where k = 'cert_cl_ft')) = 'annual_3_intermediate_1',
  'Release posting appends 3 immutable rows to fleet.certificate_endorsement, preserves remarks, and exposes endorsements via api.ship_certificates'
);

select * from finish();

rollback;

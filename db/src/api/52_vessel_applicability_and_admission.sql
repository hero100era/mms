-- ============================================================================
-- ADR-0046: Public API RPCs for Vessel Regulatory Applicability Assessment
-- and Class Admission / TOCA / Change of Flag (PR1A, PR1D, PR12, PR28).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1. Vessel Regulatory Applicability (WP7)
-- ---------------------------------------------------------------------------

create function api.ship_applicability_preview(
  p_ship_id uuid,
  p_effective_date date default current_date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_role text := private.active_role();
  v_eff_ts timestamptz := case
    when p_effective_date = current_date then now()
    else (p_effective_date + 1)::timestamptz - interval '1 microsecond'
  end;
  v_ct record;
  v_eval record;
  v_flag_ratified boolean;
  v_delegation_route text;
  v_decision text;
  v_reason text;
  v_expl text;
  v_items jsonb := '[]'::jsonb;
  v_input_snapshot jsonb;
begin
  if v_role = 'ext_user' then
    if not private.ext_can_read_ship(p_ship_id) then
      raise exception 'ship_not_found' using errcode = 'P0002';
    end if;
  else
    perform private.assert_role_in(array['int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  v_input_snapshot := jsonb_build_object(
    'ship_id', v_ship.id,
    'imo_number', v_ship.imo_number,
    'flag_code', v_ship.flag_code,
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
    'gross_tonnage', v_ship.gross_tonnage,
    'deadweight', v_ship.deadweight,
    'length', v_ship.length,
    'keel_laid_date', v_ship.keel_laid_date,
    'delivery_date', v_ship.delivery_date,
    'is_international_voyage', v_ship.is_international_voyage,
    'is_commercial', v_ship.is_commercial,
    'is_inland_waterway', v_ship.is_inland_waterway,
    'max_passengers', v_ship.max_passengers,
    'certified_persons_count', v_ship.certified_persons_count,
    'has_ballast_water_tanks', v_ship.has_ballast_water_tanks,
    'propulsion_power_kw', v_ship.propulsion_power_kw,
    'effective_date', p_effective_date
  );

  for v_ct in
    select ct.code, ct.description, ct.convention_code, ct.flag_code as national_flag_code
      from core.certificate_type ct
     where ct.flag_code is null or ct.flag_code = v_ship.flag_code
     order by ct.code
  loop
    select * into v_eval from private.eval_ship_cert_applicability(v_ship.id, v_ct.code, p_effective_date);

    -- Layer 2: Flag convention ratification check (for statutory conventions)
    v_flag_ratified := true;
    if v_ct.convention_code is not null then
      select coalesce(bool_or(fca.party_status in ('party', 'territorial_extension')), false)
        into v_flag_ratified
        from core.flag_convention_applicability fca
       where fca.flag_code = v_ship.flag_code
         and fca.convention_code = v_ct.convention_code
         and fca.status = 'active'
         and fca.effective_period @> v_eff_ts;
      -- If no ratification table row exists at all for this flag/convention, treat as unverified/applicable
      if not exists (
        select 1 from core.flag_convention_applicability fca
         where fca.flag_code = v_ship.flag_code
           and fca.convention_code = v_ct.convention_code
           and fca.status = 'active'
      ) then
        v_flag_ratified := true;
      end if;
    end if;

    -- Layer 3: ADR-0041 RO Delegation route (strictly separate from convention applicability)
    if v_ct.code = 'CL' then
      v_delegation_route := 'class_society';
    else
      select case
               when fcm.full_term_auth = 'full' then 'full'
               when fcm.full_term_auth = 'case_by_case' or fcm.short_term_auth in ('full', 'case_by_case') then 'case_by_case'
               when fcm.full_term_auth = 'admin_only' then 'admin_only'
               else 'not_delegated'
             end
        into v_delegation_route
        from core.ro_delegation_instrument rdi
        join core.flag_cert_matrix fcm on fcm.instrument_id = rdi.id
       where rdi.flag_code = v_ship.flag_code
         and rdi.status = 'active'
         and rdi.effective_period @> v_eff_ts
         and fcm.cert_code = v_ct.code
       order by lower(rdi.effective_period) desc nulls last
       limit 1;
      v_delegation_route := coalesce(v_delegation_route, 'not_delegated');
    end if;

    v_decision := v_eval.decision;
    v_reason := v_eval.reason_code;
    v_expl := v_eval.explanation;

    if v_decision = 'REQUIRED' and not v_flag_ratified then
      v_decision := 'CONDITIONAL';
      v_reason := 'flag_not_party_to_convention';
      v_expl := 'Vessel meets technical thresholds, but Flag Administration has not ratified this convention (Statement of Compliance may be issued on request).';
    end if;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'targetKind', 'certificate',
      'targetCode', v_ct.code,
      'description', v_ct.description,
      'decision', v_decision,
      'delegationRoute', v_delegation_route,
      'reasonCode', v_reason,
      'explanation', v_expl,
      'clauseReference', v_eval.clause_reference,
      'missingInputs', v_eval.missing_inputs
    ));
  end loop;

  return jsonb_build_object(
    'shipId', v_ship.id,
    'effectiveDate', p_effective_date,
    'inputSnapshot', v_input_snapshot,
    'inputHash', md5(v_input_snapshot::text),
    'decisions', v_items
  );
end;
$$;

create function api.ship_applicability_create(
  p_ship_id uuid,
  p_context text default 'registration',
  p_effective_date date default current_date,
  p_reason text default 'Created regulatory applicability assessment'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_preview jsonb;
  v_rev integer;
  v_id uuid;
  v_item jsonb;
  v_has_unknown boolean := false;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.create');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_preview := api.ship_applicability_preview(p_ship_id, p_effective_date);

  select coalesce(max(revision_no), 0) + 1
    into v_rev
    from fleet.ship_applicability_assessment
   where ship_id = p_ship_id
     and context = p_context;

  select exists (
    select 1 from jsonb_array_elements(v_preview->'decisions') d
     where d->>'decision' = 'UNDETERMINED'
  ) into v_has_unknown;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Created applicability assessment'));

  insert into fleet.ship_applicability_assessment (
    ship_id, context, revision_no, status, effective_date,
    input_snapshot, input_digest, created_by
  ) values (
    p_ship_id, p_context, v_rev,
    case when v_has_unknown then 'needs_information' else 'evaluated' end,
    p_effective_date,
    v_preview->'inputSnapshot',
    v_preview->>'inputHash',
    private.uid()
  ) returning id into v_id;

  for v_item in select * from jsonb_array_elements(v_preview->'decisions') loop
    insert into fleet.ship_applicability_decision (
      assessment_id, target_kind, target_code, decision, delegation_route,
      reason_code, explanation, clause_reference, missing_inputs, created_by
    ) values (
      v_id,
      v_item->>'targetKind',
      v_item->>'targetCode',
      v_item->>'decision',
      v_item->>'delegationRoute',
      v_item->>'reasonCode',
      v_item->>'explanation',
      v_item->>'clauseReference',
      coalesce(v_item->'missingInputs', '[]'::jsonb),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'fleet.ship.applicability_assessed', 'success', 'ship', p_ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', v_id, 'context', p_context, 'revision_no', v_rev)
  );

  return v_id;
end;
$$;

create function api.ship_applicability_submit(
  p_assessment_id uuid,
  p_expected_version integer,
  p_reason text default 'Submitted applicability assessment for HO approval'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a fleet.ship_applicability_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  select * into v_a from fleet.ship_applicability_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'assessment_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if exists (
    select 1 from fleet.ship_applicability_decision
     where assessment_id = p_assessment_id
       and decision = 'UNDETERMINED'
  ) then
    raise exception 'undetermined_applicability_rows_remain: resolve missing ship particulars before submitting'
      using errcode = '22023';
  end if;
  if v_a.status not in ('draft', 'evaluated') then
    raise exception 'invalid_assessment_transition' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);
  update fleet.ship_applicability_assessment
     set status = 'submitted',
         submitted_by = private.uid(),
         submitted_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  return v_new_ver;
end;
$$;

create function api.ship_applicability_approve(
  p_assessment_id uuid,
  p_expected_version integer,
  p_reason text default 'Approved vessel regulatory applicability assessment'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a fleet.ship_applicability_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  select * into v_a from fleet.ship_applicability_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'assessment_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status <> 'submitted' then
    raise exception 'assessment_must_be_submitted' using errcode = '22023';
  end if;
  if v_a.submitted_by = private.uid() then
    raise exception 'sod_violation: approver cannot be the same user who submitted the assessment' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason);

  -- Supersede any prior approved/activated assessment for same (ship, context)
  update fleet.ship_applicability_assessment
     set status = 'superseded', updated_by = private.uid()
   where ship_id = v_a.ship_id
     and context = v_a.context
     and id <> p_assessment_id
     and status in ('approved', 'activated');

  update fleet.ship_applicability_assessment
     set status = 'approved',
         approved_by = private.uid(),
         approved_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'fleet.ship.applicability_approved', 'success', 'ship', v_a.ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', p_assessment_id, 'revision_no', v_a.revision_no)
  );

  return v_new_ver;
end;
$$;

create function api.ship_applicability_activate(
  p_assessment_id uuid,
  p_idempotency_key text,
  p_reason text default 'Activated approved vessel regulatory profile and synced obligations'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a fleet.ship_applicability_assessment;
  v_ship fleet.ship;
  v_dec record;
  v_cert fleet.certificate;
  v_cat record;
  v_existing_sa record;
  v_cycle_id uuid;
  v_obl_kind text;
  v_win record;
  v_sched_status text;
  v_sa_id uuid;
  v_has_periodic boolean;
  v_active_cert_codes text[] := '{}'::text[];
  v_created integer := 0;
  v_reused integer := 0;
  v_awaiting_cert integer := 0;
  v_deactivated integer := 0;
  v_skipped integer := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  select * into v_a from fleet.ship_applicability_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'assessment_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- Idempotency check
  if v_a.status = 'activated' and v_a.activation_ref = p_idempotency_key then
    return jsonb_build_object(
      'assessmentId', p_assessment_id,
      'idempotentReplay', true,
      'created', 0,
      'reused', 0,
      'awaitingCertificate', 0,
      'deactivated', 0,
      'skipped', 0
    );
  end if;

  if v_a.status <> 'approved' then
    raise exception 'assessment_must_be_approved' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);

  for v_dec in
    select *
      from fleet.ship_applicability_decision
     where assessment_id = p_assessment_id
       and target_kind = 'certificate'
       and decision = 'REQUIRED'
     order by target_code
  loop
    -- Only track periodic obligations for delegated statutory certs or Class (CL)
    if v_dec.target_code <> 'CL' and coalesce(v_dec.delegation_route, 'not_delegated') = 'not_delegated' then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    v_active_cert_codes := array_append(v_active_cert_codes, v_dec.target_code);

    -- Check whether this certificate type carries any periodic survey/audit obligations
    -- (Permanent/one-off certificates such as TM, AFS, EE do not own a 5-year survey cycle.)
    select exists (
      select 1
        from core.survey_audit_catalog c
       where c.certificate_type_code = v_dec.target_code
         and c.is_periodical is true
         and c.is_active is true
    ) into v_has_periodic;

    if not v_has_periodic then
      continue;
    end if;

    -- Locate the vessel's authoritative active certificate with a real expiry date.
    -- Per IMO HSSC (Res. A.1207(34)) & IACS UR Z7, survey cycles must anchor to real
    -- certificate expiry/anniversary dates—never to the applicability assessment date.
    select * into v_cert
      from fleet.certificate fc
     where fc.ship_id = v_ship.id
       and fc.cert_code = v_dec.target_code
       and fc.is_active is true
       and fc.expiry_date is not null
     order by case fc.validity_type when 'F' then 0 when 'I' then 1 else 2 end,
              fc.expiry_date desc,
              fc.created_at desc
     limit 1;

    if not found then
      -- No active certificate issued yet (newbuild / pre-TOCA / newly applicable):
      -- reuse any already-scheduled active obligation, otherwise await certificate issuance.
      for v_cat in
        select id
          from core.survey_audit_catalog
         where certificate_type_code = v_dec.target_code
           and is_periodical is true
           and is_active is true
         order by id
      loop
        select id, survey_cycle_id into v_existing_sa
          from fleet.survey_audit
         where ship_id = v_ship.id
           and survey_catalog_id = v_cat.id
           and is_active is true
         limit 1;

        if found then
          v_reused := v_reused + 1;
          update fleet.ship_applicability_decision
             set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_existing_sa.survey_cycle_id),
                 materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_existing_sa.id),
                 updated_by = private.uid()
           where id = v_dec.id;
        end if;
      end loop;

      v_awaiting_cert := v_awaiting_cert + 1;
      continue;
    end if;

    -- Delegate periodic cycle & obligation materialization to shared WS3 helper
    declare
      v_sync jsonb;
    begin
      v_sync := private.sync_certificate_survey_obligations(v_ship.id, v_cert.id, null, '{}'::text[]);
      v_created := v_created + coalesce((v_sync->>'created')::integer, 0);
      v_reused := v_reused + coalesce((v_sync->>'reused')::integer, 0);

      select sa.id, sa.survey_cycle_id into v_existing_sa
        from fleet.survey_audit sa
       where sa.ship_id = v_ship.id
         and sa.certificate_id = v_cert.id
         and sa.is_active is true
       order by sa.id
       limit 1;

      if found then
        update fleet.ship_applicability_decision
           set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_existing_sa.survey_cycle_id),
               materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_existing_sa.id),
               updated_by = private.uid()
         where id = v_dec.id;
      end if;
    end;
  end loop;

  -- Delta reconciliation: deactivate un-ordered, un-commenced obligations for certificates
  -- evaluated in this assessment that are now NOT_APPLICABLE or not_delegated.
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
   where sa.ship_id = v_ship.id
     and sa.is_active is true
     and sa.certificate_type_code is not null
     and not (sa.certificate_type_code = any(v_active_cert_codes))
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false
     and exists (
       select 1
         from fleet.ship_applicability_decision d
        where d.assessment_id = p_assessment_id
          and d.target_kind = 'certificate'
          and d.target_code = sa.certificate_type_code
     );
  get diagnostics v_deactivated = row_count;

  update fleet.ship_applicability_assessment
     set status = 'activated',
         activated_by = private.uid(),
         activated_at = now(),
         activation_ref = p_idempotency_key,
         updated_by = private.uid()
   where id = p_assessment_id;

  perform private.emit_event(
    'fleet.ship.applicability_activated', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'created', v_created,
      'reused', v_reused,
      'awaiting_certificate', v_awaiting_cert,
      'deactivated', v_deactivated,
      'skipped', v_skipped
    )
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'idempotentReplay', false,
    'created', v_created,
    'reused', v_reused,
    'awaitingCertificate', v_awaiting_cert,
    'deactivated', v_deactivated,
    'skipped', v_skipped
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Class Admission / TOCA & Statutory Transfer / Flag Change (WP3, WP5, WP6)
-- ---------------------------------------------------------------------------

create function api.class_admission_preview(
  p_ship_id uuid,
  p_inputs jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
begin
  perform private.assert_role_in(array['int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  return private.compute_class_admission_plan(v_ship.id, coalesce(p_inputs, '{}'::jsonb));
end;
$$;

create function api.class_admission_create(
  p_ship_id uuid,
  p_inputs jsonb default '{}'::jsonb,
  p_reason text default 'Created class admission / transfer assessment'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_plan jsonb;
  v_rev integer;
  v_id uuid;
  v_req jsonb;
  v_inputs jsonb := coalesce(p_inputs, '{}'::jsonb);
  v_prev_soc text := nullif(upper(btrim(coalesce(v_inputs->>'previous_society', ''))), '');
  v_prev_qscs boolean := null;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_prev_soc := coalesce(v_prev_soc, v_ship.previous_society);
  if v_prev_soc is not null then
    select is_qscs_compliant into v_prev_qscs from core.classification_society where code = v_prev_soc;
  end if;

  v_plan := private.compute_class_admission_plan(v_ship.id, v_inputs);

  select coalesce(max(assessment_revision), 0) + 1
    into v_rev
    from survey.class_admission_assessment
   where ship_id = p_ship_id;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Created class admission assessment'));

  insert into survey.class_admission_assessment (
    ship_id, assessment_revision, entry_route, statutory_route, status,
    request_received_date, delivery_date, vessel_age_years,
    previous_society, previous_society_qscs, previous_class_status, previous_class_withdrawn_date,
    losing_society_compliant_report, previous_flag_code, proposed_flag_code,
    altered_since_withdrawal, credit_as_periodical, direct_voyage_only,
    status_source, input_snapshot, procedure_manifest, scope_digest, created_by
  ) values (
    p_ship_id, v_rev,
    v_plan->>'entryRoute',
    v_plan->>'statutoryRoute',
    'draft',
    coalesce(nullif(v_inputs->>'request_received_date', '')::date, current_date),
    coalesce(nullif(v_inputs->>'delivery_date', '')::date, v_ship.delivery_date, v_ship.build_date),
    nullif(v_plan->>'vesselAgeYears', '')::numeric,
    v_prev_soc,
    coalesce(case when v_inputs ? 'previous_society_qscs' then (v_inputs->>'previous_society_qscs')::boolean else null end, v_prev_qscs),
    nullif(v_inputs->>'previous_class_status', ''),
    nullif(v_inputs->>'previous_class_withdrawn_date', '')::date,
    case when v_inputs ? 'losing_society_compliant_report' then (v_inputs->>'losing_society_compliant_report')::boolean else null end,
    coalesce(nullif(upper(btrim(v_inputs->>'previous_flag_code')), ''), v_ship.flag_code),
    coalesce(nullif(upper(btrim(v_inputs->>'proposed_flag_code')), ''), v_ship.flag_code),
    coalesce((v_inputs->>'altered_since_withdrawal')::boolean, false),
    coalesce((v_inputs->>'credit_as_periodical')::boolean, false),
    coalesce((v_inputs->>'direct_voyage_only')::boolean, false),
    nullif(v_inputs->>'status_source', ''),
    v_inputs,
    v_plan->'procedureManifest',
    v_plan->>'scopeHash',
    private.uid()
  ) returning id into v_id;

  for v_req in select * from jsonb_array_elements(v_plan->'requirements') loop
    insert into survey.class_admission_requirement (
      assessment_id, requirement_code, source, standing_rule_id, procedure_code, procedure_revision, clause_reference,
      kind, survey_catalog_id, cert_code, description, mandatory, status,
      blocks_stage, owner_department_type, responsible_society, credit_periodical,
      existing_cert_state, existing_cert_expiry, due_date, evidence_required, created_by
    ) values (
      v_id,
      v_req->>'requirement_code',
      coalesce(nullif(v_req->>'source', ''), 'baseline'),
      nullif(v_req->>'standing_rule_id', '')::uuid,
      v_req->>'procedure_code',
      v_req->>'procedure_revision',
      v_req->>'clause_reference',
      v_req->>'kind',
      nullif(v_req->>'survey_catalog_id', '')::integer,
      nullif(v_req->>'cert_code', ''),
      v_req->>'description',
      coalesce((v_req->>'mandatory')::boolean, true),
      case when v_req->>'kind' = 'condition_carryover' then 'carried_over' else 'open' end,
      coalesce(v_req->>'blocks_stage', 'interim'),
      coalesce(v_req->>'owner_department_type', 'local_office'),
      coalesce(v_req->>'responsible_society', 'gaining'),
      coalesce((v_req->>'credit_periodical')::boolean, false),
      nullif(v_req->>'existing_cert_state', ''),
      nullif(v_req->>'existing_cert_expiry', '')::date,
      nullif(v_req->>'due_date', '')::date,
      nullif(v_req->>'evidence_required', ''),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'survey.class_admission.created', 'success', 'ship', p_ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', v_id, 'entry_route', v_plan->>'entryRoute', 'statutory_route', v_plan->>'statutoryRoute', 'revision', v_rev)
  );

  return v_id;
end;
$$;

create function api.class_admission_submit(
  p_assessment_id uuid,
  p_expected_version integer,
  p_reason text default 'Submitted class admission scope for HO approval'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status <> 'draft' then
    raise exception 'invalid_admission_transition' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);
  update survey.class_admission_assessment
     set status = 'submitted',
         submitted_by = private.uid(),
         submitted_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  return v_new_ver;
end;
$$;

create function api.class_admission_approve_scope(
  p_assessment_id uuid,
  p_expected_version integer,
  p_reason text default 'Approved class admission survey scope'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status <> 'submitted' then
    raise exception 'admission_must_be_submitted' using errcode = '22023';
  end if;
  if v_a.submitted_by = private.uid() then
    raise exception 'sod_violation: HO scope approver cannot be the submitter' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason);

  update survey.class_admission_assessment
     set status = 'superseded', updated_by = private.uid()
   where ship_id = v_a.ship_id
     and id <> p_assessment_id
     and status in ('scope_approved');

  update survey.class_admission_assessment
     set status = 'scope_approved',
         approved_by = private.uid(),
         approved_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'survey.class_admission.scope_approved', 'success', 'ship', v_a.ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', p_assessment_id, 'revision', v_a.assessment_revision)
  );

  return v_new_ver;
end;
$$;

create function api.class_admission_update_requirement(
  p_requirement_id uuid,
  p_status text,
  p_reason text,
  p_evidence_document_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req survey.class_admission_requirement;
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_role text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance']);
  if p_status not in ('open', 'in_progress', 'satisfied', 'waived', 'carried_over') then
    raise exception 'invalid_requirement_status' using errcode = '22023';
  end if;
  if p_status = 'waived' and v_role not in ('int_manager', 'int_compliance') then
    raise exception 'waiver_requires_ho_manager' using errcode = '42501';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.class_admission_requirement where id = p_requirement_id for update;
  if not found then
    raise exception 'requirement_not_found' using errcode = 'P0002';
  end if;
  if p_status = 'satisfied'
     and (v_req.survey_catalog_id is not null or v_req.kind in ('class_survey', 'statutory_survey')) then
    raise exception 'survey_requirement_requires_report: survey requirements can only be satisfied by releasing a completed job report'
      using errcode = '22023';
  end if;
  select * into v_a from survey.class_admission_assessment where id = v_req.assessment_id;
  select * into v_ship from fleet.ship where id = v_a.ship_id;

  -- Enforce department-routed sign-off ownership (HO TOCA vs Regional Plan Approval Centre vs Local Office)
  if v_req.owner_department_type = 'ho_toca' then
    if not (private.user_in_department('ho_toca') or v_role = 'int_compliance') then
      raise exception 'ho_toca_department_required: only HO TOCA / Compliance department may update this requirement'
        using errcode = '42501';
    end if;
  elsif v_req.owner_department_type = 'plan_approval_centre' then
    if not private.user_in_department('plan_approval_centre') then
      raise exception 'plan_approval_centre_required: only Regional Plan Approval Centre may update this requirement'
        using errcode = '42501';
    end if;
  else
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  perform private.set_change_context(p_reason);

  update survey.class_admission_requirement
     set status = p_status,
         evidence_document_id = coalesce(p_evidence_document_id, evidence_document_id),
         resolution_remarks = left(btrim(p_reason), 500),
         resolved_by = case when p_status in ('satisfied', 'waived') then private.uid() else resolved_by end,
         waived_by = case when p_status = 'waived' then private.uid() else waived_by end,
         resolved_at = case when p_status in ('satisfied', 'waived') then now() else resolved_at end,
         updated_by = private.uid()
   where id = p_requirement_id;

  -- When losing-society Annex 3 records are verified, upgrade status_source from 'owner' to 'losing_society'
  if v_req.requirement_code = 'pr1a_annex3_record_review' and p_status = 'satisfied' and v_a.status_source = 'owner' then
    update survey.class_admission_assessment
       set status_source = 'losing_society',
           updated_by = private.uid()
     where id = v_a.id;
  end if;
end;
$$;

-- Configure or refresh TOCA / Change-of-Flag admission inputs on a survey request and auto-sync scope items.
create function api.survey_request_configure_admission(
  p_request_id uuid,
  p_inputs jsonb default '{}'::jsonb,
  p_reason text default 'Configured TOCA / Change-of-Flag admission scope'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_assess_id uuid;
begin
  select * into v_req from survey.survey_request where id = p_request_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;
  if v_req.ship_id is null then
    raise exception 'ship_required_for_class_admission' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
  elsif v_role in ('int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance') then
    if not (private.user_in_department('ho_toca') or v_role = 'int_compliance') then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Configured TOCA / Change-of-Flag admission scope'));
  v_assess_id := private.sync_request_class_admission(p_request_id, coalesce(p_inputs, '{}'::jsonb));

  if v_assess_id is null then
    raise exception 'request_has_no_toca_or_cof_survey' using errcode = '22023';
  end if;

  return v_assess_id;
end;
$$;

create function api.class_admission_decide(
  p_assessment_id uuid,
  p_decision text,
  p_effective_date date,
  p_decision_basis text,
  p_expected_version integer,
  p_decision_document_id uuid default null,
  p_full_term_expiry_date date default null,
  p_upgrade_interim_statutory boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_prior_id uuid;
  v_dec_id uuid;
  v_open_blockers integer;
  v_overdue_cocs integer;
  v_new_status text;
  v_from_ms_job boolean := (current_setting('mms.internal_ms_job_final_entry', true) = '1');
  v_decided_by_basis text := 'manual';
  v_has_released_report boolean := false;
  v_has_cl_renewal boolean := false;
  v_ft_expiry date;
  v_own_soc varchar(20) := private.own_society_code();
  v_ft_cert_id uuid;
  v_stat_cert record;
  v_stat_ft_id uuid;
begin
  if not (p_decision = 'final_entry' and v_from_ms_job) then
    perform private.assert_role_in(array['int_manager', 'int_compliance']);
  end if;
  if p_decision not in ('issue_interim', 'withdraw_interim', 'final_entry', 'reject', 'defer') then
    raise exception 'invalid_admission_decision' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_decision_basis, '')), '') is null then
    raise exception 'decision_basis_required' using errcode = '22023';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  if not (p_decision = 'final_entry' and v_from_ms_job) then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  -- Check for active overdue Conditions of Class on the vessel
  select count(*)::int into v_overdue_cocs
    from fleet.finding_comment fc
   where fc.ship_id = v_ship.id
     and fc.finding_type = 'C'
     and fc.is_active is true
     and fc.status = 'A'
     and coalesce(fc.postponed_due_date, fc.due_date) < current_date;

  -- Enforce stage gates
  if p_decision = 'issue_interim' then
    if v_a.status <> 'scope_approved' then
      raise exception 'scope_must_be_approved_before_interim' using errcode = '22023';
    end if;

    -- Interim Class requires a linked survey request and a released survey job report
    if v_a.survey_request_id is not null then
      select exists (
        select 1
          from survey.job j
          join survey.job_report jr on jr.job_id = j.id
         where j.survey_request_id = v_a.survey_request_id
           and jr.status = 'released'
      ) into v_has_released_report;
    end if;
    if not v_has_released_report then
      raise exception 'interim_requires_completed_survey: interim certificate of classification cannot be issued without a completed and released TOCA survey report'
        using errcode = '22023';
    end if;

    if v_overdue_cocs > 0 then
      raise exception 'toca_overdue_coc_open: % active overdue Condition(s) of Class must be rectified or postponed before interim issuance', v_overdue_cocs
        using errcode = '22023';
    end if;

    select count(*)::int into v_open_blockers
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and blocks_stage = 'interim'
       and mandatory is true
       and status not in ('satisfied', 'waived');
    if v_open_blockers > 0 then
      raise exception 'interim_blockers_remaining: % mandatory interim requirement(s) not yet satisfied', v_open_blockers
        using errcode = '22023';
    end if;
    v_new_status := 'interim_issued';

  elsif p_decision = 'final_entry' then
    if not v_from_ms_job then
      raise exception 'final_entry_requires_ms_job: Final Class Entry and Full-Term issuance must be completed by approving a Manual Support (MS) job'
        using errcode = '22023';
    end if;
    v_decided_by_basis := 'ms_job_approval';

    if v_a.status <> 'interim_issued' then
      raise exception 'interim_must_be_issued_before_final_entry' using errcode = '22023';
    end if;
    if v_a.status_source = 'owner' and v_a.entry_route not in ('readmission', 'flag_change_only') then
      raise exception 'cannot_finalize_on_owner_status_only: losing society Form L records required before final entry (PR1A A.1.3 / A.1.8)'
        using errcode = '22023';
    end if;
    if v_overdue_cocs > 0 then
      raise exception 'toca_overdue_coc_open: % active overdue Condition(s) of Class remain open on the vessel', v_overdue_cocs
        using errcode = '22023';
    end if;
    select count(*)::int into v_open_blockers
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and blocks_stage in ('interim', 'full_term')
       and mandatory is true
       and status not in ('satisfied', 'waived');
    if v_open_blockers > 0 then
      raise exception 'full_term_blockers_remaining: % mandatory requirement(s) not yet satisfied', v_open_blockers
        using errcode = '22023';
    end if;
    if exists (
      select 1
        from survey.class_admission_requirement
       where assessment_id = p_assessment_id
         and mandatory is true
         and status = 'waived'
         and (resolved_by = private.uid() or waived_by = private.uid())
    ) then
      raise exception 'waiver_decider_sod_violation: final_entry decider cannot have waived a mandatory requirement on this assessment'
        using errcode = '42501';
    end if;

    -- Determine harmonized Full-Term Class Certificate expiry date
    if v_a.entry_route <> 'flag_change_only' then
      select exists (
        select 1
          from survey.job j
          join survey.job_report jr on jr.job_id = j.id and jr.status = 'released'
          join survey.survey_line sl on sl.job_id = j.id and sl.execution_status = 'completed'
          join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
         where j.ship_id = v_ship.id
           and (v_a.survey_request_id is null or j.survey_request_id = v_a.survey_request_id)
           and sac.certificate_type_code = 'CL'
           and sac.obligation_kind = 'renewal'
      ) into v_has_cl_renewal;

      if p_full_term_expiry_date is not null then
        v_ft_expiry := p_full_term_expiry_date;
      elsif v_a.entry_route = 'pr1a' and not v_has_cl_renewal then
        raise exception 'full_term_expiry_date_required: harmonized Full-Term Class Certificate expiry date is required for PR1A transfer without a credited Class Renewal'
          using errcode = '22023';
      else
        v_ft_expiry := (coalesce(p_effective_date, current_date) + interval '5 years')::date;
      end if;
    end if;

    v_new_status := 'final_entered';

  elsif p_decision = 'withdraw_interim' then
    if v_a.status <> 'interim_issued' then
      raise exception 'no_active_interim_to_withdraw' using errcode = '22023';
    end if;
    v_new_status := 'withdrawn';

  elsif p_decision = 'reject' then
    v_new_status := 'rejected';
  else
    v_new_status := v_a.status;
  end if;

  select id into v_prior_id
    from survey.class_admission_decision
   where assessment_id = p_assessment_id
   order by approved_at desc, id desc
   limit 1;

  perform private.set_change_context(p_decision_basis);

  insert into survey.class_admission_decision (
    assessment_id, decision, effective_date, decision_basis, decided_by_basis,
    decision_document_id, approved_by, prior_decision_id, created_by
  ) values (
    p_assessment_id, p_decision, coalesce(p_effective_date, current_date), btrim(p_decision_basis), v_decided_by_basis,
    p_decision_document_id, private.uid(), v_prior_id, private.uid()
  ) returning id into v_dec_id;

  update survey.class_admission_assessment
     set status = v_new_status,
         interim_issued_at = case when p_decision = 'issue_interim' then now() else interim_issued_at end,
         final_entry_at = case when p_decision = 'final_entry' then now() else final_entry_at end,
         updated_by = private.uid()
   where id = p_assessment_id;

  -- Controlled staged certificate issuance and fleet.ship class transition
  if p_decision = 'issue_interim' and v_a.entry_route <> 'flag_change_only' then
    insert into fleet.certificate (
      ship_id, status, issuing_society_code, cert_code, validity_type,
      category, internal_category, description, issue_date, expiry_date,
      flag_code_at_issuance, is_active, created_by
    ) values (
      v_ship.id, 'V', v_own_soc, 'CL', 'I',
      'IC', 'CL',
      left('Interim Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      (coalesce(p_effective_date, current_date) + interval '5 months')::date,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    );
  elsif p_decision = 'final_entry' and v_a.entry_route <> 'flag_change_only' then
    update fleet.certificate
       set is_active = false,
           updated_by = private.uid()
     where ship_id = v_ship.id
       and cert_code = 'CL'
       and validity_type = 'I'
       and is_active is true;

    insert into fleet.certificate (
      ship_id, status, issuing_society_code, cert_code, validity_type,
      category, internal_category, description, issue_date, expiry_date,
      flag_code_at_issuance, is_active, created_by
    ) values (
      v_ship.id, 'V', v_own_soc, 'CL', 'F',
      'IC', 'CL',
      left('Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      v_ft_expiry,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    ) returning id into v_ft_cert_id;

    update fleet.ship
       set classed_by = v_own_soc,
           previous_society = coalesce(v_a.previous_society, previous_society),
           class_status = 'V',
           class_entry_date = coalesce(p_effective_date, current_date),
           flag_code = coalesce(v_a.proposed_flag_code, flag_code),
           updated_by = private.uid()
     where id = v_ship.id;

    perform private.sync_certificate_survey_obligations(v_ship.id, v_ft_cert_id, p_assessment_id, '{}'::text[]);

    -- Optionally upgrade active Interim statutory certificates to Full-Term (preserving harmonized expiry dates)
    if coalesce(p_upgrade_interim_statutory, true) then
      for v_stat_cert in
        select c.*
          from fleet.certificate c
         where c.ship_id = v_ship.id
           and c.cert_code <> 'CL'
           and c.validity_type = 'I'
           and c.is_active is true
           and c.status = 'V'
           and upper(coalesce(c.issuing_society_code, '')) = upper(v_own_soc)
         order by c.cert_code, c.created_at
      loop
        update fleet.certificate
           set is_active = false,
               updated_by = private.uid()
         where id = v_stat_cert.id;

        insert into fleet.certificate (
          ship_id, status, issuing_society_code, cert_code, validity_type,
          category, internal_category, description, issue_date, expiry_date,
          flag_code_at_issuance, is_active, created_by
        ) values (
          v_ship.id, 'V', v_own_soc, v_stat_cert.cert_code, 'F',
          v_stat_cert.category, v_stat_cert.internal_category,
          left(coalesce(v_stat_cert.description, v_stat_cert.cert_code || ' Full-Term Certificate'), 120),
          coalesce(p_effective_date, current_date),
          v_stat_cert.expiry_date,
          coalesce(v_stat_cert.flag_code_at_issuance, v_a.proposed_flag_code, v_ship.flag_code),
          true, private.uid()
        ) returning id into v_stat_ft_id;

        perform private.sync_certificate_survey_obligations(v_ship.id, v_stat_ft_id, p_assessment_id, '{}'::text[]);
      end loop;
    end if;
  elsif p_decision = 'withdraw_interim' and v_a.entry_route <> 'flag_change_only' then
    update fleet.certificate
       set status = 'W',
           is_active = false,
           updated_by = private.uid()
     where ship_id = v_ship.id
       and cert_code = 'CL'
       and validity_type = 'I'
       and is_active is true;

    update fleet.ship
       set class_status = 'W',
           updated_by = private.uid()
     where id = v_ship.id;
  end if;

  perform private.emit_event(
    'survey.class_admission.decided', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_decision_basis,
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'decision_id', v_dec_id,
      'decision', p_decision,
      'decided_by_basis', v_decided_by_basis,
      'new_status', v_new_status
    )
  );

  return v_dec_id;
end;
$$;

revoke all on function api.ship_applicability_preview(uuid, date) from public;
grant execute on function api.ship_applicability_preview(uuid, date) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

revoke all on function api.ship_applicability_create(uuid, text, date, text) from public;
grant execute on function api.ship_applicability_create(uuid, text, date, text) to
  int_surveyor, int_coordinator, int_manager;

revoke all on function api.ship_applicability_submit(uuid, integer, text) from public;
grant execute on function api.ship_applicability_submit(uuid, integer, text) to
  int_surveyor, int_coordinator, int_manager;

revoke all on function api.ship_applicability_approve(uuid, integer, text) from public;
grant execute on function api.ship_applicability_approve(uuid, integer, text) to
  int_manager, int_compliance;

revoke all on function api.ship_applicability_activate(uuid, text, text) from public;
grant execute on function api.ship_applicability_activate(uuid, text, text) to
  int_coordinator, int_manager;

revoke all on function api.class_admission_preview(uuid, jsonb) from public;
grant execute on function api.class_admission_preview(uuid, jsonb) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

revoke all on function api.class_admission_create(uuid, jsonb, text) from public;
grant execute on function api.class_admission_create(uuid, jsonb, text) to
  int_surveyor, int_coordinator, int_manager;

revoke all on function api.class_admission_submit(uuid, integer, text) from public;
grant execute on function api.class_admission_submit(uuid, integer, text) to
  int_surveyor, int_coordinator, int_manager;

revoke all on function api.class_admission_approve_scope(uuid, integer, text) from public;
grant execute on function api.class_admission_approve_scope(uuid, integer, text) to
  int_manager, int_compliance;

revoke all on function api.class_admission_update_requirement(uuid, text, text, uuid) from public;
grant execute on function api.class_admission_update_requirement(uuid, text, text, uuid) to
  int_surveyor, int_coordinator, int_manager, int_compliance;

revoke all on function api.survey_request_configure_admission(uuid, jsonb, text) from public;
grant execute on function api.survey_request_configure_admission(uuid, jsonb, text) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_compliance;

revoke all on function api.class_admission_decide(uuid, text, date, text, integer, uuid, date, boolean) from public;
grant execute on function api.class_admission_decide(uuid, text, date, text, integer, uuid, date, boolean) to
  int_manager, int_compliance;

-- =============================================================================
-- Read Views for PostgREST BFF (security_invoker = true -> enforces RLS)
-- =============================================================================
create view api.ship_applicability_assessments
with (security_invoker = true)
as
select
  a.id,
  a.ship_id,
  a.context,
  a.revision_no,
  a.status,
  a.effective_date,
  a.input_snapshot,
  a.input_digest,
  a.submitted_by,
  a.submitted_at,
  a.approved_by,
  a.approved_at,
  a.activated_by,
  a.activated_at,
  a.activation_ref,
  a.created_at,
  a.updated_at,
  a.row_version
from fleet.ship_applicability_assessment a;

grant select on api.ship_applicability_assessments to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

create view api.ship_applicability_decisions
with (security_invoker = true)
as
select
  d.id,
  d.assessment_id,
  d.target_kind,
  d.target_code,
  d.decision,
  d.delegation_route,
  d.reason_code,
  d.explanation,
  d.clause_reference,
  d.missing_inputs,
  d.materialized_survey_cycle_id,
  d.materialized_survey_audit_id,
  d.created_at,
  d.updated_at
from fleet.ship_applicability_decision d;

grant select on api.ship_applicability_decisions to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

create view api.class_admission_assessments
with (security_invoker = true)
as
select
  a.id,
  a.ship_id,
  a.survey_request_id,
  a.final_entry_job_id,
  a.assessment_revision,
  a.entry_route,
  a.statutory_route,
  a.status,
  a.request_received_date,
  a.delivery_date,
  a.previous_society,
  a.previous_society_qscs,
  a.previous_class_status,
  a.previous_flag_code,
  a.proposed_flag_code,
  a.status_source,
  a.vessel_age_years,
  a.input_snapshot,
  a.procedure_manifest,
  a.scope_digest,
  a.submitted_by,
  a.submitted_at,
  a.approved_by,
  a.approved_at,
  a.interim_issued_at,
  a.final_entry_at,
  a.created_at,
  a.updated_at,
  a.row_version
from survey.class_admission_assessment a;

grant select on api.class_admission_assessments to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

create view api.class_admission_requirements
with (security_invoker = true)
as
select
  r.id,
  r.assessment_id,
  r.requirement_code,
  r.source,
  r.standing_rule_id,
  r.procedure_code,
  r.procedure_revision,
  r.clause_reference,
  r.kind,
  r.blocks_stage,
  r.owner_department_type,
  r.responsible_society,
  r.mandatory,
  r.credit_periodical,
  r.cert_code,
  r.survey_catalog_id,
  r.description,
  r.evidence_required,
  r.status,
  r.resolution_remarks,
  r.evidence_document_id,
  r.linked_request_item_id,
  r.linked_survey_line_id,
  r.resolved_by,
  r.resolved_at,
  r.created_at,
  r.updated_at
from survey.class_admission_requirement r;

grant select on api.class_admission_requirements to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

create view api.class_admission_decisions
with (security_invoker = true)
as
select
  d.id,
  d.assessment_id,
  d.decision,
  d.effective_date,
  d.decision_basis,
  d.decision_document_id,
  d.approved_by,
  d.approved_at,
  d.prior_decision_id
from survey.class_admission_decision d;

grant select on api.class_admission_decisions to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;


-- ============================================================================
-- Admin: Certificate Applicability Rules View & CRUD RPCs
-- ============================================================================
create view api.certificate_type_applicability_conditions
with (security_invoker = true)
as
select
  c.id,
  c.certificate_type_code,
  ct.description as certificate_type_name,
  c.condition_type,
  c.condition_operator,
  c.condition_value,
  c.condition_group,
  c.clause_reference,
  c.created_at
from core.certificate_type_applicability_condition c
join core.certificate_type ct on ct.code = c.certificate_type_code;

grant select on api.certificate_type_applicability_conditions to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

create function api.certificate_applicability_rule_create(
  p_certificate_type_code text,
  p_condition_type text,
  p_condition_operator text default 'eq',
  p_condition_value text default null,
  p_condition_group integer default 1,
  p_clause_reference text default null,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(coalesce(p_certificate_type_code, '')));
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(btrim(coalesce(p_condition_operator, 'eq')));
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_reason text := nullif(btrim(p_reason), '');
  v_id integer;
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_code = '' or not exists (select 1 from core.certificate_type where code = v_code) then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;
  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;
  if p_condition_group is null or p_condition_group < 1 then
    raise exception 'invalid_condition_group' using errcode = '22023';
  end if;
  perform private.validate_condition_definition(v_type, v_op, v_val);

  perform private.set_change_context(v_reason);

  insert into core.certificate_type_applicability_condition (
    certificate_type_code, condition_type, condition_operator,
    condition_value, condition_group, clause_reference
  ) values (
    v_code, v_type, v_op, v_val, p_condition_group, nullif(left(btrim(coalesce(p_clause_reference, '')), 120), '')
  ) returning id into v_id;

  perform private.emit_event(
    'core.certificate_applicability_rule.created', 'success', 'certificate_applicability_rule', null,
    null, v_reason,
    jsonb_build_object(
      'rule_id', v_id,
      'certificate_type_code', v_code,
      'condition_type', v_type,
      'condition_operator', v_op,
      'condition_value', v_val,
      'condition_group', p_condition_group
    )
  );

  return v_id;
end;
$$;

revoke all on function api.certificate_applicability_rule_create(text, text, text, text, integer, text, text) from public;
grant execute on function api.certificate_applicability_rule_create(text, text, text, text, integer, text, text) to
  int_compliance, int_manager, int_sysadmin;

create function api.certificate_applicability_rule_delete(
  p_id integer,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row core.certificate_type_applicability_condition;
  v_reason text := nullif(btrim(p_reason), '');
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row
    from core.certificate_type_applicability_condition
   where id = p_id
   for update;
  if not found then
    raise exception 'applicability_rule_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason);

  delete from core.certificate_type_applicability_condition where id = p_id;

  perform private.emit_event(
    'core.certificate_applicability_rule.deleted', 'success', 'certificate_applicability_rule', null,
    null, v_reason,
    jsonb_build_object(
      'rule_id', p_id,
      'certificate_type_code', v_row.certificate_type_code,
      'condition_type', v_row.condition_type,
      'condition_value', v_row.condition_value,
      'condition_group', v_row.condition_group
    )
  );
end;
$$;

revoke all on function api.certificate_applicability_rule_delete(integer, text) from public;
grant execute on function api.certificate_applicability_rule_delete(integer, text) to
  int_compliance, int_manager, int_sysadmin;

-- ============================================================================
-- Layer 2: Case-Specific Custom Class Admission Blockers (Add / Remove)
-- ============================================================================
create function api.class_admission_add_requirement(
  p_assessment_id uuid,
  p_procedure_code text,
  p_clause_reference text,
  p_kind text,
  p_blocks_stage text,
  p_owner_department_type text,
  p_responsible_society text,
  p_description text,
  p_reason text,
  p_procedure_revision text default 'Case Instruction',
  p_mandatory boolean default true,
  p_evidence_required text default null,
  p_due_date date default null,
  p_survey_catalog_id integer default null,
  p_cert_code text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_proc text := upper(left(btrim(coalesce(p_procedure_code, '')), 20));
  v_rev text := coalesce(nullif(left(btrim(coalesce(p_procedure_revision, '')), 20), ''), 'Case Instruction');
  v_clause text := left(btrim(coalesce(p_clause_reference, '')), 60);
  v_kind text := lower(btrim(coalesce(p_kind, '')));
  v_blocks text := lower(btrim(coalesce(p_blocks_stage, 'interim')));
  v_dept text := lower(btrim(coalesce(p_owner_department_type, 'ho_toca')));
  v_resp text := lower(btrim(coalesce(p_responsible_society, 'gaining')));
  v_desc text := btrim(coalesce(p_description, ''));
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_cert text := nullif(upper(btrim(coalesce(p_cert_code, ''))), '');
  v_req_code text;
  v_id uuid;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance']);
  if not (
    v_role in ('int_manager', 'int_compliance')
    or private.user_in_department('ho_toca')
    or private.user_in_department('plan_approval_centre')
  ) then
    raise exception 'custom_requirement_authority_required: only HO TOCA, Plan Approval, Manager, or Compliance may add custom blockers'
      using errcode = '42501';
  end if;

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_proc = '' then
    raise exception 'procedure_code_required' using errcode = '22023';
  end if;
  if v_clause = '' then
    raise exception 'clause_reference_required' using errcode = '22023';
  end if;
  if v_desc = '' then
    raise exception 'description_required' using errcode = '22023';
  end if;
  if v_kind not in ('class_survey', 'statutory_survey', 'plan_appraisal', 'document_review', 'overdue_clearance', 'condition_carryover', 'flag_notification', 'record_review') then
    raise exception 'invalid_requirement_kind' using errcode = '22023';
  end if;
  if v_blocks not in ('interim', 'full_term', 'statutory_certificate', 'none') then
    raise exception 'invalid_blocks_stage' using errcode = '22023';
  end if;
  if v_dept not in ('ho_toca', 'plan_approval_centre', 'local_office') then
    raise exception 'invalid_owner_department_type' using errcode = '22023';
  end if;
  if v_resp not in ('gaining', 'losing', 'flag', 'owner') then
    raise exception 'invalid_responsible_society' using errcode = '22023';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  if v_role <> 'int_compliance' and not private.user_in_department('ho_toca') and not private.user_in_department('plan_approval_centre') then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  if v_a.status not in ('draft', 'submitted', 'scope_approved', 'interim_issued') then
    raise exception 'assessment_closed_for_custom_requirements' using errcode = '22023';
  end if;
  if v_a.status = 'interim_issued' and v_blocks = 'interim' then
    raise exception 'interim_already_issued: custom requirement must block full_term, statutory_certificate, or none'
      using errcode = '22023';
  end if;

  v_req_code := 'custom_' || replace(uuidv7()::text, '-', '');

  perform private.set_change_context(v_reason);

  insert into survey.class_admission_requirement (
    assessment_id, requirement_code, source, procedure_code, procedure_revision, clause_reference,
    kind, survey_catalog_id, cert_code, description, mandatory, status,
    blocks_stage, owner_department_type, responsible_society, credit_periodical,
    due_date, evidence_required, created_by
  ) values (
    p_assessment_id, v_req_code, 'custom', v_proc, v_rev, v_clause,
    v_kind, p_survey_catalog_id, v_cert, v_desc, coalesce(p_mandatory, true), 'open',
    v_blocks, v_dept, v_resp, false,
    p_due_date, nullif(btrim(coalesce(p_evidence_required, '')), ''), private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'survey.class_admission.requirement_added', 'success', 'ship', v_a.ship_id,
    v_ship.responsible_office_unit_id, v_reason,
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'requirement_id', v_id,
      'procedure_code', v_proc,
      'clause_reference', v_clause,
      'blocks_stage', v_blocks,
      'owner_department_type', v_dept
    )
  );

  return v_id;
end;
$$;

revoke all on function api.class_admission_add_requirement(uuid, text, text, text, text, text, text, text, text, text, boolean, text, date, integer, text) from public;
grant execute on function api.class_admission_add_requirement(uuid, text, text, text, text, text, text, text, text, text, boolean, text, date, integer, text) to
  int_surveyor, int_coordinator, int_manager, int_compliance;

create function api.class_admission_remove_requirement(
  p_requirement_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req survey.class_admission_requirement;
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.class_admission_requirement where id = p_requirement_id for update;
  if not found then
    raise exception 'requirement_not_found' using errcode = 'P0002';
  end if;
  if v_req.source <> 'custom' then
    raise exception 'cannot_remove_baseline_requirement: only custom requirements may be removed; baseline or standing-rule requirements must be satisfied or formally waived'
      using errcode = '42501';
  end if;
  if v_req.status <> 'open' then
    raise exception 'cannot_remove_resolved_requirement' using errcode = '22023';
  end if;

  select * into v_a from survey.class_admission_assessment where id = v_req.assessment_id;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  perform private.set_change_context(v_reason);
  delete from survey.class_admission_requirement where id = p_requirement_id;

  perform private.emit_event(
    'survey.class_admission.requirement_removed', 'success', 'ship', v_a.ship_id,
    v_ship.responsible_office_unit_id, v_reason,
    jsonb_build_object(
      'assessment_id', v_a.id,
      'requirement_id', p_requirement_id,
      'requirement_code', v_req.requirement_code
    )
  );
end;
$$;

revoke all on function api.class_admission_remove_requirement(uuid, text) from public;
grant execute on function api.class_admission_remove_requirement(uuid, text) to
  int_manager, int_compliance;


-- ============================================================================
-- Layer 3: Admin Class Admission Standing Overlay Rules View & CRUD RPCs
-- Uses the unified 31-type ship applicability condition engine (condition_group DNF).
-- ============================================================================
create view api.class_admission_standing_rules
with (security_invoker = true)
as
select
  r.id,
  r.rule_code,
  r.entry_route,
  r.statutory_route,
  r.procedure_code,
  r.procedure_revision,
  r.clause_reference,
  r.kind,
  r.blocks_stage,
  r.owner_department_type,
  r.responsible_society,
  r.mandatory,
  r.survey_catalog_id,
  r.cert_code,
  r.description,
  r.evidence_required,
  r.effective_from,
  r.effective_to,
  r.is_active,
  r.created_at,
  r.updated_at,
  r.row_version
from core.class_admission_standing_rule r;

grant select on api.class_admission_standing_rules to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

create view api.class_admission_standing_rule_conditions
with (security_invoker = true)
as
select
  c.id,
  c.standing_rule_id,
  r.rule_code,
  c.condition_type,
  c.condition_operator,
  c.condition_value,
  c.condition_group,
  c.created_at
from core.class_admission_standing_rule_condition c
join core.class_admission_standing_rule r on r.id = c.standing_rule_id;

grant select on api.class_admission_standing_rule_conditions to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

create function api.class_admission_standing_rule_upsert(
  p_rule_code text,
  p_procedure_code text,
  p_clause_reference text,
  p_kind text,
  p_blocks_stage text,
  p_owner_department_type text,
  p_responsible_society text,
  p_description text,
  p_reason text,
  p_id uuid default null,
  p_entry_route text default 'any',
  p_statutory_route text default 'any',
  p_procedure_revision text default 'Society Policy',
  p_mandatory boolean default true,
  p_survey_catalog_id integer default null,
  p_cert_code text default null,
  p_evidence_required text default null,
  p_effective_from date default current_date,
  p_effective_to date default null,
  p_is_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(regexp_replace(btrim(coalesce(p_rule_code, '')), '[^A-Za-z0-9_-]+', '_', 'g'));
  v_entry text := lower(btrim(coalesce(p_entry_route, 'any')));
  v_stat text := lower(btrim(coalesce(p_statutory_route, 'any')));
  v_proc text := upper(left(btrim(coalesce(p_procedure_code, '')), 20));
  v_rev text := coalesce(nullif(left(btrim(coalesce(p_procedure_revision, '')), 20), ''), 'Society Policy');
  v_clause text := left(btrim(coalesce(p_clause_reference, '')), 60);
  v_kind text := lower(btrim(coalesce(p_kind, '')));
  v_blocks text := lower(btrim(coalesce(p_blocks_stage, 'interim')));
  v_dept text := lower(btrim(coalesce(p_owner_department_type, 'ho_toca')));
  v_resp text := lower(btrim(coalesce(p_responsible_society, 'gaining')));
  v_desc text := btrim(coalesce(p_description, ''));
  v_cert text := nullif(upper(btrim(coalesce(p_cert_code, ''))), '');
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_eff_from date := coalesce(p_effective_from, current_date);
  v_id uuid;
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_code = '' or length(v_code) > 60 then
    raise exception 'invalid_rule_code' using errcode = '22023';
  end if;
  if v_entry not in ('any', 'pr1a', 'pr1a_delivery', 'pr1d', 'readmission', 'flag_change_only', 'ho_review') then
    raise exception 'invalid_entry_route' using errcode = '22023';
  end if;
  if v_stat not in ('any', 'pr12', 'pr28', 'none') then
    raise exception 'invalid_statutory_route' using errcode = '22023';
  end if;
  if v_proc = '' or v_clause = '' or v_desc = '' then
    raise exception 'rule_fields_required' using errcode = '22023';
  end if;
  if v_kind not in ('class_survey', 'statutory_survey', 'plan_appraisal', 'document_review', 'overdue_clearance', 'condition_carryover', 'flag_notification', 'record_review') then
    raise exception 'invalid_requirement_kind' using errcode = '22023';
  end if;
  if v_blocks not in ('interim', 'full_term', 'statutory_certificate', 'none') then
    raise exception 'invalid_blocks_stage' using errcode = '22023';
  end if;
  if v_dept not in ('ho_toca', 'plan_approval_centre', 'local_office') then
    raise exception 'invalid_owner_department_type' using errcode = '22023';
  end if;
  if v_resp not in ('gaining', 'losing', 'flag', 'owner') then
    raise exception 'invalid_responsible_society' using errcode = '22023';
  end if;
  if p_effective_to is not null and v_eff_from > p_effective_to then
    raise exception 'invalid_effective_date_range' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  if p_id is not null then
    update core.class_admission_standing_rule
       set rule_code = v_code,
           entry_route = v_entry,
           statutory_route = v_stat,
           procedure_code = v_proc,
           procedure_revision = v_rev,
           clause_reference = v_clause,
           kind = v_kind,
           blocks_stage = v_blocks,
           owner_department_type = v_dept,
           responsible_society = v_resp,
           mandatory = coalesce(p_mandatory, true),
           survey_catalog_id = p_survey_catalog_id,
           cert_code = v_cert,
           description = v_desc,
           evidence_required = nullif(btrim(coalesce(p_evidence_required, '')), ''),
           effective_from = v_eff_from,
           effective_to = p_effective_to,
           is_active = coalesce(p_is_active, true),
           updated_at = current_timestamp,
           updated_by = private.uid(),
           row_version = row_version + 1
     where id = p_id
     returning id into v_id;
    if not found then
      raise exception 'standing_rule_not_found' using errcode = 'P0002';
    end if;
  else
    insert into core.class_admission_standing_rule (
      rule_code, entry_route, statutory_route, procedure_code, procedure_revision, clause_reference,
      kind, blocks_stage, owner_department_type, responsible_society, mandatory,
      survey_catalog_id, cert_code, description, evidence_required,
      effective_from, effective_to, is_active, created_by, updated_by
    ) values (
      v_code, v_entry, v_stat, v_proc, v_rev, v_clause,
      v_kind, v_blocks, v_dept, v_resp, coalesce(p_mandatory, true),
      p_survey_catalog_id, v_cert, v_desc, nullif(btrim(coalesce(p_evidence_required, '')), ''),
      v_eff_from, p_effective_to, coalesce(p_is_active, true), private.uid(), private.uid()
    )
    on conflict (rule_code) do update
      set entry_route = excluded.entry_route,
          statutory_route = excluded.statutory_route,
          procedure_code = excluded.procedure_code,
          procedure_revision = excluded.procedure_revision,
          clause_reference = excluded.clause_reference,
          kind = excluded.kind,
          blocks_stage = excluded.blocks_stage,
          owner_department_type = excluded.owner_department_type,
          responsible_society = excluded.responsible_society,
          mandatory = excluded.mandatory,
          survey_catalog_id = excluded.survey_catalog_id,
          cert_code = excluded.cert_code,
          description = excluded.description,
          evidence_required = excluded.evidence_required,
          effective_from = excluded.effective_from,
          effective_to = excluded.effective_to,
          is_active = excluded.is_active,
          updated_at = current_timestamp,
          updated_by = private.uid(),
          row_version = core.class_admission_standing_rule.row_version + 1
    returning id into v_id;
  end if;

  perform private.emit_event(
    'core.class_admission_standing_rule.upserted', 'success', 'class_admission_standing_rule', v_id,
    null, v_reason,
    jsonb_build_object(
      'rule_code', v_code,
      'entry_route', v_entry,
      'statutory_route', v_stat,
      'blocks_stage', v_blocks,
      'is_active', coalesce(p_is_active, true)
    )
  );

  return v_id;
end;
$$;

revoke all on function api.class_admission_standing_rule_upsert(text, text, text, text, text, text, text, text, text, uuid, text, text, text, boolean, integer, text, text, date, date, boolean) from public;
grant execute on function api.class_admission_standing_rule_upsert(text, text, text, text, text, text, text, text, text, uuid, text, text, text, boolean, integer, text, text, date, date, boolean) to
  int_compliance, int_manager, int_sysadmin;

create function api.class_admission_standing_rule_toggle(
  p_id uuid,
  p_is_active boolean,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row core.class_admission_standing_rule;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);
  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from core.class_admission_standing_rule where id = p_id for update;
  if not found then
    raise exception 'standing_rule_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason);
  update core.class_admission_standing_rule
     set is_active = coalesce(p_is_active, false),
         updated_at = current_timestamp,
         updated_by = private.uid(),
         row_version = row_version + 1
   where id = p_id;

  perform private.emit_event(
    'core.class_admission_standing_rule.toggled', 'success', 'class_admission_standing_rule', p_id,
    null, v_reason,
    jsonb_build_object('rule_code', v_row.rule_code, 'is_active', coalesce(p_is_active, false))
  );
end;
$$;

revoke all on function api.class_admission_standing_rule_toggle(uuid, boolean, text) from public;
grant execute on function api.class_admission_standing_rule_toggle(uuid, boolean, text) to
  int_compliance, int_manager, int_sysadmin;

create function api.class_admission_standing_rule_condition_create(
  p_standing_rule_id uuid,
  p_condition_type text,
  p_condition_operator text default 'eq',
  p_condition_value text default null,
  p_condition_group integer default 1,
  p_reason text default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rule core.class_admission_standing_rule;
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(btrim(coalesce(p_condition_operator, 'eq')));
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_id integer;
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  select * into v_rule from core.class_admission_standing_rule where id = p_standing_rule_id for update;
  if not found then
    raise exception 'standing_rule_not_found' using errcode = 'P0002';
  end if;
  if p_condition_group is null or p_condition_group < 1 then
    raise exception 'invalid_condition_group' using errcode = '22023';
  end if;
  perform private.validate_condition_definition(v_type, v_op, v_val);

  perform private.set_change_context(v_reason);

  insert into core.class_admission_standing_rule_condition (
    standing_rule_id, condition_type, condition_operator, condition_value, condition_group, created_by
  ) values (
    p_standing_rule_id, v_type, v_op, v_val, p_condition_group, private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'core.class_admission_standing_rule.condition_added', 'success', 'class_admission_standing_rule', p_standing_rule_id,
    null, v_reason,
    jsonb_build_object(
      'condition_id', v_id,
      'rule_code', v_rule.rule_code,
      'condition_type', v_type,
      'condition_operator', v_op,
      'condition_value', v_val,
      'condition_group', p_condition_group
    )
  );

  return v_id;
end;
$$;

revoke all on function api.class_admission_standing_rule_condition_create(uuid, text, text, text, integer, text) from public;
grant execute on function api.class_admission_standing_rule_condition_create(uuid, text, text, text, integer, text) to
  int_compliance, int_manager, int_sysadmin;

create function api.class_admission_standing_rule_condition_delete(
  p_id integer,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cond core.class_admission_standing_rule_condition;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);
  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_cond
    from core.class_admission_standing_rule_condition
   where id = p_id
   for update;
  if not found then
    raise exception 'standing_rule_condition_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason);
  delete from core.class_admission_standing_rule_condition where id = p_id;

  perform private.emit_event(
    'core.class_admission_standing_rule.condition_removed', 'success', 'class_admission_standing_rule', v_cond.standing_rule_id,
    null, v_reason,
    jsonb_build_object(
      'condition_id', p_id,
      'condition_type', v_cond.condition_type,
      'condition_operator', v_cond.condition_operator,
      'condition_value', v_cond.condition_value,
      'condition_group', v_cond.condition_group
    )
  );
end;
$$;

revoke all on function api.class_admission_standing_rule_condition_delete(integer, text) from public;
grant execute on function api.class_admission_standing_rule_condition_delete(integer, text) to
  int_compliance, int_manager, int_sysadmin;


-- =============================================================================
-- Controlled Change-of-Flag effective transition (A1)
-- =============================================================================
create function api.ship_flag_change_effect(
  p_assessment_id uuid,
  p_effective_date date,
  p_registry_evidence_doc_id uuid,
  p_expected_version integer,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_hist_id uuid;
  v_invalidated integer := 0;
  v_deactivated integer := 0;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  if not (private.user_in_department('ho_toca') or private.active_role() in ('int_manager', 'int_compliance')) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status not in ('scope_approved', 'interim_issued', 'final_entered') then
    raise exception 'admission_scope_not_approved' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if nullif(upper(btrim(coalesce(v_a.proposed_flag_code, ''))), '') is null
     or upper(btrim(v_a.proposed_flag_code)) = upper(btrim(coalesce(v_ship.flag_code, ''))) then
    raise exception 'cof_proposed_flag_required: proposed_flag_code must differ from current ship flag'
      using errcode = '22023';
  end if;
  if not exists (
    select 1 from core.flag f
     where f.code = upper(btrim(v_a.proposed_flag_code))
       and coalesce(f.is_active, true) is true
  ) then
    raise exception 'cof_invalid_proposed_flag' using errcode = '22023';
  end if;
  if p_effective_date is null then
    raise exception 'effective_date_required' using errcode = '22023';
  end if;
  if p_registry_evidence_doc_id is null
     or not exists (select 1 from core.document d where d.id = p_registry_evidence_doc_id) then
    raise exception 'registry_evidence_doc_required' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship_flag_history fh where fh.assessment_id = p_assessment_id) then
    raise exception 'flag_change_already_effected' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_remarks), ''), format('Change of flag from %s to %s effective %s', v_ship.flag_code, v_a.proposed_flag_code, p_effective_date)));

  insert into fleet.ship_flag_history (
    ship_id, assessment_id, previous_flag_code, new_flag_code,
    effective_date, registry_evidence_doc_id, effected_by, effected_at,
    remarks, created_by
  ) values (
    v_ship.id, p_assessment_id, v_ship.flag_code, upper(btrim(v_a.proposed_flag_code)),
    p_effective_date, p_registry_evidence_doc_id, private.uid(), now(),
    nullif(btrim(p_remarks), ''), private.uid()
  ) returning id into v_hist_id;

  update fleet.ship
     set flag_code = upper(btrim(v_a.proposed_flag_code)),
         updated_by = private.uid()
   where id = v_ship.id;

  -- Invalidate old-flag statutory certificates (SOLAS: statutory certs cease validity on flag transfer)
  update fleet.certificate c
     set is_active = false,
         status = 'W',
         remarks = left(trim(both ' ' from coalesce(c.remarks || '; ', '') || format('Change of flag effective %s', p_effective_date)), 500),
         updated_by = private.uid()
    from core.certificate_type ct
   where c.ship_id = v_ship.id
     and c.is_active is true
     and ct.code = c.cert_code
     and ct.convention_code is not null
     and coalesce(c.flag_code_at_issuance, v_ship.flag_code) = v_ship.flag_code;
  get diagnostics v_invalidated = row_count;

  -- Deactivate un-ordered obligations tied to those invalidated old-flag certificates
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
    from fleet.certificate c
   where sa.ship_id = v_ship.id
     and sa.certificate_id = c.id
     and c.is_active is false
     and sa.is_active is true
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false;
  get diagnostics v_deactivated = row_count;

  update survey.class_admission_assessment
     set updated_by = private.uid()
   where id = p_assessment_id;

  perform private.emit_event(
    'fleet.ship.flag_changed', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(p_remarks), ''), format('Change of flag %s -> %s effective %s', v_ship.flag_code, v_a.proposed_flag_code, p_effective_date)),
    jsonb_build_object(
      'flag_history_id', v_hist_id,
      'assessment_id', p_assessment_id,
      'previous_flag_code', v_ship.flag_code,
      'new_flag_code', upper(btrim(v_a.proposed_flag_code)),
      'effective_date', p_effective_date,
      'registry_evidence_doc_id', p_registry_evidence_doc_id,
      'invalidated_statutory_certs', v_invalidated,
      'deactivated_obligations', v_deactivated
    )
  );

  return v_hist_id;
end;
$$;
revoke all on function api.ship_flag_change_effect(uuid, date, uuid, integer, text) from public;
grant execute on function api.ship_flag_change_effect(uuid, date, uuid, integer, text) to int_manager, int_compliance;

-- =============================================================================
-- Structured losing-society survey history & conditions of class (A3)
-- =============================================================================
create function api.class_admission_create_final_entry_ms_job(
  p_assessment_id uuid,
  p_full_term_expiry_date date default null,
  p_upgrade_interim_statutory boolean default true,
  p_description text default null,
  p_reason text default 'Registered Final Class Entry Manual Support (MS) job'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_existing_job survey.job;
  v_parent_job_id uuid;
  v_org_id uuid;
  v_office_unit_id uuid;
  v_handling_unit_id uuid;
  v_job_id uuid;
  v_payload jsonb;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  if v_a.status <> 'interim_issued' then
    raise exception 'interim_must_be_issued_before_final_entry' using errcode = '22023';
  end if;

  if v_a.final_entry_job_id is not null then
    select * into v_existing_job from survey.job where id = v_a.final_entry_job_id;
    if found and v_existing_job.job_status <> 'cancelled' then
      raise exception 'final_entry_ms_job_already_exists: MS job % is already linked to this assessment',
        v_existing_job.id
        using errcode = '22023';
    end if;
  end if;

  select * into v_ship from fleet.ship where id = v_a.ship_id;
  if private.active_role() <> 'int_compliance' and not private.user_in_department('ho_toca') then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  if v_a.survey_request_id is not null then
    select j.id into v_parent_job_id
      from survey.job j
     where j.survey_request_id = v_a.survey_request_id
     order by j.created_at desc
     limit 1;
  end if;

  select sp.org_id
    into v_org_id
    from fleet.ship_party sp
   where sp.ship_id = v_ship.id
     and (upper(sp.valid) is null or sp.valid @> now())
   order by case sp.party_role
              when 'ism_manager' then 1
              when 'doc_company' then 2
              when 'registered_owner' then 3
              else 4
            end,
            sp.created_at
   limit 1;
  if v_org_id is null then
    select sp.org_id into v_org_id from fleet.ship_party sp where sp.ship_id = v_ship.id order by sp.created_at desc limit 1;
  end if;

  v_office_unit_id := coalesce(
    v_ship.responsible_office_unit_id,
    (select u.id from core.org_unit u where u.active is true order by u.code limit 1)
  );
  v_handling_unit_id := private.resolve_job_handling_unit('manual_support', v_office_unit_id);

  v_payload := jsonb_strip_nulls(jsonb_build_object(
    'action_kind', 'class_admission_final_entry',
    'assessment_id', p_assessment_id,
    'full_term_expiry_date', p_full_term_expiry_date,
    'upgrade_interim_statutory', coalesce(p_upgrade_interim_statutory, true),
    'decision_basis', coalesce(nullif(btrim(p_reason), ''), 'Final Class Entry and Full-Term certificate issuance')
  ));

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Registered Final Class Entry MS job'), v_org_id);

  insert into survey.job (
    job_type, parent_job_id, ship_id, org_id, office_unit_id, handling_unit_id,
    job_status, description, staged_payload, created_by
  ) values (
    'manual_support',
    v_parent_job_id,
    v_ship.id,
    v_org_id,
    v_office_unit_id,
    v_handling_unit_id,
    'draft',
    left(coalesce(nullif(btrim(p_description), ''), format('Final Class Entry & Full-Term Issuance (%s rev %s)', upper(v_a.entry_route), v_a.assessment_revision)), 200),
    v_payload,
    private.uid()
  ) returning id into v_job_id;

  update survey.class_admission_assessment
     set final_entry_job_id = v_job_id,
         updated_by = private.uid()
   where id = p_assessment_id;

  perform private.emit_event(
    'survey.job.created', 'success', 'survey_job', v_job_id, coalesce(v_handling_unit_id, v_office_unit_id),
    coalesce(nullif(btrim(p_reason), ''), 'Registered Final Class Entry MS job'),
    jsonb_build_object('job_type', 'manual_support', 'action_kind', 'class_admission_final_entry', 'assessment_id', p_assessment_id, 'ship_id', v_ship.id)
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'jobId', v_job_id
  );
end;
$$;
revoke all on function api.class_admission_create_final_entry_ms_job(uuid, date, boolean, text, text) from public;
grant execute on function api.class_admission_create_final_entry_ms_job(uuid, date, boolean, text, text) to int_coordinator, int_manager, int_compliance;

create function api.class_admission_create_survey_request(
  p_assessment_id uuid,
  p_port_name text,
  p_requested_date date default current_date,
  p_scope_description text default null,
  p_auto_accept boolean default false,
  p_idempotency_key text default null,
  p_reason text default 'Created TOCA survey request from approved class admission scope'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_existing_req survey.survey_request;
  v_idem text := nullif(btrim(coalesce(p_idempotency_key, '')), '');
  v_survey_types text[];
  v_req_id uuid;
  v_req_no text;
  v_items_added integer := 0;
  v_job_id uuid := null;
  v_org_id uuid;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  if nullif(btrim(coalesce(p_port_name, '')), '') is null then
    raise exception 'port_name_required' using errcode = '22023';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- Idempotent replay by client key
  if v_idem is not null and v_a.request_idempotency_key = v_idem and v_a.survey_request_id is not null then
    select * into v_existing_req from survey.survey_request where id = v_a.survey_request_id;
    select j.id into v_job_id from survey.job j where j.survey_request_id = v_a.survey_request_id order by j.created_at desc limit 1;
    select count(*)::int into v_items_added from survey.survey_request_item where survey_request_id = v_a.survey_request_id;
    return jsonb_build_object(
      'assessmentId', p_assessment_id,
      'requestId', v_existing_req.id,
      'requestNo', v_existing_req.request_no,
      'itemsAdded', v_items_added,
      'autoAccepted', (v_job_id is not null),
      'jobId', v_job_id,
      'idempotentReplay', true
    );
  end if;

  if v_a.status not in ('scope_approved', 'interim_issued') then
    raise exception 'admission_scope_not_approved' using errcode = '22023';
  end if;

  if v_a.survey_request_id is not null then
    select * into v_existing_req from survey.survey_request where id = v_a.survey_request_id;
    if found and v_existing_req.status not in ('cancelled', 'rejected') then
      raise exception 'admission_request_already_exists: request % is already linked to this assessment',
        v_existing_req.request_no
        using errcode = '22023';
    end if;
  end if;

  -- WS2 guardrail: auto-accept is strictly restricted to receiving local_office staff
  if coalesce(p_auto_accept, false) and not private.user_in_department('local_office') then
    raise exception 'auto_accept_requires_local_office: only receiving local_office staff may auto-accept a TOCA request into a job'
      using errcode = '42501';
  end if;

  -- Derive survey types strictly from survey requirement kinds (no document_review / flag_notification)
  select coalesce(array_agg(distinct c.code order by c.code), '{}'::text[])
    into v_survey_types
    from survey.class_admission_requirement r
    join core.survey_audit_catalog c on c.id = r.survey_catalog_id
   where r.assessment_id = p_assessment_id
     and r.kind in ('class_survey', 'statutory_survey', 'overdue_clearance')
     and r.status in ('open', 'in_progress');

  if v_a.entry_route = 'flag_change_only' then
    if not ('OCC-COF' = any(v_survey_types)) then
      v_survey_types := array_append(v_survey_types, 'OCC-COF');
    end if;
  else
    if not ('OCC-TOCA' = any(v_survey_types)) then
      v_survey_types := array_append(v_survey_types, 'OCC-TOCA');
    end if;
    if v_a.statutory_route = 'pr28' and not ('OCC-COF' = any(v_survey_types)) then
      v_survey_types := array_append(v_survey_types, 'OCC-COF');
    end if;
  end if;

  select sp.org_id
    into v_org_id
    from fleet.ship_party sp
   where sp.ship_id = v_ship.id
     and (upper(sp.valid) is null or sp.valid @> now())
   order by case sp.party_role
              when 'ism_manager' then 1
              when 'doc_company' then 2
              when 'registered_owner' then 3
              when 'bareboat_charterer' then 4
              when 'commercial_operator' then 5
              else 6
            end,
            sp.created_at
   limit 1;
  if v_org_id is null then
    select sp.org_id
      into v_org_id
      from fleet.ship_party sp
     where sp.ship_id = v_ship.id
     order by sp.created_at desc
     limit 1;
  end if;
  if v_org_id is null then
    raise exception 'Assign an active managing company or registered owner to the vessel before creating a survey request'
      using errcode = '22023',
            detail = jsonb_build_object('code', 'ship_party_org_required', 'shipId', v_ship.id)::text;
  end if;

  perform private.set_change_context(p_reason, v_org_id);

  v_req_id := api.survey_request_create(
    p_ship_id => v_ship.id,
    p_org_id => v_org_id,
    p_office_unit_id => coalesce(
      v_ship.responsible_office_unit_id,
      (select u.id from core.org_unit u where u.active is true order by u.code limit 1)
    ),
    p_port_name => btrim(p_port_name),
    p_estimated_arrival => coalesce(p_requested_date::timestamptz, now() + interval '7 days'),
    p_estimated_departure => (coalesce(p_requested_date, current_date) + 3)::timestamptz,
    p_survey_types => v_survey_types,
    p_scope_description => coalesce(
      nullif(btrim(p_scope_description), ''),
      format('TOCA / Class Admission (%s) rev %s', upper(v_a.entry_route), v_a.assessment_revision)
    ),
    p_request_kind => 'ship'
  );

  update survey.class_admission_assessment
     set request_idempotency_key = coalesce(v_idem, request_idempotency_key),
         updated_by = private.uid()
   where id = p_assessment_id;

  perform api.survey_request_submit(v_req_id, p_reason);

  if coalesce(p_auto_accept, false) then
    perform api.survey_request_accept(v_req_id, p_reason, 'Auto-accepted from approved class admission scope (local_office)');
    select j.id into v_job_id
      from survey.job j
     where j.survey_request_id = v_req_id
     order by j.created_at desc
     limit 1;
  end if;

  select request_no into v_req_no from survey.survey_request where id = v_req_id;
  select count(*)::int into v_items_added from survey.survey_request_item where survey_request_id = v_req_id;

  perform private.emit_event(
    'survey.class_admission.request_created', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'request_id', v_req_id,
      'request_no', v_req_no,
      'items_added', v_items_added,
      'auto_accepted', coalesce(p_auto_accept, false),
      'job_id', v_job_id
    )
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'requestId', v_req_id,
    'requestNo', v_req_no,
    'itemsAdded', v_items_added,
    'autoAccepted', coalesce(p_auto_accept, false),
    'jobId', v_job_id,
    'idempotentReplay', false
  );
end;
$$;
revoke all on function api.class_admission_create_survey_request(uuid, text, date, text, boolean, text, text) from public;
grant execute on function api.class_admission_create_survey_request(uuid, text, date, text, boolean, text, text) to int_coordinator, int_manager;

-- =============================================================================
-- Single source-of-truth gate status for /reports/:reportId TOCA banner (WS5)
-- Reuses the exact predicate of toca_ho_initiation_incomplete (47a_job_reports_core.sql).
-- =============================================================================
create function api.class_admission_gate_status(p_job_report_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rep survey.job_report;
  v_job survey.job;
  v_adm survey.class_admission_assessment;
  v_open_ho jsonb := '[]'::jsonb;
  v_open_survey_cnt integer := 0;
  v_interim_expiry date := null;
  v_flag_effected boolean := false;
begin
  perform private.assert_role_in(array[
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ]);

  select * into v_rep from survey.job_report where id = p_job_report_id;
  if not found then
    return jsonb_build_object('hasAdmission', false);
  end if;

  select * into v_job from survey.job where id = v_rep.job_id;
  if not found then
    return jsonb_build_object('hasAdmission', false);
  end if;

  select a.* into v_adm
    from survey.class_admission_assessment a
   where (
       a.survey_request_id = v_job.survey_request_id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     )
     and a.status in ('draft', 'submitted', 'scope_approved', 'interim_issued', 'final_entered')
   order by a.assessment_revision desc
   limit 1;

  if not found then
    return jsonb_build_object('hasAdmission', false);
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', r.id,
        'requirementCode', r.requirement_code,
        'ownerDepartmentType', r.owner_department_type,
        'procedureCode', r.procedure_code,
        'clauseReference', r.clause_reference,
        'description', r.description,
        'status', r.status,
        'dueDate', r.due_date
      ) order by r.owner_department_type, r.requirement_code
    ),
    '[]'::jsonb
  ) into v_open_ho
    from survey.class_admission_requirement r
   where r.assessment_id = v_adm.id
     and r.blocks_stage = 'interim'
     and r.mandatory is true
     and r.owner_department_type in ('ho_toca', 'plan_approval_centre')
     and r.status not in ('satisfied', 'waived');

  select count(*)::int into v_open_survey_cnt
    from survey.class_admission_requirement r
   where r.assessment_id = v_adm.id
     and r.linked_survey_line_id is not null
     and r.status in ('open', 'in_progress');

  select c.expiry_date into v_interim_expiry
    from fleet.certificate c
   where c.ship_id = v_adm.ship_id
     and c.cert_code = 'CL'
     and c.validity_type = 'I'
     and c.is_active is true
   order by c.issue_date desc
   limit 1;

  select exists (
    select 1 from fleet.ship_flag_history fh where fh.assessment_id = v_adm.id
  ) into v_flag_effected;

  return jsonb_build_object(
    'hasAdmission', true,
    'assessmentId', v_adm.id,
    'shipId', v_adm.ship_id,
    'status', v_adm.status,
    'entryRoute', v_adm.entry_route,
    'statutoryRoute', v_adm.statutory_route,
    'openHoBlockers', v_open_ho,
    'openHoCount', jsonb_array_length(v_open_ho),
    'openSurveyBlockersCount', v_open_survey_cnt,
    'interimExpiryDate', v_interim_expiry,
    'flagChangeEffected', v_flag_effected,
    'willAutoIssueInterim', (
      v_adm.status = 'scope_approved'
      and v_adm.entry_route <> 'flag_change_only'
      and jsonb_array_length(v_open_ho) = 0
    )
  );
end;
$$;
revoke all on function api.class_admission_gate_status(uuid) from public;
grant execute on function api.class_admission_gate_status(uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator,
  int_manager, int_compliance, int_sysadmin;

-- =============================================================================
-- Read Views for Flag History and Losing-Society History / Conditions
-- =============================================================================
create view api.ship_flag_history
with (security_invoker = true) as
select
  fh.id,
  fh.ship_id,
  fh.assessment_id,
  fh.previous_flag_code,
  fh.new_flag_code,
  fh.effective_date,
  fh.registry_evidence_doc_id,
  fh.effected_by,
  fh.effected_at,
  fh.remarks,
  fh.created_at
from fleet.ship_flag_history fh;

grant select on api.ship_flag_history to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

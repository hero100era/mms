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

    -- Materialize scheduled periodic obligations anchored to the certificate's canonical cycle & windows
    for v_cat in
      select id, code, name, obligation_kind, survey_audit_type_code, item_kind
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
        v_cycle_id := v_existing_sa.survey_cycle_id;
        v_sa_id := v_existing_sa.id;
      else
        v_cycle_id := private.ensure_ship_survey_cycle(
          v_ship.id,
          v_cert.id,
          v_cat.id,
          v_cert.expiry_date,
          null
        );

        v_obl_kind := coalesce(
          v_cat.obligation_kind,
          private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
        );

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obl_kind, null, null, v_cat.id) w;

        v_sched_status := case
          when v_win.window_to is not null and current_date > v_win.window_to then 'O'
          when v_win.window_from is not null and current_date >= v_win.window_from then 'D'
          else 'B'
        end;

        insert into fleet.survey_audit (
          ship_id, certificate_type_code, certificate_id, survey_cycle_id, survey_catalog_id,
          obligation_kind, description, place_held,
          due_date, window_from, window_to, schedule_status, is_active, created_by
        ) values (
          v_ship.id, v_dec.target_code, v_cert.id, v_cycle_id, v_cat.id,
          v_obl_kind, left(v_cat.name, 120), coalesce(v_ship.port_of_registry, 'TBD'),
          v_win.due_date, v_win.window_from, v_win.window_to, v_sched_status, true, private.uid()
        ) returning id into v_sa_id;
        v_created := v_created + 1;
      end if;

      update fleet.ship_applicability_decision
         set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_cycle_id),
             materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_sa_id),
             updated_by = private.uid()
       where id = v_dec.id;
    end loop;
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

create function api.class_admission_add_to_request(
  p_assessment_id uuid,
  p_request_id uuid,
  p_reason text default 'Added approved class admission scope to survey request'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_a survey.class_admission_assessment;
  v_req survey.survey_request;
  v_item record;
  v_sri_id uuid;
  v_added integer := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  if v_a.status not in ('scope_approved', 'interim_issued') then
    raise exception 'admission_scope_not_approved' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_request_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;
  if v_req.ship_id is distinct from v_a.ship_id then
    raise exception 'cross_ship_request_linkage_denied' using errcode = '42501';
  end if;
  perform private.assert_in_scope(v_req.office_unit_id);

  perform private.set_change_context(p_reason);

  for v_item in
    select *
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and survey_catalog_id is not null
       and status in ('open', 'in_progress')
     order by id
  loop
    v_sri_id := api.survey_request_item_add(
      p_request_id => p_request_id,
      p_survey_catalog_id => v_item.survey_catalog_id,
      p_notes => format('[%s %s] %s', v_item.procedure_code, v_item.clause_reference, left(v_item.description, 350))
    );

    update survey.class_admission_requirement
       set linked_request_item_id = v_sri_id,
           updated_by = private.uid()
     where id = v_item.id;

    v_added := v_added + 1;
  end loop;

  return v_added;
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
  p_decision_document_id uuid default null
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
  v_new_status text;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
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
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  -- Enforce stage gates
  if p_decision = 'issue_interim' then
    if v_a.status <> 'scope_approved' then
      raise exception 'scope_must_be_approved_before_interim' using errcode = '22023';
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
    if v_a.status <> 'interim_issued' then
      raise exception 'interim_must_be_issued_before_final_entry' using errcode = '22023';
    end if;
    if v_a.status_source = 'owner' and v_a.entry_route not in ('readmission', 'flag_change_only') then
      raise exception 'cannot_finalize_on_owner_status_only: losing society Form L records required before final entry (PR1A A.1.3 / A.1.8)'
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
    assessment_id, decision, effective_date, decision_basis,
    decision_document_id, approved_by, prior_decision_id, created_by
  ) values (
    p_assessment_id, p_decision, coalesce(p_effective_date, current_date), btrim(p_decision_basis),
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
      v_ship.id, 'V', 'RINA', 'CL', 'I',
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
      v_ship.id, 'V', 'RINA', 'CL', 'F',
      'IC', 'CL',
      left('Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      (coalesce(p_effective_date, current_date) + interval '5 years')::date,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    );

    update fleet.ship
       set classed_by = 'RINA',
           previous_society = coalesce(v_a.previous_society, previous_society),
           class_status = 'V',
           class_entry_date = coalesce(p_effective_date, current_date),
           flag_code = coalesce(v_a.proposed_flag_code, flag_code),
           updated_by = private.uid()
     where id = v_ship.id;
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
    jsonb_build_object('assessment_id', p_assessment_id, 'decision_id', v_dec_id, 'decision', p_decision, 'effective_date', coalesce(p_effective_date, current_date))
  );

  return v_dec_id;
end;
$$;

-- Grants & PUBLIC revocations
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

revoke all on function api.class_admission_add_to_request(uuid, uuid, text) from public;
grant execute on function api.class_admission_add_to_request(uuid, uuid, text) to
  int_coordinator, int_manager;

revoke all on function api.survey_request_configure_admission(uuid, jsonb, text) from public;
grant execute on function api.survey_request_configure_admission(uuid, jsonb, text) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_compliance;

revoke all on function api.class_admission_decide(uuid, text, date, text, integer, uuid) from public;
grant execute on function api.class_admission_decide(uuid, text, date, text, integer, uuid) to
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

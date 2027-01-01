-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION ship_identity_label(
    p_ship_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select
    case
      when s.imo_number is not null then 'IMO ' || s.imo_number
      when s.yard_hull_no is not null then 'Yard ' || coalesce(b.name, 'Unknown') || '/' || s.yard_hull_no
      when s.official_number is not null then 'Official ' || s.official_number
      when s.registry_number is not null then 'Reg ' || s.registry_number
      else 'Unnumbered'
    end || ' (Class #' || s.class_number::text || ')'
  from fleet.ship s
  left join party.organization b on b.id = s.builder_org_id
  where s.id = p_ship_id;
$$;

REVOKE EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION resolve_certificate_issuance_policy(
    p_ship_id uuid,
    p_cert_code text,
    p_operation_code text,
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL,
    p_context jsonb DEFAULT '{}',
    p_lock_for_share boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_eff timestamptz := coalesce(p_effective_at, now());
  v_ctx jsonb := coalesce(p_context, '{}'::jsonb);
  v_op text := private.normalize_cert_matrix_operation(coalesce(p_operation_code, 'full_term'));
  v_ship record;
  v_input_snapshot jsonb;

  v_inst core.ro_delegation_instrument;
  v_inst_count integer := 0;

  v_row core.flag_cert_matrix;
  v_auth_level text;
  v_outcome text;
  v_conv_code text;
  v_conv core.flag_convention_applicability;
  v_conv_count integer := 0;

  v_case_auth fleet.flag_case_authorization;
  v_personnel_ok boolean := null;
  v_max_validity integer := null;
begin
  select s.id, s.flag_code, s.type_iacs, s.type_mms, s.gross_tonnage, s.length, s.keel_laid_date, s.imo_number, s.name
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'ship_not_found',
      'reason_detail', format('Ship %s was not found.', p_ship_id),
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'input_snapshot_json', jsonb_build_object('ship_id', p_ship_id, 'cert_code', p_cert_code, 'operation_code', v_op, 'effective_at', v_eff)
    );
  end if;

  if nullif(upper(btrim(coalesce(v_ctx->>'flag_code', ''))), '') is not null then
    v_ship.flag_code := upper(btrim(v_ctx->>'flag_code'));
  end if;

  if v_ship.flag_code is null then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'flag_not_declared',
      'reason_detail', format('Ship %s has no declared flag.', v_ship.id),
      'ship_id', v_ship.id,
      'cert_code', p_cert_code,
      'operation_code', v_op
    );
  end if;

  v_input_snapshot := jsonb_build_object(
    'eval_scope', 'certificate',
    'ship_id', v_ship.id,
    'imo_number', v_ship.imo_number,
    'ship_name', v_ship.name,
    'flag_code', v_ship.flag_code,
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
    'gross_tonnage', v_ship.gross_tonnage,
    'length', v_ship.length,
    'keel_laid_date', v_ship.keel_laid_date,
    'cert_code', p_cert_code,
    'operation_code', v_op,
    'effective_at', v_eff,
    'personnel_user_id', p_personnel_user_id,
    'context', v_ctx
  );

  if p_lock_for_share then
    perform 1
      from core.ro_delegation_instrument i
     where i.flag_code = v_ship.flag_code
       and i.status = 'active'
       and i.effective_period @> v_eff
       for share;
  end if;

  select count(*)
    into v_inst_count
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff;

  if v_inst_count > 1 then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'UNDETERMINED',
      'reason_code', 'overlapping_delegation_instruments',
      'reason_detail', format('Multiple active RO delegation instruments overlap for flag %s at %s.', v_ship.flag_code, v_eff),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_inst_count = 0 then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'no_active_delegation_instrument',
      'reason_detail', format('No active RO delegation agreement exists for flag %s at %s.', v_ship.flag_code, v_eff),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  select i.*
    into v_inst
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff
   limit 1;

  select m.*
    into v_row
    from core.flag_cert_matrix m
   where m.instrument_id = v_inst.id
     and m.cert_code = p_cert_code;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'cert_not_in_matrix',
      'reason_detail', format('Certificate %s is not configured in the active authorization matrix for flag %s (%s).', p_cert_code, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  -- Optional vessel scope guardrails on the matrix row
  if (v_row.ship_type_iacs is not null and v_row.ship_type_iacs <> coalesce(v_ship.type_iacs, ''))
     or (v_row.min_gt is not null and (v_ship.gross_tonnage is null or v_ship.gross_tonnage < v_row.min_gt))
     or (v_row.max_gt is not null and (v_ship.gross_tonnage is null or v_ship.gross_tonnage > v_row.max_gt))
  then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'vessel_outside_matrix_scope',
      'reason_detail', format('Vessel %s (GT %s, type %s) falls outside the matrix scope for %s under flag %s.', v_ship.name, coalesce(v_ship.gross_tonnage::text, 'N/A'), coalesce(v_ship.type_iacs, 'N/A'), p_cert_code, v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'operation_code', v_op,
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  v_auth_level := case v_op
    when 'full_term' then v_row.full_term_auth
    when 'short_term' then v_row.short_term_auth
    when 'conditional' then v_row.conditional_auth
    when 'endorse' then v_row.endorse_auth
    when 'extend' then v_row.extend_auth
    when 'exemption' then v_row.exemption_auth
    else 'none'
  end;

  v_outcome := case
    when v_auth_level = 'admin_only' then 'SURVEY_RECOMMENDATION'
    when v_op = 'exemption' and v_row.document_outcome_code = 'CONVENTION_CERT' then 'EXEMPTION_CERT'
    else v_row.document_outcome_code
  end;

  v_max_validity := v_row.max_validity_months;
  select coalesce(v_row.convention_code, ct.convention_code)
    into v_conv_code
    from core.certificate_type ct
   where ct.code = p_cert_code;

  if v_auth_level = 'none' then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'auth_level', v_auth_level,
      'reason_code', 'action_not_authorized',
      'reason_detail', format('Operation %s on %s is set to None in flag %s authorization matrix (%s).', v_op, p_cert_code, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', p_cert_code,
      'convention_code', v_conv_code,
      'operation_code', v_op,
      'document_outcome_code', v_outcome,
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  -- Silent IMO convention applicability guardrail for CONVENTION_CERT
  if v_outcome = 'CONVENTION_CERT' and v_conv_code is not null then
    select count(*)
      into v_conv_count
      from core.flag_convention_applicability fca
     where fca.flag_code = v_ship.flag_code
       and fca.convention_code = v_conv_code
       and fca.status = 'active'
       and fca.effective_period @> v_eff;

    if v_conv_count > 1 then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'UNDETERMINED',
        'auth_level', v_auth_level,
        'reason_code', 'overlapping_convention_applicability',
        'reason_detail', format('Multiple active %s convention records overlap for flag %s.', v_conv_code, v_ship.flag_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;

    if v_conv_count = 0 then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_auth_level,
        'reason_code', 'convention_status_unknown',
        'reason_detail', format('No active %s ratification record exists for flag %s; cannot issue CONVENTION_CERT.', v_conv_code, v_ship.flag_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;

    select fca.*
      into v_conv
      from core.flag_convention_applicability fca
     where fca.flag_code = v_ship.flag_code
       and fca.convention_code = v_conv_code
       and fca.status = 'active'
       and fca.effective_period @> v_eff
     limit 1;

    if v_conv.party_status not in ('party', 'territorial_extension') then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_auth_level,
        'reason_code', 'flag_not_convention_party',
        'reason_detail', format('Flag %s has party_status=%s for %s; CONVENTION_CERT is blocked (use SOC in the certificate matrix instead).', v_ship.flag_code, v_conv.party_status, v_conv_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'convention_applicability_id', v_conv.id,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  -- Case-by-case authorization lookup
  if v_auth_level = 'case_by_case' then
    select a.*
      into v_case_auth
      from fleet.flag_case_authorization a
     where a.ship_id = v_ship.id
       and a.flag_code = v_ship.flag_code
       and a.auth_scope = 'certificate'
       and a.cert_code = p_cert_code
       and (a.operation_code is null or a.operation_code = v_op)
       and a.status = 'active'
       and a.effective_period @> v_eff
     order by a.approved_at desc nulls last, a.created_at desc
     limit 1;

    if not found then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'APPROVAL_REQUIRED',
        'auth_level', v_auth_level,
        'reason_code', 'case_by_case_authorization_required',
        'reason_detail', format('Flag %s requires vessel-specific Flag Administration authorization for %s (%s).', v_ship.flag_code, p_cert_code, v_op),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'convention_applicability_id', v_conv.id,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'template_code', v_row.template_code,
        'max_validity_months', v_max_validity,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;

    if v_case_auth.max_validity_months is not null then
      v_max_validity := least(coalesce(v_max_validity, v_case_auth.max_validity_months), v_case_auth.max_validity_months);
    end if;
  end if;

  -- Independent individual personnel flag authorization check (with scope enforcement)
  if p_personnel_user_id is not null then
    v_personnel_ok := private.check_personnel_flag_authorization(p_personnel_user_id, v_ship.flag_code, v_eff, p_cert_code);
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s (scope: %s).', p_personnel_user_id, v_ship.flag_code, p_cert_code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', p_cert_code,
        'convention_code', v_conv_code,
        'convention_applicability_id', v_conv.id,
        'operation_code', v_op,
        'document_outcome_code', v_outcome,
        'template_code', v_row.template_code,
        'max_validity_months', v_max_validity,
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'case_authorization_id', v_case_auth.id,
        'personnel_user_id', p_personnel_user_id,
        'personnel_authorized', false,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  return jsonb_build_object(
    'eval_scope', 'certificate',
    'decision', 'AUTHORIZED',
    'auth_level', v_auth_level,
    'reason_code', case
      when v_auth_level = 'admin_only' then 'admin_only_survey_recommendation'
      when v_auth_level = 'case_by_case' then 'authorized_by_case_authorization'
      else 'authorized_by_cert_matrix'
    end,
    'reason_detail', case
      when v_auth_level = 'admin_only' then format('Flag %s retains certificate issuance (%s); RO submits survey recommendation to Administration.', v_ship.flag_code, v_inst.reference_no)
      when v_auth_level = 'case_by_case' then format('Authorized under flag %s case authorization %s (%s).', v_ship.flag_code, v_case_auth.reference_no, v_outcome)
      else format('Authorized under flag %s agreement %s to issue %s (%s).', v_ship.flag_code, v_inst.reference_no, v_outcome, v_op)
    end,
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'cert_code', p_cert_code,
    'convention_code', v_conv_code,
    'convention_applicability_id', v_conv.id,
    'operation_code', v_op,
    'document_outcome_code', v_outcome,
    'template_code', v_row.template_code,
    'max_validity_months', v_max_validity,
    'instrument_id', v_inst.id,
    'instrument_version', v_inst.version_no,
    'case_authorization_id', v_case_auth.id,
    'personnel_user_id', p_personnel_user_id,
    'personnel_authorized', v_personnel_ok,
    'input_snapshot_json', v_input_snapshot
  );
end;
$$;

CREATE OR REPLACE FUNCTION resolve_plan_authorization(
    p_ship_id uuid,
    p_plan_type_code text,
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_eff timestamptz := coalesce(p_effective_at, now());
  v_ship record;
  v_plan core.plan_approval_type;
  v_inst core.ro_delegation_instrument;
  v_inst_count integer := 0;
  v_row core.flag_plan_matrix;
  v_case_auth fleet.flag_case_authorization;
  v_personnel_ok boolean := null;
  v_input_snapshot jsonb;
begin
  select s.id, s.flag_code, s.imo_number, s.name
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'ship_not_found',
      'reason_detail', format('Ship %s was not found.', p_ship_id),
      'ship_id', p_ship_id,
      'plan_type_code', p_plan_type_code,
      'operation_code', 'plan_approval'
    );
  end if;

  if v_ship.flag_code is null then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'flag_not_declared',
      'reason_detail', format('Ship %s has no declared flag.', v_ship.id),
      'ship_id', v_ship.id,
      'plan_type_code', p_plan_type_code,
      'operation_code', 'plan_approval'
    );
  end if;

  select * into v_plan from core.plan_approval_type where code = p_plan_type_code;
  if not found then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'plan_type_not_found',
      'reason_detail', format('Plan approval type %s was not found.', p_plan_type_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'plan_type_code', p_plan_type_code,
      'operation_code', 'plan_approval'
    );
  end if;

  v_input_snapshot := jsonb_build_object(
    'eval_scope', 'plan',
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'plan_type_code', v_plan.code,
    'cert_code', v_plan.certificate_type_code,
    'effective_at', v_eff,
    'personnel_user_id', p_personnel_user_id
  );

  select count(*)
    into v_inst_count
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff;

  if v_inst_count > 1 then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'UNDETERMINED',
      'reason_code', 'overlapping_delegation_instruments',
      'reason_detail', format('Multiple active RO delegation instruments overlap for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_plan.certificate_type_code,
      'plan_type_code', v_plan.code,
      'operation_code', 'plan_approval',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_inst_count = 0 then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'no_active_delegation_instrument',
      'reason_detail', format('No active RO delegation agreement exists for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_plan.certificate_type_code,
      'plan_type_code', v_plan.code,
      'operation_code', 'plan_approval',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  select i.* into v_inst
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff
   limit 1;

  select m.* into v_row
    from core.flag_plan_matrix m
   where m.instrument_id = v_inst.id
     and m.plan_type_code = v_plan.code;

  if not found or v_row.auth_level = 'none' then
    return jsonb_build_object(
      'eval_scope', 'plan',
      'decision', 'NOT_AUTHORIZED',
      'auth_level', coalesce(v_row.auth_level, 'none'),
      'reason_code', 'plan_not_authorized',
      'reason_detail', format('Plan approval for %s (%s) is not authorized in flag %s plan matrix (%s).', v_plan.code, v_plan.name, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_plan.certificate_type_code,
      'plan_type_code', v_plan.code,
      'operation_code', 'plan_approval',
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_row.auth_level = 'case_by_case' then
    select a.* into v_case_auth
      from fleet.flag_case_authorization a
     where a.ship_id = v_ship.id
       and a.flag_code = v_ship.flag_code
       and a.auth_scope = 'plan'
       and a.plan_type_code = v_plan.code
       and a.status = 'active'
       and a.effective_period @> v_eff
     order by a.approved_at desc nulls last, a.created_at desc
     limit 1;

    if not found then
      return jsonb_build_object(
        'eval_scope', 'plan',
        'decision', 'APPROVAL_REQUIRED',
        'auth_level', v_row.auth_level,
        'reason_code', 'case_by_case_authorization_required',
        'reason_detail', format('Flag %s requires vessel-specific authorization for %s plan approval.', v_ship.flag_code, v_plan.name),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_plan.certificate_type_code,
        'plan_type_code', v_plan.code,
        'operation_code', 'plan_approval',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  if p_personnel_user_id is not null then
    v_personnel_ok := private.check_personnel_flag_authorization(
      p_personnel_user_id,
      v_ship.flag_code,
      v_eff,
      coalesce(case when v_plan.category = 'cyber_resilience' then 'PA_CYBER' end, v_plan.certificate_type_code, v_plan.code)
    );
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'plan',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_row.auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s (scope: %s).', p_personnel_user_id, v_ship.flag_code, coalesce(case when v_plan.category = 'cyber_resilience' then 'PA_CYBER' end, v_plan.certificate_type_code, v_plan.code)),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_plan.certificate_type_code,
        'plan_type_code', v_plan.code,
        'operation_code', 'plan_approval',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'case_authorization_id', v_case_auth.id,
        'personnel_user_id', p_personnel_user_id,
        'personnel_authorized', false,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  return jsonb_build_object(
    'eval_scope', 'plan',
    'decision', 'AUTHORIZED',
    'auth_level', v_row.auth_level,
    'reason_code', case
      when v_row.auth_level = 'review_and_recommend' then 'authorized_review_and_recommend'
      when v_row.auth_level = 'case_by_case' then 'authorized_by_case_authorization'
      else 'authorized_by_plan_matrix'
    end,
    'reason_detail', case
      when v_row.auth_level = 'review_and_recommend' then format('Authorized to review %s and submit recommendation to flag %s (%s).', v_plan.name, v_ship.flag_code, v_inst.reference_no)
      else format('Authorized for full approval of %s under flag %s agreement %s.', v_plan.name, v_ship.flag_code, v_inst.reference_no)
    end,
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'cert_code', v_plan.certificate_type_code,
    'plan_type_code', v_plan.code,
    'operation_code', 'plan_approval',
    'instrument_id', v_inst.id,
    'instrument_version', v_inst.version_no,
    'case_authorization_id', v_case_auth.id,
    'personnel_user_id', p_personnel_user_id,
    'personnel_authorized', v_personnel_ok,
    'input_snapshot_json', v_input_snapshot
  );
end;
$$;

CREATE OR REPLACE FUNCTION resolve_survey_authorization(
    p_ship_id uuid,
    p_survey_catalog_id integer,
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_eff timestamptz := coalesce(p_effective_at, now());
  v_ship record;
  v_cat core.survey_audit_catalog;
  v_inst core.ro_delegation_instrument;
  v_inst_count integer := 0;
  v_row core.flag_survey_matrix;
  v_case_auth fleet.flag_case_authorization;
  v_personnel_ok boolean := null;
  v_input_snapshot jsonb;
begin
  select s.id, s.flag_code, s.imo_number, s.name
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'ship_not_found',
      'reason_detail', format('Ship %s was not found.', p_ship_id),
      'ship_id', p_ship_id,
      'survey_catalog_id', p_survey_catalog_id,
      'operation_code', 'survey'
    );
  end if;

  if v_ship.flag_code is null then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'flag_not_declared',
      'reason_detail', format('Ship %s has no declared flag.', v_ship.id),
      'ship_id', v_ship.id,
      'survey_catalog_id', p_survey_catalog_id,
      'operation_code', 'survey'
    );
  end if;

  select * into v_cat from core.survey_audit_catalog where id = p_survey_catalog_id;
  if not found then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'survey_catalog_not_found',
      'reason_detail', format('Survey catalog item %s was not found.', p_survey_catalog_id),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'survey_catalog_id', p_survey_catalog_id,
      'operation_code', 'survey'
    );
  end if;

  v_input_snapshot := jsonb_build_object(
    'eval_scope', 'survey',
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'survey_catalog_id', v_cat.id,
    'survey_catalog_code', v_cat.code,
    'cert_code', v_cat.certificate_type_code,
    'effective_at', v_eff,
    'personnel_user_id', p_personnel_user_id
  );

  select count(*)
    into v_inst_count
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff;

  if v_inst_count > 1 then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'UNDETERMINED',
      'reason_code', 'overlapping_delegation_instruments',
      'reason_detail', format('Multiple active RO delegation instruments overlap for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_cat.certificate_type_code,
      'survey_catalog_id', v_cat.id,
      'operation_code', 'survey',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_inst_count = 0 then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'no_active_delegation_instrument',
      'reason_detail', format('No active RO delegation agreement exists for flag %s.', v_ship.flag_code),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_cat.certificate_type_code,
      'survey_catalog_id', v_cat.id,
      'operation_code', 'survey',
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  select i.* into v_inst
    from core.ro_delegation_instrument i
   where i.flag_code = v_ship.flag_code
     and i.status = 'active'
     and i.effective_period @> v_eff
   limit 1;

  select m.* into v_row
    from core.flag_survey_matrix m
   where m.instrument_id = v_inst.id
     and m.survey_catalog_id = v_cat.id;

  if not found or v_row.auth_level = 'none' then
    return jsonb_build_object(
      'eval_scope', 'survey',
      'decision', 'NOT_AUTHORIZED',
      'auth_level', coalesce(v_row.auth_level, 'none'),
      'reason_code', 'survey_not_authorized',
      'reason_detail', format('Survey %s (%s) is not authorized in flag %s survey matrix (%s).', v_cat.code, v_cat.name, v_ship.flag_code, v_inst.reference_no),
      'ship_id', v_ship.id,
      'flag_code', v_ship.flag_code,
      'cert_code', v_cat.certificate_type_code,
      'survey_catalog_id', v_cat.id,
      'operation_code', 'survey',
      'instrument_id', v_inst.id,
      'instrument_version', v_inst.version_no,
      'input_snapshot_json', v_input_snapshot
    );
  end if;

  if v_row.auth_level = 'case_by_case' then
    select a.* into v_case_auth
      from fleet.flag_case_authorization a
     where a.ship_id = v_ship.id
       and a.flag_code = v_ship.flag_code
       and a.auth_scope = 'survey'
       and a.survey_catalog_id = v_cat.id
       and a.status = 'active'
       and a.effective_period @> v_eff
     order by a.approved_at desc nulls last, a.created_at desc
     limit 1;

    if not found then
      return jsonb_build_object(
        'eval_scope', 'survey',
        'decision', 'APPROVAL_REQUIRED',
        'auth_level', v_row.auth_level,
        'reason_code', 'case_by_case_authorization_required',
        'reason_detail', format('Flag %s requires vessel-specific authorization to perform survey %s.', v_ship.flag_code, v_cat.code),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_cat.certificate_type_code,
        'survey_catalog_id', v_cat.id,
        'operation_code', 'survey',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  if p_personnel_user_id is not null then
    v_personnel_ok := private.check_personnel_flag_authorization(
      p_personnel_user_id, v_ship.flag_code, v_eff, coalesce(v_cat.certificate_type_code, v_cat.code)
    );
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'survey',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_row.auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s (scope: %s).', p_personnel_user_id, v_ship.flag_code, coalesce(v_cat.certificate_type_code, v_cat.code)),
        'ship_id', v_ship.id,
        'flag_code', v_ship.flag_code,
        'cert_code', v_cat.certificate_type_code,
        'survey_catalog_id', v_cat.id,
        'operation_code', 'survey',
        'instrument_id', v_inst.id,
        'instrument_version', v_inst.version_no,
        'case_authorization_id', v_case_auth.id,
        'personnel_user_id', p_personnel_user_id,
        'personnel_authorized', false,
        'input_snapshot_json', v_input_snapshot
      );
    end if;
  end if;

  return jsonb_build_object(
    'eval_scope', 'survey',
    'decision', 'AUTHORIZED',
    'auth_level', v_row.auth_level,
    'reason_code', case when v_row.auth_level = 'case_by_case' then 'authorized_by_case_authorization' else 'authorized_by_survey_matrix' end,
    'reason_detail', format('Authorized to conduct survey %s (%s) under flag %s agreement %s.', v_cat.code, v_cat.name, v_ship.flag_code, v_inst.reference_no),
    'ship_id', v_ship.id,
    'flag_code', v_ship.flag_code,
    'cert_code', v_cat.certificate_type_code,
    'survey_catalog_id', v_cat.id,
    'operation_code', 'survey',
    'instrument_id', v_inst.id,
    'instrument_version', v_inst.version_no,
    'case_authorization_id', v_case_auth.id,
    'personnel_user_id', p_personnel_user_id,
    'personnel_authorized', v_personnel_ok,
    'input_snapshot_json', v_input_snapshot
  );
end;
$$;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_identity_label(p_ship_id uuid) TO worker;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE OR REPLACE FUNCTION ship_identity_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
begin
  if new.imo_number is distinct from old.imo_number then
    if old.imo_number is not null then
      raise exception 'imo_already_assigned' using errcode = '22023';
    end if;
    if coalesce(current_setting('mms.allow_imo_assign', true), '') <> 'on' then
      raise exception 'imo_assignment_requires_rpc' using errcode = '42501';
    end if;
    new.imo_exemption_code := null;
    new.imo_exemption_note := null;
  end if;

  if old.status <> 'under_construction'
     and (new.builder_org_id is distinct from old.builder_org_id
          or new.yard_hull_no is distinct from old.yard_hull_no) then
    raise exception 'yard_identity_immutable' using errcode = '22023';
  end if;

  return new;
end;
$$;

REVOKE EXECUTE ON FUNCTION ship_identity_guard() FROM PUBLIC;

ALTER TABLE ship
ADD COLUMN builder_org_id uuid CONSTRAINT ship_builder_org_id_fkey REFERENCES party.organization (id);

ALTER TABLE ship
ADD COLUMN yard_hull_no text CONSTRAINT ship_yard_hull_no_ck CHECK (yard_hull_no IS NULL OR length(btrim(yard_hull_no)) >= 1 AND length(btrim(yard_hull_no)) <= 30);

ALTER TABLE ship
ADD COLUMN imo_exemption_code text CONSTRAINT ship_imo_exemption_code_ck CHECK (imo_exemption_code IS NULL OR (imo_exemption_code IN ('below_scheme_tonnage'::text, 'no_mechanical_propulsion'::text, 'pleasure_yacht_not_trading'::text, 'other'::text)));

ALTER TABLE ship ADD COLUMN imo_exemption_note text;

ALTER TABLE ship ALTER COLUMN imo_number DROP NOT NULL;

ALTER TABLE ship ALTER COLUMN type_iacs DROP DEFAULT;

ALTER TABLE ship ALTER COLUMN type_mms DROP DEFAULT;

ALTER TABLE ship ALTER COLUMN flag_code DROP NOT NULL;

ALTER TABLE ship ALTER COLUMN flag_code DROP DEFAULT;

ALTER TABLE ship
ADD CONSTRAINT ship_yard_identity_uk UNIQUE (builder_org_id, yard_hull_no);

ALTER TABLE fleet.ship
ADD CONSTRAINT ship_flag_required_ck CHECK (flag_code IS NOT NULL OR status::text = 'under_construction'::text) NOT VALID;

ALTER TABLE fleet.ship VALIDATE CONSTRAINT ship_flag_required_ck;

ALTER TABLE fleet.ship
ADD CONSTRAINT ship_identity_ck CHECK (imo_number IS NOT NULL OR yard_hull_no IS NOT NULL OR official_number IS NOT NULL OR registry_number IS NOT NULL) NOT VALID;

ALTER TABLE fleet.ship VALIDATE CONSTRAINT ship_identity_ck;

ALTER TABLE fleet.ship
ADD CONSTRAINT ship_imo_exemption_excl_ck CHECK (imo_number IS NULL OR imo_exemption_code IS NULL) NOT VALID;

ALTER TABLE fleet.ship VALIDATE CONSTRAINT ship_imo_exemption_excl_ck;

ALTER TABLE fleet.ship
ADD CONSTRAINT ship_imo_exemption_note_ck CHECK (imo_exemption_code IS DISTINCT FROM 'other'::text OR length(btrim(COALESCE(imo_exemption_note, ''::text))) >= 3) NOT VALID;

ALTER TABLE fleet.ship VALIDATE CONSTRAINT ship_imo_exemption_note_ck;

ALTER TABLE fleet.ship
ADD CONSTRAINT ship_imo_or_exemption_ck CHECK (imo_number IS NOT NULL OR status::text = 'under_construction'::text OR imo_exemption_code IS NOT NULL) NOT VALID;

ALTER TABLE fleet.ship VALIDATE CONSTRAINT ship_imo_or_exemption_ck;

ALTER TABLE fleet.ship
ADD CONSTRAINT ship_yard_identity_ck CHECK ((builder_org_id IS NULL) = (yard_hull_no IS NULL)) NOT VALID;

ALTER TABLE fleet.ship VALIDATE CONSTRAINT ship_yard_identity_ck;

ALTER TABLE ship DROP CONSTRAINT ship_imo_number_ck;

ALTER TABLE fleet.ship
ADD CONSTRAINT ship_imo_number_ck CHECK (imo_number IS NULL OR private.is_valid_imo_number(imo_number)) NOT VALID;

ALTER TABLE fleet.ship VALIDATE CONSTRAINT ship_imo_number_ck;

CREATE OR REPLACE TRIGGER ship_identity_guard_tg
    BEFORE UPDATE ON ship
    FOR EACH ROW
    EXECUTE FUNCTION ship_identity_guard();

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_update_particulars(uuid, integer, text, text, date, numeric, integer, numeric, text, text, boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text, boolean);

DROP FUNCTION IF EXISTS ship_create(text, text, text, text, text, text, text, text, text, text, text, text, date, text, numeric, numeric, numeric, integer, numeric, numeric, integer, numeric, numeric, numeric, numeric, numeric, numeric, numeric, integer, date, date, date, date, text, date, text, text, text, text, text, jsonb, uuid);

CREATE OR REPLACE FUNCTION ship_assign_imo(
    p_ship_id uuid,
    p_imo_number text,
    p_expected_row_version integer,
    p_reason text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_imo text := nullif(btrim(coalesce(p_imo_number, '')), '');
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_new_version integer;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  perform private.assert_not_break_glass('fleet.ship.newbuilding.register');
  perform private.assert_authority('fleet.ship.newbuilding.register');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_imo is null or not private.is_valid_imo_number(v_imo) then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_ship.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_ship.imo_number is not null then
    raise exception 'imo_already_assigned' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;

  perform private.set_change_context(v_reason);
  perform set_config('mms.allow_imo_assign', 'on', true);

  update fleet.ship
     set imo_number = v_imo,
         imo_exemption_code = null,
         imo_exemption_note = null,
         updated_by = private.uid()
   where id = p_ship_id
   returning row_version into v_new_version;

  perform private.emit_event(
    'fleet.ship.imo_assigned',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_number', v_imo,
      'cleared_exemption_code', v_ship.imo_exemption_code
    )
  );

  return v_new_version;
end;
$$;

CREATE OR REPLACE FUNCTION ship_create(
    p_imo_number text DEFAULT NULL,
    p_name text DEFAULT NULL,
    p_flag_code text DEFAULT NULL,
    p_type_iacs text DEFAULT NULL,
    p_type_mms text DEFAULT NULL,
    p_type_other text DEFAULT NULL,
    p_status text DEFAULT 'in_service',
    p_administration_type text DEFAULT 'C',
    p_classed_by text DEFAULT NULL,
    p_previous_society text DEFAULT NULL,
    p_dual_class text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_class_entry_date date DEFAULT NULL,
    p_previous_names text DEFAULT NULL,
    p_gross_tonnage numeric DEFAULT NULL,
    p_net_tons numeric DEFAULT NULL,
    p_national_tons numeric DEFAULT NULL,
    p_deadweight integer DEFAULT NULL,
    p_light_ship numeric DEFAULT NULL,
    p_ballast_capacity numeric DEFAULT NULL,
    p_equipment_number integer DEFAULT NULL,
    p_length numeric DEFAULT NULL,
    p_length_oa numeric DEFAULT NULL,
    p_length_bp numeric DEFAULT NULL,
    p_moulded_breadth numeric DEFAULT NULL,
    p_moulded_depth numeric DEFAULT NULL,
    p_moulded_draft numeric DEFAULT NULL,
    p_design_draft numeric DEFAULT NULL,
    p_build_year integer DEFAULT NULL,
    p_build_date date DEFAULT NULL,
    p_contract_date date DEFAULT NULL,
    p_keel_laid_date date DEFAULT NULL,
    p_commissioning_date date DEFAULT NULL,
    p_port_of_registry text DEFAULT NULL,
    p_date_of_registry date DEFAULT NULL,
    p_registry_number text DEFAULT NULL,
    p_official_number text DEFAULT NULL,
    p_call_sign text DEFAULT NULL,
    p_signal_letter text DEFAULT NULL,
    p_mmsi_number text DEFAULT NULL,
    p_parties jsonb DEFAULT '[]',
    p_responsible_office_unit_id uuid DEFAULT NULL,
    p_builder_org_id uuid DEFAULT NULL,
    p_yard_hull_no text DEFAULT NULL,
    p_imo_exemption_code text DEFAULT NULL,
    p_imo_exemption_note text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_imo text := nullif(btrim(coalesce(p_imo_number, '')), '');
  v_name text := btrim(coalesce(p_name, ''));
  v_previous_names text := left(nullif(btrim(p_previous_names), ''), 500);
  v_flag text := nullif(upper(btrim(coalesce(p_flag_code, ''))), '');
  v_type_iacs text := nullif(upper(btrim(coalesce(p_type_iacs, ''))), '');
  v_type_mms text := nullif(upper(btrim(coalesce(p_type_mms, ''))), '');
  v_yard_hull_no text := nullif(btrim(coalesce(p_yard_hull_no, '')), '');
  v_imo_exemption_code text := nullif(lower(btrim(coalesce(p_imo_exemption_code, ''))), '');
  v_imo_exemption_note text := nullif(btrim(coalesce(p_imo_exemption_note, '')), '');
  v_type_other text := left(nullif(btrim(p_type_other), ''), 50);
  v_status text := coalesce(nullif(lower(btrim(p_status)), ''), 'in_service');
  v_admin_type text := coalesce(nullif(upper(btrim(p_administration_type)), ''), 'C');
  v_classed_by text := nullif(upper(btrim(p_classed_by)), '');
  v_previous_society text := nullif(upper(btrim(p_previous_society)), '');
  v_dual_class text := nullif(upper(btrim(p_dual_class)), '');
  v_class_status text := nullif(upper(btrim(p_class_status)), '');
  v_port text := left(nullif(btrim(p_port_of_registry), ''), 50);
  v_registry_number text := left(nullif(upper(btrim(p_registry_number)), ''), 20);
  v_official_number text := left(nullif(upper(btrim(p_official_number)), ''), 10);
  v_call_sign text := left(nullif(upper(btrim(p_call_sign)), ''), 10);
  v_signal_letter text := left(nullif(upper(btrim(p_signal_letter)), ''), 10);
  v_mmsi text := left(nullif(btrim(p_mmsi_number), ''), 10);
  v_parties jsonb := coalesce(p_parties, '[]'::jsonb);
  v_responsible_office_unit_id uuid := p_responsible_office_unit_id;
  v_party jsonb;
  v_party_org_text text;
  v_party_org_id uuid;
  v_party_role text;
begin
  if v_status = 'under_construction' then
    if v_role not in ('int_coordinator', 'int_manager') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    perform private.assert_not_break_glass('fleet.ship.newbuilding.register');
    perform private.assert_authority('fleet.ship.newbuilding.register');
  else
    if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    perform private.assert_not_break_glass('fleet.ship.create');
    perform private.assert_authority('fleet.ship.create');
  end if;

  if v_name = '' then
    raise exception 'ship_name_required' using errcode = '22023';
  end if;
  if v_type_iacs is null then
    raise exception 'vessel_type_iacs_required' using errcode = '22023';
  end if;
  if v_type_mms is null then
    raise exception 'vessel_type_mms_required' using errcode = '22023';
  end if;
  if v_flag is null and v_status <> 'under_construction' then
    raise exception 'flag_required_for_status' using errcode = '22023';
  end if;
  if v_imo is not null and not private.is_valid_imo_number(v_imo) then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;
  if v_imo is not null and exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;
  if v_imo is not null and v_imo_exemption_code is not null then
    raise exception 'imo_exemption_mutually_exclusive' using errcode = '22023';
  end if;
  if v_imo is null and v_status <> 'under_construction' and v_imo_exemption_code is null then
    raise exception 'imo_or_exemption_required' using errcode = '22023';
  end if;
  if v_imo_exemption_code is not null and v_imo_exemption_code not in (
    'below_scheme_tonnage', 'no_mechanical_propulsion', 'pleasure_yacht_not_trading', 'other'
  ) then
    raise exception 'invalid_imo_exemption_code' using errcode = '22023';
  end if;
  if v_imo_exemption_code = 'other' and length(coalesce(v_imo_exemption_note, '')) < 3 then
    raise exception 'imo_exemption_note_required' using errcode = '22023';
  end if;
  if (p_builder_org_id is null) <> (v_yard_hull_no is null) then
    raise exception 'yard_identity_incomplete' using errcode = '22023';
  end if;
  if p_builder_org_id is not null then
    if not exists (select 1 from party.organization where id = p_builder_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    if length(v_yard_hull_no) > 30 then
      raise exception 'invalid_yard_hull_no' using errcode = '22023';
    end if;
    if exists (select 1 from fleet.ship where builder_org_id = p_builder_org_id and yard_hull_no = v_yard_hull_no) then
      raise exception 'yard_identity_conflict' using errcode = '23505';
    end if;
  end if;
  if v_imo is null and v_yard_hull_no is null and v_official_number is null and v_registry_number is null then
    raise exception 'ship_identity_required' using errcode = '22023';
  end if;

  if v_flag is not null and not exists (select 1 from core.flag where code = v_flag and is_active is true) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.administration_type where code = v_admin_type) then
    raise exception 'administration_type_not_found' using errcode = 'P0002';
  end if;

  if v_classed_by is not null and not exists (select 1 from core.classification_society where code = v_classed_by) then
    raise exception 'classification_society_not_found' using errcode = 'P0002';
  end if;
  if v_classed_by = private.own_society_code() then
    raise exception 'rina_class_requires_admission: direct RINA class assignment requires an approved Class Admission decision'
      using errcode = '42501';
  end if;
  if v_previous_society is not null and not exists (select 1 from core.classification_society where code = v_previous_society) then
    raise exception 'previous_society_not_found' using errcode = 'P0002';
  end if;
  if v_dual_class is not null and not exists (select 1 from core.classification_society where code = v_dual_class) then
    raise exception 'dual_class_society_not_found' using errcode = 'P0002';
  end if;
  if v_class_status is not null and not exists (select 1 from core.class_status where code = v_class_status) then
    raise exception 'class_status_not_found' using errcode = 'P0002';
  end if;

  if p_gross_tonnage is not null and p_gross_tonnage <= 0 then
    raise exception 'invalid_gross_tonnage' using errcode = '22023';
  end if;
  if p_deadweight is not null and p_deadweight <= 0 then
    raise exception 'invalid_deadweight' using errcode = '22023';
  end if;
  if p_build_year is not null and (p_build_year < 1900 or p_build_year > 2100) then
    raise exception 'invalid_build_year' using errcode = '22023';
  end if;
  if (p_net_tons is not null and p_net_tons < 0)
     or (p_national_tons is not null and p_national_tons < 0)
     or (p_light_ship is not null and p_light_ship < 0)
     or (p_ballast_capacity is not null and p_ballast_capacity < 0)
     or (p_equipment_number is not null and p_equipment_number < 0)
     or (p_length is not null and p_length < 0)
     or (p_length_oa is not null and p_length_oa < 0)
     or (p_length_bp is not null and p_length_bp < 0)
     or (p_moulded_breadth is not null and p_moulded_breadth < 0)
     or (p_moulded_depth is not null and p_moulded_depth < 0)
     or (p_moulded_draft is not null and p_moulded_draft < 0)
     or (p_design_draft is not null and p_design_draft < 0) then
    raise exception 'invalid_ship_particular' using errcode = '22023';
  end if;

  if jsonb_typeof(v_parties) <> 'array' then
    raise exception 'invalid_parties_payload' using errcode = '22023';
  end if;

  if v_responsible_office_unit_id is null then
    select o.responsible_office_unit_id
      into v_responsible_office_unit_id
      from jsonb_array_elements(v_parties) with ordinality as elem(val, idx)
      join party.organization o
        on o.id::text = lower(nullif(btrim(coalesce(elem.val ->> 'org_id', '')), ''))
       and o.status = 'active'
      join core.org_unit u
        on u.id = o.responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
     where jsonb_typeof(elem.val) = 'object'
     order by case coalesce(nullif(lower(btrim(elem.val ->> 'party_role')), ''), 'registered_owner')
       when 'doc_company' then 1
       when 'ism_manager' then 2
       when 'registered_owner' then 3
       else 4
     end, elem.idx
     limit 1;
  end if;

  if v_responsible_office_unit_id is not null
     and not exists (
       select 1 from core.org_unit
        where id = v_responsible_office_unit_id
          and unit_type in ('station', 'regional_office')
          and active is true
     ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;
  if v_role <> 'int_sysadmin' then
    if v_responsible_office_unit_id is not null then
      if not exists (
        select 1
        from iam.role_assignment a
        where a.user_id = private.uid()
          and a.db_role = v_role
          and a.revoked_at is null
          and a.valid @> now()
          and (
            a.scope_type = 'global'
            or v_responsible_office_unit_id = a.scope_unit_id
            or v_responsible_office_unit_id in (
              select d.id
              from core.org_unit_descendants(array[a.scope_unit_id]) d
            )
            or exists (
              select 1
              from core.org_unit_coverage c
              where c.unit_id = a.scope_unit_id
                and c.valid @> now()
                and v_responsible_office_unit_id in (
                  select d.id
                  from core.org_unit_descendants(array[c.covered_unit_id]) d
                )
            )
          )
      ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context('Registered vessel in fleet database');

  insert into fleet.ship (
    imo_number,
    name,
    previous_names,
    flag_code,
    type_iacs,
    type_mms,
    type_other,
    status,
    administration_type,
    classed_by,
    previous_society,
    dual_class,
    class_status,
    class_entry_date,
    gross_tonnage,
    net_tons,
    national_tons,
    deadweight,
    light_ship,
    ballast_capacity,
    equipment_number,
    length,
    length_oa,
    length_bp,
    moulded_breadth,
    moulded_depth,
    moulded_draft,
    design_draft,
    build_year,
    build_date,
    contract_date,
    keel_laid_date,
    commissioning_date,
    port_of_registry,
    date_of_registry,
    registry_number,
    official_number,
    call_sign,
    signal_letter,
    mmsi_number,
    builder_org_id,
    yard_hull_no,
    imo_exemption_code,
    imo_exemption_note,
    responsible_office_unit_id,
    created_by,
    updated_by
  ) values (
    v_imo,
    v_name,
    v_previous_names,
    v_flag,
    v_type_iacs,
    v_type_mms,
    v_type_other,
    v_status,
    v_admin_type,
    v_classed_by,
    v_previous_society,
    v_dual_class,
    v_class_status,
    p_class_entry_date,
    p_gross_tonnage,
    p_net_tons,
    p_national_tons,
    p_deadweight,
    p_light_ship,
    p_ballast_capacity,
    p_equipment_number,
    p_length,
    p_length_oa,
    p_length_bp,
    p_moulded_breadth,
    p_moulded_depth,
    p_moulded_draft,
    p_design_draft,
    p_build_year,
    p_build_date,
    p_contract_date,
    p_keel_laid_date,
    p_commissioning_date,
    v_port,
    p_date_of_registry,
    v_registry_number,
    v_official_number,
    v_call_sign,
    v_signal_letter,
    v_mmsi,
    p_builder_org_id,
    v_yard_hull_no,
    v_imo_exemption_code,
    v_imo_exemption_note,
    v_responsible_office_unit_id,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  if p_builder_org_id is not null and not exists (
    select 1 from fleet.ship_party
     where ship_id = v_id and org_id = p_builder_org_id and party_role = 'builder'
  ) then
    insert into fleet.ship_party (ship_id, org_id, party_role, created_by, updated_by)
    values (v_id, p_builder_org_id, 'builder', private.uid(), private.uid());
  end if;

  for v_party in select value from jsonb_array_elements(v_parties) loop
    if jsonb_typeof(v_party) <> 'object' then
      raise exception 'invalid_parties_payload' using errcode = '22023';
    end if;

    v_party_org_text := nullif(btrim(coalesce(v_party ->> 'org_id', '')), '');
    if v_party_org_text is null
       or v_party_org_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    v_party_org_id := v_party_org_text::uuid;

    if not exists (select 1 from party.organization where id = v_party_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;

    v_party_role := coalesce(nullif(lower(btrim(v_party ->> 'party_role')), ''), 'registered_owner');
    if v_party_role not in (
      'registered_owner',
      'bareboat_charterer',
      'doc_company',
      'ism_manager',
      'isps_operator',
      'commercial_operator',
      'builder',
      'agent',
      'mlc_owner'
    ) then
      raise exception 'invalid_party_role' using errcode = '22023';
    end if;

    if exists (
      select 1 from fleet.ship_party
       where ship_id = v_id
         and org_id = v_party_org_id
         and party_role = v_party_role
    ) then
      raise exception 'duplicate_ship_party' using errcode = '23505';
    end if;

    insert into fleet.ship_party (
      ship_id,
      org_id,
      party_role,
      created_by,
      updated_by
    ) values (
      v_id,
      v_party_org_id,
      v_party_role,
      private.uid(),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    case when v_status = 'under_construction' then 'fleet.ship.newbuilding_registered' else 'fleet.ship.registered' end,
    'success',
    'ship',
    v_id,
    v_responsible_office_unit_id,
    null,
    jsonb_build_object(
      'imo_number', v_imo,
      'name', v_name,
      'flag_code', v_flag,
      'type_iacs', v_type_iacs,
      'responsible_office_unit_id', v_responsible_office_unit_id,
      'party_count', jsonb_array_length(v_parties)
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_set_imo_exemption(
    p_ship_id uuid,
    p_code text,
    p_note text,
    p_expected_row_version integer,
    p_reason text
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_code text := nullif(lower(btrim(coalesce(p_code, ''))), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_new_version integer;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  perform private.assert_not_break_glass('fleet.ship.newbuilding.register');
  perform private.assert_authority('fleet.ship.newbuilding.register');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_code is null or v_code not in (
    'below_scheme_tonnage', 'no_mechanical_propulsion', 'pleasure_yacht_not_trading', 'other'
  ) then
    raise exception 'invalid_imo_exemption_code' using errcode = '22023';
  end if;
  if v_code = 'other' and length(coalesce(v_note, '')) < 3 then
    raise exception 'imo_exemption_note_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_ship.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_ship.imo_number is not null then
    raise exception 'imo_already_assigned' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set imo_exemption_code = v_code,
         imo_exemption_note = v_note,
         updated_by = private.uid()
   where id = p_ship_id
   returning row_version into v_new_version;

  perform private.emit_event(
    'fleet.ship.imo_exemption_set',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_exemption_code', v_code,
      'imo_exemption_note', v_note
    )
  );

  return v_new_version;
end;
$$;

CREATE OR REPLACE FUNCTION ship_update_particulars(
    p_ship_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_flag_code text DEFAULT NULL,
    p_delivery_date date DEFAULT NULL,
    p_gross_tonnage numeric DEFAULT NULL,
    p_deadweight integer DEFAULT NULL,
    p_length numeric DEFAULT NULL,
    p_type_iacs text DEFAULT NULL,
    p_type_mms text DEFAULT NULL,
    p_is_international_voyage boolean DEFAULT NULL,
    p_is_commercial boolean DEFAULT NULL,
    p_is_inland_waterway boolean DEFAULT NULL,
    p_max_passengers integer DEFAULT NULL,
    p_certified_persons_count integer DEFAULT NULL,
    p_has_ballast_water_tanks boolean DEFAULT NULL,
    p_propulsion_power_kw integer DEFAULT NULL,
    p_port_of_registry text DEFAULT NULL,
    p_call_sign text DEFAULT NULL,
    p_mmsi_number text DEFAULT NULL,
    p_is_self_propelled boolean DEFAULT NULL,
    p_status text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(p_reason), '');
  v_flag text := nullif(upper(btrim(p_flag_code)), '');
  v_type_iacs text := nullif(upper(btrim(p_type_iacs)), '');
  v_type_mms text := nullif(upper(btrim(p_type_mms)), '');
  v_status text := nullif(lower(btrim(p_status)), '');
  v_eff_status text;
  v_eff_flag text;
  v_new_version integer;
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_ship.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  if v_flag is not null and not exists (select 1 from core.flag where code = v_flag) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if v_type_iacs is not null and not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if v_type_mms is not null and not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;
  if v_status is not null and not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = 'P0002';
  end if;

  v_eff_status := coalesce(v_status, v_ship.status);
  v_eff_flag := coalesce(v_flag, v_ship.flag_code);
  if v_eff_status <> 'under_construction' and v_eff_flag is null then
    raise exception 'flag_required_for_status' using errcode = '22023';
  end if;
  if v_eff_status <> 'under_construction' and v_ship.imo_number is null and v_ship.imo_exemption_code is null then
    raise exception 'imo_or_exemption_required' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set flag_code = coalesce(v_flag, flag_code),
         status = coalesce(v_status, status),
         delivery_date = coalesce(p_delivery_date, delivery_date),
         gross_tonnage = coalesce(p_gross_tonnage, gross_tonnage),
         deadweight = coalesce(p_deadweight, deadweight),
         length = coalesce(p_length, length),
         type_iacs = coalesce(v_type_iacs, type_iacs),
         type_mms = coalesce(v_type_mms, type_mms),
         is_international_voyage = coalesce(p_is_international_voyage, is_international_voyage),
         is_commercial = coalesce(p_is_commercial, is_commercial),
         is_inland_waterway = coalesce(p_is_inland_waterway, is_inland_waterway),
         max_passengers = coalesce(p_max_passengers, max_passengers),
         certified_persons_count = coalesce(p_certified_persons_count, certified_persons_count),
         has_ballast_water_tanks = coalesce(p_has_ballast_water_tanks, has_ballast_water_tanks),
         is_self_propelled = coalesce(p_is_self_propelled, is_self_propelled),
         propulsion_power_kw = coalesce(p_propulsion_power_kw, propulsion_power_kw),
         port_of_registry = coalesce(left(nullif(btrim(p_port_of_registry), ''), 50), port_of_registry),
         call_sign = coalesce(left(nullif(btrim(p_call_sign), ''), 10), call_sign),
         mmsi_number = coalesce(left(nullif(btrim(p_mmsi_number), ''), 10), mmsi_number),
         updated_by = private.uid()
   where id = p_ship_id
   returning row_version into v_new_version;

  perform private.emit_event(
    'fleet.ship.particulars_updated',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'previous_flag_code', v_ship.flag_code,
      'new_flag_code', coalesce(v_flag, v_ship.flag_code),
      'delivery_date', coalesce(p_delivery_date, v_ship.delivery_date)
    )
  );

  return v_new_version;
end;
$$;

REVOKE EXECUTE ON FUNCTION ship_assign_imo(p_ship_id uuid, p_imo_number text, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid, p_builder_org_id uuid, p_yard_hull_no text, p_imo_exemption_code text, p_imo_exemption_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_set_imo_exemption(p_ship_id uuid, p_code text, p_note text, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean, p_status text) FROM PUBLIC;

CREATE OR REPLACE VIEW ships WITH (security_invoker=true) AS
 SELECT s.id,
    s.imo_number,
    s.name,
    s.type_iacs,
    s.type_mms,
    s.type_other,
    s.flag_code,
    s.gross_tonnage,
    s.build_year,
    s.status,
    private.mts_unit_for_office(s.responsible_office_unit_id) AS responsible_mts_unit_id,
    s.responsible_office_unit_id,
    s.created_at,
    s.updated_at,
    s.class_number,
    s.previous_names,
    s.build_date,
    s.commissioning_date,
    s.keel_laid_date,
    s.contract_date,
    s.class_entry_date,
    s.administration_type,
    s.classed_by,
    s.previous_society,
    s.port_of_registry,
    s.date_of_registry,
    s.registry_number,
    s.call_sign,
    s.official_number,
    s.signal_letter,
    s.mmsi_number,
    s.class_status,
    s.dual_class,
    s.net_tons,
    s.national_tons,
    s.deadweight,
    s.light_ship,
    s.ballast_capacity,
    s.equipment_number,
    s.length,
    s.length_oa,
    s.length_bp,
    s.moulded_depth,
    s.moulded_breadth,
    s.moulded_draft,
    s.design_draft,
    sb.template_id AS breakdown_template_id,
    s.is_active,
    private.org_unit_name(private.mts_unit_for_office(s.responsible_office_unit_id)) AS responsible_mts_unit_name,
    private.org_unit_name(s.responsible_office_unit_id) AS responsible_office_unit_name,
    f.fullname AS flag_name,
    vt.name AS type_iacs_name,
    vtm.name AS type_mms_name,
    admin_type.name AS administration_type_name,
    cb.name AS classed_by_name,
    ps.name AS previous_society_name,
    dc.name AS dual_class_name,
    cs.name AS class_status_name,
    ss.name AS ship_status_name,
    bt.name AS breakdown_template_name,
    private.compose_ship_class_string(s.id) AS composed_class_string,
    s.delivery_date,
    s.is_international_voyage,
    s.is_commercial,
    s.is_inland_waterway,
    s.max_passengers,
    s.certified_persons_count,
    s.has_ballast_water_tanks,
    s.propulsion_power_kw,
    s.row_version,
    s.is_self_propelled,
    s.builder_org_id,
    b.name AS builder_name,
    s.yard_hull_no,
    s.imo_exemption_code,
    s.imo_exemption_note,
    private.ship_identity_label(s.id) AS identity_label
   FROM fleet.ship s
     LEFT JOIN party.organization b ON b.id = s.builder_org_id
     LEFT JOIN core.flag f ON f.code::text = s.flag_code::text
     LEFT JOIN core.vessel_type_iacs vt ON vt.code::text = s.type_iacs::text
     LEFT JOIN core.vessel_type_mms vtm ON vtm.code::text = s.type_mms::text
     LEFT JOIN core.administration_type admin_type ON admin_type.code::text = s.administration_type::text
     LEFT JOIN core.classification_society cb ON cb.code::text = s.classed_by::text
     LEFT JOIN core.classification_society ps ON ps.code::text = s.previous_society::text
     LEFT JOIN core.classification_society dc ON dc.code::text = s.dual_class::text
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text
     LEFT JOIN core.ship_status ss ON ss.code::text = s.status::text
     LEFT JOIN fleet.ship_breakdown sb ON sb.ship_id = s.id
     LEFT JOIN core.breakdown_template bt ON bt.id = sb.template_id;

GRANT EXECUTE ON FUNCTION ship_assign_imo(p_ship_id uuid, p_imo_number text, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_assign_imo(p_ship_id uuid, p_imo_number text, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid, p_builder_org_id uuid, p_yard_hull_no text, p_imo_exemption_code text, p_imo_exemption_note text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid, p_builder_org_id uuid, p_yard_hull_no text, p_imo_exemption_code text, p_imo_exemption_note text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid, p_builder_org_id uuid, p_yard_hull_no text, p_imo_exemption_code text, p_imo_exemption_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_create(p_imo_number text, p_name text, p_flag_code text, p_type_iacs text, p_type_mms text, p_type_other text, p_status text, p_administration_type text, p_classed_by text, p_previous_society text, p_dual_class text, p_class_status text, p_class_entry_date date, p_previous_names text, p_gross_tonnage numeric, p_net_tons numeric, p_national_tons numeric, p_deadweight integer, p_light_ship numeric, p_ballast_capacity numeric, p_equipment_number integer, p_length numeric, p_length_oa numeric, p_length_bp numeric, p_moulded_breadth numeric, p_moulded_depth numeric, p_moulded_draft numeric, p_design_draft numeric, p_build_year integer, p_build_date date, p_contract_date date, p_keel_laid_date date, p_commissioning_date date, p_port_of_registry text, p_date_of_registry date, p_registry_number text, p_official_number text, p_call_sign text, p_signal_letter text, p_mmsi_number text, p_parties jsonb, p_responsible_office_unit_id uuid, p_builder_org_id uuid, p_yard_hull_no text, p_imo_exemption_code text, p_imo_exemption_note text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_set_imo_exemption(p_ship_id uuid, p_code text, p_note text, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_set_imo_exemption(p_ship_id uuid, p_code text, p_note text, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean, p_status text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean, p_status text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text, p_is_self_propelled boolean, p_status text) TO int_surveyor;

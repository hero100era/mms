-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION ship_primary_type_iacs(
    p_ship_id uuid
)
RETURNS varchar
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code varchar(2);
begin
  if p_ship_id is null then
    return null;
  end if;
  select st.type_iacs
    into v_code
    from fleet.ship_type st
   where st.ship_id = p_ship_id
   order by st.is_primary desc, st.created_at asc, st.id asc
   limit 1;
  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION ship_primary_type_mms(
    p_ship_id uuid
)
RETURNS varchar
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code varchar(2);
begin
  if p_ship_id is null then
    return null;
  end if;
  select st.type_mms
    into v_code
    from fleet.ship_type st
   where st.ship_id = p_ship_id
   order by st.is_primary desc, st.created_at asc, st.id asc
   limit 1;
  return v_code;
end;
$$;

REVOKE EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION eval_retroactive_requirement_for_ship(
    p_ship_id uuid,
    p_req_id uuid
)
RETURNS TABLE(is_applicable boolean, matched_group integer, reason text, snapshot jsonb)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_req core.retroactive_requirement;
  v_notations text[];
  v_certs text[];
  v_spaces text[];
  v_equips text[];
  v_eff_build_date date;
  v_ship_age numeric;
  v_snapshot jsonb;
  v_has_conds boolean;
  v_grp integer;
  v_grp_ok boolean;
  v_cond record;
  v_eval record;
  v_cond_ok boolean;
  v_reason text;
begin
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select false, null::integer, 'Ship not found'::text, '{}'::jsonb;
    return;
  end if;

  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    return query select false, null::integer, 'Retroactive requirement not found'::text, '{}'::jsonb;
    return;
  end if;

  select coalesce(array_agg(distinct cn.notation_code), array[]::text[])
    into v_notations
    from fleet.ship_class_notation scn
    join core.class_notation cn on cn.id = scn.notation_id
   where scn.ship_id = p_ship_id
     and scn.status = 'active';

  select coalesce(array_agg(distinct sbn.space_type), array[]::text[])
    into v_spaces
    from fleet.ship_breakdown_node sbn
   where sbn.ship_id = p_ship_id
     and sbn.status = 'active'
     and sbn.space_type is not null;

  select coalesce(array_agg(distinct sbn.equipment_type), array[]::text[])
    into v_equips
    from fleet.ship_breakdown_node sbn
   where sbn.ship_id = p_ship_id
     and sbn.status = 'active'
     and sbn.equipment_type is not null;

  select coalesce(array_agg(distinct upper(fc.cert_code)), array[]::text[])
    into v_certs
    from fleet.certificate fc
   where fc.ship_id = p_ship_id
     and fc.is_active = true
     and fc.superseded_by_id is null
     and fc.status = 'V';

  v_eff_build_date := coalesce(v_ship.build_date, case when v_ship.build_year is not null then make_date(v_ship.build_year, 1, 1) end);
  v_ship_age := case when v_eff_build_date is not null then greatest(0, extract(year from age(current_date, v_eff_build_date))::numeric) end;

  v_snapshot := jsonb_build_object(
    'imo_number', v_ship.imo_number,
    'flag_code', v_ship.flag_code,
    'type_iacs', private.ship_primary_type_iacs(p_ship_id),
    'type_mms', private.ship_primary_type_mms(p_ship_id),
    'types_iacs', to_jsonb(private.ship_all_types_iacs(p_ship_id)),
    'types_mms', to_jsonb(private.ship_all_types_mms(p_ship_id)),
    'gross_tonnage', v_ship.gross_tonnage,
    'deadweight', v_ship.deadweight,
    'length', v_ship.length,
    'length_oa', v_ship.length_oa,
    'keel_laid_date', v_ship.keel_laid_date,
    'contract_date', v_ship.contract_date,
    'build_date', v_ship.build_date,
    'ship_age_years', v_ship_age,
    'is_international_voyage', v_ship.is_international_voyage,
    'is_commercial', v_ship.is_commercial,
    'is_inland_waterway', v_ship.is_inland_waterway,
    'max_passengers', v_ship.max_passengers,
    'certified_persons_count', v_ship.certified_persons_count,
    'has_ballast_water_tanks', v_ship.has_ballast_water_tanks,
    'is_self_propelled', v_ship.is_self_propelled,
    'propulsion_power_kw', v_ship.propulsion_power_kw,
    'notations', to_jsonb(v_notations),
    'active_certificate_codes', to_jsonb(v_certs),
    'space_types', to_jsonb(v_spaces),
    'equipment_types', to_jsonb(v_equips)
  );

  -- Flag-specific requirement gate
  if v_req.flag_code is not null and v_ship.flag_code is distinct from v_req.flag_code then
    return query select false, null::integer,
      format('Ship flag %s does not match requirement flag %s', coalesce(v_ship.flag_code, 'NONE'), v_req.flag_code),
      v_snapshot;
    return;
  end if;

  select exists (
    select 1 from core.retroactive_requirement_condition c
     where c.retroactive_requirement_id = p_req_id
  ) into v_has_conds;

  if not v_has_conds then
    return query select true, 0,
      case when v_req.flag_code is not null
           then format('Applies to all vessels under flag %s', v_req.flag_code)
           else 'Applies to all active vessels (no restrictive conditions)'
      end,
      v_snapshot;
    return;
  end if;

  -- DNF evaluation: OR across distinct condition_group, AND within each group
  -- Delegates to unified private.evaluate_ship_condition (fail-closed on UNKNOWN).
  for v_grp in
    select distinct c.condition_group
      from core.retroactive_requirement_condition c
     where c.retroactive_requirement_id = p_req_id
     order by c.condition_group
  loop
    v_grp_ok := true;
    for v_cond in
      select *
        from core.retroactive_requirement_condition c
       where c.retroactive_requirement_id = p_req_id
         and c.condition_group = v_grp
       order by c.id
    loop
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          current_date, null
        );
      if v_eval.state = 'TRUE' then
        v_cond_ok := true;
      elsif v_eval.state = 'UNKNOWN'
        and v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code')
        and v_cond.condition_operator in ('neq', 'not_in') then
        v_cond_ok := true;
      else
        v_cond_ok := false;
      end if;

      if not v_cond_ok then
        v_grp_ok := false;
        exit;
      end if;
    end loop;

    if v_grp_ok then
      v_reason := format('Matched applicability condition group %s', v_grp);
      return query select true, v_grp, v_reason, v_snapshot;
      return;
    end if;
  end loop;

  return query select false, null::integer, 'Did not match any applicability condition group'::text, v_snapshot;
end;
$$;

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
  select s.id, s.flag_code, s.gross_tonnage, s.length, s.keel_laid_date, s.imo_number, s.name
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
    'type_iacs', private.ship_primary_type_iacs(v_ship.id),
    'type_mms', private.ship_primary_type_mms(v_ship.id),
    'types_iacs', to_jsonb(private.ship_all_types_iacs(v_ship.id)),
    'types_mms', to_jsonb(private.ship_all_types_mms(v_ship.id)),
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

  -- Optional vessel scope guardrails on the matrix row (multi-type aware)
  if (v_row.ship_type_iacs is not null and not (upper(btrim(v_row.ship_type_iacs)) = any (private.ship_all_types_iacs(v_ship.id))))
     or (v_row.min_gt is not null and (v_ship.gross_tonnage is null or v_ship.gross_tonnage < v_row.min_gt))
     or (v_row.max_gt is not null and (v_ship.gross_tonnage is null or v_ship.gross_tonnage > v_row.max_gt))
  then
    return jsonb_build_object(
      'eval_scope', 'certificate',
      'decision', 'NOT_AUTHORIZED',
      'reason_code', 'vessel_outside_matrix_scope',
      'reason_detail', format('Vessel %s (GT %s, types %s) falls outside the matrix scope for %s under flag %s.', v_ship.name, coalesce(v_ship.gross_tonnage::text, 'N/A'), coalesce(array_to_string(private.ship_all_types_iacs(v_ship.id), '/'), 'N/A'), p_cert_code, v_ship.flag_code),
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

CREATE OR REPLACE FUNCTION ship_all_types_iacs(
    p_ship_id uuid
)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_codes text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct upper(btrim(st.type_iacs::text)) order by upper(btrim(st.type_iacs::text))), '{}'::text[])
    into v_codes
    from fleet.ship_type st
   where st.ship_id = p_ship_id
     and st.type_iacs is not null;
  return v_codes;
end;
$$;

CREATE OR REPLACE FUNCTION ship_all_types_mms(
    p_ship_id uuid
)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_codes text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct upper(btrim(st.type_mms::text)) order by upper(btrim(st.type_mms::text))), '{}'::text[])
    into v_codes
    from fleet.ship_type st
   where st.ship_id = p_ship_id
     and st.type_mms is not null;
  return v_codes;
end;
$$;

CREATE OR REPLACE FUNCTION validate_ship_notation_addition(
    p_ship_id uuid,
    p_notation_id integer,
    p_exclude_ship_notation_id uuid DEFAULT NULL,
    p_check_requires boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship record;
  v_not record;
  v_grp record;
  v_current_count integer;
  v_conflict_code text;
  v_missing_req text;
begin
  select s.id, s.classed_by, s.dual_class
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  select cn.id, cn.group_id, cn.notation_code, cn.is_active, cn.superseded_by
    into v_not
    from core.class_notation cn
   where cn.id = p_notation_id;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if not v_not.is_active then
    raise exception 'notation_inactive' using errcode = '22023';
  end if;

  if v_not.superseded_by is not null then
    raise exception 'notation_superseded' using errcode = '22023';
  end if;

  -- Ship type applicability: if rows exist in core.class_notation_ship_type,
  -- at least one of the ship's MMS types (primary or additional) must be in that set.
  if exists (
    select 1 from core.class_notation_ship_type st where st.notation_id = p_notation_id
  ) then
    if not exists (
      select 1
        from core.class_notation_ship_type st
       where st.notation_id = p_notation_id
         and st.vessel_type_code = any (private.ship_all_types_mms(p_ship_id))
    ) then
      raise exception 'notation_ship_type_not_applicable' using errcode = '22023';
    end if;
  end if;

  -- Group max_notations cardinality check
  select ng.id, ng.group_code, ng.max_notations
    into v_grp
    from core.notation_group ng
   where ng.id = v_not.group_id;

  if v_grp.max_notations is not null then
    select count(*)
      into v_current_count
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = p_ship_id
       and scn.is_current is true
       and cn.group_id = v_not.group_id
       and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id);

    if v_current_count >= v_grp.max_notations then
      raise exception 'notation_group_max_exceeded:%', v_grp.group_code using errcode = '22023';
    end if;
  end if;

  -- Incompatibility check (symmetric: either direction in core.notation_compatibility)
  select cn_other.notation_code
    into v_conflict_code
    from fleet.ship_class_notation scn
    join core.class_notation cn_other on cn_other.id = scn.notation_id
    join core.notation_compatibility nc
      on nc.is_active is true
     and nc.compatibility_type = 'incompatible'
     and (
       (nc.notation_id = p_notation_id and nc.related_notation_id = scn.notation_id)
       or (nc.related_notation_id = p_notation_id and nc.notation_id = scn.notation_id)
     )
   where scn.ship_id = p_ship_id
     and scn.is_current is true
     and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id)
   limit 1;

  if v_conflict_code is not null then
    raise exception 'notation_incompatible_with:%', v_conflict_code using errcode = '22023';
  end if;

  -- Prerequisite ('requires') check on activation
  if p_check_requires then
    select cn_req.notation_code
      into v_missing_req
      from core.notation_compatibility nc
      join core.class_notation cn_req on cn_req.id = nc.related_notation_id
     where nc.notation_id = p_notation_id
       and nc.compatibility_type = 'requires'
       and nc.is_active is true
       and not exists (
         select 1
           from fleet.ship_class_notation scn
          where scn.ship_id = p_ship_id
            and scn.notation_id = nc.related_notation_id
            and scn.status = 'active'
       )
     limit 1;

    if v_missing_req is not null then
      raise exception 'notation_missing_prerequisite:%', v_missing_req using errcode = '22023';
    end if;
  end if;
end;
$$;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_primary_type_iacs(p_ship_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_primary_type_mms(p_ship_id uuid) TO worker;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS ship_type (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    type_iacs varchar(2) NOT NULL,
    type_mms varchar(2) NOT NULL,
    is_primary boolean DEFAULT false NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_type_pk PRIMARY KEY (id),
    CONSTRAINT ship_type_uk UNIQUE (ship_id, type_iacs, type_mms),
    CONSTRAINT ship_type_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS ship_type_one_primary_ux ON ship_type (ship_id) WHERE (is_primary IS TRUE);

CREATE INDEX IF NOT EXISTS ship_type_ship_ix ON ship_type (ship_id);

ALTER TABLE ship_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_type_ext_read ON ship_type FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_type_staff_read ON ship_type FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_type
ADD CONSTRAINT ship_type_type_iacs_fkey FOREIGN KEY (type_iacs) REFERENCES core.vessel_type_iacs (code);

ALTER TABLE ship_type
ADD CONSTRAINT ship_type_type_mms_fkey FOREIGN KEY (type_mms) REFERENCES core.vessel_type_mms (code);

-- Lossless backfill: migrate primary vessel types from fleet.ship and additional types from fleet.ship_additional_type
INSERT INTO ship_type (ship_id, type_iacs, type_mms, is_primary, created_at, created_by, updated_at, updated_by)
SELECT s.id, s.type_iacs, s.type_mms, true, s.created_at, s.created_by, s.updated_at, s.updated_by
FROM ship s
WHERE s.type_iacs IS NOT NULL AND s.type_mms IS NOT NULL
ON CONFLICT (ship_id, type_iacs, type_mms) DO NOTHING;

INSERT INTO ship_type (id, ship_id, type_iacs, type_mms, is_primary, created_at, created_by, updated_at, updated_by)
SELECT a.id, a.ship_id, a.type_iacs, a.type_mms, false, a.created_at, a.created_by, a.updated_at, a.updated_by
FROM ship_additional_type a
ON CONFLICT (ship_id, type_iacs, type_mms) DO NOTHING;

CREATE OR REPLACE TRIGGER ship_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_type_stamp
    BEFORE INSERT OR UPDATE ON ship_type
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

-- Drop views that depend on fleet.ship.type_iacs/type_mms or fleet.ship_additional_type before dropping columns/table
DROP VIEW IF EXISTS api.ship_additional_types;
DROP VIEW IF EXISTS api.pa_project_vessels;
DROP VIEW IF EXISTS api.ships;

REVOKE SELECT ON TABLE ship_additional_type FROM ext_user;

REVOKE SELECT ON TABLE ship_additional_type FROM int_auditor;

REVOKE SELECT ON TABLE ship_additional_type FROM int_compliance;

REVOKE SELECT ON TABLE ship_additional_type FROM int_coordinator;

REVOKE SELECT ON TABLE ship_additional_type FROM int_finance;

REVOKE SELECT ON TABLE ship_additional_type FROM int_hr;

REVOKE SELECT ON TABLE ship_additional_type FROM int_manager;

REVOKE SELECT ON TABLE ship_additional_type FROM int_surveyor;

REVOKE SELECT ON TABLE ship_additional_type FROM int_sysadmin;

REVOKE SELECT ON TABLE ship_additional_type FROM int_training;

REVOKE SELECT ON TABLE ship_additional_type FROM int_viewer;

DROP TRIGGER IF EXISTS ship_additional_type_audit_capture ON ship_additional_type;

DROP TRIGGER IF EXISTS ship_additional_type_stamp ON ship_additional_type;

DROP TABLE IF EXISTS ship_additional_type CASCADE;

ALTER TABLE ship DROP COLUMN type_iacs;

ALTER TABLE ship DROP COLUMN type_mms;

GRANT SELECT ON TABLE ship_type TO ext_user;

GRANT SELECT ON TABLE ship_type TO int_auditor;

GRANT SELECT ON TABLE ship_type TO int_compliance;

GRANT SELECT ON TABLE ship_type TO int_coordinator;

GRANT SELECT ON TABLE ship_type TO int_finance;

GRANT SELECT ON TABLE ship_type TO int_hr;

GRANT SELECT ON TABLE ship_type TO int_manager;

GRANT SELECT ON TABLE ship_type TO int_surveyor;

GRANT SELECT ON TABLE ship_type TO int_sysadmin;

GRANT SELECT ON TABLE ship_type TO int_training;

GRANT SELECT ON TABLE ship_type TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) FROM int_surveyor;

DROP FUNCTION IF EXISTS ship_additional_type_remove(uuid, text);

DROP FUNCTION IF EXISTS ship_additional_type_add(uuid, text, text, text);

DROP VIEW IF EXISTS ship_additional_types CASCADE;

CREATE OR REPLACE FUNCTION ship_type_add(
    p_ship_id uuid,
    p_type_iacs text,
    p_type_mms text,
    p_is_primary boolean DEFAULT false,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text;
  v_ship fleet.ship;
  v_type_iacs text := nullif(upper(btrim(p_type_iacs)), '');
  v_type_mms text := nullif(upper(btrim(p_type_mms)), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Added vessel type');
  v_make_primary boolean := coalesce(p_is_primary, false);
  v_id uuid;
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_type_iacs is null or not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if v_type_mms is null or not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if exists (
    select 1
      from fleet.ship_type
     where ship_id = p_ship_id
       and type_iacs = v_type_iacs
       and type_mms = v_type_mms
  ) then
    raise exception 'ship_type_already_exists' using errcode = '23505';
  end if;

  if not exists (select 1 from fleet.ship_type where ship_id = p_ship_id) then
    v_make_primary := true;
  end if;

  perform private.set_change_context(v_reason);

  if v_make_primary then
    update fleet.ship_type
       set is_primary = false,
           updated_by = private.uid()
     where ship_id = p_ship_id
       and is_primary is true;
  end if;

  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary, created_by, updated_by)
  values (p_ship_id, v_type_iacs, v_type_mms, v_make_primary, private.uid(), private.uid())
  returning id into v_id;

  perform private.emit_event(
    'fleet.ship.type_updated',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'add',
      'ship_type_id', v_id,
      'type_iacs', v_type_iacs,
      'type_mms', v_type_mms,
      'is_primary', v_make_primary
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_type_remove(
    p_ship_type_id uuid,
    p_reason text
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text;
  v_row fleet.ship_type;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(p_reason), '');
  v_remaining integer;
  v_next_id uuid;
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from fleet.ship_type where id = p_ship_type_id for update;
  if not found then
    raise exception 'ship_type_not_found' using errcode = 'P0002';
  end if;

  select * into v_ship from fleet.ship where id = v_row.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select count(*) into v_remaining
    from fleet.ship_type
   where ship_id = v_row.ship_id
     and id <> p_ship_type_id;

  if v_remaining = 0 then
    raise exception 'cannot_remove_last_ship_type' using errcode = '22023';
  end if;

  perform private.set_change_context(v_reason);

  delete from fleet.ship_type where id = p_ship_type_id;

  if v_row.is_primary then
    select id into v_next_id
      from fleet.ship_type
     where ship_id = v_row.ship_id
     order by created_at asc, id asc
     limit 1;
    if v_next_id is not null then
      update fleet.ship_type
         set is_primary = true,
             updated_by = private.uid()
       where id = v_next_id;
    end if;
  end if;

  perform private.emit_event(
    'fleet.ship.type_updated',
    'success',
    'ship',
    v_row.ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'remove',
      'ship_type_id', p_ship_type_id,
      'type_iacs', v_row.type_iacs,
      'type_mms', v_row.type_mms
    )
  );

  return true;
end;
$$;

CREATE OR REPLACE VIEW ship_types WITH (security_invoker=true) AS
 SELECT st.id,
    st.ship_id,
    st.type_iacs,
    vt.name AS type_iacs_name,
    st.type_mms,
    vtm.name AS type_mms_name,
    st.is_primary,
    st.created_at,
    st.created_by,
    st.updated_at
   FROM fleet.ship_type st
     JOIN core.vessel_type_iacs vt ON vt.code::text = st.type_iacs::text
     JOIN core.vessel_type_mms vtm ON vtm.code::text = st.type_mms::text;

REVOKE EXECUTE ON FUNCTION ship_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_is_primary boolean, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_type_remove(p_ship_type_id uuid, p_reason text) FROM PUBLIC;

DROP VIEW IF EXISTS pa_project_vessels RESTRICT;

CREATE OR REPLACE VIEW pa_project_vessels WITH (security_invoker=true) AS
 SELECT pv.id,
    pv.project_id,
    pv.ship_id,
    s.name AS ship_name,
    private.ship_identity_label(s.id) AS identity_label,
    s.imo_number,
    s.yard_hull_no,
    s.builder_org_id,
    bo.name AS builder_name,
    s.flag_code,
    private.ship_primary_type_iacs(s.id) AS type_iacs,
    private.ship_primary_type_mms(s.id) AS type_mms,
    private.ship_all_types_iacs(s.id) AS all_types_iacs,
    private.ship_all_types_mms(s.id) AS all_types_mms,
    private.pa_ship_scope_cols(s.id) AS scope_col_codes,
    s.status AS ship_status,
    s.contract_date,
    s.keel_laid_date,
    s.delivery_date,
    pv.contract_id,
    cc.contract_ref,
    cc.contract_kind,
    cc.signed_date AS contract_signed_date,
    cc.class_rules_edition AS contract_rules_edition,
    pv.contract_basis,
    pv.option_exercised_date,
    pv.rules_edition,
    pv.basis_note,
    pv.is_active,
        CASE
            WHEN pv.contract_id IS NOT NULL THEN ( SELECT count(*)::integer AS count
               FROM pa.project_vessel pv2
              WHERE pv2.contract_id = pv.contract_id AND pv2.is_active IS TRUE)
            ELSE 1
        END AS series_size,
    pv.created_at,
    pv.created_by,
    pv.updated_at,
    pv.updated_by,
    pv.row_version
   FROM pa.project_vessel pv
     JOIN fleet.ship s ON s.id = pv.ship_id
     LEFT JOIN party.organization bo ON bo.id = s.builder_org_id
     LEFT JOIN pa.construction_contract cc ON cc.id = pv.contract_id;

DROP VIEW IF EXISTS ships RESTRICT;

CREATE OR REPLACE VIEW ships WITH (security_invoker=true) AS
 SELECT s.id,
    s.imo_number,
    s.name,
    private.ship_primary_type_iacs(s.id) AS type_iacs,
    private.ship_primary_type_mms(s.id) AS type_mms,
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
    private.ship_identity_label(s.id) AS identity_label,
    private.ship_all_types_iacs(s.id) AS all_types_iacs,
    private.ship_all_types_mms(s.id) AS all_types_mms
   FROM fleet.ship s
     LEFT JOIN party.organization b ON b.id = s.builder_org_id
     LEFT JOIN core.flag f ON f.code::text = s.flag_code::text
     LEFT JOIN core.vessel_type_iacs vt ON vt.code::text = private.ship_primary_type_iacs(s.id)::text
     LEFT JOIN core.vessel_type_mms vtm ON vtm.code::text = private.ship_primary_type_mms(s.id)::text
     LEFT JOIN core.administration_type admin_type ON admin_type.code::text = s.administration_type::text
     LEFT JOIN core.classification_society cb ON cb.code::text = s.classed_by::text
     LEFT JOIN core.classification_society ps ON ps.code::text = s.previous_society::text
     LEFT JOIN core.classification_society dc ON dc.code::text = s.dual_class::text
     LEFT JOIN core.class_status cs ON cs.code::text = s.class_status::text
     LEFT JOIN core.ship_status ss ON ss.code::text = s.status::text
     LEFT JOIN fleet.ship_breakdown sb ON sb.ship_id = s.id
     LEFT JOIN core.breakdown_template bt ON bt.id = sb.template_id;

CREATE OR REPLACE FUNCTION certificate_render_context(
    p_certificate_id uuid DEFAULT NULL,
    p_certificate_line_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cert fleet.certificate;
  v_line survey.certificate_line;
  v_job survey.job;
  v_ship fleet.ship;
  v_flag core.flag;
  v_cert_type core.certificate_type;
  v_validity core.certificate_validity_type;
  v_tpl core.certificate_template;
  v_ship_id uuid;
  v_cert_code text;
  v_flag_code text;
  v_validity_type text;
  v_outcome_code text;
  v_template_code text;
  v_owner jsonb;
  v_ism jsonb;
  v_notations text;
  v_endorsements jsonb := '[]'::jsonb;
  v_profile_data jsonb := '{}'::jsonb;
  v_merged_form_data jsonb := '{}'::jsonb;
  v_mode text;
begin
  if p_certificate_id is null and p_certificate_line_id is null then
    raise exception 'certificate_target_required' using errcode = '22023';
  end if;

  if p_certificate_id is not null then
    v_mode := 'certificate';
    select * into v_cert from fleet.certificate where id = p_certificate_id;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    if private.active_role() = 'ext_user' and v_cert.ship_id is not null and not private.ext_can_read_ship(v_cert.ship_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    v_ship_id := v_cert.ship_id;
    v_cert_code := v_cert.cert_code;
    v_validity_type := v_cert.validity_type;
    v_outcome_code := v_cert.document_outcome_code;
    v_template_code := v_cert.certificate_template_code;
    v_flag_code := v_cert.flag_code_at_issuance;

    select coalesce(jsonb_agg(jsonb_build_object(
      'kind', ce.endorsement_kind,
      'anniversaryIndex', ce.anniversary_index,
      'endorsedDate', ce.endorsed_date,
      'placeEndorsed', ce.place_endorsed,
      'remarks', ce.remarks
    ) order by ce.anniversary_index nulls last, ce.endorsed_date, ce.id), '[]'::jsonb)
      into v_endorsements
      from fleet.certificate_endorsement ce
     where ce.certificate_id = v_cert.id;
  else
    v_mode := 'certificate_line';
    select * into v_line from survey.certificate_line where id = p_certificate_line_id;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    if private.active_role() = 'ext_user' then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if not private.can_read_job(v_line.job_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    select * into v_job from survey.job where id = v_line.job_id;
    v_ship_id := v_job.ship_id;
    v_cert_code := v_line.cert_code;
    v_validity_type := v_line.validity_type;
    v_outcome_code := v_line.document_outcome_code;
    v_template_code := v_line.certificate_template_code;
    v_flag_code := v_line.flag_code_at_issuance;

    if v_line.ref_certificate_id is not null then
      select coalesce(jsonb_agg(jsonb_build_object(
        'kind', ce.endorsement_kind,
        'anniversaryIndex', ce.anniversary_index,
        'endorsedDate', ce.endorsed_date,
        'placeEndorsed', ce.place_endorsed,
        'remarks', ce.remarks
      ) order by ce.anniversary_index nulls last, ce.endorsed_date, ce.id), '[]'::jsonb)
        into v_endorsements
        from fleet.certificate_endorsement ce
       where ce.certificate_id = v_line.ref_certificate_id;
    end if;
  end if;

  if v_ship_id is not null then
    select * into v_ship from fleet.ship where id = v_ship_id;
    v_flag_code := coalesce(v_flag_code, v_ship.flag_code);

    select jsonb_build_object(
      'name', o.name,
      'imoCompanyNumber', o.imo_company_number,
      'email', o.primary_email
    ) into v_owner
      from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
     where sp.ship_id = v_ship_id
       and sp.party_role = 'registered_owner'
       and sp.valid @> now()
     limit 1;

    select jsonb_build_object(
      'name', o.name,
      'imoCompanyNumber', o.imo_company_number,
      'email', o.primary_email
    ) into v_ism
      from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
     where sp.ship_id = v_ship_id
       and sp.party_role in ('doc_company', 'ism_manager')
       and sp.valid @> now()
     order by case sp.party_role when 'doc_company' then 1 else 2 end
     limit 1;

    select string_agg(cn.notation_code, ' ' order by scn.display_order, scn.id)
      into v_notations
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = v_ship_id
       and scn.status = 'active'
       and scn.is_current is true;

    select coalesce(scd.form_data, '{}'::jsonb)
      into v_profile_data
      from fleet.ship_certificate_data scd
     where scd.ship_id = v_ship_id
       and scd.cert_code = v_cert_code;
  end if;

  select * into v_flag from core.flag where code = v_flag_code;
  select * into v_cert_type from core.certificate_type where code = v_cert_code;
  select * into v_validity from core.certificate_validity_type where code = v_validity_type;

  -- Resolve template: explicit code first, otherwise best published match
  if v_template_code is not null then
    select * into v_tpl from core.certificate_template where code = v_template_code;
  end if;
  if v_tpl.code is null then
    select t.* into v_tpl
      from core.certificate_template t
     where t.status = 'published'
       and t.is_active is true
       and t.cert_code = v_cert_code
       and (t.flag_code is null or t.flag_code = v_flag_code)
       and (t.validity_type is null or t.validity_type = v_validity_type)
       and (t.document_outcome_code is null or t.document_outcome_code = v_outcome_code)
     order by
       (case when t.flag_code = v_flag_code then 8 else 2 end)
       + (case when t.validity_type = v_validity_type then 4 else 1 end)
       + (case when t.document_outcome_code = v_outcome_code then 2 else 1 end) desc,
       t.published_at desc nulls last,
       t.code asc
     limit 1;
  end if;

  if v_mode = 'certificate' then
    v_merged_form_data := coalesce(v_profile_data, '{}'::jsonb) || coalesce(v_cert.form_data, '{}'::jsonb);
  else
    v_merged_form_data := coalesce(v_profile_data, '{}'::jsonb) || coalesce(v_line.form_data, '{}'::jsonb);
  end if;

  return jsonb_build_object(
    'mode', v_mode,
    'existingSnapshot', case when v_mode = 'certificate' then v_cert.data_snapshot else v_line.data_snapshot end,
    'template', case when v_tpl.code is not null then jsonb_build_object(
      'code', v_tpl.code,
      'name', v_tpl.name,
      'version', v_tpl.version,
      'rmlContent', v_tpl.rml_content,
      'rmlSha256', v_tpl.rml_sha256,
      'fieldSchema', v_tpl.field_schema
    ) else null end,
    'ship', case when v_ship.id is not null then jsonb_build_object(
      'id', v_ship.id,
      'name', v_ship.name,
      'imoNumber', v_ship.imo_number,
      'classNumber', v_ship.class_number,
      'callSign', v_ship.call_sign,
      'officialNumber', v_ship.official_number,
      'mmsiNumber', v_ship.mmsi_number,
      'portOfRegistry', v_ship.port_of_registry,
      'grossTonnage', v_ship.gross_tonnage,
      'netTonnage', v_ship.net_tons,
      'deadweight', v_ship.deadweight,
      'buildYear', v_ship.build_year,
      'buildDate', v_ship.build_date,
      'keelLaidDate', v_ship.keel_laid_date,
      'length', v_ship.length,
      'lengthOa', v_ship.length_oa,
      'lengthBp', v_ship.length_bp,
      'mouldedBreadth', v_ship.moulded_breadth,
      'mouldedDepth', v_ship.moulded_depth,
      'mouldedDraft', v_ship.moulded_draft,
      'vesselTypeIacs', private.ship_primary_type_iacs(v_ship.id),
      'vesselTypesIacs', to_jsonb(private.ship_all_types_iacs(v_ship.id)),
      'classNotations', coalesce(
        case when v_mode = 'certificate' then v_cert.class_notation_text else null end,
        v_notations,
        ''
      )
    ) else '{}'::jsonb end,
    'flag', jsonb_build_object(
      'code', v_flag.code,
      'name', v_flag.name,
      'fullname', coalesce(v_flag.fullname, v_flag.name, v_flag_code, '')
    ),
    'party', jsonb_build_object(
      'owner', coalesce(v_owner, '{}'::jsonb),
      'ismCompany', coalesce(v_ism, '{}'::jsonb)
    ),
    'cert', case when v_mode = 'certificate' then jsonb_build_object(
      'id', v_cert.id,
      'certificateNo', v_cert.certificate_no,
      'version', v_cert.version,
      'utn', v_cert.utn,
      'status', v_cert.status,
      'certCode', v_cert.cert_code,
      'certTypeName', coalesce(v_cert_type.description, v_cert.cert_code),
      'validityType', v_cert.validity_type,
      'validityTypeName', coalesce(v_validity.name, v_cert.validity_type),
      'issuingSocietyCode', v_cert.issuing_society_code,
      'issueDate', v_cert.issue_date,
      'expiryDate', v_cert.expiry_date,
      'extendedDate', v_cert.extended_date,
      'placeOfIssue', v_cert.place_of_issue,
      'description', v_cert.description,
      'remarks', v_cert.remarks,
      'isDraft', false,
      'isWithdrawn', (v_cert.status = 'W'),
      'isSuperseded', (v_cert.superseded_by_id is not null),
      'pdfSha256', v_cert.pdf_sha256,
      'signedAt', v_cert.signed_at,
      'signerSubject', v_cert.signer_subject,
      'signatureLevel', v_cert.signature_level,
      'issuedPdfStorageKey', v_cert.issued_pdf_storage_key
    ) else jsonb_build_object(
      'id', v_line.id,
      'certificateNo', v_line.certificate_no,
      'version', v_line.version,
      'utn', v_line.utn,
      'status', case when v_line.line_status = 'active' then 'V' else 'W' end,
      'certCode', v_line.cert_code,
      'certTypeName', coalesce(v_cert_type.description, v_line.cert_code),
      'validityType', v_line.validity_type,
      'validityTypeName', coalesce(v_validity.name, v_line.validity_type),
      'issuingSocietyCode', private.own_society_code(),
      'issueDate', coalesce(v_line.issue_date, (v_line.issued_onboard_at at time zone 'UTC')::date, current_date),
      'expiryDate', v_line.expiry_date,
      'extendedDate', v_line.extended_date,
      'placeOfIssue', v_line.place_of_issue,
      'description', v_line.description,
      'remarks', null,
      'isDraft', (v_line.onboard_locked_at is null and v_line.posted_report_id is null),
      'isWithdrawn', (v_line.line_status = 'withdrawn'),
      'isSuperseded', (v_line.line_status = 'superseded'),
      'pdfSha256', v_line.pdf_sha256,
      'signedAt', v_line.signed_at,
      'signerSubject', v_line.signer_subject,
      'signatureLevel', v_line.signature_level,
      'issuedPdfStorageKey', v_line.issued_pdf_storage_key
    ) end,
    'job', case when v_job.id is not null then jsonb_build_object(
      'id', v_job.id,
      'jobNo', upper(left(replace(v_job.id::text, '-', ''), 8))
    ) else '{}'::jsonb end,
    'form', v_merged_form_data,
    'endorsements', v_endorsements
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_survey_line_initialize(
    p_survey_line_id uuid,
    p_checklist_template_code text DEFAULT NULL,
    p_template_version_id uuid DEFAULT NULL,
    p_target_flag_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sl survey.survey_line;
  v_job survey.job;
  v_ship fleet.ship;
  v_ver core.checklist_template_version;
  v_jc_id uuid;
  v_app_snap jsonb := '{}'::jsonb;
  v_item record;
  v_node record;
  v_app record;
  v_entry_id bigint;
  v_entries_created int := 0;
  v_particulars_created int := 0;
  v_part_count int;
  v_has_nodes boolean;
  v_norm_flag text;
  v_prior record;
  v_has_prior boolean;
  v_last_cycle_close_at timestamptz;
  v_existing_jc_id uuid;
  v_existing_ver_id uuid;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_sl from survey.survey_line where id = p_survey_line_id for update;
  if not found then
    raise exception 'survey_line_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_report_editable(v_sl.job_id);
  select * into v_job from survey.job where id = v_sl.job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;
  v_norm_flag := upper(nullif(btrim(coalesce(p_target_flag_code, '')), ''));

  -- Determine boundary of the most recent completed/credited cycle on this survey_audit_id
  -- so split-attendance pinning and carry-over only apply within the same open cycle.
  if v_sl.survey_audit_id is not null then
    select max(cjr.released_at)
      into v_last_cycle_close_at
      from survey.survey_line csl
      join survey.job_report cjr
        on cjr.job_id = csl.job_id
       and cjr.status = 'released'
     where csl.survey_audit_id = v_sl.survey_audit_id
       and csl.job_id <> v_sl.job_id
       and csl.execution_status = 'completed'
       and csl.credit_periodical is true;
  end if;

  -- Resolve published checklist_template_version
  if p_template_version_id is not null then
    select * into v_ver
      from core.checklist_template_version
     where id = p_template_version_id
       and status = 'published';
    if not found then
      raise exception 'checklist_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif p_checklist_template_code is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.checklist_template rt on rt.code = v.checklist_template_code
     where rt.code = p_checklist_template_code
       and rt.is_active is true
       and v.status = 'published'
       and (v.effective_from is null or v.effective_from <= current_date)
     limit 1;
    if not found then
      raise exception 'checklist_template_not_found_or_not_published' using errcode = 'P0002';
    end if;
  elsif v_sl.survey_audit_id is not null then
    -- ADR-0040 Phase 5: Pin to template_version_id ONLY from a prior released PARTIAL attendance in the same open cycle
    select v.* into v_ver
      from survey.job_checklist prev_jc
      join survey.survey_line prev_sl on prev_sl.id = prev_jc.survey_line_id
      join survey.job_report prev_jr on prev_jr.job_id = prev_jc.job_id and prev_jr.status = 'released'
      join core.checklist_template_version v on v.id = prev_jc.template_version_id
     where prev_sl.survey_audit_id = v_sl.survey_audit_id
       and prev_jc.job_id <> v_sl.job_id
       and prev_sl.execution_status = 'partial'
       and prev_jr.released_at > coalesce(v_last_cycle_close_at, '-infinity'::timestamptz)
     order by prev_jr.released_at desc nulls last
     limit 1;
    if v_ver.id is null and v_sl.survey_catalog_id is not null then
      select v.* into v_ver
        from core.checklist_template_version v
        join core.checklist_template rt on rt.code = v.checklist_template_code
       where rt.survey_catalog_id = v_sl.survey_catalog_id
         and rt.is_active is true
         and v.status = 'published'
         and (v.effective_from is null or v.effective_from <= current_date)
       order by v.effective_from desc nulls last, v.published_at desc nulls last, rt.code
       limit 1;
    end if;
  elsif v_sl.survey_catalog_id is not null then
    select v.* into v_ver
      from core.checklist_template_version v
      join core.checklist_template rt on rt.code = v.checklist_template_code
     where rt.survey_catalog_id = v_sl.survey_catalog_id
       and rt.is_active is true
       and v.status = 'published'
       and (v.effective_from is null or v.effective_from <= current_date)
     order by v.effective_from desc nulls last, v.published_at desc nulls last, rt.code
     limit 1;
  end if;

  if v_ver.id is null then
    return jsonb_build_object(
      'surveyLineId', p_survey_line_id,
      'alreadyInitialized', v_sl.initialized,
      'templateCode', null,
      'templateVersionNumber', null,
      'entriesCreated', 0,
      'particularsCreated', 0
    );
  end if;

  if v_job.ship_id is not null then
    v_app_snap := jsonb_build_object(
      'shipId', v_ship.id,
      'flagCode', coalesce(v_norm_flag, v_ship.flag_code),
      'shipFlagCode', v_ship.flag_code,
      'typeIacs', private.ship_primary_type_iacs(v_job.ship_id),
      'typeMms', private.ship_primary_type_mms(v_job.ship_id),
      'typesIacs', to_jsonb(private.ship_all_types_iacs(v_job.ship_id)),
      'typesMms', to_jsonb(private.ship_all_types_mms(v_job.ship_id)),
      'grossTonnage', v_ship.gross_tonnage,
      'length', coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa),
      'keelLaidDate', v_ship.keel_laid_date,
      'activeNotations', coalesce((
        select jsonb_agg(cn.notation_code order by cn.notation_code)
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = v_job.ship_id
           and scn.status = 'active'
      ), '[]'::jsonb)
    );
  end if;

  perform private.set_change_context('Initialize survey checklist from template ' || v_ver.checklist_template_code, v_job.org_id);

  select id, template_version_id
    into v_existing_jc_id, v_existing_ver_id
    from survey.job_checklist
   where job_id = v_sl.job_id
     and survey_line_id = v_sl.id
     for update;

  if v_existing_jc_id is not null and v_existing_ver_id is distinct from v_ver.id then
    if exists (
      select 1
        from survey.checklist_entry ce
       where ce.survey_line_id = v_sl.id
         and (
           (ce.is_applicable is true and ce.result is not null and ce.result <> 'N')
           or nullif(btrim(coalesce(ce.remark, '')), '') is not null
           or nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is not null
           or ce.finding_line_id is not null
           or ce.is_ad_hoc is true
           or exists (
             select 1 from survey.checklist_entry_evidence ev
              where ev.checklist_entry_id = ce.id
           )
           or exists (
             select 1 from survey.checklist_entry_particular cep
              where cep.checklist_entry_id = ce.id
                and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
           )
         )
    ) then
      raise exception 'checklist_version_change_blocked: cannot switch checklist template version after results, remarks, measurements, or evidence have been recorded'
        using errcode = '22023';
    end if;

    delete from survey.checklist_entry_evidence ev
     using survey.checklist_entry ce
     where ev.checklist_entry_id = ce.id
       and ce.survey_line_id = v_sl.id
       and ce.is_ad_hoc is false;

    delete from survey.checklist_entry
     where survey_line_id = v_sl.id
       and is_ad_hoc is false;
  end if;

  v_app_snap := coalesce(v_app_snap, '{}'::jsonb) || jsonb_build_object(
    'resolvedTemplates', coalesce((
      select jsonb_agg(t order by t->>'scopeOrigin' desc, t->>'templateCode')
      from (
        select distinct jsonb_build_object(
          'templateCode', r.source_template_code,
          'versionNumber', r.source_version_number,
          'scopeOrigin', r.scope_origin
        ) as t
        from private.resolve_checklist_version_items(v_ver.id) r
      ) sub
    ), '[]'::jsonb)
  );

  insert into survey.job_checklist (
    job_id, survey_line_id, template_version_id, template_code, template_version_number,
    target_flag_code, applicability_snapshot, generated_by, generated_at, updated_at, updated_by
  ) values (
    v_sl.job_id, v_sl.id, v_ver.id, v_ver.checklist_template_code, v_ver.version_number,
    v_norm_flag, v_app_snap, private.uid(), now(), now(), private.uid()
  )
  on conflict (job_id, survey_line_id) do update
     set template_version_id = excluded.template_version_id,
         template_code = excluded.template_code,
         template_version_number = excluded.template_version_number,
         target_flag_code = excluded.target_flag_code,
         applicability_snapshot = excluded.applicability_snapshot,
         updated_at = now(),
         updated_by = private.uid(),
         row_version = survey.job_checklist.row_version + 1
  returning id into v_jc_id;

  for v_item in
    with resolved as (
      select
        r.*,
        app.is_applicable as eval_applicable,
        app.reason as eval_reason
      from private.resolve_checklist_version_items(v_ver.id) r
      cross join lateral private.evaluate_item_applicability(r.item_id, v_job.ship_id, v_norm_flag, r.host_section_id) app
    ),
    best_per_item as (
      select distinct on (resolved.item_id)
        resolved.*
      from resolved
      order by
        resolved.item_id,
        coalesce(resolved.eval_applicable, true) desc,
        case when resolved.scope_origin = 'primary' then 0 else 1 end,
        resolved.effective_sort_order asc
    )
    select *
      from best_per_item
     order by effective_sort_order asc
  loop
    v_has_nodes := false;

    if (
      v_item.target_space_type is not null
      or v_item.target_equipment_type is not null
    ) and v_job.ship_id is not null then
      for v_node in
        select sbn.id
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = v_job.ship_id
           and sbn.status = 'active'
           and (v_item.target_space_type is null or sbn.space_type = v_item.target_space_type)
           and (v_item.target_equipment_type is null or sbn.equipment_type = v_item.target_equipment_type)
         order by sbn.sort_order, sbn.code
      loop
        v_has_nodes := true;
        select ins.entry_id, ins.particulars_created
          into v_entry_id, v_part_count
          from private.checklist_insert_entry_with_particulars(
            v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.item_id, v_node.id,
            v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.item_code, v_item.item_content,
            v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.effective_sort_order,
            coalesce(v_item.eval_applicable, true), v_item.eval_reason, v_last_cycle_close_at, true,
            v_item.source_template_code, v_item.scope_origin
          ) ins;
        if v_entry_id is not null then
          v_entries_created := v_entries_created + 1;
          v_particulars_created := v_particulars_created + coalesce(v_part_count, 0);
        end if;
      end loop;
    end if;

    if not v_has_nodes then
      select ins.entry_id, ins.particulars_created
        into v_entry_id, v_part_count
        from private.checklist_insert_entry_with_particulars(
          v_sl.job_id, v_sl.id, v_jc_id, v_sl.survey_audit_id, v_item.item_id, null,
          v_item.sec_code, v_item.sec_number, v_item.sec_title, v_item.item_code, v_item.item_content,
          v_item.reg_reference, v_item.is_mandatory, v_item.completion_stage, v_item.effective_sort_order,
          coalesce(v_item.eval_applicable, true), v_item.eval_reason, v_last_cycle_close_at, true,
          v_item.source_template_code, v_item.scope_origin
        ) ins;
      if v_entry_id is not null then
        v_entries_created := v_entries_created + 1;
        v_particulars_created := v_particulars_created + coalesce(v_part_count, 0);
      end if;
    end if;
  end loop;

  update survey.survey_line
     set initialized = true,
         updated_at = now(),
         updated_by = private.uid()
   where id = p_survey_line_id;

  return jsonb_build_object(
    'surveyLineId', p_survey_line_id,
    'jobChecklistId', v_jc_id,
    'templateCode', v_ver.checklist_template_code,
    'templateVersionNumber', v_ver.version_number,
    'alreadyInitialized', v_sl.initialized,
    'entriesCreated', v_entries_created,
    'particularsCreated', v_particulars_created
  );
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_record(
    p_job_id uuid,
    p_qualification_code text,
    p_trainee_user_id uuid,
    p_mentor_user_id uuid,
    p_activity_date date,
    p_role_performed text DEFAULT NULL,
    p_competency_rating text DEFAULT NULL,
    p_remarks text DEFAULT NULL,
    p_survey_line_id uuid DEFAULT NULL,
    p_sign_off boolean DEFAULT false,
    p_activity_kind text DEFAULT 'field_survey',
    p_activity_ref text DEFAULT NULL,
    p_module_code text DEFAULT NULL,
    p_plan_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_job survey.job;
  v_has_job boolean := false;
  v_vessel_type text;
  v_id uuid;
  v_sign boolean := coalesce(p_sign_off, false);
  v_kind text := coalesce(nullif(trim(coalesce(p_activity_kind, '')), ''), 'field_survey');
  v_ref text := nullif(trim(coalesce(p_activity_ref, '')), '');
  v_unit uuid;
begin
  perform private.assert_capability('qual.practical.record');

  if v_kind not in ('field_survey', 'plan_approval', 'audit', 'works_inspection') then
    raise exception 'invalid_activity_kind: must be field_survey, plan_approval, audit, or works_inspection' using errcode = '22023';
  end if;

  if p_competency_rating is null or p_competency_rating not in ('satisfactory', 'needs_improvement', 'unsatisfactory') then
    raise exception 'competency_rating_required: must be satisfactory, needs_improvement, or unsatisfactory' using errcode = '22023';
  end if;
  if p_role_performed is null or p_role_performed not in ('observed', 'assisted', 'led_under_supervision') then
    raise exception 'role_performed_required: must be observed, assisted, or led_under_supervision' using errcode = '22023';
  end if;

  if v_kind = 'field_survey' and p_job_id is null then
    raise exception 'job_required_for_field_survey' using errcode = '22023';
  end if;

  if v_kind in ('plan_approval', 'audit', 'works_inspection') and p_job_id is null and length(coalesce(v_ref, '')) < 3 then
    raise exception 'activity_ref_required: drawing/appraisal, audit, or works order reference required when job_id is null' using errcode = '22023';
  end if;

  if p_job_id is not null then
    select * into v_job from survey.job where id = p_job_id;
    if not found then
      raise exception 'job_not_found' using errcode = 'P0002';
    end if;
    v_has_job := true;

    -- S-2: Enforce job scope check
    if not private.can_read_job(p_job_id) then
      raise exception 'out_of_scope' using
        errcode = '42501',
        detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'survey_job', 'subject_id', p_job_id, 'role', v_role)::text;
    end if;
  end if;

  if not exists (select 1 from qual.matrix_row where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_trainee_user_id = p_mentor_user_id then
    raise exception 'cannot_mentor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_trainee_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'trainee_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from iam.app_user where id = p_mentor_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'mentor_not_found' using errcode = 'P0002';
  end if;

  -- S-2: When tied to a survey job, require trainee and mentor to be actual participants or attendees
  if v_has_job then
    if p_trainee_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
       and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_trainee_user_id)
       and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_trainee_user_id) then
      raise exception 'trainee_not_job_participant: trainee must be assigned or have recorded attendance on the job' using errcode = '22023';
    end if;

    if p_mentor_user_id <> coalesce(v_job.lead_user_id, '00000000-0000-0000-0000-000000000000'::uuid)
       and not exists (select 1 from survey.job_participant jp where jp.job_id = p_job_id and jp.user_id = p_mentor_user_id)
       and not exists (select 1 from survey.attendance_record ar where ar.job_id = p_job_id and ar.user_id = p_mentor_user_id) then
      raise exception 'mentor_not_job_participant: mentor must be assigned or have recorded attendance on the job' using errcode = '22023';
    end if;
  end if;

  -- S-2: Require mentor to hold an active Q/L matrix authorization for the matrix row being trained
  if not exists (
    select 1
      from qual.staff_matrix_entry sme
     where sme.user_id = p_mentor_user_id
       and sme.row_code = p_qualification_code
       and sme.level in ('Q', 'L')
       and sme.status = 'active'
       and sme.revoked_at is null
       and sme.valid @> now()
  ) then
    raise exception 'mentor_not_qualified: mentor must hold an active Q/L matrix qualification for %', p_qualification_code using errcode = '42501';
  end if;

  if v_sign then
    perform private.assert_capability('qual.practical.sign_off');
    if v_uid = p_trainee_user_id then
      raise exception 'cannot_sign_off_own_training' using errcode = '42501';
    end if;
    -- S-2: Restrict technical sign-off to the qualified mentor or technical manager/compliance (not HR/training)
    if v_uid <> p_mentor_user_id and v_role not in ('int_manager', 'int_compliance') then
      raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
    end if;
  end if;

  if v_has_job and v_job.ship_id is not null then
    v_vessel_type := private.ship_primary_type_iacs(v_job.ship_id);
  end if;

  if v_has_job then
    v_unit := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  else
    select sp.unit_id into v_unit
      from iam.staff_position sp
     where sp.user_id = p_trainee_user_id and sp.valid @> now()
     limit 1;
  end if;

  perform private.set_change_context('Practical training activity logged');

  insert into qual.practical_training_log (
    job_id, activity_kind, activity_ref, survey_line_id, qualification_code, matrix_row_code,
    module_code, plan_id, trainee_user_id, mentor_user_id,
    activity_date, vessel_type_code, role_performed, competency_rating, remarks,
    signed_off_at, signed_off_by
  ) values (
    p_job_id,
    v_kind,
    v_ref,
    p_survey_line_id,
    p_qualification_code,
    p_qualification_code,
    nullif(upper(trim(coalesce(p_module_code, ''))), ''),
    p_plan_id,
    p_trainee_user_id,
    p_mentor_user_id,
    coalesce(p_activity_date, current_date),
    v_vessel_type,
    p_role_performed,
    p_competency_rating,
    nullif(trim(coalesce(p_remarks, '')), ''),
    case when v_sign then now() else null end,
    case when v_sign then v_uid else null end
  ) returning id into v_id;

  perform private.emit_event(
    case when v_sign then 'qual.practical.signed_off' else 'qual.practical.logged' end,
    'success',
    'practical_training_log',
    v_id,
    v_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training logged'),
    jsonb_build_object(
      'job_id', p_job_id,
      'activity_kind', v_kind,
      'activity_ref', v_ref,
      'trainee_user_id', p_trainee_user_id,
      'mentor_user_id', p_mentor_user_id,
      'qualification_code', p_qualification_code,
      'signed_off', v_sign
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION retroactive_requirement_preview_fleet(
    p_req_id uuid
)
RETURNS TABLE(ship_id uuid, imo_number text, ship_name text, flag_code varchar, type_iacs varchar, gross_tonnage numeric, keel_laid_date date, match_reason text, computed_due_date date, due_survey_catalog_code varchar, already_assigned boolean, current_applicability_status text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in ('int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if not exists (select 1 from core.retroactive_requirement where id = p_req_id) then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  return query
  select
    s.id as ship_id,
    s.imo_number,
    s.name as ship_name,
    s.flag_code,
    private.ship_primary_type_iacs(s.id) as type_iacs,
    s.gross_tonnage,
    s.keel_laid_date,
    ev.reason as match_reason,
    dd.computed_due_date,
    sac.code as due_survey_catalog_code,
    (srr.id is not null) as already_assigned,
    srr.applicability_status as current_applicability_status
  from fleet.ship s
  cross join lateral private.eval_retroactive_requirement_for_ship(s.id, p_req_id) ev
  left join lateral private.compute_retroactive_due_date(s.id, p_req_id) dd on true
  left join fleet.survey_audit sa on sa.id = dd.due_survey_audit_id
  left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
  left join fleet.ship_retroactive_requirement srr
    on srr.ship_id = s.id and srr.retroactive_requirement_id = p_req_id
  where s.is_active is true
    and ev.is_applicable is true
  order by dd.computed_due_date asc nulls last, s.name asc;
end;
$$;

CREATE OR REPLACE FUNCTION ship_applicability_preview(
    p_ship_id uuid,
    p_effective_date date DEFAULT CURRENT_DATE
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
    'type_iacs', private.ship_primary_type_iacs(v_ship.id),
    'type_mms', private.ship_primary_type_mms(v_ship.id),
    'types_iacs', to_jsonb(private.ship_all_types_iacs(v_ship.id)),
    'types_mms', to_jsonb(private.ship_all_types_mms(v_ship.id)),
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
    'is_self_propelled', v_ship.is_self_propelled,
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

  insert into fleet.ship_type (ship_id, type_iacs, type_mms, is_primary, created_by, updated_by)
  values (v_id, v_type_iacs, v_type_mms, true, private.uid(), private.uid());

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

CREATE OR REPLACE FUNCTION ship_detail(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select case
    when exists (select 1 from api.ships s where s.id = p_ship_id) then
      jsonb_build_object(
        'ship', (select to_jsonb(s) from api.ships s where s.id = p_ship_id),
        'vesselTypes', coalesce((
          select jsonb_agg(to_jsonb(st) order by st.is_primary desc, st.type_iacs, st.type_mms, st.created_at)
          from api.ship_types st
          where st.ship_id = p_ship_id
        ), '[]'::jsonb),
        'parties', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.party_role)
          from api.ship_parties p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'composedClassString', private.compose_ship_class_string(p_ship_id),
        'notationAdvisories', private.ship_notation_advisories(p_ship_id),
        'notations', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.group_display_order, n.display_order, n.notation_code)
          from api.ship_class_notations n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'notationEvents', coalesce((
          select jsonb_agg(to_jsonb(e) order by e.occurred_at desc)
          from api.ship_class_notation_public_events e
          where e.ship_id = p_ship_id
        ), '[]'::jsonb),
        'certificates', coalesce((
          select jsonb_agg(to_jsonb(c) order by c.expiry_date)
          from api.ship_certificates c
          where c.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyAudits', coalesce((
          select jsonb_agg(to_jsonb(a) order by a.due_date)
          from api.ship_survey_audits a
          where a.ship_id = p_ship_id
        ), '[]'::jsonb),
        'findings', coalesce((
          select jsonb_agg(to_jsonb(f) order by f.date_issued desc)
          from api.ship_finding_comments f
          where f.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownSummary', (
          select jsonb_build_object(
            'id', b.id,
            'templateId', b.template_id,
            'templateCode', b.template_code,
            'templateName', b.template_name,
            'templateVersion', b.template_version,
            'instantiatedAt', b.instantiated_at,
            'instantiatedByName', b.instantiated_by_name,
            'rowVersion', b.row_version,
            'activeNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'active'
            ),
            'removedNodeCount', (
              select count(*)::integer
              from fleet.ship_breakdown_node n
              where n.ship_breakdown_id = b.id and n.status = 'removed'
            ),
            'dueSurveyItemCount', (
              select count(*)::integer
              from fleet.ship_breakdown_survey_item si
              where si.ship_id = b.ship_id
                and si.status = 'active'
                and coalesce(si.postponed_to, si.next_due_date) <= (current_date + interval '180 days')::date
            )
          )
          from api.ship_breakdowns b
          where b.ship_id = p_ship_id
          limit 1
        ),
        'espAdvisories', private.ship_esp_advisories(p_ship_id),
        'surveyRequests', coalesce((
          select jsonb_agg(to_jsonb(r) order by r.created_at desc)
          from api.survey_requests r
          where r.ship_id = p_ship_id
        ), '[]'::jsonb)
      )
    else null
  end;
$$;

DROP FUNCTION IF EXISTS ship_update_particulars(uuid, integer, text, text, date, numeric, integer, numeric, text, text, boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text, boolean, text);

CREATE OR REPLACE FUNCTION ship_update_particulars(
    p_ship_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_flag_code text DEFAULT NULL,
    p_delivery_date date DEFAULT NULL,
    p_gross_tonnage numeric DEFAULT NULL,
    p_deadweight integer DEFAULT NULL,
    p_length numeric DEFAULT NULL,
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
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(p_reason), '');
  v_flag text := nullif(upper(btrim(p_flag_code)), '');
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

REVOKE EXECUTE ON FUNCTION ship_update_particulars(uuid, integer, text, text, date, numeric, integer, numeric, boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text, boolean, text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ship_update_particulars(uuid, integer, text, text, date, numeric, integer, numeric, boolean, boolean, boolean, integer, integer, boolean, integer, text, text, text, boolean, text) TO int_coordinator, int_manager, int_surveyor;

GRANT EXECUTE ON FUNCTION ship_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_is_primary boolean, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_is_primary boolean, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_is_primary boolean, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_type_remove(p_ship_type_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_type_remove(p_ship_type_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_type_remove(p_ship_type_id uuid, p_reason text) TO int_surveyor;

GRANT SELECT ON TABLE pa_project_vessels TO ext_user;

GRANT SELECT ON TABLE pa_project_vessels TO int_auditor;

GRANT SELECT ON TABLE pa_project_vessels TO int_compliance;

GRANT SELECT ON TABLE pa_project_vessels TO int_coordinator;

GRANT SELECT ON TABLE pa_project_vessels TO int_finance;

GRANT SELECT ON TABLE pa_project_vessels TO int_hr;

GRANT SELECT ON TABLE pa_project_vessels TO int_manager;

GRANT SELECT ON TABLE pa_project_vessels TO int_surveyor;

GRANT SELECT ON TABLE pa_project_vessels TO int_sysadmin;

GRANT SELECT ON TABLE pa_project_vessels TO int_training;

GRANT SELECT ON TABLE pa_project_vessels TO int_viewer;

GRANT SELECT ON TABLE ship_types TO ext_user;

GRANT SELECT ON TABLE ship_types TO int_auditor;

GRANT SELECT ON TABLE ship_types TO int_compliance;

GRANT SELECT ON TABLE ship_types TO int_coordinator;

GRANT SELECT ON TABLE ship_types TO int_finance;

GRANT SELECT ON TABLE ship_types TO int_hr;

GRANT SELECT ON TABLE ship_types TO int_manager;

GRANT SELECT ON TABLE ship_types TO int_surveyor;

GRANT SELECT ON TABLE ship_types TO int_sysadmin;

GRANT SELECT ON TABLE ship_types TO int_training;

GRANT SELECT ON TABLE ship_types TO int_viewer;

GRANT SELECT ON TABLE ships TO ext_user;

GRANT SELECT ON TABLE ships TO int_auditor;

GRANT SELECT ON TABLE ships TO int_compliance;

GRANT SELECT ON TABLE ships TO int_coordinator;

GRANT SELECT ON TABLE ships TO int_finance;

GRANT SELECT ON TABLE ships TO int_hr;

GRANT SELECT ON TABLE ships TO int_manager;

GRANT SELECT ON TABLE ships TO int_surveyor;

GRANT SELECT ON TABLE ships TO int_sysadmin;

GRANT SELECT ON TABLE ships TO int_training;

GRANT SELECT ON TABLE ships TO int_viewer;

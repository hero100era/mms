-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION assert_clean_source_document(
    p_document_id uuid
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc_status text;
  v_has_clean boolean;
begin
  if p_document_id is null then
    return;
  end if;

  select d.status
    into v_doc_status
    from core.document d
   where d.id = p_document_id;

  if not found then
    raise exception 'source_document_not_found: document % does not exist', p_document_id
      using errcode = '22023';
  end if;

  if v_doc_status <> 'active' then
    raise exception 'source_document_not_active: document % has status %', p_document_id, v_doc_status
      using errcode = '22023';
  end if;

  select exists (
    select 1
      from core.document_version dv
     where dv.document_id = p_document_id
       and dv.scan_status = 'clean'
  ) into v_has_clean;

  if not v_has_clean then
    raise exception 'source_document_not_clean: document % has no malware-scanned clean version', p_document_id
      using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION block_flag_evaluation_mutation()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'immutable_evaluation_ledger: fleet.flag_authorization_evaluation rows cannot be updated or deleted'
    using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION check_personnel_flag_authorization(
    p_personnel_user_id uuid,
    p_flag_code text,
    p_effective_at timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.flag_authorization fa
     where fa.user_id = p_personnel_user_id
       and fa.flag_code = p_flag_code
       and fa.status = 'active'
       and fa.revoked_at is null
       and fa.valid @> p_effective_at
  );
$$;

CREATE OR REPLACE FUNCTION is_cert_hssc_eligible(
    p_flag_code text,
    p_cert_code text,
    p_catalog_code text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_flag_is_hssc boolean := false;
  v_proto_code text := null;
  v_party_status text := null;
begin
  if p_flag_code is null then
    return false;
  end if;

  select coalesce(f.is_hssc, false)
    into v_flag_is_hssc
    from core.flag f
   where f.code = p_flag_code;

  if coalesce(p_cert_code, '') in ('ILL', 'LL', 'ILLC') or coalesce(p_catalog_code, '') like 'LL-%' then
    v_proto_code := 'LL_PROT_88';
  elsif coalesce(p_cert_code, '') in ('SC', 'SE', 'SR', 'PS', 'CSSC', 'SCON', 'SEQU', 'SRAD', 'PSAF', 'SAF')
     or coalesce(p_catalog_code, '') like 'SOLAS-%' then
    v_proto_code := 'SOLAS_PROT_88';
  end if;

  if v_proto_code is not null then
    select fca.party_status
      into v_party_status
      from core.flag_convention_applicability fca
     where fca.flag_code = p_flag_code
       and fca.convention_code = v_proto_code
       and fca.status = 'active'
       and fca.effective_period @> now()
     order by fca.version_no desc
     limit 1;

    if v_party_status is not null then
      return v_party_status in ('party', 'territorial_extension');
    end if;
  end if;

  return coalesce(v_flag_is_hssc, false);
end;
$$;

CREATE OR REPLACE FUNCTION map_certificate_line_operation(
    p_action_code text,
    p_validity_type text,
    p_category text DEFAULT NULL
)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  select case
    when p_action_code in ('EN', 'S') then 'endorse'
    when p_action_code = 'EX' then 'extend'
    when p_validity_type = 'C' then 'conditional'
    when p_validity_type in ('I', 'S') then 'short_term'
    else 'full_term'
  end;
$$;

CREATE OR REPLACE FUNCTION normalize_cert_matrix_operation(
    p_operation_code text
)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  select case p_operation_code
    when 'full_term' then 'full_term'
    when 'issue_full_term' then 'full_term'
    when 'reissue' then 'full_term'
    when 'issue_soc' then 'full_term'
    when 'short_term' then 'short_term'
    when 'issue_short_term' then 'short_term'
    when 'issue_interim' then 'short_term'
    when 'conditional' then 'conditional'
    when 'issue_conditional' then 'conditional'
    when 'endorse' then 'endorse'
    when 'extend' then 'extend'
    when 'exemption' then 'exemption'
    when 'issue_exemption' then 'exemption'
    else 'full_term'
  end;
$$;

CREATE OR REPLACE FUNCTION record_flag_authorization_evaluation(
    p_eval jsonb,
    p_job_id uuid DEFAULT NULL,
    p_certificate_line_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
begin
  insert into fleet.flag_authorization_evaluation (
    ship_id,
    flag_code,
    eval_scope,
    cert_code,
    survey_catalog_id,
    plan_type_code,
    convention_code,
    operation_code,
    decision,
    auth_level,
    document_outcome_code,
    template_code,
    max_validity_months,
    instrument_id,
    instrument_version,
    case_authorization_id,
    convention_applicability_id,
    personnel_user_id,
    personnel_authorized,
    reason_code,
    reason_detail,
    input_snapshot_json,
    evaluated_by,
    job_id,
    certificate_line_id
  ) values (
    (p_eval->>'ship_id')::uuid,
    p_eval->>'flag_code',
    coalesce(p_eval->>'eval_scope', 'certificate'),
    p_eval->>'cert_code',
    (p_eval->>'survey_catalog_id')::integer,
    p_eval->>'plan_type_code',
    p_eval->>'convention_code',
    coalesce(p_eval->>'operation_code', 'full_term'),
    p_eval->>'decision',
    p_eval->>'auth_level',
    p_eval->>'document_outcome_code',
    p_eval->>'template_code',
    (p_eval->>'max_validity_months')::integer,
    (p_eval->>'instrument_id')::uuid,
    (p_eval->>'instrument_version')::integer,
    (p_eval->>'case_authorization_id')::uuid,
    (p_eval->>'convention_applicability_id')::uuid,
    (p_eval->>'personnel_user_id')::uuid,
    (p_eval->>'personnel_authorized')::boolean,
    coalesce(p_eval->>'reason_code', 'unknown'),
    coalesce(p_eval->>'reason_detail', ''),
    coalesce(p_eval->'input_snapshot_json', '{}'::jsonb),
    private.uid(),
    p_job_id,
    p_certificate_line_id
  )
  returning id into v_id;

  return v_id;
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

  -- Independent individual personnel flag authorization check
  if p_personnel_user_id is not null then
    v_personnel_ok := private.check_personnel_flag_authorization(p_personnel_user_id, v_ship.flag_code, v_eff);
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'certificate',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s.', p_personnel_user_id, v_ship.flag_code),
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
    v_personnel_ok := private.check_personnel_flag_authorization(p_personnel_user_id, v_ship.flag_code, v_eff);
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'plan',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_row.auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s.', p_personnel_user_id, v_ship.flag_code),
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
    v_personnel_ok := private.check_personnel_flag_authorization(p_personnel_user_id, v_ship.flag_code, v_eff);
    if not v_personnel_ok then
      return jsonb_build_object(
        'eval_scope', 'survey',
        'decision', 'NOT_AUTHORIZED',
        'auth_level', v_row.auth_level,
        'reason_code', 'personnel_not_authorized_for_flag',
        'reason_detail', format('Personnel %s does not hold an active individual flag authorization for flag %s.', p_personnel_user_id, v_ship.flag_code),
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

REVOKE EXECUTE ON FUNCTION assert_clean_source_document(p_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION block_flag_evaluation_mutation() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION check_personnel_flag_authorization(p_personnel_user_id uuid, p_flag_code text, p_effective_at timestamp with time zone) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_cert_hssc_eligible(p_flag_code text, p_cert_code text, p_catalog_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION map_certificate_line_operation(p_action_code text, p_validity_type text, p_category text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION normalize_cert_matrix_operation(p_operation_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION record_flag_authorization_evaluation(p_eval jsonb, p_job_id uuid, p_certificate_line_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_certificate_issuance_policy(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb, p_lock_for_share boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_plan_authorization(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_survey_authorization(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION ensure_ship_survey_cycle(
    p_ship_id uuid,
    p_certificate_id uuid DEFAULT NULL,
    p_catalog_id integer DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_last_held_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := false;
  v_cert fleet.certificate;
  v_cat core.survey_audit_catalog;
  v_cycle_kind text;
  v_cycle_id uuid;
  v_hssc_cycle fleet.survey_cycle;
  v_expiry date;
  v_start date;
  v_anniv_month smallint;
  v_anniv_day smallint;
  v_cert_scope_id uuid := null;
  v_provisional boolean := false;
  v_hssc_ref text;
begin
  if p_ship_id is null then
    return null;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return null;
  end if;

  select coalesce(f.is_hssc, false)
    into v_flag_is_hssc
    from core.flag f
   where f.code = v_ship.flag_code;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id;
  end if;
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
  end if;

  v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
  v_cycle_kind := private.infer_cycle_kind(
    coalesce(v_cert.cert_code, v_cat.certificate_type_code),
    v_cat.code,
    v_cat.item_kind,
    private.is_cert_hssc_eligible(
      v_ship.flag_code,
      coalesce(v_cert.cert_code, v_cat.certificate_type_code),
      v_cat.code
    )
  );

  v_expiry := coalesce(p_expiry_date, v_cert.expiry_date);

  -- V1: For statutory HSSC items with a linked certificate, join the shared 'hssc' cycle ONLY if
  -- an active 'hssc' cycle already exists with the exact same expiry_date; otherwise track per-certificate
  -- until harmonisation is confirmed.
  if v_cycle_kind = 'hssc' and p_certificate_id is not null then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;

    if v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date = v_expiry then
      return v_hssc_cycle.id;
    elsif v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date <> v_expiry then
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    elsif v_hssc_cycle.id is null and v_expiry is not null then
      -- First certificate on an HSSC-flag vessel: create per-certificate cycle until harmonised
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    end if;
  elsif v_cycle_kind = 'certificate' then
    if p_certificate_id is not null then
      v_cert_scope_id := p_certificate_id;
    else
      -- No certificate linked yet: use provisional ship-level kind based on item
      v_cycle_kind := case
        when v_cat.code like 'ISM-%' then 'ism'
        when v_cat.code like 'ISPS-%' then 'isps'
        when v_cat.code like 'MLC-%' then 'mlc'
        else 'hssc'
      end;
    end if;
  end if;

  if v_cert_scope_id is not null then
    select id into v_cycle_id
      from fleet.survey_cycle
     where certificate_id = v_cert_scope_id
       and status = 'active'
     limit 1;
  else
    select id into v_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = v_cycle_kind
       and certificate_id is null
       and status = 'active'
     limit 1;
  end if;

  if v_cycle_id is not null then
    return v_cycle_id;
  end if;

  -- If creating a class cycle on an HSSC-flag vessel and an active HSSC cycle exists with matching/no expiry, link it.
  if v_cycle_kind = 'class' and v_flag_is_hssc is true then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;
    if v_hssc_cycle.id is not null and (v_expiry is null or v_expiry = v_hssc_cycle.cycle_expiry_date) then
      v_expiry := v_hssc_cycle.cycle_expiry_date;
      v_start := v_hssc_cycle.cycle_start_date;
      v_anniv_month := v_hssc_cycle.anniversary_month;
      v_anniv_day := v_hssc_cycle.anniversary_day;
    else
      v_hssc_cycle := null;
    end if;
  end if;

  if v_expiry is null then
    v_provisional := true;
    v_expiry := (coalesce(p_last_held_date, current_date) + interval '5 years')::date;
  end if;

  if v_start is null then
    v_start := coalesce(v_cert.issue_date, (v_expiry - interval '5 years')::date);
    if v_start >= v_expiry then
      v_start := (v_expiry - interval '5 years')::date;
    end if;
    v_anniv_month := extract(month from v_expiry)::smallint;
    v_anniv_day := extract(day from v_expiry)::smallint;
  end if;

  insert into fleet.survey_cycle (
    ship_id,
    cycle_kind,
    certificate_id,
    anniversary_month,
    anniversary_day,
    cycle_start_date,
    cycle_expiry_date,
    harmonised_with_id,
    status,
    is_provisional,
    basis_note,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cycle_kind,
    v_cert_scope_id,
    v_anniv_month,
    v_anniv_day,
    v_start,
    v_expiry,
    v_hssc_cycle.id,
    'active',
    v_provisional,
    case
      when v_hssc_cycle.id is not null then 'Initialised harmonised with active HSSC cycle'
      when v_provisional then 'Provisional cycle inferred without certificate expiry'
      when v_cert_scope_id is not null then 'Initialised per-certificate cycle'
      else 'Initialised from vessel/certificate schedule'
    end,
    private.uid(),
    private.uid()
  ) returning id into v_cycle_id;

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_created',
    v_cycle_id,
    null,
    case when v_flag_is_hssc then v_hssc_ref else 'Flag non-HSSC' end,
    null,
    jsonb_build_object(
      'cycle_kind', v_cycle_kind,
      'certificate_id', v_cert_scope_id,
      'is_provisional', v_provisional,
      'anniversary_month', v_anniv_month,
      'anniversary_day', v_anniv_day,
      'cycle_start_date', v_start,
      'cycle_expiry_date', v_expiry,
      'harmonised_with_id', v_hssc_cycle.id
    )
  );

  return v_cycle_id;
end;
$$;

CREATE OR REPLACE FUNCTION post_released_report(
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_unit_id uuid;
  v_done_date date;
  v_place text;
  v_sl record;
  v_sa fleet.survey_audit;
  v_cat core.survey_audit_catalog;
  v_cycle fleet.survey_cycle;
  v_cycle_id uuid;
  v_new_cycle_id uuid;
  v_obligation_kind text;
  v_next_anniv_idx smallint;
  v_line_done_date date;
  v_completed_advance boolean;
  v_advance_mode text;
  v_new_anniv date;
  v_new_expiry date;
  v_legal_basis text;
  v_flag_is_hssc boolean := true;
  v_flag_amend_expiry boolean := false;
  v_win record;
  v_sibling record;
  v_before jsonb;
  v_other_certs_count int;
  v_effective_end date;
  v_overdue_days int;
  v_completed_for_cycle boolean;
  v_hssc_ref text;
  v_window_rule text;
  v_fl record;
  v_cl record;
  v_new_fc_id uuid;
  v_new_cert_id uuid;
  v_credited_breakdown int := 0;
  v_posted_surveys int := 0;
  v_posted_findings int := 0;
  v_posted_certs int := 0;
  v_snapshot jsonb;
  v_prev_report_id uuid;
  v_old_cert fleet.certificate;
  v_target_cert_id uuid;
  v_flag_eval jsonb;
  v_eval_id uuid;
  v_ext_admin_id uuid;
  v_is_statutory boolean;
begin
  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id for update;
  v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);

  select coalesce(v_job.completed_date, max(a.attended_to)::date, v_report.last_attendance_date, current_date)
    into v_done_date
    from survey.attendance_record a
   where a.job_id = v_job.id;

  v_place := left(coalesce(nullif(btrim(v_job.location), ''), 'At Sea'), 50);

  if v_job.ship_id is not null then
    select coalesce(f.is_hssc, false), coalesce(f.amend_expiry_on_advance, false)
      into v_flag_is_hssc, v_flag_amend_expiry
      from fleet.ship s
      left join core.flag f on f.code = s.flag_code
     where s.id = v_job.ship_id;
  end if;

  -- 1. Survey lines -> fleet.survey_audit (HSSC Res. A.1207(34) / SOLAS I/14 / IACS UR Z7)
  -- V13: Deterministic lock ordering (cycles then survey_audit rows by id) to serialize concurrent releases
  for v_sl in
    select sl.*
      from survey.survey_line sl
     where sl.job_id = v_job.id
       and sl.survey_audit_id is not null
       and sl.posted_report_id is null
     order by sl.survey_audit_id
  loop
    select * into v_sa from fleet.survey_audit where id = v_sl.survey_audit_id for update;
    v_cat := null;
    if coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id) is not null then
      select * into v_cat
        from core.survey_audit_catalog
       where id = coalesce(v_sl.survey_catalog_id, v_sa.survey_catalog_id);
    end if;

    v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
    v_line_done_date := coalesce(v_sl.completed_date, v_done_date);
    v_obligation_kind := coalesce(
      v_sa.obligation_kind,
      v_cat.obligation_kind,
      case when v_cat.id is not null then private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind) else 'other' end
    );
    v_window_rule := coalesce(v_cat.window_rule, case
      when v_obligation_kind = 'annual' then 'each_anniversary'
      when v_obligation_kind in ('intermediate', 'periodical') then 'second_or_third_anniversary'
      when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_3m'
      when v_obligation_kind = 'bottom' then 'bottom_36m'
      when v_obligation_kind = 'audit_intermediate' then 'audit_2nd_3rd'
      else 'interval_from_last'
    end);
    v_cycle_id := coalesce(
      v_sa.survey_cycle_id,
      private.ensure_ship_survey_cycle(v_job.ship_id, v_sa.certificate_id, v_cat.id, null, v_sa.last_held_date)
    );
    v_cycle := null;
    if v_cycle_id is not null then
      select * into v_cycle from fleet.survey_cycle where id = v_cycle_id for update;
    end if;

    v_before := jsonb_build_object(
      'survey_cycle_id', v_sa.survey_cycle_id,
      'last_held_date', v_sa.last_held_date,
      'commenced_date', v_sa.commenced_date,
      'due_date', v_sa.due_date,
      'window_from', v_sa.window_from,
      'window_to', v_sa.window_to,
      'cycle_anniversary_index', v_sa.cycle_anniversary_index,
      'completed_for_cycle', v_sa.completed_for_cycle
    );

    if v_sl.execution_status = 'completed' and v_sl.credit_periodical is true then
      v_legal_basis := v_hssc_ref;
      v_completed_for_cycle := false;

      -- V12 (Option B): Detect and log late completion past effective window end (SOLAS I/14(i))
      v_effective_end := coalesce(v_sa.extension_until, v_sa.window_to, v_sa.due_date);
      if v_effective_end is not null and v_line_done_date > v_effective_end then
        v_overdue_days := (v_line_done_date - v_effective_end)::integer;
        perform private.record_survey_schedule_event(
          v_job.ship_id, 'completed_overdue', v_cycle_id, v_sl.survey_audit_id,
          case when coalesce(v_cat.is_statutory, false) then 'SOLAS I/14(i)' else 'MMS Rules Pt.1 Ch.3' end,
          v_before,
          jsonb_build_object('completed_date', v_line_done_date, 'effective_window_end', v_effective_end, 'overdue_days', v_overdue_days),
          v_job.id, p_job_report_id, null
        );
      end if;

      if v_obligation_kind in ('renewal', 'audit_renewal') then
        if v_cycle.id is null then
          raise exception 'renewal_cycle_required: renewal survey requires an active survey cycle'
            using errcode = '22023';
        end if;
        -- C-5 & D-3: single source of truth for renewal expiry and legal basis citation
        v_completed_advance := v_line_done_date < (v_cycle.cycle_expiry_date - interval '3 months')::date;
        select rne.new_expiry, rne.legal_basis
          into v_new_expiry, v_legal_basis
          from private.renewal_new_expiry(
            v_line_done_date,
            v_cycle.cycle_expiry_date,
            coalesce(v_sl.dispensation_i_14_g, false),
            v_obligation_kind,
            v_sa.certificate_type_code
          ) rne;

        -- V2: On a shared HSSC cycle, check if any other certificate on the cycle is NOT renewed in this report
        v_other_certs_count := 0;
        if v_cycle.cycle_kind = 'hssc' and v_sa.certificate_id is not null then
          select count(distinct sa2.certificate_id)::int into v_other_certs_count
            from fleet.survey_audit sa2
           where sa2.survey_cycle_id = v_cycle.id
             and sa2.is_active is true
             and sa2.certificate_id is not null
             and sa2.certificate_id <> v_sa.certificate_id
             and not exists (
               select 1
                 from survey.survey_line sl2
                 join fleet.survey_audit sa3 on sa3.id = sl2.survey_audit_id
                where sl2.job_id = v_job.id
                  and sl2.execution_status = 'completed'
                  and sl2.credit_periodical is true
                  and sa3.certificate_id = sa2.certificate_id
                  and sa3.obligation_kind in ('renewal', 'audit_renewal')
             );
        end if;

        if v_other_certs_count > 0 then
          -- V2: Detach this single renewed certificate into its own per-certificate cycle; leave other certs untouched
          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, 'certificate', v_sa.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            'active', false, v_cycle.id,
            format('Detached from shared HSSC cycle on partial renewal (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
                   when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                   else cycle_anniversary_index
                 end,
                 satisfied_by_survey_audit_id = null,
                 updated_by = private.uid()
           where survey_cycle_id = v_cycle.id
             and certificate_id = v_sa.certificate_id
             and is_active is true;

          select * into v_old_cert from fleet.certificate where id = v_sa.certificate_id for update;
          if found then
            update fleet.certificate
               set is_active = false,
                   updated_by = private.uid()
             where id = v_old_cert.id;

            insert into fleet.certificate (
              certificate_no, version, ship_id, org_id, certificate_template_code,
              status, remarks, issuing_society_code, cert_code, validity_type,
              category, internal_category, description, issue_date, expiry_date,
              extended_date, mlc_declaration_date, mlc_declaration_place, doc_administration,
              cert_document_id, draft_document_id, class_notation_text, notation_reissue_required,
              is_active, created_by, updated_by
            ) values (
              v_old_cert.certificate_no, v_old_cert.version + 1, v_old_cert.ship_id, v_old_cert.org_id,
              v_old_cert.certificate_template_code, 'V', v_old_cert.remarks, v_old_cert.issuing_society_code,
              v_old_cert.cert_code, v_old_cert.validity_type, v_old_cert.category, v_old_cert.internal_category,
              v_old_cert.description, v_line_done_date, v_new_expiry,
              null, v_old_cert.mlc_declaration_date, v_old_cert.mlc_declaration_place, v_old_cert.doc_administration,
              null, null,
              case when v_old_cert.cert_code = 'CL' and v_old_cert.ship_id is not null then private.compose_ship_class_string(v_old_cert.ship_id) else v_old_cert.class_notation_text end,
              false, true, private.uid(), private.uid()
            ) returning id into v_new_cert_id;

            update fleet.certificate
               set superseded_by_id = v_new_cert_id,
                   updated_by = private.uid()
             where id = v_old_cert.id;

            update fleet.survey_cycle
               set certificate_id = v_new_cert_id,
                   updated_by = private.uid()
             where id = v_new_cycle_id;

            update fleet.survey_audit
               set certificate_id = v_new_cert_id,
                   updated_by = private.uid()
             where survey_cycle_id = v_new_cycle_id
               and certificate_id = v_old_cert.id
               and is_active is true;
          end if;

          perform private.record_survey_schedule_event(
            v_job.ship_id, 'harmonisation_broken', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
            v_before,
            jsonb_build_object('detached_certificate_id', v_sa.certificate_id, 'other_certificates_remaining', v_other_certs_count),
            v_job.id, p_job_report_id, null
          );
          v_cycle_id := v_new_cycle_id;
          perform private.recompute_cycle_survey_windows(v_new_cycle_id, false);
        else
          update fleet.survey_cycle
             set status = 'superseded',
                 updated_by = private.uid()
           where id = v_cycle.id;

          insert into fleet.survey_cycle (
            ship_id, cycle_kind, certificate_id,
            anniversary_month, anniversary_day,
            cycle_start_date, cycle_expiry_date,
            harmonised_with_id, status, is_provisional, supersedes_id, basis_note,
            created_by, updated_by
          ) values (
            v_cycle.ship_id, v_cycle.cycle_kind, v_cycle.certificate_id,
            extract(month from v_new_expiry)::smallint,
            extract(day from v_new_expiry)::smallint,
            v_line_done_date, v_new_expiry,
            v_cycle.harmonised_with_id, 'active', false, v_cycle.id,
            format('Re-based by renewal survey (%s)', v_legal_basis),
            private.uid(), private.uid()
          ) returning id into v_new_cycle_id;

          -- V3: Repoint any linked dependent cycles (e.g. class) to the new HSSC master cycle
          if v_cycle.cycle_kind = 'hssc' then
            update fleet.survey_cycle
               set harmonised_with_id = v_new_cycle_id,
                   updated_by = private.uid()
             where harmonised_with_id = v_cycle.id
               and status = 'active';
          end if;

          update fleet.survey_audit
             set survey_cycle_id = v_new_cycle_id,
                 completed_for_cycle = false,
                 cycle_anniversary_index = case
                   when obligation_kind = 'annual' then 1::smallint
                   when obligation_kind in ('intermediate', 'audit_intermediate') then 3::smallint
                   when obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
                   else cycle_anniversary_index
                 end,
                 satisfied_by_survey_audit_id = null,
                 updated_by = private.uid()
           where survey_cycle_id = v_cycle.id
             and is_active is true;

          v_target_cert_id := coalesce(v_cycle.certificate_id, v_sa.certificate_id);
          if v_target_cert_id is not null then
            select * into v_old_cert from fleet.certificate where id = v_target_cert_id for update;
            if found then
              update fleet.certificate
                 set is_active = false,
                     updated_by = private.uid()
               where id = v_old_cert.id;

              insert into fleet.certificate (
                certificate_no, version, ship_id, org_id, certificate_template_code,
                status, remarks, issuing_society_code, cert_code, validity_type,
                category, internal_category, description, issue_date, expiry_date,
                extended_date, mlc_declaration_date, mlc_declaration_place, doc_administration,
                cert_document_id, draft_document_id, class_notation_text, notation_reissue_required,
                is_active, created_by, updated_by
              ) values (
                v_old_cert.certificate_no, v_old_cert.version + 1, v_old_cert.ship_id, v_old_cert.org_id,
                v_old_cert.certificate_template_code, 'V', v_old_cert.remarks, v_old_cert.issuing_society_code,
                v_old_cert.cert_code, v_old_cert.validity_type, v_old_cert.category, v_old_cert.internal_category,
                v_old_cert.description, v_line_done_date, v_new_expiry,
                null, v_old_cert.mlc_declaration_date, v_old_cert.mlc_declaration_place, v_old_cert.doc_administration,
                null, null,
                case when v_old_cert.cert_code = 'CL' and v_old_cert.ship_id is not null then private.compose_ship_class_string(v_old_cert.ship_id) else v_old_cert.class_notation_text end,
                false, true, private.uid(), private.uid()
              ) returning id into v_new_cert_id;

              update fleet.certificate
                 set superseded_by_id = v_new_cert_id,
                     updated_by = private.uid()
               where id = v_old_cert.id;

              if v_cycle.certificate_id = v_old_cert.id then
                update fleet.survey_cycle
                   set certificate_id = v_new_cert_id,
                       updated_by = private.uid()
                 where id = v_new_cycle_id;
              end if;

              update fleet.survey_audit
                 set certificate_id = v_new_cert_id,
                     updated_by = private.uid()
               where survey_cycle_id = v_new_cycle_id
                 and certificate_id = v_old_cert.id
                 and is_active is true;
            end if;
          end if;

          v_cycle_id := v_new_cycle_id;
          perform private.recompute_cycle_survey_windows(v_new_cycle_id, true);
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_new_cycle_id, v_obligation_kind, 5::smallint, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_new_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = 5::smallint,
               completed_for_cycle = false,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        perform private.record_survey_schedule_event(
          v_job.ship_id, 'cycle_rebased', v_new_cycle_id, v_sl.survey_audit_id, v_legal_basis,
          v_before,
          jsonb_build_object(
            'survey_cycle_id', v_new_cycle_id,
            'cycle_expiry_date', v_new_expiry,
            'due_date', v_win.due_date,
            'window_from', v_win.window_from,
            'window_to', v_win.window_to
          ),
          v_job.id, p_job_report_id, null
        );
      else
        v_completed_advance :=
          coalesce(v_sl.is_advance_survey, false)
          or (v_sa.window_from is not null and v_line_done_date < v_sa.window_from);

        -- V11: Mark completed_for_cycle when Annual #4 or 2nd/3rd Intermediate is finished
        if v_window_rule = 'each_anniversary' then
          if coalesce(v_sa.cycle_anniversary_index, 1) >= 4 then
            v_next_anniv_idx := 4::smallint;
            v_completed_for_cycle := true;
          else
            v_next_anniv_idx := (coalesce(v_sa.cycle_anniversary_index, 1) + 1)::smallint;
          end if;
        elsif v_window_rule in ('second_or_third_anniversary', 'audit_2nd_3rd') then
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
          v_completed_for_cycle := true;
        else
          v_next_anniv_idx := v_sa.cycle_anniversary_index;
        end if;

        -- V5 + Decision #1: Both statutory AND class advance surveys ALWAYS amend the anniversary date (SOLAS I/14(h)(i)+(ii))
        if v_completed_advance and v_window_rule in ('each_anniversary', 'second_or_third_anniversary') and v_cycle.id is not null then
          v_advance_mode := coalesce(
            v_sl.advance_mode,
            case when v_flag_amend_expiry is true then 'amend_expiry' else 'keep_expiry_add_surveys' end
          );
          v_new_anniv := coalesce(v_sl.amended_anniversary_date, v_line_done_date);
          v_new_expiry := v_cycle.cycle_expiry_date;

          if v_advance_mode = 'amend_expiry' or v_flag_amend_expiry is true then
            v_legal_basis := 'SOLAS I/14(h)(i)-(ii)';
            v_new_expiry := least(
              v_cycle.cycle_expiry_date,
              private.anniversary_in_year(
                extract(month from v_new_anniv)::smallint,
                extract(day from v_new_anniv)::smallint,
                extract(year from v_cycle.cycle_expiry_date)::integer
              )
            );
          else
            v_legal_basis := 'SOLAS I/14(h)(i)-(iii)';
          end if;

          update fleet.survey_cycle
             set anniversary_month = extract(month from v_new_anniv)::smallint,
                 anniversary_day = extract(day from v_new_anniv)::smallint,
                 cycle_expiry_date = v_new_expiry,
                 basis_note = format('Anniversary amended on advance survey (%s)', v_legal_basis),
                 updated_by = private.uid()
           where id = v_cycle.id;

          if (v_advance_mode = 'amend_expiry' or v_flag_amend_expiry is true) and v_new_expiry is not null then
            update fleet.certificate
               set expiry_date = v_new_expiry,
                   updated_by = private.uid()
             where is_active is true
               and validity_type = 'F'
               and (
                 (v_sa.certificate_id is not null and id = v_sa.certificate_id)
                 or (v_sa.certificate_id is null and ship_id = v_job.ship_id and cert_code = v_sa.certificate_type_code)
               )
               and (expiry_date is null or expiry_date > v_new_expiry);
          end if;

          perform private.recompute_cycle_survey_windows(v_cycle.id, true);

          perform private.record_survey_schedule_event(
            v_job.ship_id, 'anniversary_amended', v_cycle.id, v_sl.survey_audit_id, v_legal_basis,
            v_before,
            jsonb_build_object(
              'anniversary_month', extract(month from v_new_anniv)::smallint,
              'anniversary_day', extract(day from v_new_anniv)::smallint,
              'cycle_expiry_date', v_new_expiry,
              'advance_mode', v_advance_mode,
              'flag_amend_expiry_on_advance', v_flag_amend_expiry
            ),
            v_job.id, p_job_report_id, null
          );
        end if;

        select w.due_date, w.window_from, w.window_to
          into v_win
          from private.survey_window(v_cycle_id, v_obligation_kind, v_next_anniv_idx, v_line_done_date, v_cat.id) w;

        update fleet.survey_audit
           set survey_cycle_id = v_cycle_id,
               obligation_kind = v_obligation_kind,
               cycle_anniversary_index = v_next_anniv_idx,
               completed_for_cycle = v_completed_for_cycle,
               last_held_date = v_line_done_date,
               last_completed_job_id = v_job.id,
               commenced_date = null,
               commenced_job_id = null,
               extension_until = null,
               extension_basis = null,
               extension_document_id = null,
               postponement_date = null,
               place_held = v_place,
               due_date = v_win.due_date,
               window_from = v_win.window_from,
               window_to = v_win.window_to,
               schedule_status = 'B',
               is_ordered = false,
               updated_by = private.uid()
         where id = v_sl.survey_audit_id;

        -- V9: Intermediate / 2nd-3rd Periodical waives ONLY the matching certificate's Annual survey (never wildcard on null)
        if v_window_rule = 'second_or_third_anniversary' and v_cycle_id is not null
           and (v_sa.certificate_id is not null or v_sa.certificate_type_code is not null) then
          for v_sibling in
            select id
              from fleet.survey_audit
             where survey_cycle_id = v_cycle_id
               and obligation_kind = 'annual'
               and is_active is true
               and id <> v_sl.survey_audit_id
               and (
                 (v_sa.certificate_id is not null and certificate_id = v_sa.certificate_id)
                 or (v_sa.certificate_id is null and v_sa.certificate_type_code is not null and certificate_type_code = v_sa.certificate_type_code)
               )
             order by id
               for update
          loop
            update fleet.survey_audit
               set satisfied_by_survey_audit_id = v_sl.survey_audit_id,
                   cycle_anniversary_index = least(coalesce(cycle_anniversary_index, 2) + 1, 4)::smallint,
                   updated_by = private.uid()
             where id = v_sibling.id;

            perform private.record_survey_schedule_event(
              v_job.ship_id, 'obligation_waived_by_intermediate', v_cycle_id, v_sibling.id, v_hssc_ref,
              null,
              jsonb_build_object('satisfied_by_survey_audit_id', v_sl.survey_audit_id),
              v_job.id, p_job_report_id, null
            );
          end loop;
          perform private.recompute_cycle_survey_windows(v_cycle_id, false);
        end if;
      end if;

      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id, 'credited', v_cycle_id, v_sl.survey_audit_id, v_legal_basis,
        v_before,
        jsonb_build_object(
          'last_held_date', v_line_done_date,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to,
          'completed_for_cycle', v_completed_for_cycle,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode
        ),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format(
          '%s by released report rev %s',
          case when v_completed_advance then 'Credited in advance' else 'Credited' end,
          v_report.revision_no
        ),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'advance_survey', v_completed_advance,
          'advance_mode', v_sl.advance_mode,
          'amended_anniversary_date', v_sl.amended_anniversary_date,
          'advance_reason', v_sl.advance_reason,
          'due_date', v_win.due_date,
          'window_from', v_win.window_from,
          'window_to', v_win.window_to
        )
      );
    elsif v_sl.execution_status = 'partial' then
      -- Split-attendance commencement: record commenced_date without overwriting last_held_date (W9)
      update fleet.survey_audit
         set commenced_date = coalesce(commenced_date, v_line_done_date),
             commenced_job_id = coalesce(commenced_job_id, v_job.id),
             place_held = v_place,
             schedule_status = 'P',
             updated_by = private.uid()
       where id = v_sl.survey_audit_id;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.record_survey_schedule_event(
        v_job.ship_id,
        case when v_obligation_kind in ('renewal', 'audit_renewal') then 'renewal_commenced' else 'partial_credited' end,
        v_cycle_id, v_sl.survey_audit_id, 'IACS UR Z7',
        v_before,
        jsonb_build_object('commenced_date', coalesce(v_sa.commenced_date, v_line_done_date), 'commenced_job_id', coalesce(v_sa.commenced_job_id, v_job.id)),
        v_job.id, p_job_report_id, null
      );
      perform private.emit_event(
        'fleet.survey_audit.credited', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Partially held (commenced) by released report rev %s', v_report.revision_no),
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'done_date', v_line_done_date,
          'partial', true,
          'advance_survey', coalesce(v_sl.is_advance_survey, false),
          'advance_reason', v_sl.advance_reason
        )
      );
    elsif v_sl.execution_status = 'postponed' then
      -- V6: Extension must already be granted via api.survey_extension_grant (enforced by Gate 7g); never write unvalidated dates here.
      if v_sa.extension_until is null or v_sa.extension_basis is null then
        raise exception 'postponement_extension_required: grant extension via api.survey_extension_grant before release'
          using errcode = '22023';
      end if;
      v_posted_surveys := v_posted_surveys + 1;
      perform private.emit_event(
        'fleet.survey_audit.postponed', 'success', 'survey_audit', v_sl.survey_audit_id, v_unit_id,
        format('Postponed to %s (%s) confirmed by released report rev %s', v_sa.extension_until, v_sa.extension_basis, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'extension_until', v_sa.extension_until, 'extension_basis', v_sa.extension_basis)
      );
    end if;

    if v_sl.execution_status in ('completed', 'partial', 'postponed') then
      update survey.survey_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_sl.id;
    end if;
  end loop;

  -- 2. Finding lines -> fleet.finding_comment
  for v_fl in
    select fl.*
      from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.posted_report_id is null
     order by fl.created_at, fl.id
  loop
    if v_fl.finding_comment_id is null then
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, postponed_due_date, mms_reference, subject, body, risk_mitigation,
        regulatory_reference, severity, raised_by, flag_concurrence_doc_id,
        ship_breakdown_node_id, created_by, updated_by
      ) values (
        v_job.ship_id, v_job.org_id, coalesce(v_fl.finding_type, 'M'), v_fl.is_private,
        v_done_date, v_place,
        v_fl.due_date, coalesce(v_fl.status, 'A'), v_fl.postponed_due_date,
        v_fl.mms_reference, coalesce(v_fl.subject, 'Survey Finding'), coalesce(v_fl.body, ''), v_fl.risk_mitigation,
        v_fl.regulatory_reference, v_fl.severity, coalesce(v_fl.raised_by, v_report.prepared_by),
        v_fl.flag_concurrence_doc_id, v_fl.ship_breakdown_node_id,
        private.uid(), private.uid()
      ) returning id into v_new_fc_id;

      update survey.finding_line
         set finding_comment_id = v_new_fc_id,
             posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;

      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_new_fc_id, v_unit_id,
        format('Raised by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
    elsif v_fl.status = 'C' then
      perform private.finding_comment_apply_close(
        v_fl.finding_comment_id, v_job.id,
        format('Closed by released report rev %s', v_report.revision_no),
        v_fl.flag_concurrence_doc_id
      );
      update survey.finding_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;
      v_posted_findings := v_posted_findings + 1;
    else
      update fleet.finding_comment
         set due_date = coalesce(v_fl.due_date, due_date),
             postponed_due_date = coalesce(v_fl.postponed_due_date, postponed_due_date),
             status = coalesce(v_fl.status, status),
             subject = coalesce(v_fl.subject, subject),
             body = coalesce(v_fl.body, body),
             risk_mitigation = coalesce(v_fl.risk_mitigation, risk_mitigation),
             severity = coalesce(v_fl.severity, severity),
             regulatory_reference = coalesce(v_fl.regulatory_reference, regulatory_reference),
             ship_breakdown_node_id = coalesce(v_fl.ship_breakdown_node_id, ship_breakdown_node_id),
             flag_concurrence_doc_id = coalesce(v_fl.flag_concurrence_doc_id, flag_concurrence_doc_id),
             updated_by = private.uid()
       where id = v_fl.finding_comment_id;
      v_posted_findings := v_posted_findings + 1;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_fl.finding_comment_id, v_unit_id,
        format('Updated by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'finding_line_id', v_fl.id)
      );
      update survey.finding_line
         set posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_fl.id;
    end if;
  end loop;

  -- 3. Certificate lines -> fleet.certificate (with ADR-0041 fail-closed statutory delegation guard)
  for v_cl in
    select cl.*
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
     order by cl.created_at, cl.id
  loop
    v_flag_eval := null;
    v_eval_id := null;
    v_is_statutory := (
      v_job.ship_id is not null
      and v_cl.cert_code <> 'CL'
      and coalesce(v_cl.internal_category, 'ST') <> 'CL'
      and v_cl.action_code <> 'W'
    );

    if v_is_statutory then
      v_flag_eval := private.resolve_certificate_issuance_policy(
        v_job.ship_id,
        v_cl.cert_code,
        private.map_certificate_line_operation(v_cl.action_code, v_cl.validity_type, v_cl.category),
        now(),
        v_cl.issued_by_user_id,
        jsonb_build_object(
          'job_id', v_job.id,
          'job_report_id', p_job_report_id,
          'certificate_line_id', v_cl.id,
          'action_code', v_cl.action_code,
          'validity_type', v_cl.validity_type,
          'category', v_cl.category
        ),
        true
      );

      if coalesce(v_flag_eval->>'decision', 'NOT_AUTHORIZED') <> 'AUTHORIZED' then
        raise exception 'flag_delegation_denied: % (% — %)',
          coalesce(v_flag_eval->>'decision', 'NOT_AUTHORIZED'),
          coalesce(v_flag_eval->>'reason_code', 'unknown'),
          coalesce(v_flag_eval->>'reason_detail', 'Statutory certificate issuance is not authorized')
          using errcode = '42501';
      end if;

      v_eval_id := private.record_flag_authorization_evaluation(v_flag_eval, v_job.id, v_cl.id);
    end if;

    if v_cl.action_code in ('I', 'RI') and v_cl.ref_certificate_id is null then
      if v_is_statutory and (
        v_flag_eval->>'document_outcome_code' = 'SURVEY_RECOMMENDATION'
        or v_flag_eval->>'auth_level' = 'admin_only'
      ) then
        insert into fleet.external_admin_certificate (
          ship_id, flag_code, cert_code, job_id, certificate_line_id,
          evaluation_id, status, created_by, updated_by
        ) values (
          v_job.ship_id,
          v_flag_eval->>'flag_code',
          v_cl.cert_code,
          v_job.id,
          v_cl.id,
          v_eval_id,
          'pending_submission',
          private.uid(),
          private.uid()
        ) returning id into v_ext_admin_id;

        update survey.certificate_line
           set document_outcome_code = v_flag_eval->>'document_outcome_code',
               delegation_evaluation_id = v_eval_id,
               flag_code_at_issuance = v_flag_eval->>'flag_code',
               posted_report_id = p_job_report_id,
               updated_by = private.uid()
         where id = v_cl.id;

        v_posted_certs := v_posted_certs + 1;
        perform private.emit_event(
          'fleet.external_admin_certificate.created', 'success', 'external_admin_certificate', v_ext_admin_id, v_unit_id,
          format('Survey recommendation queued for Flag Administration issuance by released report rev %s', v_report.revision_no),
          jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id, 'evaluation_id', v_eval_id)
        );
      else
        insert into fleet.certificate (
          certificate_no, version, ship_id, org_id, certificate_template_code,
          status, issuing_society_code, cert_code, validity_type, category,
          internal_category, description, issue_date, expiry_date, extended_date,
          mlc_declaration_date, mlc_declaration_place, doc_administration,
          cert_document_id, draft_document_id,
          document_outcome_code, delegation_evaluation_id, flag_code_at_issuance,
          is_active, created_by, updated_by
        ) values (
          v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
          'V', 'MMS', v_cl.cert_code, v_cl.validity_type, v_cl.category,
          v_cl.internal_category, v_cl.description, coalesce(v_cl.issued_onboard_at::date, v_done_date),
          v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
          v_cl.mlc_declaration_place, v_cl.doc_administration,
          v_cl.cert_document_id, v_cl.draft_document_id,
          case when v_is_statutory then v_flag_eval->>'document_outcome_code' else null end,
          v_eval_id,
          case when v_is_statutory then v_flag_eval->>'flag_code' else null end,
          true, private.uid(), private.uid()
        ) returning id into v_new_cert_id;

        update survey.certificate_line
           set ref_certificate_id = v_new_cert_id,
               document_outcome_code = case when v_is_statutory then v_flag_eval->>'document_outcome_code' else document_outcome_code end,
               delegation_evaluation_id = coalesce(v_eval_id, delegation_evaluation_id),
               flag_code_at_issuance = case when v_is_statutory then v_flag_eval->>'flag_code' else flag_code_at_issuance end,
               posted_report_id = p_job_report_id,
               updated_by = private.uid()
         where id = v_cl.id;

        v_posted_certs := v_posted_certs + 1;
        perform private.emit_event(
          'fleet.certificate.issued', 'success', 'certificate', v_new_cert_id, v_unit_id,
          format('Issued by released report rev %s', v_report.revision_no),
          jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id, 'evaluation_id', v_eval_id)
        );
      end if;
    elsif v_cl.ref_certificate_id is not null then
      if v_cl.action_code = 'W' then
        update fleet.certificate
           set status = 'W',
               is_active = false,
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;
      elsif v_cl.action_code = 'EX' then
        update fleet.certificate
           set extended_date = coalesce(v_cl.extended_date, extended_date),
               expiry_date = coalesce(v_cl.expiry_date, expiry_date),
               updated_by = private.uid()
         where id = v_cl.ref_certificate_id;

        insert into fleet.certificate_endorsement (
          certificate_id, endorsement_kind, anniversary_index, survey_audit_id,
          endorsed_date, place_endorsed, endorsed_by_user_id,
          job_id, job_report_id, certificate_line_id, remarks,
          created_by, updated_by
        ) values (
          v_cl.ref_certificate_id, 'extension', null, v_cl.survey_audit_id,
          coalesce(v_cl.issued_onboard_at::date, v_done_date), v_place,
          coalesce(v_cl.issued_by_user_id, private.uid()),
          v_job.id, p_job_report_id, v_cl.id,
          coalesce(v_cl.description, case when v_cl.extended_date is not null then format('Extended to %s', v_cl.extended_date) else null end),
          private.uid(), private.uid()
        ) on conflict (certificate_line_id) where (certificate_line_id is not null) do nothing;
      elsif v_cl.action_code in ('EN', 'S') then
        if v_cl.expiry_date is not null then
          update fleet.certificate
             set expiry_date = v_cl.expiry_date,
                 updated_by = private.uid()
           where id = v_cl.ref_certificate_id;
        end if;

        insert into fleet.certificate_endorsement (
          certificate_id, endorsement_kind, anniversary_index, survey_audit_id,
          endorsed_date, place_endorsed, endorsed_by_user_id,
          job_id, job_report_id, certificate_line_id, remarks,
          created_by, updated_by
        ) values (
          v_cl.ref_certificate_id,
          coalesce(v_cl.endorsement_kind, case when v_cl.action_code = 'S' then 'statement' else 'annual' end),
          case when coalesce(v_cl.endorsement_kind, '') in ('annual', 'intermediate', 'periodical') then v_cl.anniversary_index else null end,
          v_cl.survey_audit_id,
          coalesce(v_cl.issued_onboard_at::date, v_done_date), v_place,
          coalesce(v_cl.issued_by_user_id, private.uid()),
          v_job.id, p_job_report_id, v_cl.id, v_cl.description,
          private.uid(), private.uid()
        ) on conflict (certificate_line_id) where (certificate_line_id is not null) do nothing;
      else
        raise exception 'invalid_certificate_action: action % cannot mutate an existing certificate', v_cl.action_code
          using errcode = '22023';
      end if;

      update survey.certificate_line
         set document_outcome_code = case when v_is_statutory then v_flag_eval->>'document_outcome_code' else document_outcome_code end,
             delegation_evaluation_id = coalesce(v_eval_id, delegation_evaluation_id),
             flag_code_at_issuance = case when v_is_statutory then v_flag_eval->>'flag_code' else flag_code_at_issuance end,
             posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_cl.id;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.updated', 'success', 'certificate', v_cl.ref_certificate_id, v_unit_id,
        format('Action %s applied by released report rev %s', v_cl.action_code, v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'action_code', v_cl.action_code)
      );
    elsif v_cl.action_code not in ('I', 'RI') then
      raise exception 'invalid_certificate_action: action % requires ref_certificate_id', v_cl.action_code
        using errcode = '22023';
    end if;
  end loop;

  -- 4. Breakdown credits (R3: moved from approve to release, idempotent per job)
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id);

  -- 5. Supersede any previous released revision for this job
  select id into v_prev_report_id
    from survey.job_report
   where job_id = v_job.id
     and status = 'released'
     and id <> p_job_report_id
   for update;

  if v_prev_report_id is not null then
    update survey.job_report
       set status = 'superseded',
           updated_by = private.uid()
     where id = v_prev_report_id;

    insert into survey.job_report_event (
      job_report_id, event_type, from_status, to_status, reason, actor_id
    ) values (
      v_prev_report_id, 'superseded', 'released', 'superseded',
      format('Superseded by revision %s', v_report.revision_no), private.uid()
    );
  end if;

  -- 6. Build and store immutable content snapshot
  v_snapshot := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set content_snapshot = v_snapshot,
         updated_by = private.uid()
   where id = p_job_report_id;

  return jsonb_build_object(
    'postedSurveys', v_posted_surveys,
    'postedFindings', v_posted_findings,
    'postedCertificates', v_posted_certs,
    'creditedBreakdownItems', v_credited_breakdown,
    'supersededReportId', v_prev_report_id
  );
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

REVOKE SELECT ON TABLE flag_cert_authorization FROM ext_user;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_auditor;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_compliance;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_coordinator;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_finance;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_hr;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_manager;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_surveyor;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_sysadmin;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_training;

REVOKE SELECT ON TABLE flag_cert_authorization FROM int_viewer;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_auditor;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_compliance;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_coordinator;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_finance;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_hr;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_manager;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_surveyor;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_sysadmin;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_training;

REVOKE SELECT ON TABLE flag_ro_agreement FROM int_viewer;

REVOKE SELECT ON TABLE flag_survey_authorization FROM ext_user;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_auditor;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_compliance;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_coordinator;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_finance;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_hr;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_manager;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_surveyor;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_sysadmin;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_training;

REVOKE SELECT ON TABLE flag_survey_authorization FROM int_viewer;

DROP TRIGGER IF EXISTS flag_cert_authorization_audit_capture ON flag_cert_authorization;

DROP TRIGGER IF EXISTS flag_ro_agreement_audit_capture ON flag_ro_agreement;

DROP TRIGGER IF EXISTS flag_survey_authorization_audit_capture ON flag_survey_authorization;

DROP TABLE IF EXISTS flag_survey_authorization CASCADE;

DROP TABLE IF EXISTS flag_ro_agreement CASCADE;

DROP TABLE IF EXISTS flag_cert_authorization CASCADE;

CREATE TABLE IF NOT EXISTS certificate_document_outcome (
    code text,
    name text NOT NULL,
    description text NOT NULL,
    is_statutory_certificate boolean DEFAULT false NOT NULL,
    creates_vessel_certificate boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT certificate_document_outcome_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_document_outcome ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_document_outcome_read ON certificate_document_outcome FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS maritime_convention (
    code text,
    name text NOT NULL,
    short_name text NOT NULL,
    imo_instrument text,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT maritime_convention_pkey PRIMARY KEY (code)
);

ALTER TABLE maritime_convention ENABLE ROW LEVEL SECURITY;

CREATE POLICY maritime_convention_read ON maritime_convention FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_convention_applicability (
    id uuid DEFAULT uuidv7(),
    flag_code varchar(3) NOT NULL,
    convention_code text NOT NULL,
    party_status text NOT NULL,
    entry_into_force_date date,
    effective_period tstzrange NOT NULL,
    domestic_legislation_ref text,
    notes text,
    source_document_id uuid,
    status text DEFAULT 'draft' NOT NULL,
    version_no integer DEFAULT 1 NOT NULL,
    supersedes_id uuid,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    submitted_by uuid,
    submitted_at timestamptz,
    approved_by uuid,
    approved_at timestamptz,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT flag_convention_applicability_pkey PRIMARY KEY (id),
    CONSTRAINT flag_convention_applicability_convention_code_fkey FOREIGN KEY (convention_code) REFERENCES maritime_convention (code) ON DELETE RESTRICT,
    CONSTRAINT flag_convention_applicability_supersedes_id_fkey FOREIGN KEY (supersedes_id) REFERENCES flag_convention_applicability (id) ON DELETE SET NULL,
    CONSTRAINT flag_conv_app_four_eyes_ck CHECK (status <> 'active'::text OR approved_by IS NOT NULL AND approved_at IS NOT NULL AND (submitted_by IS NULL OR approved_by <> submitted_by) AND (created_by IS NULL OR approved_by <> created_by)),
    CONSTRAINT flag_conv_app_period_ck CHECK (NOT isempty(effective_period)),
    CONSTRAINT flag_convention_applicability_party_status_check CHECK (party_status IN ('party'::text, 'non_party'::text, 'territorial_extension'::text, 'denounced'::text, 'unknown'::text)),
    CONSTRAINT flag_convention_applicability_status_check CHECK (status IN ('draft'::text, 'pending_review'::text, 'active'::text, 'suspended'::text, 'superseded'::text)),
    CONSTRAINT flag_convention_applicability_version_no_check CHECK (version_no >= 1)
);

CREATE INDEX IF NOT EXISTS flag_conv_app_flag_conv_ix ON flag_convention_applicability (flag_code, convention_code, status);

CREATE INDEX IF NOT EXISTS flag_conv_app_period_gist ON flag_convention_applicability USING gist (effective_period);

ALTER TABLE flag_convention_applicability ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_conv_app_read ON flag_convention_applicability FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS plan_approval_type (
    code text,
    name text NOT NULL,
    category text NOT NULL,
    certificate_type_code varchar(10) NOT NULL,
    convention_code text,
    description text,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT plan_approval_type_pkey PRIMARY KEY (code),
    CONSTRAINT plan_approval_type_certificate_type_code_fkey FOREIGN KEY (certificate_type_code) REFERENCES certificate_type (code) ON DELETE RESTRICT,
    CONSTRAINT plan_approval_type_convention_code_fkey FOREIGN KEY (convention_code) REFERENCES maritime_convention (code) ON DELETE RESTRICT,
    CONSTRAINT plan_approval_type_category_check CHECK (category IN ('stability'::text, 'fire_safety'::text, 'lsa'::text, 'pollution'::text, 'security'::text, 'cargo'::text, 'structural'::text, 'energy_efficiency'::text, 'other'::text))
);

CREATE INDEX IF NOT EXISTS plan_approval_type_cert_ix ON plan_approval_type (certificate_type_code);

ALTER TABLE plan_approval_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY plan_approval_type_read ON plan_approval_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ro_delegation_instrument (
    id uuid DEFAULT uuidv7(),
    flag_code varchar(3) NOT NULL,
    instrument_type text NOT NULL,
    reference_no text NOT NULL,
    title text NOT NULL,
    signed_date date,
    effective_period tstzrange NOT NULL,
    contact_name text,
    contact_email text,
    contact_phone text,
    source_document_id uuid,
    status text DEFAULT 'draft' NOT NULL,
    suspension_reason text,
    suspended_at timestamptz,
    suspended_by uuid,
    version_no integer DEFAULT 1 NOT NULL,
    supersedes_id uuid,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    submitted_by uuid,
    submitted_at timestamptz,
    approved_by uuid,
    approved_at timestamptz,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT ro_delegation_instrument_pkey PRIMARY KEY (id),
    CONSTRAINT ro_delegation_instrument_supersedes_id_fkey FOREIGN KEY (supersedes_id) REFERENCES ro_delegation_instrument (id) ON DELETE SET NULL,
    CONSTRAINT ro_delegation_instrument_four_eyes_ck CHECK (status <> 'active'::text OR approved_by IS NOT NULL AND approved_at IS NOT NULL AND (submitted_by IS NULL OR approved_by <> submitted_by) AND (created_by IS NULL OR approved_by <> created_by)),
    CONSTRAINT ro_delegation_instrument_instrument_type_check CHECK (instrument_type IN ('ro_agreement'::text, 'addendum'::text, 'circular'::text, 'authorization_letter'::text, 'suspension_notice'::text)),
    CONSTRAINT ro_delegation_instrument_period_ck CHECK (NOT isempty(effective_period)),
    CONSTRAINT ro_delegation_instrument_status_check CHECK (status IN ('draft'::text, 'pending_review'::text, 'active'::text, 'suspended'::text, 'superseded'::text)),
    CONSTRAINT ro_delegation_instrument_version_no_check CHECK (version_no >= 1)
);

CREATE INDEX IF NOT EXISTS ro_delegation_instrument_flag_status_ix ON ro_delegation_instrument (flag_code, status);

CREATE INDEX IF NOT EXISTS ro_delegation_instrument_period_gist ON ro_delegation_instrument USING gist (effective_period);

ALTER TABLE ro_delegation_instrument ENABLE ROW LEVEL SECURITY;

CREATE POLICY ro_delegation_instrument_read ON ro_delegation_instrument FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_cert_matrix (
    id uuid DEFAULT uuidv7(),
    instrument_id uuid NOT NULL,
    flag_code varchar(3) NOT NULL,
    cert_code varchar(10) NOT NULL,
    convention_code text,
    document_outcome_code text DEFAULT 'CONVENTION_CERT' NOT NULL,
    full_term_auth text DEFAULT 'none' NOT NULL,
    short_term_auth text DEFAULT 'none' NOT NULL,
    conditional_auth text DEFAULT 'none' NOT NULL,
    endorse_auth text DEFAULT 'none' NOT NULL,
    extend_auth text DEFAULT 'none' NOT NULL,
    exemption_auth text DEFAULT 'none' NOT NULL,
    template_code varchar(10),
    max_validity_months integer,
    ship_type_iacs varchar(2),
    min_gt numeric(12,2),
    max_gt numeric(12,2),
    notes text,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT flag_cert_matrix_pkey PRIMARY KEY (id),
    CONSTRAINT flag_cert_matrix_uk UNIQUE (instrument_id, cert_code),
    CONSTRAINT flag_cert_matrix_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES certificate_type (code) ON DELETE RESTRICT,
    CONSTRAINT flag_cert_matrix_convention_code_fkey FOREIGN KEY (convention_code) REFERENCES maritime_convention (code) ON DELETE RESTRICT,
    CONSTRAINT flag_cert_matrix_document_outcome_code_fkey FOREIGN KEY (document_outcome_code) REFERENCES certificate_document_outcome (code) ON DELETE RESTRICT,
    CONSTRAINT flag_cert_matrix_instrument_id_fkey FOREIGN KEY (instrument_id) REFERENCES ro_delegation_instrument (id) ON DELETE CASCADE,
    CONSTRAINT flag_cert_matrix_conditional_auth_check CHECK (conditional_auth IN ('full'::text, 'case_by_case'::text, 'admin_only'::text, 'none'::text)),
    CONSTRAINT flag_cert_matrix_endorse_auth_check CHECK (endorse_auth IN ('full'::text, 'case_by_case'::text, 'admin_only'::text, 'none'::text)),
    CONSTRAINT flag_cert_matrix_exemption_auth_check CHECK (exemption_auth IN ('full'::text, 'case_by_case'::text, 'admin_only'::text, 'none'::text)),
    CONSTRAINT flag_cert_matrix_extend_auth_check CHECK (extend_auth IN ('full'::text, 'case_by_case'::text, 'admin_only'::text, 'none'::text)),
    CONSTRAINT flag_cert_matrix_full_term_auth_check CHECK (full_term_auth IN ('full'::text, 'case_by_case'::text, 'admin_only'::text, 'none'::text)),
    CONSTRAINT flag_cert_matrix_gt_ck CHECK (min_gt IS NULL OR max_gt IS NULL OR min_gt <= max_gt),
    CONSTRAINT flag_cert_matrix_max_validity_months_check CHECK (max_validity_months IS NULL OR max_validity_months > 0),
    CONSTRAINT flag_cert_matrix_short_term_auth_check CHECK (short_term_auth IN ('full'::text, 'case_by_case'::text, 'admin_only'::text, 'none'::text))
);

CREATE INDEX IF NOT EXISTS flag_cert_matrix_flag_cert_ix ON flag_cert_matrix (flag_code, cert_code);

ALTER TABLE flag_cert_matrix ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_cert_matrix_read ON flag_cert_matrix FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_plan_matrix (
    id uuid DEFAULT uuidv7(),
    instrument_id uuid NOT NULL,
    flag_code varchar(3) NOT NULL,
    plan_type_code text NOT NULL,
    auth_level text DEFAULT 'none' NOT NULL,
    notes text,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT flag_plan_matrix_pkey PRIMARY KEY (id),
    CONSTRAINT flag_plan_matrix_uk UNIQUE (instrument_id, plan_type_code),
    CONSTRAINT flag_plan_matrix_instrument_id_fkey FOREIGN KEY (instrument_id) REFERENCES ro_delegation_instrument (id) ON DELETE CASCADE,
    CONSTRAINT flag_plan_matrix_plan_type_code_fkey FOREIGN KEY (plan_type_code) REFERENCES plan_approval_type (code) ON DELETE RESTRICT,
    CONSTRAINT flag_plan_matrix_auth_level_check CHECK (auth_level IN ('full_approval'::text, 'review_and_recommend'::text, 'case_by_case'::text, 'none'::text))
);

CREATE INDEX IF NOT EXISTS flag_plan_matrix_flag_plan_ix ON flag_plan_matrix (flag_code, plan_type_code);

ALTER TABLE flag_plan_matrix ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_plan_matrix_read ON flag_plan_matrix FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_survey_matrix (
    id uuid DEFAULT uuidv7(),
    instrument_id uuid NOT NULL,
    flag_code varchar(3) NOT NULL,
    survey_catalog_id integer NOT NULL,
    auth_level text DEFAULT 'none' NOT NULL,
    notes text,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT flag_survey_matrix_pkey PRIMARY KEY (id),
    CONSTRAINT flag_survey_matrix_uk UNIQUE (instrument_id, survey_catalog_id),
    CONSTRAINT flag_survey_matrix_instrument_id_fkey FOREIGN KEY (instrument_id) REFERENCES ro_delegation_instrument (id) ON DELETE CASCADE,
    CONSTRAINT flag_survey_matrix_auth_level_check CHECK (auth_level IN ('full'::text, 'case_by_case'::text, 'none'::text))
);

CREATE INDEX IF NOT EXISTS flag_survey_matrix_flag_cat_ix ON flag_survey_matrix (flag_code, survey_catalog_id);

ALTER TABLE flag_survey_matrix ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_survey_matrix_read ON flag_survey_matrix FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE flag_cert_matrix
ADD CONSTRAINT flag_cert_matrix_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE RESTRICT;

ALTER TABLE flag_cert_matrix
ADD CONSTRAINT flag_cert_matrix_ship_type_iacs_fkey FOREIGN KEY (ship_type_iacs) REFERENCES vessel_type_iacs (code) ON DELETE RESTRICT;

ALTER TABLE flag_cert_matrix
ADD CONSTRAINT flag_cert_matrix_template_code_fkey FOREIGN KEY (template_code) REFERENCES certificate_template (code) ON DELETE SET NULL;

ALTER TABLE flag_convention_applicability
ADD CONSTRAINT flag_convention_applicability_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE RESTRICT;

ALTER TABLE flag_convention_applicability
ADD CONSTRAINT flag_convention_applicability_source_document_id_fkey FOREIGN KEY (source_document_id) REFERENCES document (id) ON DELETE SET NULL;

ALTER TABLE flag_plan_matrix
ADD CONSTRAINT flag_plan_matrix_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE RESTRICT;

ALTER TABLE flag_survey_matrix
ADD CONSTRAINT flag_survey_matrix_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE RESTRICT;

ALTER TABLE flag_survey_matrix
ADD CONSTRAINT flag_survey_matrix_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE RESTRICT;

ALTER TABLE ro_delegation_instrument
ADD CONSTRAINT ro_delegation_instrument_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE RESTRICT;

ALTER TABLE ro_delegation_instrument
ADD CONSTRAINT ro_delegation_instrument_source_document_id_fkey FOREIGN KEY (source_document_id) REFERENCES document (id) ON DELETE SET NULL;

CREATE OR REPLACE TRIGGER flag_cert_matrix_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_cert_matrix
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_conv_app_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_convention_applicability
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_plan_matrix_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_plan_matrix
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_survey_matrix_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_survey_matrix
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ro_delegation_instrument_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ro_delegation_instrument
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE certificate_type
ADD COLUMN convention_code text CONSTRAINT certificate_type_convention_code_fkey REFERENCES maritime_convention (code) ON DELETE RESTRICT;



GRANT SELECT ON TABLE certificate_document_outcome TO ext_user;

GRANT SELECT ON TABLE certificate_document_outcome TO int_auditor;

GRANT SELECT ON TABLE certificate_document_outcome TO int_compliance;

GRANT SELECT ON TABLE certificate_document_outcome TO int_coordinator;

GRANT SELECT ON TABLE certificate_document_outcome TO int_finance;

GRANT SELECT ON TABLE certificate_document_outcome TO int_hr;

GRANT SELECT ON TABLE certificate_document_outcome TO int_manager;

GRANT SELECT ON TABLE certificate_document_outcome TO int_surveyor;

GRANT SELECT ON TABLE certificate_document_outcome TO int_sysadmin;

GRANT SELECT ON TABLE certificate_document_outcome TO int_training;

GRANT SELECT ON TABLE certificate_document_outcome TO int_viewer;

GRANT SELECT ON TABLE flag_cert_matrix TO int_auditor;

GRANT SELECT ON TABLE flag_cert_matrix TO int_compliance;

GRANT SELECT ON TABLE flag_cert_matrix TO int_coordinator;

GRANT SELECT ON TABLE flag_cert_matrix TO int_finance;

GRANT SELECT ON TABLE flag_cert_matrix TO int_hr;

GRANT SELECT ON TABLE flag_cert_matrix TO int_manager;

GRANT SELECT ON TABLE flag_cert_matrix TO int_surveyor;

GRANT SELECT ON TABLE flag_cert_matrix TO int_sysadmin;

GRANT SELECT ON TABLE flag_cert_matrix TO int_training;

GRANT SELECT ON TABLE flag_cert_matrix TO int_viewer;

GRANT SELECT ON TABLE flag_convention_applicability TO int_auditor;

GRANT SELECT ON TABLE flag_convention_applicability TO int_compliance;

GRANT SELECT ON TABLE flag_convention_applicability TO int_coordinator;

GRANT SELECT ON TABLE flag_convention_applicability TO int_finance;

GRANT SELECT ON TABLE flag_convention_applicability TO int_hr;

GRANT SELECT ON TABLE flag_convention_applicability TO int_manager;

GRANT SELECT ON TABLE flag_convention_applicability TO int_surveyor;

GRANT SELECT ON TABLE flag_convention_applicability TO int_sysadmin;

GRANT SELECT ON TABLE flag_convention_applicability TO int_training;

GRANT SELECT ON TABLE flag_convention_applicability TO int_viewer;

GRANT SELECT ON TABLE flag_plan_matrix TO int_auditor;

GRANT SELECT ON TABLE flag_plan_matrix TO int_compliance;

GRANT SELECT ON TABLE flag_plan_matrix TO int_coordinator;

GRANT SELECT ON TABLE flag_plan_matrix TO int_finance;

GRANT SELECT ON TABLE flag_plan_matrix TO int_hr;

GRANT SELECT ON TABLE flag_plan_matrix TO int_manager;

GRANT SELECT ON TABLE flag_plan_matrix TO int_surveyor;

GRANT SELECT ON TABLE flag_plan_matrix TO int_sysadmin;

GRANT SELECT ON TABLE flag_plan_matrix TO int_training;

GRANT SELECT ON TABLE flag_plan_matrix TO int_viewer;

GRANT SELECT ON TABLE flag_survey_matrix TO int_auditor;

GRANT SELECT ON TABLE flag_survey_matrix TO int_compliance;

GRANT SELECT ON TABLE flag_survey_matrix TO int_coordinator;

GRANT SELECT ON TABLE flag_survey_matrix TO int_finance;

GRANT SELECT ON TABLE flag_survey_matrix TO int_hr;

GRANT SELECT ON TABLE flag_survey_matrix TO int_manager;

GRANT SELECT ON TABLE flag_survey_matrix TO int_surveyor;

GRANT SELECT ON TABLE flag_survey_matrix TO int_sysadmin;

GRANT SELECT ON TABLE flag_survey_matrix TO int_training;

GRANT SELECT ON TABLE flag_survey_matrix TO int_viewer;

GRANT SELECT ON TABLE maritime_convention TO ext_user;

GRANT SELECT ON TABLE maritime_convention TO int_auditor;

GRANT SELECT ON TABLE maritime_convention TO int_compliance;

GRANT SELECT ON TABLE maritime_convention TO int_coordinator;

GRANT SELECT ON TABLE maritime_convention TO int_finance;

GRANT SELECT ON TABLE maritime_convention TO int_hr;

GRANT SELECT ON TABLE maritime_convention TO int_manager;

GRANT SELECT ON TABLE maritime_convention TO int_surveyor;

GRANT SELECT ON TABLE maritime_convention TO int_sysadmin;

GRANT SELECT ON TABLE maritime_convention TO int_training;

GRANT SELECT ON TABLE maritime_convention TO int_viewer;

GRANT SELECT ON TABLE plan_approval_type TO ext_user;

GRANT SELECT ON TABLE plan_approval_type TO int_auditor;

GRANT SELECT ON TABLE plan_approval_type TO int_compliance;

GRANT SELECT ON TABLE plan_approval_type TO int_coordinator;

GRANT SELECT ON TABLE plan_approval_type TO int_finance;

GRANT SELECT ON TABLE plan_approval_type TO int_hr;

GRANT SELECT ON TABLE plan_approval_type TO int_manager;

GRANT SELECT ON TABLE plan_approval_type TO int_surveyor;

GRANT SELECT ON TABLE plan_approval_type TO int_sysadmin;

GRANT SELECT ON TABLE plan_approval_type TO int_training;

GRANT SELECT ON TABLE plan_approval_type TO int_viewer;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_auditor;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_compliance;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_coordinator;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_finance;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_hr;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_manager;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_surveyor;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_sysadmin;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_training;

GRANT SELECT ON TABLE ro_delegation_instrument TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS flag_case_authorization (
    id uuid DEFAULT uuidv7(),
    flag_code varchar(3) NOT NULL,
    ship_id uuid NOT NULL,
    auth_scope text DEFAULT 'certificate' NOT NULL,
    cert_code varchar(10),
    survey_catalog_id integer,
    plan_type_code text,
    operation_code text,
    reference_no text NOT NULL,
    effective_period tstzrange NOT NULL,
    max_validity_months integer,
    conditions_text text,
    source_document_id uuid,
    status text DEFAULT 'draft' NOT NULL,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    submitted_by uuid,
    submitted_at timestamptz,
    approved_by uuid,
    approved_at timestamptz,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT flag_case_authorization_pkey PRIMARY KEY (id),
    CONSTRAINT flag_case_auth_four_eyes_ck CHECK ((status <> ALL (ARRAY['active'::text, 'used'::text])) OR approved_by IS NOT NULL AND approved_at IS NOT NULL AND (submitted_by IS NULL OR approved_by <> submitted_by) AND (created_by IS NULL OR approved_by <> created_by)),
    CONSTRAINT flag_case_auth_period_ck CHECK (NOT isempty(effective_period)),
    CONSTRAINT flag_case_auth_target_ck CHECK (auth_scope = 'certificate'::text AND cert_code IS NOT NULL OR auth_scope = 'survey'::text AND survey_catalog_id IS NOT NULL OR auth_scope = 'plan'::text AND plan_type_code IS NOT NULL),
    CONSTRAINT flag_case_authorization_auth_scope_check CHECK (auth_scope IN ('certificate'::text, 'survey'::text, 'plan'::text)),
    CONSTRAINT flag_case_authorization_max_validity_months_check CHECK (max_validity_months IS NULL OR max_validity_months > 0),
    CONSTRAINT flag_case_authorization_operation_code_check CHECK (operation_code IS NULL OR (operation_code IN ('full_term'::text, 'short_term'::text, 'conditional'::text, 'endorse'::text, 'extend'::text, 'exemption'::text))),
    CONSTRAINT flag_case_authorization_status_check CHECK (status IN ('draft'::text, 'pending_review'::text, 'active'::text, 'used'::text, 'expired'::text, 'revoked'::text))
);

CREATE INDEX IF NOT EXISTS flag_case_auth_period_gist ON flag_case_authorization USING gist (effective_period);

CREATE INDEX IF NOT EXISTS flag_case_auth_ship_ix ON flag_case_authorization (ship_id, flag_code, auth_scope, status);

ALTER TABLE flag_case_authorization ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_case_auth_staff_read ON flag_case_authorization FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_authorization_evaluation (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    flag_code varchar(3) NOT NULL,
    eval_scope text DEFAULT 'certificate' NOT NULL,
    cert_code varchar(10),
    survey_catalog_id integer,
    plan_type_code text,
    convention_code text,
    operation_code text NOT NULL,
    decision text NOT NULL,
    auth_level text,
    document_outcome_code text,
    template_code varchar(10),
    max_validity_months integer,
    instrument_id uuid,
    instrument_version integer,
    case_authorization_id uuid,
    convention_applicability_id uuid,
    personnel_user_id uuid,
    personnel_authorized boolean,
    reason_code text NOT NULL,
    reason_detail text NOT NULL,
    input_snapshot_json jsonb DEFAULT '{}' NOT NULL,
    evaluated_at timestamptz DEFAULT now() NOT NULL,
    evaluated_by uuid,
    job_id uuid,
    certificate_line_id uuid,
    CONSTRAINT flag_authorization_evaluation_pkey PRIMARY KEY (id),
    CONSTRAINT flag_authorization_evaluation_case_authorization_id_fkey FOREIGN KEY (case_authorization_id) REFERENCES flag_case_authorization (id) ON DELETE SET NULL,
    CONSTRAINT flag_authorization_evaluation_decision_check CHECK (decision IN ('AUTHORIZED'::text, 'NOT_AUTHORIZED'::text, 'APPROVAL_REQUIRED'::text, 'UNDETERMINED'::text)),
    CONSTRAINT flag_authorization_evaluation_eval_scope_check CHECK (eval_scope IN ('certificate'::text, 'survey'::text, 'plan'::text))
);

CREATE INDEX IF NOT EXISTS flag_auth_eval_job_ix ON flag_authorization_evaluation (job_id) WHERE (job_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS flag_auth_eval_line_ix ON flag_authorization_evaluation (certificate_line_id) WHERE (certificate_line_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS flag_auth_eval_ship_ix ON flag_authorization_evaluation (ship_id, evaluated_at DESC);

ALTER TABLE flag_authorization_evaluation ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_auth_eval_staff_read ON flag_authorization_evaluation FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS external_admin_certificate (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    flag_code varchar(3) NOT NULL,
    cert_code varchar(10) NOT NULL,
    job_id uuid,
    certificate_line_id uuid,
    evaluation_id uuid,
    status text DEFAULT 'pending_submission' NOT NULL,
    submitted_at timestamptz,
    submitted_by uuid,
    submission_reference text,
    admin_response_at timestamptz,
    admin_certificate_no text,
    admin_issue_date date,
    admin_expiry_date date,
    admin_document_id uuid,
    linked_certificate_id uuid,
    notes text,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT external_admin_certificate_pkey PRIMARY KEY (id),
    CONSTRAINT external_admin_certificate_evaluation_id_fkey FOREIGN KEY (evaluation_id) REFERENCES flag_authorization_evaluation (id) ON DELETE SET NULL,
    CONSTRAINT external_admin_certificate_linked_certificate_id_fkey FOREIGN KEY (linked_certificate_id) REFERENCES certificate (id) ON DELETE SET NULL,
    CONSTRAINT external_admin_certificate_status_check CHECK (status IN ('pending_submission'::text, 'submitted_to_admin'::text, 'admin_issued'::text, 'admin_rejected'::text, 'cancelled'::text))
);

CREATE INDEX IF NOT EXISTS ext_admin_cert_flag_ix ON external_admin_certificate (flag_code, cert_code, status);

CREATE INDEX IF NOT EXISTS ext_admin_cert_line_ix ON external_admin_certificate (certificate_line_id) WHERE (certificate_line_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS ext_admin_cert_ship_ix ON external_admin_certificate (ship_id, status);

ALTER TABLE external_admin_certificate ENABLE ROW LEVEL SECURITY;

CREATE POLICY external_admin_cert_staff_read ON external_admin_certificate FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE external_admin_certificate
ADD CONSTRAINT external_admin_certificate_admin_document_id_fkey FOREIGN KEY (admin_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE external_admin_certificate
ADD CONSTRAINT external_admin_certificate_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES core.certificate_type (code) ON DELETE RESTRICT;

ALTER TABLE external_admin_certificate
ADD CONSTRAINT external_admin_certificate_created_by_fkey FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE external_admin_certificate
ADD CONSTRAINT external_admin_certificate_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES core.flag (code) ON DELETE RESTRICT;

ALTER TABLE external_admin_certificate
ADD CONSTRAINT external_admin_certificate_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

ALTER TABLE external_admin_certificate
ADD CONSTRAINT external_admin_certificate_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES iam.app_user (id);

ALTER TABLE external_admin_certificate
ADD CONSTRAINT external_admin_certificate_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES core.certificate_type (code) ON DELETE RESTRICT;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_convention_applicability_id_fkey FOREIGN KEY (convention_applicability_id) REFERENCES core.flag_convention_applicability (id) ON DELETE SET NULL;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_convention_code_fkey FOREIGN KEY (convention_code) REFERENCES core.maritime_convention (code) ON DELETE RESTRICT;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_document_outcome_code_fkey FOREIGN KEY (document_outcome_code) REFERENCES core.certificate_document_outcome (code) ON DELETE RESTRICT;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_evaluated_by_fkey FOREIGN KEY (evaluated_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES core.flag (code) ON DELETE RESTRICT;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_instrument_id_fkey FOREIGN KEY (instrument_id) REFERENCES core.ro_delegation_instrument (id) ON DELETE SET NULL;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_personnel_user_id_fkey FOREIGN KEY (personnel_user_id) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_plan_type_code_fkey FOREIGN KEY (plan_type_code) REFERENCES core.plan_approval_type (code) ON DELETE RESTRICT;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE RESTRICT;

ALTER TABLE flag_authorization_evaluation
ADD CONSTRAINT flag_authorization_evaluation_template_code_fkey FOREIGN KEY (template_code) REFERENCES core.certificate_template (code) ON DELETE SET NULL;

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES core.certificate_type (code) ON DELETE RESTRICT;

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_created_by_fkey FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES core.flag (code) ON DELETE RESTRICT;

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_plan_type_code_fkey FOREIGN KEY (plan_type_code) REFERENCES core.plan_approval_type (code) ON DELETE RESTRICT;

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_source_document_id_fkey FOREIGN KEY (source_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE RESTRICT;

ALTER TABLE flag_case_authorization
ADD CONSTRAINT flag_case_authorization_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER external_admin_cert_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON external_admin_certificate
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_auth_eval_immutable_tr
    BEFORE UPDATE OR DELETE ON flag_authorization_evaluation
    FOR EACH ROW
    EXECUTE FUNCTION private.block_flag_evaluation_mutation();

CREATE OR REPLACE TRIGGER flag_case_auth_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_case_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

ALTER TABLE certificate
ADD COLUMN document_outcome_code text CONSTRAINT certificate_doc_outcome_fk REFERENCES core.certificate_document_outcome (code);

ALTER TABLE certificate
ADD COLUMN delegation_evaluation_id uuid CONSTRAINT certificate_delegation_eval_fk REFERENCES flag_authorization_evaluation (id) ON DELETE SET NULL;

ALTER TABLE certificate
ADD COLUMN flag_code_at_issuance varchar(3) CONSTRAINT certificate_flag_at_issuance_fk REFERENCES core.flag (code);

GRANT SELECT ON TABLE external_admin_certificate TO int_auditor;

GRANT SELECT ON TABLE external_admin_certificate TO int_compliance;

GRANT SELECT ON TABLE external_admin_certificate TO int_coordinator;

GRANT SELECT ON TABLE external_admin_certificate TO int_finance;

GRANT SELECT ON TABLE external_admin_certificate TO int_hr;

GRANT SELECT ON TABLE external_admin_certificate TO int_manager;

GRANT SELECT ON TABLE external_admin_certificate TO int_surveyor;

GRANT SELECT ON TABLE external_admin_certificate TO int_sysadmin;

GRANT SELECT ON TABLE external_admin_certificate TO int_training;

GRANT SELECT ON TABLE external_admin_certificate TO int_viewer;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_auditor;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_compliance;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_coordinator;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_finance;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_hr;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_manager;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_surveyor;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_sysadmin;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_training;

GRANT SELECT ON TABLE flag_authorization_evaluation TO int_viewer;

GRANT SELECT ON TABLE flag_case_authorization TO int_auditor;

GRANT SELECT ON TABLE flag_case_authorization TO int_compliance;

GRANT SELECT ON TABLE flag_case_authorization TO int_coordinator;

GRANT SELECT ON TABLE flag_case_authorization TO int_finance;

GRANT SELECT ON TABLE flag_case_authorization TO int_hr;

GRANT SELECT ON TABLE flag_case_authorization TO int_manager;

GRANT SELECT ON TABLE flag_case_authorization TO int_surveyor;

GRANT SELECT ON TABLE flag_case_authorization TO int_sysadmin;

GRANT SELECT ON TABLE flag_case_authorization TO int_training;

GRANT SELECT ON TABLE flag_case_authorization TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE certificate_line
ADD COLUMN document_outcome_code text CONSTRAINT certificate_line_doc_outcome_fk REFERENCES core.certificate_document_outcome (code);

ALTER TABLE certificate_line
ADD COLUMN delegation_evaluation_id uuid CONSTRAINT certificate_line_delegation_eval_fk REFERENCES fleet.flag_authorization_evaluation (id) ON DELETE SET NULL;

ALTER TABLE certificate_line
ADD COLUMN flag_code_at_issuance varchar(3) CONSTRAINT certificate_line_flag_at_issuance_fk REFERENCES core.flag (code);

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION certificate_issuance_route_preview(
    p_ship_id uuid,
    p_cert_code text,
    p_operation_code text DEFAULT 'full_term',
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL,
    p_context jsonb DEFAULT '{}'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return private.resolve_certificate_issuance_policy(
    p_ship_id, p_cert_code, p_operation_code, p_effective_at,
    p_personnel_user_id, p_context, false
  );
end;
$$;

CREATE OR REPLACE FUNCTION external_admin_certificate_record_issuance(
    p_id uuid,
    p_admin_certificate_no text,
    p_admin_issue_date date,
    p_admin_expiry_date date DEFAULT NULL,
    p_admin_document_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.external_admin_certificate;
begin
  if v_role not in ('int_coordinator', 'int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.external_admin_certificate where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status not in ('pending_submission', 'submitted_to_admin') then
    raise exception 'invalid_state' using errcode = '22023';
  end if;

  if p_admin_document_id is not null then
    perform private.assert_clean_source_document(p_admin_document_id);
  end if;

  update fleet.external_admin_certificate
     set status = 'admin_issued',
         admin_response_at = now(),
         admin_certificate_no = p_admin_certificate_no,
         admin_issue_date = p_admin_issue_date,
         admin_expiry_date = p_admin_expiry_date,
         admin_document_id = p_admin_document_id,
         notes = coalesce(p_notes, notes),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'fleet.external_admin_certificate.issued', 'success', 'external_admin_certificate', p_id, null,
    format('Recorded Flag Administration %s certificate %s for flag %s', v_row.cert_code, p_admin_certificate_no, v_row.flag_code),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'cert_code', v_row.cert_code, 'admin_certificate_no', p_admin_certificate_no)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION external_admin_certificate_submit(
    p_id uuid,
    p_submission_reference text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.external_admin_certificate;
begin
  if v_role not in ('int_coordinator', 'int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.external_admin_certificate where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_submission' then
    raise exception 'invalid_state: only pending_submission records can be submitted' using errcode = '22023';
  end if;

  update fleet.external_admin_certificate
     set status = 'submitted_to_admin',
         submitted_at = now(),
         submitted_by = v_uid,
         submission_reference = p_submission_reference,
         notes = coalesce(p_notes, notes),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'fleet.external_admin_certificate.submitted', 'success', 'external_admin_certificate', p_id, null,
    format('Submitted %s survey recommendation to flag %s (ref %s)', v_row.cert_code, v_row.flag_code, p_submission_reference),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'cert_code', v_row.cert_code)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_case_authorization_approve(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.flag_case_authorization;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.flag_case_authorization where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update fleet.flag_case_authorization
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.case_authorization.approved', 'success', 'flag_case_authorization', p_id, null,
    format('Approved case-by-case flag authorization %s for ship %s', v_row.reference_no, v_row.ship_id),
    jsonb_build_object('ship_id', v_row.ship_id, 'flag_code', v_row.flag_code, 'auth_scope', v_row.auth_scope)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_case_authorization_create(
    p_ship_id uuid,
    p_auth_scope text,
    p_reference_no text,
    p_cert_code text DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_plan_type_code text DEFAULT NULL,
    p_operation_code text DEFAULT NULL,
    p_effective_from timestamptz DEFAULT now(),
    p_effective_to timestamptz DEFAULT NULL,
    p_max_validity_months integer DEFAULT NULL,
    p_conditions_text text DEFAULT NULL,
    p_source_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_flag_code varchar(3);
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select flag_code into v_flag_code from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  insert into fleet.flag_case_authorization (
    flag_code, ship_id, auth_scope, cert_code, survey_catalog_id, plan_type_code,
    operation_code, reference_no, effective_period, max_validity_months,
    conditions_text, source_document_id, status, created_by, updated_by
  ) values (
    v_flag_code, p_ship_id, p_auth_scope, p_cert_code, p_survey_catalog_id, p_plan_type_code,
    p_operation_code, p_reference_no,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_max_validity_months, p_conditions_text, p_source_document_id, 'draft', v_uid, v_uid
  ) returning id into v_id;

  perform private.emit_event(
    'flag.case_authorization.created', 'success', 'flag_case_authorization', v_id, null,
    format('Created case-by-case %s flag authorization %s for ship %s', p_auth_scope, p_reference_no, p_ship_id),
    jsonb_build_object('ship_id', p_ship_id, 'flag_code', v_flag_code, 'auth_scope', p_auth_scope, 'reference_no', p_reference_no)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_case_authorization_submit(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.flag_case_authorization;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from fleet.flag_case_authorization where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update fleet.flag_case_authorization
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_cert_matrix_upsert(
    p_instrument_id uuid,
    p_cert_code text,
    p_document_outcome_code text DEFAULT 'CONVENTION_CERT',
    p_full_term_auth text DEFAULT 'none',
    p_short_term_auth text DEFAULT 'none',
    p_conditional_auth text DEFAULT 'none',
    p_endorse_auth text DEFAULT 'none',
    p_extend_auth text DEFAULT 'none',
    p_exemption_auth text DEFAULT 'none',
    p_convention_code text DEFAULT NULL,
    p_template_code text DEFAULT NULL,
    p_max_validity_months integer DEFAULT NULL,
    p_ship_type_iacs text DEFAULT NULL,
    p_min_gt numeric DEFAULT NULL,
    p_max_gt numeric DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if p_full_term_auth = 'none'
     and p_short_term_auth = 'none'
     and p_conditional_auth = 'none'
     and p_endorse_auth = 'none'
     and p_extend_auth = 'none'
     and p_exemption_auth = 'none'
  then
    delete from core.flag_cert_matrix
     where instrument_id = p_instrument_id
       and cert_code = p_cert_code;
    return null;
  end if;

  insert into core.flag_cert_matrix (
    instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
    full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
    template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
    created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_cert_code, p_convention_code, p_document_outcome_code,
    p_full_term_auth, p_short_term_auth, p_conditional_auth, p_endorse_auth, p_extend_auth, p_exemption_auth,
    p_template_code, p_max_validity_months, p_ship_type_iacs, p_min_gt, p_max_gt, p_notes,
    v_uid, v_uid
  )
  on conflict (instrument_id, cert_code) do update
    set convention_code = excluded.convention_code,
        document_outcome_code = excluded.document_outcome_code,
        full_term_auth = excluded.full_term_auth,
        short_term_auth = excluded.short_term_auth,
        conditional_auth = excluded.conditional_auth,
        endorse_auth = excluded.endorse_auth,
        extend_auth = excluded.extend_auth,
        exemption_auth = excluded.exemption_auth,
        template_code = excluded.template_code,
        max_validity_months = excluded.max_validity_months,
        ship_type_iacs = excluded.ship_type_iacs,
        min_gt = excluded.min_gt,
        max_gt = excluded.max_gt,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_cert_matrix_save_batch(
    p_instrument_id uuid,
    p_rows jsonb
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_cert_matrix_upsert(
      p_instrument_id,
      v_item->>'cert_code',
      coalesce(nullif(v_item->>'document_outcome_code', ''), 'CONVENTION_CERT'),
      coalesce(nullif(v_item->>'full_term_auth', ''), 'none'),
      coalesce(nullif(v_item->>'short_term_auth', ''), 'none'),
      coalesce(nullif(v_item->>'conditional_auth', ''), 'none'),
      coalesce(nullif(v_item->>'endorse_auth', ''), 'none'),
      coalesce(nullif(v_item->>'extend_auth', ''), 'none'),
      coalesce(nullif(v_item->>'exemption_auth', ''), 'none'),
      nullif(v_item->>'convention_code', ''),
      nullif(v_item->>'template_code', ''),
      nullif(v_item->>'max_validity_months', '')::integer,
      nullif(v_item->>'ship_type_iacs', ''),
      nullif(v_item->>'min_gt', '')::numeric,
      nullif(v_item->>'max_gt', '')::numeric,
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s certificate matrix rows for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'certificates', 'row_count', v_count)
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION flag_convention_applicability_approve(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.flag_convention_applicability;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.flag_convention_applicability where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review convention applicability can be approved' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  if v_row.supersedes_id is not null then
    update core.flag_convention_applicability
       set status = 'superseded',
           updated_by = v_uid,
           updated_at = now()
     where id = v_row.supersedes_id
       and status = 'active';
  end if;

  update core.flag_convention_applicability
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.convention_applicability.approved', 'success', 'flag_convention_applicability', p_id, null,
    format('Approved convention applicability for %s / %s (%s)', v_row.flag_code, v_row.convention_code, v_row.party_status),
    jsonb_build_object('flag_code', v_row.flag_code, 'convention_code', v_row.convention_code, 'party_status', v_row.party_status)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_convention_applicability_create(
    p_flag_code text,
    p_convention_code text,
    p_party_status text,
    p_effective_from timestamptz DEFAULT now(),
    p_effective_to timestamptz DEFAULT NULL,
    p_entry_into_force_date date DEFAULT NULL,
    p_domestic_legislation_ref text DEFAULT NULL,
    p_notes text DEFAULT NULL,
    p_source_document_id uuid DEFAULT NULL,
    p_supersedes_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_id uuid;
  v_version integer := 1;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: only compliance, manager, or sysadmin may manage convention applicability' using errcode = '42501';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  if p_supersedes_id is not null then
    select version_no + 1 into v_version from core.flag_convention_applicability where id = p_supersedes_id;
    v_version := coalesce(v_version, 1);
  end if;

  insert into core.flag_convention_applicability (
    flag_code, convention_code, party_status, entry_into_force_date,
    effective_period, domestic_legislation_ref, notes, source_document_id,
    status, version_no, supersedes_id, created_by, updated_by
  ) values (
    p_flag_code, p_convention_code, p_party_status, p_entry_into_force_date,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_domestic_legislation_ref, p_notes, p_source_document_id,
    'draft', v_version, p_supersedes_id, v_uid, v_uid
  ) returning id into v_id;

  perform private.emit_event(
    'flag.convention_applicability.created', 'success', 'flag_convention_applicability', v_id, null,
    format('Created convention applicability draft for %s / %s (%s)', p_flag_code, p_convention_code, p_party_status),
    jsonb_build_object('flag_code', p_flag_code, 'convention_code', p_convention_code, 'party_status', p_party_status)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_convention_applicability_submit(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.flag_convention_applicability;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.flag_convention_applicability where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state: only draft convention applicability can be submitted' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update core.flag_convention_applicability
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.convention_applicability.submitted', 'success', 'flag_convention_applicability', p_id, null,
    format('Submitted convention applicability for %s / %s', v_row.flag_code, v_row.convention_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'convention_code', v_row.convention_code)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_plan_matrix_upsert(
    p_instrument_id uuid,
    p_plan_type_code text,
    p_auth_level text DEFAULT 'none',
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if p_auth_level = 'none' then
    delete from core.flag_plan_matrix
     where instrument_id = p_instrument_id
       and plan_type_code = p_plan_type_code;
    return null;
  end if;

  insert into core.flag_plan_matrix (
    instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_plan_type_code, p_auth_level, p_notes, v_uid, v_uid
  )
  on conflict (instrument_id, plan_type_code) do update
    set auth_level = excluded.auth_level,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_plan_matrix_save_batch(
    p_instrument_id uuid,
    p_rows jsonb
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_plan_matrix_upsert(
      p_instrument_id,
      v_item->>'plan_type_code',
      coalesce(nullif(v_item->>'auth_level', ''), 'none'),
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s plan approval matrix rows for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'plans', 'row_count', v_count)
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION flag_survey_matrix_upsert(
    p_instrument_id uuid,
    p_survey_catalog_id integer,
    p_auth_level text DEFAULT 'none',
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_inst core.ro_delegation_instrument;
  v_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  if p_auth_level = 'none' then
    delete from core.flag_survey_matrix
     where instrument_id = p_instrument_id
       and survey_catalog_id = p_survey_catalog_id;
    return null;
  end if;

  insert into core.flag_survey_matrix (
    instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
  ) values (
    p_instrument_id, v_inst.flag_code, p_survey_catalog_id, p_auth_level, p_notes, v_uid, v_uid
  )
  on conflict (instrument_id, survey_catalog_id) do update
    set auth_level = excluded.auth_level,
        notes = excluded.notes,
        updated_by = v_uid,
        updated_at = now()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_survey_matrix_save_batch(
    p_instrument_id uuid,
    p_rows jsonb
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_inst core.ro_delegation_instrument;
  v_item jsonb;
  v_count integer := 0;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_inst from core.ro_delegation_instrument where id = p_instrument_id for update;
  if not found then
    raise exception 'not_found: delegation instrument not found' using errcode = 'P0002';
  end if;
  if v_inst.status <> 'draft' then
    raise exception 'invalid_state: matrix can only be edited while instrument is draft' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb))
  loop
    perform api.flag_survey_matrix_upsert(
      p_instrument_id,
      (v_item->>'survey_catalog_id')::integer,
      coalesce(nullif(v_item->>'auth_level', ''), 'none'),
      nullif(v_item->>'notes', '')
    );
    v_count := v_count + 1;
  end loop;

  perform private.emit_event(
    'flag.matrix.updated', 'success', 'ro_delegation_instrument', p_instrument_id, null,
    format('Saved %s survey matrix cells for flag %s (%s)', v_count, v_inst.flag_code, v_inst.reference_no),
    jsonb_build_object('flag_code', v_inst.flag_code, 'grid', 'surveys', 'row_count', v_count)
  );

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION plan_authorization_preview(
    p_ship_id uuid,
    p_plan_type_code text,
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return private.resolve_plan_authorization(
    p_ship_id, p_plan_type_code, p_effective_at, p_personnel_user_id
  );
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_approve(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review instruments can be approved' using errcode = '22023';
  end if;
  if v_uid is null or v_uid = v_row.created_by or v_uid = v_row.submitted_by then
    raise exception 'four_eyes_violation: approver must differ from creator and submitter' using errcode = '42501';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  if v_row.supersedes_id is not null then
    update core.ro_delegation_instrument
       set status = 'superseded',
           updated_by = v_uid,
           updated_at = now()
     where id = v_row.supersedes_id
       and status = 'active';
  end if;

  update core.ro_delegation_instrument
     set status = 'active',
         approved_by = v_uid,
         approved_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.approved', 'success', 'ro_delegation_instrument', p_id, null,
    format('Approved RO delegation instrument %s for flag %s', v_row.reference_no, v_row.flag_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_create(
    p_flag_code text,
    p_instrument_type text,
    p_reference_no text,
    p_title text,
    p_effective_from timestamptz DEFAULT now(),
    p_effective_to timestamptz DEFAULT NULL,
    p_signed_date date DEFAULT NULL,
    p_contact_name text DEFAULT NULL,
    p_contact_email text DEFAULT NULL,
    p_contact_phone text DEFAULT NULL,
    p_source_document_id uuid DEFAULT NULL,
    p_supersedes_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_id uuid;
  v_version integer := 1;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if p_source_document_id is not null then
    perform private.assert_clean_source_document(p_source_document_id);
  end if;

  if p_supersedes_id is not null then
    select version_no + 1 into v_version from core.ro_delegation_instrument where id = p_supersedes_id;
    v_version := coalesce(v_version, 1);
  end if;

  insert into core.ro_delegation_instrument (
    flag_code, instrument_type, reference_no, title, signed_date,
    effective_period, contact_name, contact_email, contact_phone,
    source_document_id, status, version_no, supersedes_id, created_by, updated_by
  ) values (
    p_flag_code, p_instrument_type, p_reference_no, p_title, p_signed_date,
    tstzrange(coalesce(p_effective_from, now()), p_effective_to, '[)'),
    p_contact_name, p_contact_email, p_contact_phone,
    p_source_document_id, 'draft', v_version, p_supersedes_id, v_uid, v_uid
  ) returning id into v_id;

  -- If superseding an existing instrument, clone its 3 matrices into the new draft
  if p_supersedes_id is not null then
    insert into core.flag_cert_matrix (
      instrument_id, flag_code, cert_code, convention_code, document_outcome_code,
      full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
      template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
      created_by, updated_by
    )
    select
      v_id, p_flag_code, cert_code, convention_code, document_outcome_code,
      full_term_auth, short_term_auth, conditional_auth, endorse_auth, extend_auth, exemption_auth,
      template_code, max_validity_months, ship_type_iacs, min_gt, max_gt, notes,
      v_uid, v_uid
    from core.flag_cert_matrix
    where instrument_id = p_supersedes_id;

    insert into core.flag_survey_matrix (
      instrument_id, flag_code, survey_catalog_id, auth_level, notes, created_by, updated_by
    )
    select
      v_id, p_flag_code, survey_catalog_id, auth_level, notes, v_uid, v_uid
    from core.flag_survey_matrix
    where instrument_id = p_supersedes_id;

    insert into core.flag_plan_matrix (
      instrument_id, flag_code, plan_type_code, auth_level, notes, created_by, updated_by
    )
    select
      v_id, p_flag_code, plan_type_code, auth_level, notes, v_uid, v_uid
    from core.flag_plan_matrix
    where instrument_id = p_supersedes_id;
  end if;

  perform private.emit_event(
    'flag.ro_instrument.created', 'success', 'ro_delegation_instrument', v_id, null,
    format('Created RO delegation instrument %s for flag %s', p_reference_no, p_flag_code),
    jsonb_build_object('flag_code', p_flag_code, 'reference_no', p_reference_no, 'instrument_type', p_instrument_type)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_submit(
    p_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'invalid_state: only draft instruments can be submitted' using errcode = '22023';
  end if;

  if v_row.source_document_id is not null then
    perform private.assert_clean_source_document(v_row.source_document_id);
  end if;

  update core.ro_delegation_instrument
     set status = 'pending_review',
         submitted_by = v_uid,
         submitted_at = now(),
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.submitted', 'success', 'ro_delegation_instrument', p_id, null,
    format('Submitted RO delegation instrument %s for flag %s', v_row.reference_no, v_row.flag_code),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no)
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION ro_delegation_instrument_suspend(
    p_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.ro_delegation_instrument;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'suspension_reason_required' using errcode = '22023';
  end if;

  select * into v_row from core.ro_delegation_instrument where id = p_id for update;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'active' then
    raise exception 'invalid_state: only active instruments can be suspended' using errcode = '22023';
  end if;

  update core.ro_delegation_instrument
     set status = 'suspended',
         suspension_reason = trim(p_reason),
         suspended_at = now(),
         suspended_by = v_uid,
         updated_by = v_uid,
         updated_at = now()
   where id = p_id;

  perform private.emit_event(
    'flag.ro_instrument.suspended', 'success', 'ro_delegation_instrument', p_id, null,
    format('Suspended RO delegation instrument %s for flag %s: %s', v_row.reference_no, v_row.flag_code, trim(p_reason)),
    jsonb_build_object('flag_code', v_row.flag_code, 'reference_no', v_row.reference_no, 'reason', trim(p_reason))
  );

  return p_id;
end;
$$;

CREATE OR REPLACE FUNCTION survey_authorization_preview(
    p_ship_id uuid,
    p_survey_catalog_id integer,
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return private.resolve_survey_authorization(
    p_ship_id, p_survey_catalog_id, p_effective_at, p_personnel_user_id
  );
end;
$$;

CREATE OR REPLACE VIEW certificate_document_outcomes WITH (security_invoker=true) AS
 SELECT code,
    name,
    description,
    is_statutory_certificate,
    creates_vessel_certificate,
    is_active
   FROM core.certificate_document_outcome
  WHERE is_active IS TRUE
  ORDER BY code;

CREATE OR REPLACE VIEW external_admin_certificates WITH (security_invoker=true) AS
 SELECT e.id,
    e.ship_id,
    s.name AS ship_name,
    s.imo_number,
    e.flag_code,
    f.name AS flag_name,
    e.cert_code,
    e.job_id,
    e.certificate_line_id,
    e.evaluation_id,
    e.status,
    e.submitted_at,
    e.submitted_by,
    e.submission_reference,
    e.admin_response_at,
    e.admin_certificate_no,
    e.admin_issue_date,
    e.admin_expiry_date,
    e.admin_document_id,
    e.linked_certificate_id,
    e.notes,
    e.created_at,
    e.updated_at
   FROM fleet.external_admin_certificate e
     JOIN fleet.ship s ON s.id = e.ship_id
     JOIN core.flag f ON f.code::text = e.flag_code::text;

CREATE OR REPLACE VIEW flag_authorization_evaluations WITH (security_invoker=true) AS
 SELECT ev.id,
    ev.ship_id,
    s.name AS ship_name,
    s.imo_number,
    ev.flag_code,
    ev.eval_scope,
    ev.cert_code,
    ev.survey_catalog_id,
    ev.plan_type_code,
    ev.convention_code,
    ev.operation_code,
    ev.decision,
    ev.auth_level,
    ev.document_outcome_code,
    ev.template_code,
    ev.max_validity_months,
    ev.instrument_id,
    ev.instrument_version,
    ev.case_authorization_id,
    ev.convention_applicability_id,
    ev.personnel_user_id,
    ev.personnel_authorized,
    ev.reason_code,
    ev.reason_detail,
    ev.evaluated_at,
    ev.evaluated_by,
    ev.job_id,
    ev.certificate_line_id
   FROM fleet.flag_authorization_evaluation ev
     JOIN fleet.ship s ON s.id = ev.ship_id;

CREATE OR REPLACE VIEW flag_case_authorizations WITH (security_invoker=true) AS
 SELECT a.id,
    a.flag_code,
    f.name AS flag_name,
    a.ship_id,
    s.name AS ship_name,
    s.imo_number,
    a.auth_scope,
    a.cert_code,
    a.survey_catalog_id,
    sc.code AS survey_catalog_code,
    sc.name AS survey_catalog_name,
    a.plan_type_code,
    pt.name AS plan_type_name,
    a.operation_code,
    a.reference_no,
    lower(a.effective_period) AS effective_from,
    upper(a.effective_period) AS effective_to,
    a.max_validity_months,
    a.conditions_text,
    a.source_document_id,
    a.status,
    a.created_by,
    a.created_at,
    a.submitted_by,
    a.submitted_at,
    a.approved_by,
    a.approved_at
   FROM fleet.flag_case_authorization a
     JOIN core.flag f ON f.code::text = a.flag_code::text
     JOIN fleet.ship s ON s.id = a.ship_id
     LEFT JOIN core.survey_audit_catalog sc ON sc.id = a.survey_catalog_id
     LEFT JOIN core.plan_approval_type pt ON pt.code = a.plan_type_code;

CREATE OR REPLACE VIEW flag_cert_matrices WITH (security_invoker=true) AS
 SELECT m.id,
    m.instrument_id,
    i.reference_no AS instrument_reference_no,
    i.status AS instrument_status,
    m.flag_code,
    m.cert_code,
    ct.description AS cert_description,
    COALESCE(m.convention_code, ct.convention_code) AS convention_code,
    m.document_outcome_code,
    o.name AS document_outcome_name,
    m.full_term_auth,
    m.short_term_auth,
    m.conditional_auth,
    m.endorse_auth,
    m.extend_auth,
    m.exemption_auth,
    m.template_code,
    m.max_validity_months,
    m.ship_type_iacs,
    m.min_gt,
    m.max_gt,
    m.notes,
    m.updated_at
   FROM core.flag_cert_matrix m
     JOIN core.ro_delegation_instrument i ON i.id = m.instrument_id
     JOIN core.certificate_type ct ON ct.code::text = m.cert_code::text
     JOIN core.certificate_document_outcome o ON o.code = m.document_outcome_code;

CREATE OR REPLACE VIEW flag_convention_applicabilities WITH (security_invoker=true) AS
 SELECT fca.id,
    fca.flag_code,
    f.name AS flag_name,
    fca.convention_code,
    mc.short_name AS convention_short_name,
    mc.name AS convention_name,
    fca.party_status,
    fca.entry_into_force_date,
    lower(fca.effective_period) AS effective_from,
    upper(fca.effective_period) AS effective_to,
    fca.domestic_legislation_ref,
    fca.notes,
    fca.source_document_id,
    fca.status,
    fca.version_no,
    fca.supersedes_id,
    fca.created_by,
    fca.created_at,
    fca.submitted_by,
    fca.submitted_at,
    fca.approved_by,
    fca.approved_at,
    fca.updated_at
   FROM core.flag_convention_applicability fca
     JOIN core.flag f ON f.code::text = fca.flag_code::text
     JOIN core.maritime_convention mc ON mc.code = fca.convention_code;

CREATE OR REPLACE VIEW flag_plan_matrices WITH (security_invoker=true) AS
 SELECT m.id,
    m.instrument_id,
    i.reference_no AS instrument_reference_no,
    i.status AS instrument_status,
    m.flag_code,
    m.plan_type_code,
    pt.name AS plan_type_name,
    pt.category AS plan_category,
    pt.certificate_type_code,
    pt.convention_code,
    m.auth_level,
    m.notes,
    m.updated_at
   FROM core.flag_plan_matrix m
     JOIN core.ro_delegation_instrument i ON i.id = m.instrument_id
     JOIN core.plan_approval_type pt ON pt.code = m.plan_type_code;

CREATE OR REPLACE VIEW flag_survey_matrices WITH (security_invoker=true) AS
 SELECT m.id,
    m.instrument_id,
    i.reference_no AS instrument_reference_no,
    i.status AS instrument_status,
    m.flag_code,
    m.survey_catalog_id,
    sc.code AS survey_catalog_code,
    sc.name AS survey_catalog_name,
    sc.certificate_type_code,
    sc.survey_audit_type_code,
    sc.item_kind,
    m.auth_level,
    m.notes,
    m.updated_at
   FROM core.flag_survey_matrix m
     JOIN core.ro_delegation_instrument i ON i.id = m.instrument_id
     JOIN core.survey_audit_catalog sc ON sc.id = m.survey_catalog_id;

CREATE OR REPLACE VIEW maritime_conventions WITH (security_invoker=true) AS
 SELECT code,
    name,
    short_name,
    imo_instrument,
    is_active
   FROM core.maritime_convention
  WHERE is_active IS TRUE
  ORDER BY code;

CREATE OR REPLACE VIEW plan_approval_types WITH (security_invoker=true) AS
 SELECT p.code,
    p.name,
    p.category,
    p.certificate_type_code,
    ct.description AS certificate_type_name,
    p.convention_code,
    p.description,
    p.is_active
   FROM core.plan_approval_type p
     JOIN core.certificate_type ct ON ct.code::text = p.certificate_type_code::text
  WHERE p.is_active IS TRUE
  ORDER BY p.category, p.certificate_type_code, p.code;

CREATE OR REPLACE VIEW ro_delegation_instruments WITH (security_invoker=true) AS
 SELECT i.id,
    i.flag_code,
    f.name AS flag_name,
    i.instrument_type,
    i.reference_no,
    i.title,
    i.signed_date,
    lower(i.effective_period) AS effective_from,
    upper(i.effective_period) AS effective_to,
    i.contact_name,
    i.contact_email,
    i.contact_phone,
    i.source_document_id,
    i.status,
    i.suspension_reason,
    i.suspended_at,
    i.suspended_by,
    i.version_no,
    i.supersedes_id,
    i.created_by,
    i.created_at,
    i.submitted_by,
    i.submitted_at,
    i.approved_by,
    i.approved_at,
    i.updated_at,
    ( SELECT count(*)::integer AS count
           FROM core.flag_cert_matrix cm
          WHERE cm.instrument_id = i.id) AS cert_matrix_count,
    ( SELECT count(*)::integer AS count
           FROM core.flag_survey_matrix sm
          WHERE sm.instrument_id = i.id) AS survey_matrix_count,
    ( SELECT count(*)::integer AS count
           FROM core.flag_plan_matrix pm
          WHERE pm.instrument_id = i.id) AS plan_matrix_count
   FROM core.ro_delegation_instrument i
     JOIN core.flag f ON f.code::text = i.flag_code::text;

REVOKE EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION external_admin_certificate_record_issuance(p_id uuid, p_admin_certificate_no text, p_admin_issue_date date, p_admin_expiry_date date, p_admin_document_id uuid, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION external_admin_certificate_submit(p_id uuid, p_submission_reference text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_case_authorization_approve(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_case_authorization_create(p_ship_id uuid, p_auth_scope text, p_reference_no text, p_cert_code text, p_survey_catalog_id integer, p_plan_type_code text, p_operation_code text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_max_validity_months integer, p_conditions_text text, p_source_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_case_authorization_submit(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_cert_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_cert_matrix_upsert(p_instrument_id uuid, p_cert_code text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_convention_code text, p_template_code text, p_max_validity_months integer, p_ship_type_iacs text, p_min_gt numeric, p_max_gt numeric, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_convention_applicability_approve(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_convention_applicability_create(p_flag_code text, p_convention_code text, p_party_status text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_entry_into_force_date date, p_domestic_legislation_ref text, p_notes text, p_source_document_id uuid, p_supersedes_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_convention_applicability_submit(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_plan_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_plan_matrix_upsert(p_instrument_id uuid, p_plan_type_code text, p_auth_level text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_survey_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_survey_matrix_upsert(p_instrument_id uuid, p_survey_catalog_id integer, p_auth_level text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_approve(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_create(p_flag_code text, p_instrument_type text, p_reference_no text, p_title text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_signed_date date, p_contact_name text, p_contact_email text, p_contact_phone text, p_source_document_id uuid, p_supersedes_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_submit(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ro_delegation_instrument_suspend(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) FROM PUBLIC;

CREATE OR REPLACE VIEW certificate_types WITH (security_invoker=true) AS
 SELECT code,
    description,
    convention_code
   FROM core.certificate_type
  ORDER BY description, code;

CREATE OR REPLACE FUNCTION survey_cycle_harmonise_apply(
    p_ship_id uuid,
    p_target_expiry_date date,
    p_include_class boolean DEFAULT true,
    p_basis_note text DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag core.flag;
  v_unaligned_cnt int := 0;
  v_start date;
  v_anniv_m smallint;
  v_anniv_d smallint;
  v_hssc_cycle_id uuid;
  v_class_cycle_id uuid;
  v_recomputed int := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager', 'int_compliance']);
  perform private.assert_authority('fleet.survey_audit.create');

  if p_target_expiry_date is null then
    raise exception 'target_expiry_date_required' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if p_expected_row_version is not null and v_ship.row_version <> p_expected_row_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, false) is not true then
    raise exception 'flag_not_hssc: flag % has not implemented the HSSC scheme', v_ship.flag_code
      using errcode = '22023';
  end if;

  -- V4 / E-04: Refuse to silently move windows for certificates whose actual expiry_date is not yet aligned
  select count(distinct c.id)::int into v_unaligned_cnt
    from fleet.certificate c
   where c.ship_id = p_ship_id
     and c.is_active is true
     and c.status = 'V'
     and (
       c.internal_category = 'ST'
       or (p_include_class is true and c.internal_category = 'CL')
     )
     and coalesce(c.cert_code, '') not in ('DOC', 'SMC', 'ISSC', 'MLC', 'ISMC', 'ISPSC', 'MLCC')
     and private.is_cert_hssc_eligible(v_ship.flag_code, c.cert_code, null) is true
     and c.expiry_date is distinct from p_target_expiry_date;

  if v_unaligned_cnt > 0 then
    raise exception 'certificate_not_harmonised: % statutory survey(s) belong to certificates whose expiry_date does not match %; issue/shorten certificates first',
      v_unaligned_cnt, p_target_expiry_date
      using errcode = '22023';
  end if;

  v_start := (p_target_expiry_date - interval '5 years')::date;
  v_anniv_m := extract(month from p_target_expiry_date)::smallint;
  v_anniv_d := extract(day from p_target_expiry_date)::smallint;

  perform private.set_change_context(coalesce(nullif(btrim(p_basis_note), ''), 'HSSC survey cycle harmonisation'));

  update fleet.survey_cycle
     set status = 'superseded',
         updated_by = private.uid()
   where ship_id = p_ship_id
     and status = 'active'
     and cycle_kind in ('hssc', 'certificate')
     and (certificate_id is null or certificate_id in (
       select c.id from fleet.certificate c
        where c.ship_id = p_ship_id
          and c.is_active is true
          and c.expiry_date = p_target_expiry_date
          and private.is_cert_hssc_eligible(v_ship.flag_code, c.cert_code, null) is true
     ));

  insert into fleet.survey_cycle (
    ship_id, cycle_kind, anniversary_month, anniversary_day,
    cycle_start_date, cycle_expiry_date, status, is_provisional, basis_note,
    created_by, updated_by
  ) values (
    p_ship_id, 'hssc', v_anniv_m, v_anniv_d,
    v_start, p_target_expiry_date, 'active', false,
    coalesce(nullif(btrim(p_basis_note), ''), 'Harmonised under IMO Res. A.1207(34)'),
    private.uid(), private.uid()
  ) returning id into v_hssc_cycle_id;

  update fleet.survey_audit sa
     set survey_cycle_id = v_hssc_cycle_id,
         updated_by = private.uid()
    from core.survey_audit_catalog sac
   where sa.ship_id = p_ship_id
     and sa.is_active is true
     and sa.survey_catalog_id = sac.id
     and sac.is_statutory is true
     and sac.item_kind = 'survey'
     and private.is_cert_hssc_eligible(
       v_ship.flag_code,
       coalesce(sa.certificate_type_code, sac.certificate_type_code),
       sac.code
     ) is true;

  if p_include_class is true then
    select id into v_class_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'class'
       and status = 'active'
     limit 1;

    if v_class_cycle_id is not null then
      update fleet.survey_cycle
         set anniversary_month = v_anniv_m,
             anniversary_day = v_anniv_d,
             cycle_start_date = v_start,
             cycle_expiry_date = p_target_expiry_date,
             harmonised_with_id = v_hssc_cycle_id,
             is_provisional = false,
             basis_note = 'Harmonised with HSSC cycle',
             updated_by = private.uid()
       where id = v_class_cycle_id;
    else
      insert into fleet.survey_cycle (
        ship_id, cycle_kind, anniversary_month, anniversary_day,
        cycle_start_date, cycle_expiry_date, harmonised_with_id, status, is_provisional, basis_note,
        created_by, updated_by
      ) values (
        p_ship_id, 'class', v_anniv_m, v_anniv_d,
        v_start, p_target_expiry_date, v_hssc_cycle_id, 'active', false, 'Harmonised with HSSC cycle',
        private.uid(), private.uid()
      ) returning id into v_class_cycle_id;
    end if;
  end if;

  v_recomputed := private.recompute_cycle_survey_windows(v_hssc_cycle_id, p_include_class);

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_rebased',
    v_hssc_cycle_id,
    null,
    'HSSC Res. A.1207(34) Harmonisation',
    null,
    jsonb_build_object(
      'hssc_cycle_id', v_hssc_cycle_id,
      'class_cycle_id', v_class_cycle_id,
      'target_expiry_date', p_target_expiry_date,
      'recomputed_surveys', v_recomputed
    )
  );

  return jsonb_build_object(
    'shipId', p_ship_id,
    'hsscCycleId', v_hssc_cycle_id,
    'classCycleId', v_class_cycle_id,
    'targetExpiryDate', p_target_expiry_date,
    'recomputedCount', v_recomputed
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_cycle_harmonise_preview(
    p_ship_id uuid,
    p_target_expiry_date date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag core.flag;
  v_target_expiry date;
  v_target_m smallint;
  v_target_d smallint;
  v_target_y int;
  v_items jsonb;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select * into v_flag from core.flag where code = v_ship.flag_code;
  if coalesce(v_flag.is_hssc, false) is not true then
    return jsonb_build_object(
      'eligible', false,
      'reason', 'flag_not_hssc',
      'shipId', p_ship_id,
      'flagCode', v_ship.flag_code,
      'flagName', v_flag.fullname,
      'items', '[]'::jsonb
    );
  end if;

  select coalesce(
    p_target_expiry_date,
    min(c.expiry_date) filter (where c.is_active is true and c.expiry_date is not null and c.expiry_date >= current_date),
    (current_date + interval '5 years')::date
  )
    into v_target_expiry
    from fleet.certificate c
   where c.ship_id = p_ship_id;

  v_target_m := extract(month from v_target_expiry)::smallint;
  v_target_d := extract(day from v_target_expiry)::smallint;
  v_target_y := extract(year from v_target_expiry)::int;

  -- V4: Compute resulting proposed windows and required certificate action per obligation
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'surveyAuditId', sa.id,
      'certificateId', sa.certificate_id,
      'description', sa.description,
      'certificateTypeCode', sa.certificate_type_code,
      'obligationKind', sa.obligation_kind,
      'certificateExpiryDate', c.expiry_date,
      'currentDueDate', sa.due_date,
      'currentWindowFrom', sa.window_from,
      'currentWindowTo', sa.window_to,
      'proposedAnniversaryMonth', v_target_m,
      'proposedAnniversaryDay', v_target_d,
      'proposedCycleExpiryDate', v_target_expiry,
      'proposedDueDate', case
        when sa.obligation_kind in ('renewal', 'audit_renewal') then v_target_expiry
        when sa.obligation_kind in ('intermediate', 'periodical') and coalesce(sac.window_rule, 'second_or_third_anniversary') = 'second_or_third_anniversary'
          then private.anniversary_in_year(v_target_m, v_target_d, v_target_y - 2)
        else private.anniversary_in_year(v_target_m, v_target_d, v_target_y - (5 - least(greatest(coalesce(sa.cycle_anniversary_index, 1), 1), 4)))
      end,
      'requiredCertificateAction', case
        when c.id is null then 'link_certificate'
        when c.expiry_date = v_target_expiry then 'already_aligned'
        when c.expiry_date > v_target_expiry then 'shorten_reissue'
        else 'early_renewal_i_14_b_iii'
      end
    ) order by sa.due_date nulls last, sa.description
  ), '[]'::jsonb)
    into v_items
    from fleet.survey_audit sa
    left join fleet.certificate c on c.id = sa.certificate_id
    left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
   where sa.ship_id = p_ship_id
     and sa.is_active is true
     and private.is_cert_hssc_eligible(
       v_ship.flag_code,
       coalesce(c.cert_code, sa.certificate_type_code, sac.certificate_type_code),
       sac.code
     ) is true;

  return jsonb_build_object(
    'eligible', true,
    'shipId', p_ship_id,
    'flagCode', v_ship.flag_code,
    'flagIsHssc', true,
    'targetExpiryDate', v_target_expiry,
    'targetAnniversaryMonth', v_target_m,
    'targetAnniversaryDay', v_target_d,
    'items', v_items
  );
end;
$$;

GRANT EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) TO int_auditor;

GRANT EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) TO int_coordinator;

GRANT EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) TO int_surveyor;

GRANT EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_issuance_route_preview(p_ship_id uuid, p_cert_code text, p_operation_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid, p_context jsonb) TO int_viewer;

GRANT EXECUTE ON FUNCTION external_admin_certificate_record_issuance(p_id uuid, p_admin_certificate_no text, p_admin_issue_date date, p_admin_expiry_date date, p_admin_document_id uuid, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION external_admin_certificate_record_issuance(p_id uuid, p_admin_certificate_no text, p_admin_issue_date date, p_admin_expiry_date date, p_admin_document_id uuid, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION external_admin_certificate_record_issuance(p_id uuid, p_admin_certificate_no text, p_admin_issue_date date, p_admin_expiry_date date, p_admin_document_id uuid, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION external_admin_certificate_record_issuance(p_id uuid, p_admin_certificate_no text, p_admin_issue_date date, p_admin_expiry_date date, p_admin_document_id uuid, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION external_admin_certificate_submit(p_id uuid, p_submission_reference text, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION external_admin_certificate_submit(p_id uuid, p_submission_reference text, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION external_admin_certificate_submit(p_id uuid, p_submission_reference text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION external_admin_certificate_submit(p_id uuid, p_submission_reference text, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_case_authorization_approve(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_case_authorization_approve(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_case_authorization_approve(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_case_authorization_create(p_ship_id uuid, p_auth_scope text, p_reference_no text, p_cert_code text, p_survey_catalog_id integer, p_plan_type_code text, p_operation_code text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_max_validity_months integer, p_conditions_text text, p_source_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_case_authorization_create(p_ship_id uuid, p_auth_scope text, p_reference_no text, p_cert_code text, p_survey_catalog_id integer, p_plan_type_code text, p_operation_code text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_max_validity_months integer, p_conditions_text text, p_source_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_case_authorization_create(p_ship_id uuid, p_auth_scope text, p_reference_no text, p_cert_code text, p_survey_catalog_id integer, p_plan_type_code text, p_operation_code text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_max_validity_months integer, p_conditions_text text, p_source_document_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_case_authorization_submit(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_case_authorization_submit(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_case_authorization_submit(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_cert_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_cert_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_cert_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_cert_matrix_upsert(p_instrument_id uuid, p_cert_code text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_convention_code text, p_template_code text, p_max_validity_months integer, p_ship_type_iacs text, p_min_gt numeric, p_max_gt numeric, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_cert_matrix_upsert(p_instrument_id uuid, p_cert_code text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_convention_code text, p_template_code text, p_max_validity_months integer, p_ship_type_iacs text, p_min_gt numeric, p_max_gt numeric, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_cert_matrix_upsert(p_instrument_id uuid, p_cert_code text, p_document_outcome_code text, p_full_term_auth text, p_short_term_auth text, p_conditional_auth text, p_endorse_auth text, p_extend_auth text, p_exemption_auth text, p_convention_code text, p_template_code text, p_max_validity_months integer, p_ship_type_iacs text, p_min_gt numeric, p_max_gt numeric, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_approve(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_approve(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_approve(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_create(p_flag_code text, p_convention_code text, p_party_status text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_entry_into_force_date date, p_domestic_legislation_ref text, p_notes text, p_source_document_id uuid, p_supersedes_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_create(p_flag_code text, p_convention_code text, p_party_status text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_entry_into_force_date date, p_domestic_legislation_ref text, p_notes text, p_source_document_id uuid, p_supersedes_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_create(p_flag_code text, p_convention_code text, p_party_status text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_entry_into_force_date date, p_domestic_legislation_ref text, p_notes text, p_source_document_id uuid, p_supersedes_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_submit(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_submit(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_convention_applicability_submit(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_plan_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_plan_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_plan_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_plan_matrix_upsert(p_instrument_id uuid, p_plan_type_code text, p_auth_level text, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_plan_matrix_upsert(p_instrument_id uuid, p_plan_type_code text, p_auth_level text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_plan_matrix_upsert(p_instrument_id uuid, p_plan_type_code text, p_auth_level text, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_survey_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_survey_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_survey_matrix_save_batch(p_instrument_id uuid, p_rows jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION flag_survey_matrix_upsert(p_instrument_id uuid, p_survey_catalog_id integer, p_auth_level text, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_survey_matrix_upsert(p_instrument_id uuid, p_survey_catalog_id integer, p_auth_level text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION flag_survey_matrix_upsert(p_instrument_id uuid, p_survey_catalog_id integer, p_auth_level text, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION plan_authorization_preview(p_ship_id uuid, p_plan_type_code text, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_approve(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_approve(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_approve(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_create(p_flag_code text, p_instrument_type text, p_reference_no text, p_title text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_signed_date date, p_contact_name text, p_contact_email text, p_contact_phone text, p_source_document_id uuid, p_supersedes_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_create(p_flag_code text, p_instrument_type text, p_reference_no text, p_title text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_signed_date date, p_contact_name text, p_contact_email text, p_contact_phone text, p_source_document_id uuid, p_supersedes_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_create(p_flag_code text, p_instrument_type text, p_reference_no text, p_title text, p_effective_from timestamp with time zone, p_effective_to timestamp with time zone, p_signed_date date, p_contact_name text, p_contact_email text, p_contact_phone text, p_source_document_id uuid, p_supersedes_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_submit(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_submit(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_submit(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_suspend(p_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_suspend(p_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ro_delegation_instrument_suspend(p_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION survey_authorization_preview(p_ship_id uuid, p_survey_catalog_id integer, p_effective_at timestamp with time zone, p_personnel_user_id uuid) TO int_viewer;

GRANT SELECT ON TABLE certificate_document_outcomes TO ext_user;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_auditor;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_compliance;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_coordinator;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_finance;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_hr;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_manager;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_surveyor;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_sysadmin;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_training;

GRANT SELECT ON TABLE certificate_document_outcomes TO int_viewer;

GRANT SELECT ON TABLE external_admin_certificates TO int_auditor;

GRANT SELECT ON TABLE external_admin_certificates TO int_compliance;

GRANT SELECT ON TABLE external_admin_certificates TO int_coordinator;

GRANT SELECT ON TABLE external_admin_certificates TO int_finance;

GRANT SELECT ON TABLE external_admin_certificates TO int_hr;

GRANT SELECT ON TABLE external_admin_certificates TO int_manager;

GRANT SELECT ON TABLE external_admin_certificates TO int_surveyor;

GRANT SELECT ON TABLE external_admin_certificates TO int_sysadmin;

GRANT SELECT ON TABLE external_admin_certificates TO int_training;

GRANT SELECT ON TABLE external_admin_certificates TO int_viewer;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_auditor;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_compliance;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_coordinator;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_finance;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_hr;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_manager;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_surveyor;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_sysadmin;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_training;

GRANT SELECT ON TABLE flag_authorization_evaluations TO int_viewer;

GRANT SELECT ON TABLE flag_case_authorizations TO int_auditor;

GRANT SELECT ON TABLE flag_case_authorizations TO int_compliance;

GRANT SELECT ON TABLE flag_case_authorizations TO int_coordinator;

GRANT SELECT ON TABLE flag_case_authorizations TO int_finance;

GRANT SELECT ON TABLE flag_case_authorizations TO int_hr;

GRANT SELECT ON TABLE flag_case_authorizations TO int_manager;

GRANT SELECT ON TABLE flag_case_authorizations TO int_surveyor;

GRANT SELECT ON TABLE flag_case_authorizations TO int_sysadmin;

GRANT SELECT ON TABLE flag_case_authorizations TO int_training;

GRANT SELECT ON TABLE flag_case_authorizations TO int_viewer;

GRANT SELECT ON TABLE flag_cert_matrices TO int_auditor;

GRANT SELECT ON TABLE flag_cert_matrices TO int_compliance;

GRANT SELECT ON TABLE flag_cert_matrices TO int_coordinator;

GRANT SELECT ON TABLE flag_cert_matrices TO int_finance;

GRANT SELECT ON TABLE flag_cert_matrices TO int_hr;

GRANT SELECT ON TABLE flag_cert_matrices TO int_manager;

GRANT SELECT ON TABLE flag_cert_matrices TO int_surveyor;

GRANT SELECT ON TABLE flag_cert_matrices TO int_sysadmin;

GRANT SELECT ON TABLE flag_cert_matrices TO int_training;

GRANT SELECT ON TABLE flag_cert_matrices TO int_viewer;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_auditor;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_compliance;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_coordinator;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_finance;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_hr;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_manager;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_surveyor;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_sysadmin;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_training;

GRANT SELECT ON TABLE flag_convention_applicabilities TO int_viewer;

GRANT SELECT ON TABLE flag_plan_matrices TO int_auditor;

GRANT SELECT ON TABLE flag_plan_matrices TO int_compliance;

GRANT SELECT ON TABLE flag_plan_matrices TO int_coordinator;

GRANT SELECT ON TABLE flag_plan_matrices TO int_finance;

GRANT SELECT ON TABLE flag_plan_matrices TO int_hr;

GRANT SELECT ON TABLE flag_plan_matrices TO int_manager;

GRANT SELECT ON TABLE flag_plan_matrices TO int_surveyor;

GRANT SELECT ON TABLE flag_plan_matrices TO int_sysadmin;

GRANT SELECT ON TABLE flag_plan_matrices TO int_training;

GRANT SELECT ON TABLE flag_plan_matrices TO int_viewer;

GRANT SELECT ON TABLE flag_survey_matrices TO int_auditor;

GRANT SELECT ON TABLE flag_survey_matrices TO int_compliance;

GRANT SELECT ON TABLE flag_survey_matrices TO int_coordinator;

GRANT SELECT ON TABLE flag_survey_matrices TO int_finance;

GRANT SELECT ON TABLE flag_survey_matrices TO int_hr;

GRANT SELECT ON TABLE flag_survey_matrices TO int_manager;

GRANT SELECT ON TABLE flag_survey_matrices TO int_surveyor;

GRANT SELECT ON TABLE flag_survey_matrices TO int_sysadmin;

GRANT SELECT ON TABLE flag_survey_matrices TO int_training;

GRANT SELECT ON TABLE flag_survey_matrices TO int_viewer;

GRANT SELECT ON TABLE maritime_conventions TO ext_user;

GRANT SELECT ON TABLE maritime_conventions TO int_auditor;

GRANT SELECT ON TABLE maritime_conventions TO int_compliance;

GRANT SELECT ON TABLE maritime_conventions TO int_coordinator;

GRANT SELECT ON TABLE maritime_conventions TO int_finance;

GRANT SELECT ON TABLE maritime_conventions TO int_hr;

GRANT SELECT ON TABLE maritime_conventions TO int_manager;

GRANT SELECT ON TABLE maritime_conventions TO int_surveyor;

GRANT SELECT ON TABLE maritime_conventions TO int_sysadmin;

GRANT SELECT ON TABLE maritime_conventions TO int_training;

GRANT SELECT ON TABLE maritime_conventions TO int_viewer;

GRANT SELECT ON TABLE plan_approval_types TO ext_user;

GRANT SELECT ON TABLE plan_approval_types TO int_auditor;

GRANT SELECT ON TABLE plan_approval_types TO int_compliance;

GRANT SELECT ON TABLE plan_approval_types TO int_coordinator;

GRANT SELECT ON TABLE plan_approval_types TO int_finance;

GRANT SELECT ON TABLE plan_approval_types TO int_hr;

GRANT SELECT ON TABLE plan_approval_types TO int_manager;

GRANT SELECT ON TABLE plan_approval_types TO int_surveyor;

GRANT SELECT ON TABLE plan_approval_types TO int_sysadmin;

GRANT SELECT ON TABLE plan_approval_types TO int_training;

GRANT SELECT ON TABLE plan_approval_types TO int_viewer;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_auditor;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_compliance;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_coordinator;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_finance;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_hr;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_manager;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_surveyor;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_sysadmin;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_training;

GRANT SELECT ON TABLE ro_delegation_instruments TO int_viewer;

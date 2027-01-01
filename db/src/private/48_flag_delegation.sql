-- =============================================================================
-- ADR-0041: Flag Delegation 3-Grid Authorization Matrix
-- Private resolvers (certificate, survey, plan), immutability guard,
-- clean-document guard, and immutable evaluation ledger writer.
-- =============================================================================

create function private.block_flag_evaluation_mutation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'immutable_evaluation_ledger: fleet.flag_authorization_evaluation rows cannot be updated or deleted'
    using errcode = '42501';
end;
$$;
revoke all on function private.block_flag_evaluation_mutation() from public;

create function private.assert_clean_source_document(p_document_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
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
revoke all on function private.assert_clean_source_document(uuid) from public;

-- Map survey.certificate_line action/validity/category to a matrix operation key.
create function private.map_certificate_line_operation(
  p_action_code text,
  p_validity_type text,
  p_category text default null
)
returns text
language sql
immutable
as $$
  select case
    when p_action_code in ('EN', 'S') then 'endorse'
    when p_action_code = 'EX' then 'extend'
    when p_validity_type = 'C' then 'conditional'
    when p_validity_type in ('I', 'S') then 'short_term'
    else 'full_term'
  end;
$$;
revoke all on function private.map_certificate_line_operation(text, text, text) from public;

-- Validate canonical certificate matrix operation codes (strict; no legacy aliases).
create function private.normalize_cert_matrix_operation(p_operation_code text)
returns text
language plpgsql
immutable
as $$
begin
  if p_operation_code in ('full_term', 'short_term', 'conditional', 'endorse', 'extend', 'exemption') then
    return p_operation_code;
  end if;
  raise exception 'invalid_operation_code' using errcode = '22023';
end;
$$;
revoke all on function private.normalize_cert_matrix_operation(text) from public;

-- Check individual personnel flag authorization (qual.flag_authorization),
-- enforcing scope_codes when non-empty (empty scope_codes = all statutory scopes for the flag).
create function private.check_personnel_flag_authorization(
  p_personnel_user_id uuid,
  p_flag_code text,
  p_effective_at timestamptz,
  p_scope_code text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from qual.flag_authorization fa
     where fa.user_id = p_personnel_user_id
       and fa.authority_kind = 'flag_state'
       and fa.flag_code = upper(trim(p_flag_code))
       and fa.status = 'active'
       and fa.revoked_at is null
       and fa.valid @> p_effective_at
       and (
         cardinality(fa.scope_codes) = 0
         or nullif(upper(trim(coalesce(p_scope_code, ''))), '') is null
         or upper(trim(p_scope_code)) = any(fa.scope_codes)
         or exists (
           select 1
             from qual.matrix_row mr
            where mr.active
              and mr.code = any(fa.scope_codes)
              and (
                upper(coalesce(mr.certificate_type_code, '')) = upper(trim(p_scope_code))
                or upper(trim(p_scope_code)) = any(mr.survey_catalog_codes)
              )
         )
       )
  );
$$;
revoke all on function private.check_personnel_flag_authorization(uuid, text, timestamptz, text) from public;

-- =============================================================================
-- 1. Certificate Authorization Resolver (Grid 1: core.flag_cert_matrix)
-- =============================================================================
create function private.resolve_certificate_issuance_policy(
  p_ship_id uuid,
  p_cert_code text,
  p_operation_code text,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null,
  p_context jsonb default '{}'::jsonb,
  p_lock_for_share boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function private.resolve_certificate_issuance_policy(uuid, text, text, timestamptz, uuid, jsonb, boolean) from public;

-- =============================================================================
-- 2. Survey & Audit Authorization Resolver (Grid 2: core.flag_survey_matrix)
-- =============================================================================
create function private.resolve_survey_authorization(
  p_ship_id uuid,
  p_survey_catalog_id integer,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function private.resolve_survey_authorization(uuid, integer, timestamptz, uuid) from public;

-- =============================================================================
-- 3. Drawings / Plan Approval Authorization Resolver (Grid 3: core.flag_plan_matrix)
-- =============================================================================
create function private.resolve_plan_authorization(
  p_ship_id uuid,
  p_plan_type_code text,
  p_effective_at timestamptz default now(),
  p_personnel_user_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function private.resolve_plan_authorization(uuid, text, timestamptz, uuid) from public;

-- =============================================================================
-- 4. Immutable Evaluation Ledger Recorder
-- =============================================================================
create function private.record_flag_authorization_evaluation(
  p_eval jsonb,
  p_job_id uuid default null,
  p_certificate_line_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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
revoke all on function private.record_flag_authorization_evaluation(jsonb, uuid, uuid) from public;

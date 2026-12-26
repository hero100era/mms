-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE VIEW classification_societies WITH (security_invoker=true) AS
 SELECT code,
    name,
    is_own_society
   FROM core.classification_society
  ORDER BY name, code;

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
      'vesselTypeIacs', v_ship.type_iacs,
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
      'issueDate', coalesce(v_line.issued_onboard_at::date, current_date),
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

CREATE OR REPLACE FUNCTION certificate_verify_public(
    p_utn text,
    p_imo_number text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_utn text := upper(btrim(coalesce(p_utn, '')));
  v_imo text := regexp_replace(coalesce(p_imo_number, ''), '[^0-9]', '', 'g');
  v_cert fleet.certificate;
  v_ship fleet.ship;
  v_flag core.flag;
  v_ct core.certificate_type;
  v_vt core.certificate_validity_type;
  v_cs core.certificate_status;
  v_superseded_utn text;
  v_endorsements jsonb;
begin
  if v_utn = '' or length(v_utn) > 64 then
    return jsonb_build_object('found', false);
  end if;

  -- EC-12: Only verify certificates that have a recorded signed PDF digest.
  select * into v_cert
    from fleet.certificate
   where utn = v_utn
     and pdf_sha256 is not null;
  if not found then
    -- EC-2/EC-12/EC-17: Also verify onboard-issued certificate lines prior to office report release,
    -- requiring a recorded signed PDF digest + timestamp and reporting withdrawn/superseded lines
    -- explicitly instead of returning not found.
    declare
      v_line survey.certificate_line;
      v_job survey.job;
      v_line_valid boolean;
      v_line_status text;
      v_line_status_label text;
      v_line_superseded_utn text;
    begin
      select * into v_line
        from survey.certificate_line
       where utn = v_utn
         and pdf_sha256 is not null
         and signed_at is not null
         and (onboard_locked_at is not null or posted_report_id is not null)
       limit 1;
      if not found then
        return jsonb_build_object('found', false);
      end if;
      select * into v_job from survey.job where id = v_line.job_id;
      if v_job.ship_id is not null then
        select * into v_ship from fleet.ship where id = v_job.ship_id;
      end if;
      if v_imo <> '' and (v_ship.imo_number is null or regexp_replace(v_ship.imo_number, '[^0-9]', '', 'g') <> v_imo) then
        return jsonb_build_object('found', false);
      end if;
      select * into v_flag from core.flag where code = v_ship.flag_code;
      select * into v_ct from core.certificate_type where code = v_line.cert_code;
      select * into v_vt from core.certificate_validity_type where code = v_line.validity_type;
      if v_line.line_status = 'superseded' then
        select cl2.utn into v_line_superseded_utn
          from survey.certificate_line cl2
         where cl2.supersedes_line_id = v_line.id
           and cl2.pdf_sha256 is not null
         order by cl2.created_at desc
         limit 1;
        v_line_valid := false;
        v_line_status := 'W';
        v_line_status_label := 'Superseded';
      elsif v_line.line_status = 'withdrawn' then
        v_line_valid := false;
        v_line_status := 'W';
        v_line_status_label := 'Withdrawn';
      else
        v_line_valid := (v_line.expiry_date is null or coalesce(v_line.extended_date, v_line.expiry_date) >= current_date);
        v_line_status := 'V';
        v_line_status_label := case when v_line_valid then 'Issued on board – pending office release' else 'Expired' end;
      end if;
      if v_imo = '' then
        return jsonb_build_object(
          'found', true,
          'utn', v_line.utn,
          'status', v_line_status,
          'statusLabel', v_line_status_label,
          'issuanceStage', 'onboard_pending_release',
          'isValid', v_line_valid,
          'certCode', v_line.cert_code,
          'issuingSocietyCode', private.own_society_code(),
          'pdfSha256', v_line.pdf_sha256,
          'signedAt', v_line.signed_at,
          'signatureLevel', v_line.signature_level,
          'supersededByUtn', v_line_superseded_utn,
          'detailsRestricted', true
        );
      end if;
      return jsonb_build_object(
        'found', true,
        'utn', v_line.utn,
        'certificateNo', v_line.certificate_no,
        'version', v_line.version,
        'status', v_line_status,
        'statusLabel', v_line_status_label,
        'issuanceStage', 'onboard_pending_release',
        'isValid', v_line_valid,
        'certCode', v_line.cert_code,
        'certTypeName', coalesce(v_ct.description, v_line.cert_code),
        'validityType', v_line.validity_type,
        'validityTypeName', coalesce(v_vt.name, v_line.validity_type),
        'issuingSocietyCode', private.own_society_code(),
        'shipName', coalesce(v_line.data_snapshot->'ship'->>'name', v_ship.name),
        'imoNumber', coalesce(v_line.data_snapshot->'ship'->>'imoNumber', v_ship.imo_number),
        'flagCode', v_ship.flag_code,
        'flagName', coalesce(v_flag.fullname, v_flag.name, v_ship.flag_code),
        'issueDate', coalesce(v_line.issued_onboard_at::date, v_line.signed_at::date),
        'expiryDate', v_line.expiry_date,
        'extendedDate', v_line.extended_date,
        'placeOfIssue', v_line.place_of_issue,
        'pdfSha256', v_line.pdf_sha256,
        'signedAt', v_line.signed_at,
        'signatureLevel', v_line.signature_level,
        'supersededByUtn', v_line_superseded_utn,
        'endorsements', '[]'::jsonb
      );
    end;
  end if;

  if v_cert.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_cert.ship_id;
  end if;

  if v_imo <> '' and (v_ship.imo_number is null or regexp_replace(v_ship.imo_number, '[^0-9]', '', 'g') <> v_imo) then
    return jsonb_build_object('found', false);
  end if;

  select * into v_flag from core.flag where code = coalesce(v_cert.flag_code_at_issuance, v_ship.flag_code);
  select * into v_ct from core.certificate_type where code = v_cert.cert_code;
  select * into v_vt from core.certificate_validity_type where code = v_cert.validity_type;
  select * into v_cs from core.certificate_status where code = v_cert.status;

  if v_cert.superseded_by_id is not null then
    select utn into v_superseded_utn from fleet.certificate where id = v_cert.superseded_by_id;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'kind', ce.endorsement_kind,
    'anniversaryIndex', ce.anniversary_index,
    'endorsedDate', ce.endorsed_date,
    'placeEndorsed', ce.place_endorsed
  ) order by ce.anniversary_index nulls last, ce.endorsed_date), '[]'::jsonb)
    into v_endorsements
    from fleet.certificate_endorsement ce
   where ce.certificate_id = v_cert.id;

  -- CE-6: Omit raw signerSubject; require IMO number match to disclose vessel particulars.
  if v_imo = '' then
    return jsonb_build_object(
      'found', true,
      'utn', v_cert.utn,
      'status', v_cert.status,
      'statusLabel', case
        when v_cert.superseded_by_id is not null then 'Superseded'
        when v_cert.status = 'V' and v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date then 'Expired'
        else coalesce(v_cs.name, v_cert.status)
      end,
      'isValid', (
        v_cert.status = 'V'
        and v_cert.is_active is true
        and v_cert.superseded_by_id is null
        and (v_cert.expiry_date is null or coalesce(v_cert.extended_date, v_cert.expiry_date) >= current_date)
      ),
      'certCode', v_cert.cert_code,
      'issuingSocietyCode', v_cert.issuing_society_code,
      'pdfSha256', v_cert.pdf_sha256,
      'signedAt', v_cert.signed_at,
      'signatureLevel', v_cert.signature_level,
      'supersededByUtn', v_superseded_utn,
      'detailsRestricted', true
    );
  end if;

  return jsonb_build_object(
    'found', true,
    'utn', v_cert.utn,
    'certificateNo', v_cert.certificate_no,
    'version', v_cert.version,
    'status', v_cert.status,
    'statusLabel', case
      when v_cert.superseded_by_id is not null then 'Superseded'
      when v_cert.status = 'V' and v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date then 'Expired'
      else coalesce(v_cs.name, v_cert.status)
    end,
    'isValid', (
      v_cert.status = 'V'
      and v_cert.is_active is true
      and v_cert.superseded_by_id is null
      and (v_cert.expiry_date is null or coalesce(v_cert.extended_date, v_cert.expiry_date) >= current_date)
    ),
    'certCode', v_cert.cert_code,
    'certTypeName', coalesce(v_ct.description, v_cert.cert_code),
    'validityType', v_cert.validity_type,
    'validityTypeName', coalesce(v_vt.name, v_cert.validity_type),
    'issuingSocietyCode', v_cert.issuing_society_code,
    'shipName', coalesce(v_cert.data_snapshot->'ship'->>'name', v_ship.name),
    'imoNumber', coalesce(v_cert.data_snapshot->'ship'->>'imoNumber', v_ship.imo_number),
    'flagCode', coalesce(v_cert.flag_code_at_issuance, v_ship.flag_code),
    'flagName', coalesce(v_flag.fullname, v_flag.name, v_cert.flag_code_at_issuance, v_ship.flag_code),
    'issueDate', v_cert.issue_date,
    'expiryDate', v_cert.expiry_date,
    'extendedDate', v_cert.extended_date,
    'placeOfIssue', v_cert.place_of_issue,
    'pdfSha256', v_cert.pdf_sha256,
    'signedAt', v_cert.signed_at,
    'signatureLevel', v_cert.signature_level,
    'supersededByUtn', v_superseded_utn,
    'endorsements', v_endorsements
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_certificate_create(
    p_ship_id uuid,
    p_cert_code text,
    p_issue_date date,
    p_issuing_society_code text DEFAULT 'CCS',
    p_status text DEFAULT 'V',
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT 'IC',
    p_internal_category text DEFAULT 'ST',
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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
  v_ship fleet.ship;
  v_cert_desc text;
  v_desc text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('certificate.issue');

  -- F-07: Direct registration is for external-society onboarding only.
  -- MMS statutory/class certificates must be issued exclusively through ADR-0039 four-eyes report release.
  if upper(coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS')) = upper(private.own_society_code()) then
    raise exception 'rina_certificate_requires_released_report' using errcode = '42501';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;

  if p_issue_date is null then
    raise exception 'issue_date_required' using errcode = '22023';
  end if;
  if p_expiry_date is not null and p_expiry_date < p_issue_date then
    raise exception 'invalid_dates: expiry_date must be >= issue_date' using errcode = '22023';
  end if;
  if p_extended_date is not null and p_expiry_date is not null and p_extended_date < p_expiry_date then
    raise exception 'invalid_dates: extended_date must be >= expiry_date' using errcode = '22023';
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cert_desc), 120);

  perform private.set_change_context('Recorded vessel certificate');

  insert into fleet.certificate (
    ship_id,
    status,
    remarks,
    issuing_society_code,
    cert_code,
    validity_type,
    category,
    internal_category,
    description,
    issue_date,
    expiry_date,
    extended_date,
    class_notation_text,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    coalesce(nullif(btrim(p_status), ''), 'V'),
    nullif(btrim(p_remarks), ''),
    coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS'),
    p_cert_code,
    coalesce(nullif(btrim(p_validity_type), ''), 'F'),
    coalesce(nullif(btrim(p_category), ''), 'IC'),
    coalesce(nullif(btrim(p_internal_category), ''), 'ST'),
    v_desc,
    p_issue_date,
    p_expiry_date,
    p_extended_date,
    case when p_cert_code = 'CL' then private.compose_ship_class_string(p_ship_id) else null end,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.certificate.created',
    'success',
    'certificate',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'issue_date', p_issue_date,
      'expiry_date', p_expiry_date
    )
  );

  return v_id;
end;
$$;

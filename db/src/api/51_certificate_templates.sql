-- =============================================================================
-- ADR-0045: Certificate Templates, 3-Layer Certificate Data Capture,
-- RML PDF Rendering Context, PAdES Signing Metadata & Public UTN Verification
-- =============================================================================

create view api.certificate_templates
with (security_invoker = true)
as
select
  t.code,
  t.name,
  t.version,
  t.cert_code,
  ct.description as cert_type_description,
  t.flag_code,
  f.name as flag_name,
  f.fullname as flag_fullname,
  t.validity_type,
  vt.name as validity_type_name,
  t.document_outcome_code,
  cdo.name as document_outcome_name,
  t.category,
  t.internal_category,
  t.status,
  t.rml_content,
  t.rml_sha256,
  t.field_schema,
  t.parent_template_code,
  t.description,
  t.published_at,
  t.published_by,
  t.retired_at,
  t.retired_by,
  t.is_active,
  t.row_version,
  t.created_at,
  t.updated_at
from core.certificate_template t
left join core.certificate_type ct on ct.code = t.cert_code
left join core.flag f on f.code = t.flag_code
left join core.certificate_validity_type vt on vt.code = t.validity_type
left join core.certificate_document_outcome cdo on cdo.code = t.document_outcome_code;

create view api.ship_certificate_data
with (security_invoker = true)
as
select
  d.id,
  d.ship_id,
  d.cert_code,
  d.form_data,
  d.last_certificate_id,
  d.last_template_code,
  d.updated_at
from fleet.ship_certificate_data d;

create function api.certificate_template_upsert(
  p_code text,
  p_name text,
  p_version text default '1.0',
  p_cert_code text default null,
  p_flag_code text default null,
  p_validity_type text default null,
  p_document_outcome_code text default null,
  p_category text default null,
  p_internal_category text default null,
  p_description text default null,
  p_rml_content text default null,
  p_rml_sha256 text default null,
  p_field_schema jsonb default null,
  p_expected_row_version integer default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_name text := btrim(coalesce(p_name, ''));
  v_version text := coalesce(nullif(btrim(p_version), ''), '1.0');
  v_existing core.certificate_template;
  v_rml text := nullif(p_rml_content, '');
  v_sha text := coalesce(
    nullif(btrim(p_rml_sha256), ''),
    case when v_rml is not null then encode(pg_catalog.sha256(convert_to(v_rml, 'UTF8')), 'hex') else null end
  );
  v_schema jsonb := coalesce(p_field_schema, '[]'::jsonb);
begin
  if private.active_role() not in ('int_compliance', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if v_code = '' or length(v_code) > 32 then
    raise exception 'invalid_template_code: code must be 1..32 characters' using errcode = '22023';
  end if;
  if v_name = '' or length(v_name) > 100 then
    raise exception 'invalid_template_name: name must be 1..100 characters' using errcode = '22023';
  end if;
  if jsonb_typeof(v_schema) <> 'array' then
    raise exception 'invalid_field_schema: field_schema must be a JSON array' using errcode = '22023';
  end if;

  select * into v_existing from core.certificate_template where code = v_code;

  if not found then
    perform private.set_change_context('Create certificate template ' || v_code, null);
    insert into core.certificate_template (
      code, name, version, cert_code, flag_code, validity_type, document_outcome_code,
      category, internal_category, status, rml_content, rml_sha256, content_author_ids, field_schema,
      description, is_active, created_by, updated_by
    ) values (
      v_code,
      v_name,
      v_version,
      nullif(upper(btrim(p_cert_code)), ''),
      nullif(upper(btrim(p_flag_code)), ''),
      nullif(upper(btrim(p_validity_type)), ''),
      nullif(upper(btrim(p_document_outcome_code)), ''),
      nullif(upper(btrim(p_category)), ''),
      nullif(upper(btrim(p_internal_category)), ''),
      'draft',
      v_rml,
      v_sha,
      case when v_rml is not null then array[private.uid()] else '{}'::uuid[] end,
      v_schema,
      nullif(btrim(p_description), ''),
      true,
      private.uid(),
      private.uid()
    );
  else
    if v_existing.status <> 'draft' then
      raise exception 'template_immutable: published or retired templates cannot be edited directly; clone a new revision instead'
        using errcode = '22023';
    end if;
    if p_expected_row_version is not null and v_existing.row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;

    perform private.set_change_context('Update certificate template draft ' || v_code, null);
    update core.certificate_template
       set name = v_name,
           version = v_version,
           cert_code = nullif(upper(btrim(p_cert_code)), ''),
           flag_code = nullif(upper(btrim(p_flag_code)), ''),
           validity_type = nullif(upper(btrim(p_validity_type)), ''),
           document_outcome_code = nullif(upper(btrim(p_document_outcome_code)), ''),
           category = coalesce(nullif(upper(btrim(p_category)), ''), category),
           internal_category = coalesce(nullif(upper(btrim(p_internal_category)), ''), internal_category),
           description = nullif(btrim(p_description), ''),
           rml_content = coalesce(v_rml, rml_content),
           rml_sha256 = coalesce(v_sha, rml_sha256),
           content_author_ids = case
             when v_rml is not null and v_sha is distinct from rml_sha256 then
               case when private.uid() = any(content_author_ids) then content_author_ids else array_append(content_author_ids, private.uid()) end
             else content_author_ids
           end,
           field_schema = case when p_field_schema is not null then v_schema else field_schema end,
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where code = v_code;
  end if;

  return v_code;
end;
$$;

create function api.certificate_template_publish(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_row core.certificate_template;
begin
  perform private.assert_capability('cert.template.publish');

  select * into v_row from core.certificate_template where code = v_code;
  if not found then
    raise exception 'certificate_template_not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'template_not_draft: only draft templates can be published' using errcode = '22023';
  end if;
  if v_row.updated_by = private.uid() or private.uid() = any(v_row.content_author_ids) then
    raise exception 'four_eyes_required: template publisher must differ from template content author' using errcode = '42501';
  end if;
  if v_row.rml_content is null or btrim(v_row.rml_content) = '' then
    raise exception 'template_rml_required: upload or author RML content before publishing' using errcode = '22023';
  end if;
  if v_row.cert_code is null then
    raise exception 'template_cert_code_required: certificate type is required before publishing' using errcode = '22023';
  end if;

  perform private.set_change_context('Publish certificate template ' || v_code, null);
  update core.certificate_template
     set status = 'published',
         is_active = true,
         published_at = now(),
         published_by = private.uid(),
         updated_by = private.uid(),
         updated_at = now(),
         row_version = row_version + 1
   where code = v_code;

  return v_code;
end;
$$;

create function api.certificate_template_retire(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_row core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_row from core.certificate_template where code = v_code;
  if not found then
    raise exception 'certificate_template_not_found' using errcode = 'P0002';
  end if;
  if v_row.status = 'retired' then
    return v_code;
  end if;

  perform private.set_change_context('Retire certificate template ' || v_code, null);
  update core.certificate_template
     set status = 'retired',
         is_active = false,
         retired_at = now(),
         retired_by = private.uid(),
         updated_by = private.uid(),
         updated_at = now(),
         row_version = row_version + 1
   where code = v_code;

  return v_code;
end;
$$;

create function api.certificate_template_clone(
  p_source_code text,
  p_new_code text,
  p_new_version text default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_src_code text := upper(btrim(coalesce(p_source_code, '')));
  v_new_code text := upper(btrim(coalesce(p_new_code, '')));
  v_src core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if v_new_code = '' or length(v_new_code) > 32 then
    raise exception 'invalid_template_code: code must be 1..32 characters' using errcode = '22023';
  end if;

  select * into v_src from core.certificate_template where code = v_src_code;
  if not found then
    raise exception 'certificate_template_not_found' using errcode = 'P0002';
  end if;
  if exists (select 1 from core.certificate_template where code = v_new_code) then
    raise exception 'template_code_exists: % already exists', v_new_code using errcode = '23505';
  end if;

  perform private.set_change_context('Clone certificate template ' || v_src_code || ' to ' || v_new_code, null);
  insert into core.certificate_template (
    code, name, version, cert_code, flag_code, validity_type, document_outcome_code,
    category, internal_category, status, rml_content, rml_sha256, content_author_ids, field_schema,
    parent_template_code, description, applicability, is_active, created_by, updated_by
  ) values (
    v_new_code,
    v_src.name,
    coalesce(nullif(btrim(p_new_version), ''), v_src.version || '-rev'),
    v_src.cert_code,
    v_src.flag_code,
    v_src.validity_type,
    v_src.document_outcome_code,
    v_src.category,
    v_src.internal_category,
    'draft',
    v_src.rml_content,
    v_src.rml_sha256,
    array[private.uid()],
    v_src.field_schema,
    v_src.code,
    v_src.description,
    v_src.applicability,
    true,
    private.uid(),
    private.uid()
  );

  return v_new_code;
end;
$$;

-- Hierarchical published template resolver:
-- Exact (cert_code, flag_code, validity_type, document_outcome_code) ranks highest,
-- falling back to flag-agnostic and validity-agnostic published templates.
create function api.certificate_template_resolve(
  p_cert_code text,
  p_flag_code text default null,
  p_validity_type text default null,
  p_document_outcome_code text default null
)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(row_json order by match_score desc, published_at desc nulls last, code asc), '[]'::jsonb)
  from (
    select
      t.code,
      t.published_at,
      (
        (case when t.flag_code is not null and t.flag_code = upper(btrim(coalesce(p_flag_code, ''))) then 8
              when t.flag_code is null then 2 else -100 end)
        + (case when t.validity_type is not null and t.validity_type = upper(btrim(coalesce(p_validity_type, ''))) then 4
                when t.validity_type is null then 1 else -100 end)
        + (case when t.document_outcome_code is not null and t.document_outcome_code = upper(btrim(coalesce(p_document_outcome_code, ''))) then 2
                when t.document_outcome_code is null then 1 else -100 end)
      ) as match_score,
      jsonb_build_object(
        'code', t.code,
        'name', t.name,
        'version', t.version,
        'certCode', t.cert_code,
        'flagCode', t.flag_code,
        'validityType', t.validity_type,
        'documentOutcomeCode', t.document_outcome_code,
        'fieldSchema', t.field_schema,
        'rmlSha256', t.rml_sha256,
        'publishedAt', t.published_at
      ) as row_json
    from core.certificate_template t
    where t.status = 'published'
      and t.is_active is true
      and t.cert_code = upper(btrim(coalesce(p_cert_code, '')))
      and (t.flag_code is null or t.flag_code = upper(btrim(coalesce(p_flag_code, ''))))
      and (t.validity_type is null or t.validity_type = upper(btrim(coalesce(p_validity_type, ''))))
      and (t.document_outcome_code is null or t.document_outcome_code = upper(btrim(coalesce(p_document_outcome_code, ''))))
  ) ranked;
$$;

-- Layer 2 prefill lookup: returns living ship certificate technical data for (ship_id, cert_code).
create function api.ship_certificate_data_get(
  p_ship_id uuid,
  p_cert_code text
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(coalesce(p_cert_code, '')));
  v_profile fleet.ship_certificate_data;
  v_last_cert fleet.certificate;
begin
  if private.active_role() = 'ext_user' then
    if not private.ext_can_read_ship(p_ship_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  select * into v_profile
    from fleet.ship_certificate_data
   where ship_id = p_ship_id
     and cert_code = v_code;

  if found then
    select * into v_last_cert
      from fleet.certificate
     where id = v_profile.last_certificate_id;

    return jsonb_build_object(
      'source', 'ship_certificate_data',
      'formData', v_profile.form_data,
      'lastCertificateId', v_profile.last_certificate_id,
      'lastCertificateNo', v_last_cert.certificate_no,
      'lastIssueDate', v_last_cert.issue_date,
      'lastTemplateCode', v_profile.last_template_code,
      'updatedAt', v_profile.updated_at
    );
  end if;

  return jsonb_build_object(
    'source', 'none',
    'formData', '{}'::jsonb,
    'lastCertificateId', null,
    'lastCertificateNo', null,
    'lastIssueDate', null,
    'lastTemplateCode', null,
    'updatedAt', null
  );
end;
$$;

-- Full render context for a fleet.certificate OR a survey.certificate_line:
-- returns Layer 1 master data + Layer 2/3 form_data + endorsements + resolved template RML.
create function api.certificate_render_context(
  p_certificate_id uuid default null,
  p_certificate_line_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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

-- CE-1/CE-3/CE-5/CE-6: Atomically allocates a 64-bit DB-generated UTN inside a row lock
-- after enforcing role, ship/job scope, and certificate eligibility state gates.
create function api.certificate_allocate_utn(
  p_certificate_id uuid default null,
  p_certificate_line_id uuid default null,
  p_ship_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cert fleet.certificate;
  v_line survey.certificate_line;
  v_job survey.job;
  v_utn text;
begin
  perform private.assert_capability('cert.issue');

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id for update;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    if p_ship_id is not null and v_cert.ship_id is distinct from p_ship_id then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    if v_cert.ship_id is not null then
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_cert.ship_id));
    end if;
    if v_cert.status <> 'V'
       or v_cert.is_active is not true
       or v_cert.superseded_by_id is not null
       or (v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date) then
      raise exception 'certificate_not_issuable: only active valid non-expired certificates may be issued'
        using errcode = '22023';
    end if;
    if v_cert.pdf_sha256 is not null then
      return jsonb_build_object('utn', v_cert.utn, 'alreadyIssued', true);
    end if;
    v_utn := v_cert.utn;
    if v_utn is null then
      v_utn := 'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16));
      perform private.set_change_context('Allocate e-Certificate UTN', v_cert.org_id);
      update fleet.certificate
         set utn = v_utn,
             updated_by = private.uid(),
             updated_at = now(),
             row_version = row_version + 1
       where id = p_certificate_id
         and utn is null;
    end if;
    return jsonb_build_object('utn', v_utn, 'alreadyIssued', false);
  elsif p_certificate_line_id is not null then
    select * into v_line from survey.certificate_line where id = p_certificate_line_id for update;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    if not private.can_read_job(v_line.job_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    select * into v_job from survey.job where id = v_line.job_id;
    if v_job.ship_id is not null then
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_job.ship_id));
    end if;
    if v_line.line_status <> 'active'
       or (v_line.onboard_locked_at is null and v_line.posted_report_id is null) then
      raise exception 'certificate_line_not_issuable: only active released or onboard-locked lines may be issued'
        using errcode = '22023';
    end if;
    if v_line.pdf_sha256 is not null then
      return jsonb_build_object('utn', v_line.utn, 'alreadyIssued', true);
    end if;
    declare
      v_line_issues jsonb := private.certificate_line_issuance_issues(p_certificate_line_id);
    begin
      if jsonb_array_length(v_line_issues) > 0 then
        raise exception 'certificate_issuance_validation_failed: %', v_line_issues->0->>'message'
          using errcode = '22023';
      end if;
    end;
    v_utn := v_line.utn;
    if v_utn is null then
      v_utn := 'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16));
      perform private.set_change_context('Allocate certificate line UTN', v_job.org_id);
      update survey.certificate_line
         set utn = v_utn,
             updated_by = private.uid(),
             updated_at = now(),
             row_version = row_version + 1
       where id = p_certificate_line_id
         and utn is null;
    end if;
    return jsonb_build_object('utn', v_utn, 'alreadyIssued', false);
  else
    raise exception 'certificate_target_required' using errcode = '22023';
  end if;
end;
$$;

-- CE-2/CE-3/CE-4/CE-5: Write-once recording of frozen e-Certificate snapshot, UTN, PDF digest,
-- and PAdES signature metadata with scope and state gates. Does NOT mutate Layer-2 ship_certificate_data.
create function api.certificate_record_issued_pdf(
  p_certificate_id uuid default null,
  p_certificate_line_id uuid default null,
  p_template_code text default null,
  p_utn text default null,
  p_data_snapshot jsonb default null,
  p_form_data jsonb default null,
  p_pdf_sha256 text default null,
  p_signed_at timestamptz default null,
  p_signer_subject text default null,
  p_signature_level text default null,
  p_place_of_issue text default null,
  p_issued_pdf_storage_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cert fleet.certificate;
  v_line survey.certificate_line;
  v_job survey.job;
  v_utn text := nullif(upper(btrim(p_utn)), '');
begin
  perform private.assert_capability('cert.issue');

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id for update;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    if v_cert.ship_id is not null then
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_cert.ship_id));
    end if;
    if v_cert.status <> 'V'
       or v_cert.is_active is not true
       or v_cert.superseded_by_id is not null
       or (v_cert.expiry_date is not null and coalesce(v_cert.extended_date, v_cert.expiry_date) < current_date) then
      raise exception 'certificate_not_issuable: only active valid non-expired certificates may be issued'
        using errcode = '22023';
    end if;
    if v_cert.pdf_sha256 is not null or v_cert.data_snapshot is not null then
      raise exception 'certificate_already_issued: issuance snapshot and digest are write-once'
        using errcode = '22023';
    end if;
    if v_cert.utn is not null and v_utn is not null and v_cert.utn <> v_utn then
      raise exception 'certificate_utn_mismatch' using errcode = '22023';
    end if;
    v_utn := coalesce(
      v_cert.utn,
      v_utn,
      'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16))
    );

    perform private.set_change_context('Record issued e-Certificate PDF', v_cert.org_id);
    update fleet.certificate
       set certificate_template_code = coalesce(nullif(upper(btrim(p_template_code)), ''), certificate_template_code),
           utn = coalesce(utn, v_utn),
           data_snapshot = coalesce(data_snapshot, p_data_snapshot),
           form_data = coalesce(form_data, p_form_data),
           pdf_sha256 = coalesce(pdf_sha256, p_pdf_sha256),
           signed_at = coalesce(signed_at, p_signed_at),
           signer_subject = coalesce(signer_subject, p_signer_subject),
           signature_level = coalesce(signature_level, p_signature_level),
           issued_pdf_storage_key = coalesce(issued_pdf_storage_key, nullif(btrim(p_issued_pdf_storage_key), '')),
           place_of_issue = coalesce(place_of_issue, left(nullif(btrim(p_place_of_issue), ''), 100)),
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_certificate_id;
  elsif p_certificate_line_id is not null then
    select * into v_line from survey.certificate_line where id = p_certificate_line_id for update;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    if not private.can_read_job(v_line.job_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    select * into v_job from survey.job where id = v_line.job_id;
    if v_job.ship_id is not null then
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_job.ship_id));
    end if;
    if v_line.line_status <> 'active'
       or (v_line.onboard_locked_at is null and v_line.posted_report_id is null) then
      raise exception 'certificate_line_not_issuable: only active released or onboard-locked lines may be issued'
        using errcode = '22023';
    end if;
    if v_line.pdf_sha256 is not null or v_line.data_snapshot is not null then
      raise exception 'certificate_already_issued: issuance snapshot and digest are write-once'
        using errcode = '22023';
    end if;
    if v_line.utn is not null and v_utn is not null and v_line.utn <> v_utn then
      raise exception 'certificate_utn_mismatch' using errcode = '22023';
    end if;
    v_utn := coalesce(
      v_line.utn,
      v_utn,
      'MMS-' || extract(year from now() at time zone 'UTC')::int::text || '-' ||
        upper(left(encode(pg_catalog.sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text, 'UTF8')), 'hex'), 16))
    );

    perform private.set_change_context('Record certificate line PDF metadata', v_job.org_id);
    update survey.certificate_line
       set certificate_template_code = coalesce(nullif(upper(btrim(p_template_code)), ''), certificate_template_code),
           utn = coalesce(utn, v_utn),
           data_snapshot = coalesce(data_snapshot, p_data_snapshot),
           form_data = coalesce(form_data, p_form_data),
           pdf_sha256 = coalesce(pdf_sha256, p_pdf_sha256),
           signed_at = coalesce(signed_at, p_signed_at),
           signer_subject = coalesce(signer_subject, p_signer_subject),
           signature_level = coalesce(signature_level, p_signature_level),
           issued_pdf_storage_key = coalesce(issued_pdf_storage_key, nullif(btrim(p_issued_pdf_storage_key), '')),
           place_of_issue = coalesce(place_of_issue, left(nullif(btrim(p_place_of_issue), ''), 100)),
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_certificate_line_id;
  else
    raise exception 'certificate_target_required' using errcode = '22023';
  end if;

  return jsonb_build_object(
    'utn', v_utn,
    'pdfSha256', p_pdf_sha256,
    'signatureLevel', p_signature_level,
    'issuedPdfStorageKey', nullif(btrim(p_issued_pdf_storage_key), '')
  );
end;
$$;

-- Public IMO FAL.5/Circ.39/Rev.2 e-Certificate verification endpoint.
-- Granted to web_anon with strict output minimization (no internal IDs, no PII, no remarks).
create function api.certificate_verify_public(
  p_utn text,
  p_imo_number text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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
        'issueDate', coalesce(v_line.issue_date, (v_line.issued_onboard_at at time zone 'UTC')::date, v_line.signed_at::date),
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

-- Revoke default PUBLIC execute before explicit role grants
revoke all on function api.certificate_template_upsert(
  text, text, text, text, text, text, text, text, text, text, text, text, jsonb, integer
) from public;
revoke all on function api.certificate_template_publish(text) from public;
revoke all on function api.certificate_template_retire(text) from public;
revoke all on function api.certificate_template_clone(text, text, text) from public;
revoke all on function api.certificate_template_resolve(text, text, text, text) from public;
revoke all on function api.ship_certificate_data_get(uuid, text) from public;
revoke all on function api.certificate_render_context(uuid, uuid) from public;
revoke all on function api.certificate_allocate_utn(uuid, uuid, uuid) from public;
revoke all on function api.certificate_record_issued_pdf(
  uuid, uuid, text, text, jsonb, jsonb, text, timestamptz, text, text, text, text
) from public;
revoke all on function api.certificate_verify_public(text, text) from public;

-- Grants
grant select on api.ship_certificate_data to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, ext_user;

grant select on api.certificate_templates to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant execute on function api.certificate_template_upsert(
  text, text, text, text, text, text, text, text, text, text, text, text, jsonb, integer
) to int_compliance, int_manager;

grant execute on function api.certificate_template_publish(text)
  to int_compliance, int_manager;

grant execute on function api.certificate_template_retire(text)
  to int_compliance, int_manager;

grant execute on function api.certificate_template_clone(text, text, text)
  to int_compliance, int_manager;

grant execute on function api.certificate_template_resolve(text, text, text, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

grant execute on function api.ship_certificate_data_get(uuid, text) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, ext_user;

grant execute on function api.certificate_render_context(uuid, uuid) to
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, ext_user;

grant execute on function api.certificate_allocate_utn(uuid, uuid, uuid)
  to int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

grant execute on function api.certificate_record_issued_pdf(
  uuid, uuid, text, text, jsonb, jsonb, text, timestamptz, text, text, text, text
) to int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance;

grant execute on function api.certificate_verify_public(text, text) to
  web_anon,
  int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, ext_user;

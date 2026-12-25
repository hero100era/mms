-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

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
          'issuingSocietyCode', 'MMS',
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
        'issuingSocietyCode', 'MMS',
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

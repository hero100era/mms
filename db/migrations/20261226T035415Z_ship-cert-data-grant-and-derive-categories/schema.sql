-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE POLICY ship_certificate_data_ext_read ON ship_certificate_data FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

GRANT SELECT ON TABLE ship_certificate_data TO ext_user;

GRANT SELECT ON TABLE ship_certificate_data TO int_auditor;

GRANT SELECT ON TABLE ship_certificate_data TO int_compliance;

GRANT SELECT ON TABLE ship_certificate_data TO int_coordinator;

GRANT SELECT ON TABLE ship_certificate_data TO int_finance;

GRANT SELECT ON TABLE ship_certificate_data TO int_hr;

GRANT SELECT ON TABLE ship_certificate_data TO int_manager;

GRANT SELECT ON TABLE ship_certificate_data TO int_surveyor;

GRANT SELECT ON TABLE ship_certificate_data TO int_sysadmin;

GRANT SELECT ON TABLE ship_certificate_data TO int_training;

GRANT SELECT ON TABLE ship_certificate_data TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION job_report_certificate_line_upsert(
    p_job_id uuid,
    p_certificate_line_id uuid DEFAULT NULL,
    p_ref_certificate_id uuid DEFAULT NULL,
    p_action_code text DEFAULT 'I',
    p_cert_code text DEFAULT NULL,
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT NULL,
    p_internal_category text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL,
    p_issued_onboard_at timestamptz DEFAULT NULL,
    p_endorsement_kind text DEFAULT NULL,
    p_anniversary_index smallint DEFAULT NULL,
    p_survey_audit_id uuid DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL,
    p_certificate_template_code text DEFAULT NULL,
    p_form_data jsonb DEFAULT NULL,
    p_place_of_issue text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_org_id uuid;
  v_ship_id uuid;
  v_action text := coalesce(p_action_code, 'I');
  v_endorsement_kind text := nullif(lower(btrim(p_endorsement_kind)), '');
  v_anniv_idx smallint := p_anniversary_index;
  v_slot_err text;
  v_ref_cert fleet.certificate;
  v_existing survey.certificate_line;
  v_eff_cert_code text;
  v_eff_validity text;
  v_ct_convention_code text;
  v_ct_flag_code text;
  v_doc_outcome text;
  v_category text;
  v_internal_category text;
begin
  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');
  if p_certificate_line_id is null then
    -- Allow drafting new post-onboard certificates (e.g., Full-Term replacement) during onboard_approved
    perform private.assert_report_reporting_editable(p_job_id);
  else
    if exists (
      select 1 from survey.certificate_line cl
       where cl.id = p_certificate_line_id
         and cl.job_id = p_job_id
         and cl.onboard_locked_at is not null
    ) then
      raise exception 'certificate_locked_after_onboard_approval: onboard-approved certificates cannot be altered; use controlled withdraw and replace'
        using errcode = '22023';
    end if;
    perform private.assert_report_reporting_editable(p_job_id);
  end if;
  if p_certificate_line_id is not null and exists (
    select 1 from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.job_id = p_job_id
       and cl.posted_report_id is not null
  ) then
    raise exception 'certificate_line_already_posted: released certificate lines are immutable'
      using errcode = '22023';
  end if;
  if p_ref_certificate_id is not null and not exists (
    select 1
      from fleet.certificate c
      join survey.job j on j.id = p_job_id
     where c.id = p_ref_certificate_id
       and (j.ship_id is null or c.ship_id = j.ship_id)
  ) then
    raise exception 'certificate_ship_mismatch: referenced certificate must belong to the job ship'
      using errcode = '22023';
  end if;
  if v_action in ('W', 'EX', 'EN', 'S') and p_ref_certificate_id is null and p_certificate_line_id is null then
    raise exception 'ref_certificate_id_required: action % requires ref_certificate_id', p_action_code
      using errcode = '22023';
  end if;

  if v_endorsement_kind is not null and v_endorsement_kind not in ('annual', 'intermediate', 'periodical', 'bottom', 'extension', 'statement') then
    raise exception 'invalid_endorsement_kind' using errcode = '22023';
  end if;
  if v_anniv_idx is not null and v_anniv_idx not between 1 and 4 then
    raise exception 'invalid_anniversary_index' using errcode = '22023';
  end if;

  if v_action = 'EX' and v_endorsement_kind is null then
    v_endorsement_kind := 'extension';
    v_anniv_idx := null;
  elsif v_action = 'S' and v_endorsement_kind is null then
    v_endorsement_kind := 'statement';
  end if;

  if p_ref_certificate_id is not null then
    select * into v_ref_cert from fleet.certificate where id = p_ref_certificate_id;
    if v_action = 'EN' and v_endorsement_kind is not null then
      v_slot_err := private.certificate_endorsement_slot_error(
        p_job_id, p_certificate_line_id, p_ref_certificate_id, v_action, v_endorsement_kind, v_anniv_idx
      );
      if v_slot_err is not null then
        raise exception '%', v_slot_err using errcode = '22023';
      end if;
    elsif v_action = 'EX' and p_extended_date is not null
          and v_ref_cert.validity_type = 'F'
          and (v_ref_cert.cert_code = 'CL' or v_ref_cert.internal_category = 'CL')
          and v_ref_cert.expiry_date is not null
          and p_extended_date > (v_ref_cert.expiry_date + interval '3 months')::date then
      raise exception 'extension_exceeds_3_months_pr1c: Class renewal extension cannot exceed 3 months beyond expiry under IACS PR1C'
        using errcode = '22023';
    end if;
  end if;

  select org_id, ship_id into v_org_id, v_ship_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report certificate line', v_org_id);

  if p_certificate_line_id is not null then
    select cl.* into v_existing
      from survey.certificate_line cl
     where cl.id = p_certificate_line_id
       and cl.job_id = p_job_id
       for update;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    if p_expected_row_version is null then
      raise exception 'expected_row_version_required: certificate line update requires expected_row_version'
        using errcode = '22023';
    end if;
    if v_existing.row_version <> p_expected_row_version then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
  elsif p_cert_code is null then
    raise exception 'cert_code_required' using errcode = '22023';
  end if;

  v_eff_cert_code := coalesce(nullif(btrim(p_cert_code), ''), v_existing.cert_code);
  v_eff_validity := coalesce(nullif(btrim(p_validity_type), ''), v_existing.validity_type, 'F');

  select ct.convention_code, ct.flag_code
    into v_ct_convention_code, v_ct_flag_code
    from core.certificate_type ct
   where ct.code = v_eff_cert_code;

  if v_ship_id is not null and v_eff_cert_code is not null and v_eff_cert_code <> 'CL' then
    select m.document_outcome_code into v_doc_outcome
      from fleet.ship s
      join core.ro_delegation_instrument i
        on i.flag_code = s.flag_code
       and i.status = 'active'
      join core.flag_cert_matrix m
        on m.instrument_id = i.id
       and m.cert_code = v_eff_cert_code
     where s.id = v_ship_id
     limit 1;
  end if;

  v_category := coalesce(
    nullif(btrim(p_category), ''),
    case
      when p_certificate_line_id is not null and v_existing.ref_certificate_id is not null then v_existing.category
      when v_eff_validity = 'C' then 'C'
      when v_doc_outcome = 'SOC' then 'SoC'
      else 'IC'
    end
  );

  v_internal_category := coalesce(
    nullif(btrim(p_internal_category), ''),
    case
      when p_certificate_line_id is not null and v_existing.ref_certificate_id is not null then v_existing.internal_category
      when v_eff_cert_code = 'CL' then 'CL'
      when v_eff_cert_code = 'DOC' then 'DoC'
      when v_category = 'SoC' or v_doc_outcome = 'SOC' then 'SoC'
      when v_ct_convention_code is not null or v_ct_flag_code is not null or v_doc_outcome is not null then 'ST'
      else 'OT'
    end
  );

  if p_certificate_line_id is null then
    insert into survey.certificate_line (
      job_id, ref_certificate_id, action_code, certificate_template_code, cert_code, validity_type,
      category, internal_category, issued_by_user_id, issued_onboard_at,
      description, expiry_date, extended_date,
      endorsement_kind, anniversary_index, survey_audit_id,
      form_data, place_of_issue,
      created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, v_action, nullif(btrim(p_certificate_template_code), ''), v_eff_cert_code,
      v_eff_validity, v_category, v_internal_category,
      private.uid(), p_issued_onboard_at, left(p_description, 120),
      p_expiry_date, p_extended_date,
      v_endorsement_kind, v_anniv_idx, p_survey_audit_id,
      coalesce(p_form_data, '{}'::jsonb), left(nullif(btrim(p_place_of_issue), ''), 100),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    update survey.certificate_line
       set ref_certificate_id = coalesce(p_ref_certificate_id, ref_certificate_id),
           action_code = coalesce(p_action_code, action_code),
           cert_code = coalesce(p_cert_code, cert_code),
           validity_type = coalesce(p_validity_type, validity_type),
           category = v_category,
           internal_category = v_internal_category,
           issued_onboard_at = p_issued_onboard_at,
           description = left(p_description, 120),
           expiry_date = p_expiry_date,
           extended_date = p_extended_date,
           endorsement_kind = coalesce(v_endorsement_kind, endorsement_kind),
           anniversary_index = case when v_endorsement_kind is not null then v_anniv_idx else anniversary_index end,
           survey_audit_id = coalesce(p_survey_audit_id, survey_audit_id),
           certificate_template_code = case
             when p_certificate_template_code is not null then nullif(btrim(p_certificate_template_code), '')
             else certificate_template_code
           end,
           form_data = coalesce(p_form_data, form_data),
           place_of_issue = case
             when p_place_of_issue is not null then left(nullif(btrim(p_place_of_issue), ''), 100)
             else place_of_issue
           end,
           updated_by = private.uid(),
           row_version = row_version + 1
     where id = p_certificate_line_id
       and job_id = p_job_id
     returning id into v_id;
    if v_id is null then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
  end if;

  return v_id;
end;
$$;

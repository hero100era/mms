-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION flag_ratified_convention(
    p_flag_code text,
    p_convention_code text,
    p_at timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_has_rows boolean;
  v_ratified boolean;
begin
  if p_flag_code is null or btrim(p_flag_code) = '' or p_convention_code is null or btrim(p_convention_code) = '' then
    return true;
  end if;

  select exists (
    select 1
      from core.flag_convention_applicability fca
     where fca.flag_code = p_flag_code
       and fca.convention_code = p_convention_code
       and fca.status = 'active'
  ) into v_has_rows;

  if not v_has_rows then
    return true;
  end if;

  select coalesce(bool_or(fca.party_status in ('party', 'territorial_extension')), false)
    into v_ratified
    from core.flag_convention_applicability fca
   where fca.flag_code = p_flag_code
     and fca.convention_code = p_convention_code
     and fca.status = 'active'
     and fca.effective_period @> coalesce(p_at, now());

  return coalesce(v_ratified, false);
end;
$$;

CREATE OR REPLACE FUNCTION job_admission_mandatory_certificates(
    p_job_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_adm survey.class_admission_assessment;
  v_result jsonb := '[]'::jsonb;
  v_rec record;
  v_cl survey.certificate_line;
  v_cov text;
  v_tm_eligible boolean;
  v_cl_name text;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found or v_job.ship_id is null then
    return '[]'::jsonb;
  end if;

  select a.*
    into v_adm
    from survey.class_admission_assessment a
   where (
       (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
       or a.final_entry_job_id = v_job.id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     )
     and a.status in ('scope_approved', 'interim_issued')
   order by a.assessment_revision desc
   limit 1;

  if not found then
    return '[]'::jsonb;
  end if;

  -- 1. Certificate of Classification (CL) is mandatory for TOCA / admission routes (not flag_change_only)
  if v_adm.entry_route <> 'flag_change_only'
     and (
       v_adm.status = 'scope_approved'
       or not exists (
         select 1
           from fleet.certificate fc
          where fc.ship_id = v_job.ship_id
            and fc.cert_code = 'CL'
            and fc.is_active is true
            and fc.status = 'V'
       )
     ) then
    select ct.description into v_cl_name from core.certificate_type ct where ct.code = 'CL';
    select cl.*
      into v_cl
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = 'CL'
       and cl.action_code in ('I', 'RI')
     order by cl.created_at desc, cl.id desc
     limit 1;

    v_cov := case when v_cl.id is not null then 'issued' else 'missing' end;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'certCode', 'CL',
      'certName', coalesce(v_cl_name, 'Certificate of Classification'),
      'requirementId', null,
      'requirementKind', 'class_survey',
      'isFlagAdminOnly', false,
      'isWaived', false,
      'tmCarryoverEligible', false,
      'coverageStatus', v_cov,
      'certificateLineId', v_cl.id,
      'actionCode', v_cl.action_code,
      'validityType', v_cl.validity_type,
      'issuingSocietyCode', v_cl.issuing_society_code,
      'expiryDate', v_cl.expiry_date,
      'previousSociety', v_adm.previous_society,
      'previousFlagCode', v_adm.previous_flag_code,
      'proposedFlagCode', v_adm.proposed_flag_code
    ));
  end if;

  -- 2. Statutory certificates required at onboard/statutory_certificate stage by PR12 / PR28
  for v_rec in
    select distinct on (r.cert_code)
           r.id as requirement_id,
           r.cert_code,
           coalesce(ct.description, r.cert_code) as cert_name,
           r.kind as requirement_kind,
           (r.kind = 'flag_notification' or r.responsible_society = 'flag') as is_flag_admin_only,
           (r.status = 'waived') as is_waived
      from survey.class_admission_requirement r
      left join core.certificate_type ct on ct.code = r.cert_code
     where r.assessment_id = v_adm.id
       and r.mandatory is true
       and r.cert_code is not null
       and r.cert_code <> 'CL'
       and r.blocks_stage = 'statutory_certificate'
       and r.status <> 'satisfied'
     order by r.cert_code, r.id
  loop
    v_cl := null;
    select cl.*
      into v_cl
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = v_rec.cert_code
       and (
         (cl.action_code in ('I', 'RI') and not (cl.cert_code = 'TM' and cl.validity_type = 'C'))
         or cl.action_code = 'REG'
       )
     order by
       case when cl.action_code in ('I', 'RI') then 0 else 1 end,
       cl.created_at desc,
       cl.id desc
     limit 1;

    v_tm_eligible := (
      v_rec.cert_code = 'TM'
      and v_adm.statutory_route = 'pr28'
      and not coalesce(v_adm.altered_since_withdrawal, false)
      and private.flag_ratified_convention(v_adm.previous_flag_code, 'TONNAGE_69', now())
      and private.flag_ratified_convention(v_adm.proposed_flag_code, 'TONNAGE_69', now())
    );

    if v_cl.id is not null then
      if v_cl.action_code = 'REG' then
        v_cov := 'registered';
      elsif v_cl.document_outcome_code = 'SURVEY_RECOMMENDATION' or v_rec.is_flag_admin_only then
        v_cov := 'flag_recommendation';
      else
        v_cov := 'issued';
      end if;
    elsif v_rec.is_waived then
      v_cov := 'waived';
    else
      v_cov := 'missing';
    end if;

    v_result := v_result || jsonb_build_array(jsonb_build_object(
      'certCode', v_rec.cert_code,
      'certName', v_rec.cert_name,
      'requirementId', v_rec.requirement_id,
      'requirementKind', v_rec.requirement_kind,
      'isFlagAdminOnly', v_rec.is_flag_admin_only,
      'isWaived', v_rec.is_waived,
      'tmCarryoverEligible', v_tm_eligible,
      'coverageStatus', v_cov,
      'certificateLineId', v_cl.id,
      'actionCode', v_cl.action_code,
      'validityType', v_cl.validity_type,
      'issuingSocietyCode', v_cl.issuing_society_code,
      'expiryDate', v_cl.expiry_date,
      'previousSociety', v_adm.previous_society,
      'previousFlagCode', v_adm.previous_flag_code,
      'proposedFlagCode', v_adm.proposed_flag_code
    ));
  end loop;

  return v_result;
end;
$$;

REVOKE EXECUTE ON FUNCTION flag_ratified_convention(p_flag_code text, p_convention_code text, p_at timestamp with time zone) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_admission_mandatory_certificates(p_job_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION certificate_line_issuance_issues(
    p_certificate_line_id uuid,
    p_reference_date date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_cl survey.certificate_line;
  v_job survey.job;
  v_report survey.job_report;
  v_sa fleet.survey_audit;
  v_ref_cert fleet.certificate;
  v_cycle fleet.survey_cycle;
  v_today date;
  v_issue_date date;
  v_anchor date;
  v_window_due date;
  v_issues jsonb := '[]'::jsonb;
begin
  select * into v_cl from survey.certificate_line where id = p_certificate_line_id;
  if not found or v_cl.line_status <> 'active' then
    return v_issues;
  end if;

  select * into v_job from survey.job where id = v_cl.job_id;
  select * into v_report
    from survey.job_report
   where job_id = v_cl.job_id
   order by revision_no desc, created_at desc
   limit 1;

  v_today := coalesce(p_reference_date, (coalesce(v_report.onboard_approved_at, now()) at time zone 'UTC')::date);
  v_issue_date := coalesce(v_cl.issue_date, (v_cl.issued_onboard_at at time zone 'UTC')::date);
  v_anchor := coalesce(v_issue_date, v_job.completed_date, v_today);

  if v_cl.survey_audit_id is not null then
    select * into v_sa from fleet.survey_audit where id = v_cl.survey_audit_id;
  end if;
  if v_cl.ref_certificate_id is not null then
    select * into v_ref_cert from fleet.certificate where id = v_cl.ref_certificate_id;
  end if;

  -- (a) Only when issuing/reissuing a certificate (I/RI), verify the related survey is completed:
  --   1. If a matching survey is staged in the current job (explicit survey_audit_id or matching cert_code),
  --      it MUST be staged as execution_status = 'completed' in the current job (prior cycle state never overrides).
  --   2. If no matching survey is staged in the current job, require a matching ship survey_audit completed in a
  --      prior job (last_completed_job_id is not null or completed_for_cycle is true) whenever the cert_code has a
  --      survey requirement in the catalog or ship schedule.
  if v_cl.action_code in ('I', 'RI') then
    if v_cl.survey_audit_id is not null then
      if exists (
        select 1
          from survey.survey_line sl
         where sl.job_id = v_cl.job_id
           and sl.survey_audit_id = v_cl.survey_audit_id
      ) then
        if not exists (
          select 1
            from survey.survey_line sl
           where sl.job_id = v_cl.job_id
             and sl.survey_audit_id = v_cl.survey_audit_id
             and sl.execution_status = 'completed'
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until the linked survey is completed.', v_cl.cert_code)
          ));
        end if;
      elsif not (v_sa.last_completed_job_id is not null or coalesce(v_sa.completed_for_cycle, false) is true) then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', 'linked_survey_not_completed',
          'certificateLineId', v_cl.id,
          'field', 'survey_audit_id',
          'message', format('Certificate %s cannot be issued until the linked survey is completed.', v_cl.cert_code)
        ));
      end if;
    else
      if exists (
        select 1
          from survey.survey_line sl
          left join fleet.survey_audit sa_m on sa_m.id = sl.survey_audit_id
          left join core.survey_audit_catalog cat_m on cat_m.id = coalesce(sl.survey_catalog_id, sa_m.survey_catalog_id)
         where sl.job_id = v_cl.job_id
           and coalesce(sa_m.certificate_type_code, cat_m.certificate_type_code) = v_cl.cert_code
      ) then
        if not exists (
          select 1
            from survey.survey_line sl
            left join fleet.survey_audit sa_m on sa_m.id = sl.survey_audit_id
            left join core.survey_audit_catalog cat_m on cat_m.id = coalesce(sl.survey_catalog_id, sa_m.survey_catalog_id)
           where sl.job_id = v_cl.job_id
             and coalesce(sa_m.certificate_type_code, cat_m.certificate_type_code) = v_cl.cert_code
             and sl.execution_status = 'completed'
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until the related %s survey in this job is completed.', v_cl.cert_code, v_cl.cert_code)
          ));
        end if;
      elsif v_job.ship_id is not null and (
        exists (
          select 1
            from core.survey_audit_catalog cat_req
           where cat_req.certificate_type_code = v_cl.cert_code
        )
        or exists (
          select 1
            from fleet.survey_audit sa_req
            left join core.survey_audit_catalog cat_req on cat_req.id = sa_req.survey_catalog_id
           where sa_req.ship_id = v_job.ship_id
             and coalesce(sa_req.certificate_type_code, cat_req.certificate_type_code) = v_cl.cert_code
        )
      ) then
        if not exists (
          select 1
            from fleet.survey_audit sa_done
            left join core.survey_audit_catalog cat_done on cat_done.id = sa_done.survey_catalog_id
           where sa_done.ship_id = v_job.ship_id
             and coalesce(sa_done.certificate_type_code, cat_done.certificate_type_code) = v_cl.cert_code
             and (sa_done.last_completed_job_id is not null or coalesce(sa_done.completed_for_cycle, false) is true)
        ) then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'linked_survey_not_completed',
            'certificateLineId', v_cl.id,
            'field', 'survey_audit_id',
            'message', format('Certificate %s cannot be issued until a related %s survey has been completed.', v_cl.cert_code, v_cl.cert_code)
          ));
        end if;
      end if;
    end if;
  end if;

  -- (a2) ITC 1969: Conditional (C) validity is not permitted for International Tonnage Certificate (TM).
  if v_cl.action_code in ('I', 'RI') and v_cl.cert_code = 'TM' and v_cl.validity_type = 'C' then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'tm_conditional_not_permitted',
      'certificateLineId', v_cl.id,
      'field', 'validity_type',
      'message', 'International Tonnage Certificate (TM) cannot be issued as Conditional (C) under ITC 1969. Issue Interim/Short-Term (I/S) if authorized, Full-Term (F), or Register the previous-flag TM (REG) for up to 3 months under ITC 1969 Art. 10(3).'
    ));
  end if;

  -- (a3) External certificate registration (REG): require external issuer; enforce ITC 1969 Art. 10(3) for TM carryover.
  if v_cl.action_code = 'REG' then
    if v_cl.issuing_society_code is null or btrim(v_cl.issuing_society_code) = '' or v_cl.issuing_society_code = private.own_society_code() then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'registered_certificate_requires_external_issuer',
        'certificateLineId', v_cl.id,
        'field', 'issuing_society_code',
        'message', format('Registered certificate %s (REG) must specify the external issuing society or Flag Administration (not %s).', v_cl.cert_code, private.own_society_code())
      ));
    end if;

    if v_cl.cert_code = 'TM' then
      declare
        v_adm_tm survey.class_admission_assessment;
      begin
        select a.*
          into v_adm_tm
          from survey.class_admission_assessment a
         where (
             (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
             or a.final_entry_job_id = v_job.id
             or exists (
               select 1
                 from survey.class_admission_requirement r_sl
                 join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
                where r_sl.assessment_id = a.id
                  and sl.job_id = v_job.id
             )
           )
           and a.statutory_route = 'pr28'
           and a.status in ('scope_approved', 'interim_issued')
         order by a.assessment_revision desc
         limit 1;

        if found then
          if coalesce(v_adm_tm.altered_since_withdrawal, false) is true then
            v_issues := v_issues || jsonb_build_array(jsonb_build_object(
              'code', 'tm_carryover_not_eligible_altered',
              'certificateLineId', v_cl.id,
              'field', 'action_code',
              'message', 'Cannot register previous-flag TM under ITC 1969 Art. 10(3) because vessel has alterations affecting tonnage; issue a new TM instead.'
            ));
          end if;
          if not private.flag_ratified_convention(v_adm_tm.previous_flag_code, 'TONNAGE_69', now())
             or not private.flag_ratified_convention(v_adm_tm.proposed_flag_code, 'TONNAGE_69', now()) then
            v_issues := v_issues || jsonb_build_array(jsonb_build_object(
              'code', 'tm_carryover_flag_not_party',
              'certificateLineId', v_cl.id,
              'field', 'action_code',
              'message', format('Cannot register previous-flag TM under ITC 1969 Art. 10(3): both losing flag (%s) and gaining flag (%s) must be ITC 1969 Contracting Governments.', coalesce(v_adm_tm.previous_flag_code, '?'), coalesce(v_adm_tm.proposed_flag_code, '?'))
            ));
          end if;
        end if;

        if v_cl.expiry_date is null or v_cl.expiry_date > (v_anchor + interval '3 months')::date then
          v_issues := v_issues || jsonb_build_array(jsonb_build_object(
            'code', 'tm_carryover_exceeds_3_months',
            'certificateLineId', v_cl.id,
            'field', 'expiry_date',
            'message', format(
              'Registered previous-flag TM (ITC 1969 Art. 10(3)) must specify an expiry date not exceeding 3 months from %s (max %s).',
              v_anchor, (v_anchor + interval '3 months')::date
            )
          ));
        end if;
      end;
    end if;
  end if;

  -- (b) Issue date and job completion date must not be later than reference today (UTC).
  if v_issue_date is not null and v_issue_date > v_today then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'certificate_issue_date_in_future',
      'certificateLineId', v_cl.id,
      'field', 'issue_date',
      'message', format('Certificate %s issue date (%s) cannot be later than %s.', v_cl.cert_code, v_issue_date, v_today)
    ));
  end if;
  if v_job.completed_date is not null and v_job.completed_date > v_today then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'job_completed_date_in_future',
      'certificateLineId', v_cl.id,
      'field', 'completed_date',
      'message', format('Job completion date (%s) cannot be later than %s.', v_job.completed_date, v_today)
    ));
  end if;

  -- (c) Expiry date caps by validity type (skip withdrawals and blank expiry dates).
  if v_cl.action_code <> 'W' and v_cl.expiry_date is not null then
    if v_cl.validity_type in ('I', 'S') and v_cl.expiry_date > (v_anchor + interval '5 months')::date then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'certificate_expiry_exceeds_5_months',
        'certificateLineId', v_cl.id,
        'field', 'expiry_date',
        'message', format(
          'Interim/Short-Term certificate %s expiry (%s) cannot exceed 5 months from %s (max %s).',
          v_cl.cert_code, v_cl.expiry_date, v_anchor, (v_anchor + interval '5 months')::date
        )
      ));
    elsif v_cl.validity_type = 'C' and v_cl.expiry_date > (v_anchor + interval '3 months')::date then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'certificate_expiry_exceeds_3_months',
        'certificateLineId', v_cl.id,
        'field', 'expiry_date',
        'message', format(
          'Conditional certificate %s expiry (%s) cannot exceed 3 months from %s (max %s).',
          v_cl.cert_code, v_cl.expiry_date, v_anchor, (v_anchor + interval '3 months')::date
        )
      ));
    elsif v_cl.validity_type = 'F'
          and coalesce(v_sa.obligation_kind, '') not in ('renewal', 'audit_renewal') then
      v_window_due := null;
      if v_sa.id is not null then
        if v_sa.survey_cycle_id is not null then
          select * into v_cycle from fleet.survey_cycle where id = v_sa.survey_cycle_id;
        end if;
        v_window_due := coalesce(v_cycle.cycle_expiry_date, v_sa.window_to, v_sa.due_date);
      elsif v_ref_cert.id is not null then
        select * into v_cycle
          from fleet.survey_cycle sc
         where sc.certificate_id = v_ref_cert.id
           and sc.status = 'active'
         limit 1;
        v_window_due := v_cycle.cycle_expiry_date;
      end if;

      if v_window_due is not null and v_cl.expiry_date > v_window_due then
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', 'certificate_expiry_after_window_due',
          'certificateLineId', v_cl.id,
          'field', 'expiry_date',
          'message', format(
            'Full-Term certificate %s expiry (%s) cannot be after the window due date (%s).',
            v_cl.cert_code, v_cl.expiry_date, v_window_due
          )
        ));
      end if;
    end if;
  end if;

  return v_issues;
end;
$$;

CREATE OR REPLACE FUNCTION compute_class_admission_plan(
    p_ship_id uuid,
    p_inputs jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  p_ship fleet.ship;
  v_req_date date := coalesce(nullif(p_inputs->>'request_received_date', '')::date, current_date);
  v_delivery_date date;
  v_age numeric(6, 2) := null;
  v_prev_soc text;
  v_prev_qscs boolean := null;
  v_prev_status text := lower(btrim(coalesce(p_inputs->>'previous_class_status', 'active')));
  v_withdrawn_date date := nullif(p_inputs->>'previous_class_withdrawn_date', '')::date;
  v_compliant_report boolean := case when p_inputs ? 'losing_society_compliant_report' then (p_inputs->>'losing_society_compliant_report')::boolean else null end;
  v_prev_flag text;
  v_new_flag text;
  v_flag_change_only boolean := coalesce((p_inputs->>'flag_change_only')::boolean, false);
  v_at_delivery boolean := coalesce((p_inputs->>'transfer_at_delivery')::boolean, false);
  v_altered boolean := coalesce((p_inputs->>'altered_since_withdrawal')::boolean, false);
  v_prior_qscs_5y boolean := coalesce((p_inputs->>'prior_qscs_within_5y')::boolean, false);
  v_credit_periodical boolean := coalesce((p_inputs->>'credit_as_periodical')::boolean, false);
  v_direct_voyage boolean := coalesce((p_inputs->>'direct_voyage_only')::boolean, false);
  v_is_esp boolean;
  v_ls_due_date date := nullif(p_inputs->>'ls_due_date', '')::date;
  v_has_overdue_surveys boolean := (v_ls_due_date is not null and v_ls_due_date < v_req_date);
  v_has_overdue_cocs boolean := coalesce((p_inputs->>'has_overdue_cocs')::boolean, false);
  v_has_overdue boolean := v_has_overdue_surveys or v_has_overdue_cocs;
  v_overdue_basis text;
  v_entry_route text;
  v_stat_route text := 'none';
  v_manifest jsonb := '[]'::jsonb;
  v_reqs jsonb := '[]'::jsonb;
  v_toca_cat_id integer;
  v_cof_cat_id integer;
  v_hull_desc text;
  v_hull_clause text;
  v_resp_soc text;
  v_cert jsonb;
  v_cert_code text;
  v_cert_state text;
  v_cert_expiry date;
  v_cert_detainable boolean;
  v_old_flag_party boolean;
  v_soc_auth_old_flag boolean;
  v_in_window boolean;
  v_done_within_3m boolean;
  v_stat_scope text;
  v_stat_clause text;
  v_coc jsonb;
  v_idx integer := 0;
  v_internal_overdue_audits integer := 0;
  v_internal_open_cocs integer := 0;
  v_stat_certs jsonb := '[]'::jsonb;
  v_ct_row record;
  v_eval_row record;
  v_existing_exp date;
  v_sr record;
  v_sr_eval record;
  v_new_flag_eval jsonb;
  v_old_flag_eval jsonb;
  v_own_soc varchar(20) := private.own_society_code();
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  v_delivery_date := coalesce(nullif(p_inputs->>'delivery_date', '')::date, p_ship.delivery_date, p_ship.build_date);
  v_prev_soc := nullif(upper(btrim(coalesce(
    p_inputs->>'previous_society',
    p_ship.previous_society,
    case when p_ship.classed_by is not null and p_ship.classed_by <> v_own_soc then p_ship.classed_by end,
    ''
  ))), '');
  v_prev_flag := coalesce(nullif(upper(btrim(p_inputs->>'previous_flag_code')), ''), p_ship.flag_code);
  v_new_flag := coalesce(nullif(upper(btrim(p_inputs->>'proposed_flag_code')), ''), p_ship.flag_code);
  v_is_esp := coalesce((p_inputs->>'is_esp')::boolean, p_ship.type_iacs in ('BC', 'OT', 'CT'));
  if v_delivery_date is not null then
    v_age := round(((v_req_date - v_delivery_date)::numeric / 365.25), 2);
  end if;

  if v_prev_soc is not null then
    select cs.is_qscs_compliant into v_prev_qscs
      from core.classification_society cs
     where cs.code = v_prev_soc;
  end if;
  if p_inputs ? 'previous_society_qscs' then
    v_prev_qscs := (p_inputs->>'previous_society_qscs')::boolean;
  end if;

  select id into v_toca_cat_id from core.survey_audit_catalog where code = 'OCC-TOCA' limit 1;
  select id into v_cof_cat_id from core.survey_audit_catalog where code = 'OCC-COF' limit 1;

  -- 1. Route selection (Class + Statutory)
  if v_flag_change_only then
    v_entry_route := 'flag_change_only';
    v_stat_route := 'pr28';
  elsif v_at_delivery and coalesce(v_prev_qscs, false) then
    v_entry_route := 'pr1a_delivery';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  elsif (
    v_prev_soc = v_own_soc
    or (v_prev_soc is null and p_ship.classed_by = v_own_soc)
  ) and (v_prev_status = 'withdrawn' or p_ship.class_status = 'W') then
    v_entry_route := 'readmission';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'none' end;
  elsif p_ship.is_inland_waterway is true or coalesce(p_ship.gross_tonnage, 999) <= 100 then
    v_entry_route := 'ho_review';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'none' end;
  elsif coalesce(v_prev_qscs, false)
        and coalesce(v_compliant_report, true) is true
        and (
          v_prev_status in ('active', 'suspended')
          or (v_prev_status = 'withdrawn' and v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) <= 183)
        ) then
    v_entry_route := 'pr1a';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  elsif v_prev_soc is null or v_prev_qscs is false or v_compliant_report is false
        or (v_prev_status = 'withdrawn' and v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) > 183) then
    v_entry_route := 'pr1d';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  else
    v_entry_route := 'ho_review';
    v_stat_route := case when v_new_flag <> v_prev_flag then 'pr28' else 'pr12' end;
  end if;

  -- 2. Class Track Requirements
  if v_entry_route in ('pr1a', 'pr1a_delivery') then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR1A', 'revision', 'Rev.11'));

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'pr1a_owner_request_and_status',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.2 / A.1.3',
        'kind', 'document_review', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Obtain Owner written transfer request with authorization and losing-society Form L survey status (notify losing society within 2 working days; owner-supplied status permitted after 3 working days for interim only with statement).',
        'evidence_required', 'Signed Owner TOC request + Form G + Form L (Parts A/A-1)'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_flag_notification',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.4.3',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Notify Flag Administration and allow 3 working days for any additional instructions prior to issuing Interim Certificate of Class.',
        'evidence_required', 'Flag notification record and response/3-working-day elapsed confirmation'
      )
    );

    -- Age-15 overdue gate (PR1A A.1.4.1)
    v_resp_soc := case when coalesce(v_age, 15) < 15 then 'gaining' else 'losing' end;
    if v_has_overdue then
      v_overdue_basis := case
        when v_has_overdue_surveys and v_has_overdue_cocs then format('overdue LS survey (LS due date %s) and overdue CoC(s)', v_ls_due_date)
        when v_has_overdue_surveys then format('overdue LS survey (LS due date %s)', v_ls_due_date)
        else 'overdue CoC(s)'
      end;
      v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
        'requirement_code', 'pr1a_overdue_clearance',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.4.1',
        'kind', 'overdue_clearance', 'blocks_stage', 'interim', 'owner_department_type', case when v_resp_soc = 'losing' then 'ho_toca' else 'local_office' end, 'responsible_society', v_resp_soc,
        'mandatory', true, 'credit_periodical', false,
        'due_date', case when v_has_overdue_surveys then v_ls_due_date else null end,
        'description', case
          when v_resp_soc = 'gaining' then format('Vessel age %s (< 15 yrs): Gaining Society must clear %s prior to Interim Certificate of Class.', coalesce(v_age::text, 'unknown'), v_overdue_basis)
          else format('Vessel age %s (>= 15 yrs): Losing Society must clear %s (evidenced by updated Form L) prior to Interim Certificate of Class.', coalesce(v_age::text, 'unknown'), v_overdue_basis)
        end,
        'evidence_required', case when v_resp_soc = 'gaining' then 'Surveyor clearance report' else 'Updated Form L from losing society confirming zero overdue items' end
      ));
    end if;

    -- Hull survey scope by age band (PR1A B.2.1.1)
    if v_direct_voyage then
      v_hull_desc := 'PR1A Direct Voyage Exception: Maximum practicable entry survey at first port (minimum Annual Hull + Machinery scope) for single non-trading voyage to repair/drydock port.';
      v_hull_clause := 'A.1.4.2';
    elsif v_age is null then
      v_hull_desc := 'Vessel delivery date missing: HO review required to confirm PR1A B.2.1.1 hull survey age band.';
      v_hull_clause := 'B.2.1.1';
    elsif v_age < 5 then
      v_hull_desc := format('Class Entry Hull Survey (Age %s < 5 yrs): Annual Survey scope.', v_age);
      v_hull_clause := 'B.2.1.1(i)';
    elsif v_age < 10 then
      v_hull_desc := format('Class Entry Hull Survey (Age %s, 5 to <10 yrs): Annual Survey + representative ballast spaces.', v_age);
      v_hull_clause := 'B.2.1.1(ii)';
    elsif v_age >= 20 then
      v_hull_desc := format('Class Entry Hull Survey (Age %s >= 20 yrs): Full Special Survey of Hull.', v_age);
      v_hull_clause := 'B.2.1.1(v)';
    elsif v_age >= 15 and v_is_esp then
      v_hull_desc := format('Class Entry Hull Survey (Age %s, 15 to <20 yrs, UR Z10 ESP): Special or Intermediate Survey scope (whichever is due next).', v_age);
      v_hull_clause := 'B.2.1.1(iv)';
    else
      v_hull_desc := format('Class Entry Hull Survey (Age %s, 10 to <20 yrs): Annual Survey + representative ballast and cargo spaces.', v_age);
      v_hull_clause := 'B.2.1.1(iii)';
    end if;

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'pr1a_hull_entry_survey',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', v_hull_clause,
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', v_credit_periodical,
        'description', v_hull_desc,
        'evidence_required', 'Completed OCC-TOCA checklist & hull survey report'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_machinery_entry_survey',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'B.2.1.2(i-ix)',
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', v_credit_periodical,
        'description', 'Class Entry Machinery Survey (B.2.1.2 items i-ix: general examination, bilge/fire/steering, boilers, pressure vessels, electrical/insulation, automation/UMS).',
        'evidence_required', 'Completed machinery examination items in OCC-TOCA checklist'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_annex3_record_review',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.8',
        'kind', 'record_review', 'blocks_stage', 'full_term', 'owner_department_type', 'ho_toca', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Documented review of losing-society classification records (PR1A Annex 3) by authorized HO person prior to final entry into class.',
        'evidence_required', 'Signed Annex 3 record review + Form L Part B'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_section_c_plans',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'B.1.1 / Section C',
        'kind', 'plan_appraisal', 'blocks_stage', 'full_term', 'owner_department_type', 'plan_approval_centre', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Submission of PR1A Section C plans prior to Full-Term Certificate of Class (or recorded HO internal review if not practicable to obtain).',
        'evidence_required', 'Section C plan set or recorded B.1.1 internal review'
      )
    );

  elsif v_entry_route = 'pr1d' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR1D', 'revision', 'Rev.3'));

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'pr1d_owner_notice_and_request',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'A.1.1 / A.1.2',
        'kind', 'document_review', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Written notice to Owner of PR1D surveys & plan appraisal prerequisites; signed Owner written request for classification.',
        'evidence_required', 'Written notice + signed Owner request'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_flag_notification',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'A.1.3',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Provide Flag Administration 3 working days to supply any further instructions prior to Interim Certificate of Class.',
        'evidence_required', 'Flag notification log'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_plan_appraisal',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'B.1.1 / B.1.3-B.1.4',
        'kind', 'plan_appraisal', 'blocks_stage', 'interim', 'owner_department_type', 'plan_approval_centre', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Complete plan appraisal verifying compliance with RINA Rules (minor outstanding items permitted only via PR35 time-limited CoC; equivalent technical data mandatory before Full Term).',
        'evidence_required', 'Plan Appraisal Approval Report'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_special_hull_machinery_utm',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', case when v_prior_qscs_5y and not v_altered then 'B.2.3 (Special Consideration)' else 'B.2.1.1' end,
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', case
          when v_prior_qscs_5y and not v_altered then 'PR1D B.2.3 Special Consideration (prior QSCS class within 5 years, unaltered): Reduced scope permitted by HO, never less than PR1A B.2.1 requirements.'
          else 'PR1D B.2.1.1: Full Special Survey of Hull & Machinery including Ultrasonic Thickness Measurements (UTM), Dry-docking, Tailshaft, and Boiler/Pressure Vessel surveys.'
        end,
        'evidence_required', 'Completed Special Survey, UTM, Drydock, Tailshaft & Boiler reports'
      )
    );

  elsif v_entry_route = 'readmission' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR1C', 'revision', 'RINA Pt.A Ch.2 Sec.3'));

    select count(*)::int into v_internal_overdue_audits
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) < v_req_date;

    select count(*)::int into v_internal_open_cocs
      from fleet.finding_comment fc
     where fc.ship_id = p_ship_id
       and fc.is_active is true
       and coalesce(fc.status, 'O') in ('O', 'P');

    v_reqs := v_reqs || jsonb_build_array(
      jsonb_build_object(
        'requirement_code', 'readmission_owner_request',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.1]',
        'kind', 'document_review', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Written Owner request for RINA Class Readmission with declaration of any alterations, casualties, or repairs carried out since class withdrawal.',
        'evidence_required', 'Signed Owner Readmission Request & Alteration Declaration'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_flag_notification',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'PR1C / Flag Instructions',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Notify Flag Administration of RINA Class Readmission and confirm statutory certificate reinstatement instructions.',
        'evidence_required', 'Flag Administration notification / instruction record'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_internal_history_clearance',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.2]',
        'kind', 'overdue_clearance', 'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', format(
          'Clear all overdue RINA surveys (%s overdue in MMS) and open Conditions of Class / recommendations (%s open in MMS) that triggered withdrawal plus any surveys fallen due during withdrawal.',
          v_internal_overdue_audits, v_internal_open_cocs
        ),
        'evidence_required', 'Internal RINA survey status clearance & CoC closure report'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_survey_scope',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference',
        case
          when v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) <= 183 and not v_altered
            then 'Pt.A Ch.2 Sec.3 [1.3.1] (<= 6m)'
          else 'Pt.A Ch.2 Sec.3 [1.3.2] (> 6m / Altered)'
        end,
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', case
          when v_withdrawn_date is not null and (v_req_date - v_withdrawn_date) <= 183 and not v_altered
            then 'Short-term RINA Readmission Survey (withdrawn <= 6 months, unaltered): minimum Annual / Class Entry scope plus all surveys fallen due since withdrawal; existing approved RINA plans remain valid.'
          else 'Extended RINA Readmission Special Survey (withdrawn > 6 months, unknown withdrawal date, or altered): HO-scoped Hull & Machinery Special Survey including dry-docking and UTM per vessel age and time out of class.'
        end,
        'evidence_required', 'Completed RINA Readmission Survey Report'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_ho_final_record_verification',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.4]',
        'kind', 'record_review', 'blocks_stage', 'full_term', 'owner_department_type', 'ho_toca', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'HO technical verification of completed readmission survey reports, internal RINA survey status, and statutory certificate alignment prior to Full-Term Class Certificate and restoring class_status = V.',
        'evidence_required', 'Signed HO Readmission Verification Record'
      )
    );

    if v_altered then
      v_reqs := v_reqs || jsonb_build_array(
        jsonb_build_object(
          'requirement_code', 'readmission_alteration_plan_appraisal',
          'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.3.3]',
          'kind', 'plan_appraisal', 'blocks_stage', 'interim', 'owner_department_type', 'plan_approval_centre', 'responsible_society', 'gaining',
          'mandatory', true, 'credit_periodical', false,
          'description', 'Plan appraisal strictly for alterations, conversions, or structural/machinery modifications carried out since class withdrawal (existing unchanged RINA-approved plans are not re-appraised).',
          'evidence_required', 'Alteration Plan Appraisal Approval Report'
        )
      );
    end if;
  end if;

  -- Carry-over non-overdue conditions from losing society (PR1A A.1.5)
  if jsonb_typeof(p_inputs->'carried_over_conditions') = 'array' then
    for v_coc in select * from jsonb_array_elements(p_inputs->'carried_over_conditions') loop
      v_idx := v_idx + 1;
      v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
        'requirement_code', format('carryover_coc_%s', v_idx),
        'procedure_code', upper(coalesce(v_entry_route, 'PR1A')),
        'procedure_revision', case when v_entry_route = 'pr1d' then 'Rev.3' else 'Rev.11' end,
        'clause_reference', 'A.1.5',
        'kind', 'condition_carryover',
        'blocks_stage', 'none',
        'owner_department_type', 'local_office',
        'responsible_society', 'gaining',
        'mandatory', true,
        'credit_periodical', false,
        'due_date', nullif(v_coc->>'due_date', ''),
        'description', coalesce(v_coc->>'description', 'Carried-over Condition of Class from losing society'),
        'evidence_required', 'Recorded in fleet.finding_comment preserving original due date'
      ));
    end loop;
  end if;

  -- 3. Statutory Track Requirements (PR12 Rev.5 or PR28 Rev.2)
  if v_stat_route in ('pr12', 'pr28') then
    if p_inputs ? 'statutory_certificates' then
      if jsonb_typeof(p_inputs->'statutory_certificates') = 'array' then
        v_stat_certs := p_inputs->'statutory_certificates';
      end if;
    else
      -- Auto-seed REQUIRED statutory certificates from vessel applicability rules (excluding CL & ISM/ISPS/MLC/DOC)
      for v_ct_row in
        select ct.code
          from core.certificate_type ct
         where (ct.flag_code is null or ct.flag_code = v_new_flag)
           and ct.code not in ('CL', 'SMC', 'ISPS', 'MLC', 'DOC')
         order by ct.code
      loop
        select * into v_eval_row
          from private.eval_ship_cert_applicability(p_ship_id, v_ct_row.code, v_req_date);
        if v_eval_row.decision = 'REQUIRED' then
          select c.expiry_date into v_existing_exp
            from fleet.certificate c
           where c.ship_id = p_ship_id
             and c.cert_code = v_ct_row.code
             and c.is_active is true
           order by c.expiry_date desc nulls last
           limit 1;
          v_stat_certs := v_stat_certs || jsonb_build_array(jsonb_build_object(
            'cert_code', v_ct_row.code,
            'state', 'permanent',
            'expiry_date', v_existing_exp
          ));
        end if;
      end loop;
    end if;
  end if;

  if v_stat_route = 'pr12' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR12', 'revision', 'Rev.5'));
    if jsonb_array_length(v_stat_certs) > 0 then
      for v_cert in select * from jsonb_array_elements(v_stat_certs) loop
        v_cert_code := upper(btrim(coalesce(v_cert->>'cert_code', '')));
        if v_cert_code = '' or v_cert_code in ('SMC', 'ISPS', 'MLC', 'DOC') then
          continue; -- PR12 2.2 excludes ISM/ISPS (PR18) and MLC (PR36)
        end if;
        v_cert_state := lower(btrim(coalesce(v_cert->>'state', 'permanent')));
        v_cert_expiry := nullif(v_cert->>'expiry_date', '')::date;
        v_cert_detainable := coalesce((v_cert->>'has_detainable_deficiencies')::boolean, false);

        if v_entry_route = 'pr1d' then
          v_stat_scope := format('PR12 5.1 (%s): PR1D entry requires full Renewal Survey before replacing statutory certificate.', v_cert_code);
          v_stat_clause := '5.1';
        elsif v_cert_state in ('expired', 'extended') then
          v_stat_scope := format('PR12 5.2.1 (%s): Existing certificate is %s; full Renewal Survey required.', v_cert_code, v_cert_state);
          v_stat_clause := '5.2.1';
        elsif v_cert_detainable then
          v_stat_scope := format('PR12 5.2.4 (%s): Detainable/significant deficiencies present; full Renewal Survey required.', v_cert_code);
          v_stat_clause := '5.2.4';
        elsif v_cert_code = 'PSS' then
          v_stat_scope := 'PR12 5.2.2 (PSS): Passenger Ship Safety Certificate requires Renewal Survey.';
          v_stat_clause := '5.2.2';
        elsif v_cert_code = 'SR' then
          v_stat_scope := 'PR12 5.2.2 (SR): Safety Radio requires Renewal (non-HSSC) or Periodical (HSSC) Survey.';
          v_stat_clause := '5.2.2';
        else
          v_stat_scope := format('PR12 5.2.2 (%s): Mandatory Annual Survey scope%s. Validity locked not beyond replaced certificate (%s) unless credited as renewal.',
            v_cert_code,
            case when v_cert_state = 'conditional' then ' + re-examine listed deficiencies (5.2.3)' else '' end,
            coalesce(v_cert_expiry::text, 'existing expiry')
          );
          v_stat_clause := case when v_cert_state = 'conditional' then '5.2.2 / 5.2.3' else '5.2.2 / 6.1' end;
        end if;

        v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
          'requirement_code', format('pr12_stat_%s', lower(v_cert_code)),
          'procedure_code', 'PR12', 'procedure_revision', 'Rev.5', 'clause_reference', v_stat_clause,
          'kind', 'statutory_survey', 'cert_code', v_cert_code, 'survey_catalog_id', v_toca_cat_id,
          'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
          'mandatory', true, 'credit_periodical', false,
          'existing_cert_state', v_cert_state,
          'existing_cert_expiry', v_cert_expiry,
          'description', v_stat_scope,
          'evidence_required', 'Completed statutory survey report & approved statutory manuals'
        ));
      end loop;
    end if;

  elsif v_stat_route = 'pr28' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR28', 'revision', 'Rev.2'));
    v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
      'requirement_code', 'pr28_markings_and_docs',
      'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', '3.1',
      'kind', 'statutory_survey', 'survey_catalog_id', v_cof_cat_id,
      'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
      'mandatory', true, 'credit_periodical', false,
      'description', 'Verify updated Flag, Port of Registry, Vessel Name, Call Sign/MMSI/EPIRB/AIS/LRIT on statutory documents and life-saving appliances.',
      'evidence_required', 'Completed OCC-COF checklist'
    ));

    if jsonb_array_length(v_stat_certs) > 0 then
      for v_cert in select * from jsonb_array_elements(v_stat_certs) loop
        v_cert_code := upper(btrim(coalesce(v_cert->>'cert_code', '')));
        if v_cert_code = '' or v_cert_code in ('SMC', 'ISPS', 'MLC', 'DOC') then
          continue; -- PR28 2.2 excludes ISM/ISPS/MLC (PR9, PR24, PR36)
        end if;
        v_cert_expiry := nullif(v_cert->>'expiry_date', '')::date;
        v_old_flag_party := coalesce((v_cert->>'old_flag_convention_party')::boolean, true);
        v_soc_auth_old_flag := coalesce((v_cert->>'society_authorized_by_old_flag')::boolean, true);
        v_in_window := coalesce((v_cert->>'in_periodic_window')::boolean, false);
        v_done_within_3m := coalesce((v_cert->>'surveyed_within_3m')::boolean, false);

        -- A2: Check proposed (new) flag RO delegation authorization first
        if v_new_flag is not null then
          v_new_flag_eval := private.resolve_certificate_issuance_policy(
            p_ship.id, v_cert_code, 'full_term', now(), null,
            jsonb_build_object('flag_code', v_new_flag), false
          );
          if coalesce(v_new_flag_eval->>'decision', '') in ('NOT_AUTHORIZED', 'UNDETERMINED')
             or coalesce(v_new_flag_eval->>'auth_level', '') = 'admin_only' then
            v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
              'requirement_code', format('pr28_flag_admin_%s', lower(v_cert_code)),
              'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', '2.1 / RO',
              'kind', 'flag_notification', 'cert_code', v_cert_code, 'survey_catalog_id', null,
              'blocks_stage', 'statutory_certificate', 'owner_department_type', 'ho_toca', 'responsible_society', 'flag',
              'mandatory', true, 'credit_periodical', false,
              'existing_cert_expiry', v_cert_expiry,
              'description', format('PR28 (%s under %s): %s', v_cert_code, v_new_flag, coalesce(v_new_flag_eval->>'reason_detail', 'Flag Administration retains issuance or RO is not authorized.')),
              'evidence_required', 'Flag Administration authorization / direct issuance confirmation'
            ));
            continue;
          end if;
        end if;

        -- A2: Derive old-flag society authorization from delegation matrix when an instrument is configured
        if v_prev_flag is not null then
          v_old_flag_eval := private.resolve_certificate_issuance_policy(
            p_ship.id, v_cert_code, 'full_term', now(), null,
            jsonb_build_object('flag_code', v_prev_flag), false
          );
          if coalesce(v_old_flag_eval->>'reason_code', '') <> 'no_active_delegation_instrument' then
            v_soc_auth_old_flag := (
              coalesce(v_old_flag_eval->>'decision', '') = 'AUTHORIZED'
              and coalesce(v_old_flag_eval->>'auth_level', '') <> 'admin_only'
            );
            if coalesce(v_old_flag_eval->>'reason_code', '') = 'flag_not_convention_party' then
              v_old_flag_party := false;
            end if;
          end if;
        end if;

        if v_cert_code = 'TM' then
          if v_old_flag_party and not v_altered then
            v_stat_scope := 'ITC 1969 Art. 10(3) / PR28 (TM): Existing International Tonnage Certificate (1969) remains valid for up to 3 months on flag transfer between Contracting Governments. Register previous-flag TM (REG, max 3 months) or issue a new TM if authorized by the gaining Flag.';
            v_stat_clause := 'ITC 69 Art. 10(3)';
          else
            v_stat_scope := 'ITC 1969 / PR28 (TM): Losing flag is not an ITC 1969 party or vessel altered — new International Tonnage Certificate (TM) required immediately upon flag transfer.';
            v_stat_clause := 'ITC 69 Art. 7 / 10';
          end if;
          v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
            'requirement_code', 'pr28_flag_tm',
            'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', v_stat_clause,
            'kind', 'statutory_survey', 'cert_code', 'TM', 'survey_catalog_id', v_cof_cat_id,
            'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
            'mandatory', true, 'credit_periodical', false,
            'existing_cert_expiry', v_cert_expiry,
            'description', v_stat_scope,
            'evidence_required', 'New TM issued or previous-flag TM registered (REG, max 3 months under ITC 1969 Art. 10(3))'
          ));
          v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
            'requirement_code', 'pr28_full_term_tm',
            'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', 'ITC 69 Art. 10(3)',
            'kind', 'statutory_survey', 'cert_code', 'TM', 'survey_catalog_id', null,
            'blocks_stage', 'full_term', 'owner_department_type', 'ho_toca', 'responsible_society', 'gaining',
            'mandatory', true, 'credit_periodical', false,
            'existing_cert_expiry', v_cert_expiry,
            'description', 'ITC 1969 Art. 10(3) (TM): HO/Plan Approval to verify tonnage calculations and issue gaining-flag Full-Term International Tonnage Certificate (1969) within 3 months of flag transfer.',
            'evidence_required', 'Full-Term International Tonnage Certificate (1969) issued under gaining flag'
          ));
          continue;
        end if;

        if not v_old_flag_party or not v_soc_auth_old_flag then
          v_stat_scope := format('PR28 3.6 (%s): Old flag not party or society not authorized by old flag — Initial/Renewal Survey required.', v_cert_code);
          v_stat_clause := '3.6';
        elsif v_cert_code = 'SR' then
          v_stat_scope := 'PR28 3.2 / 3.5 (SR): Safety Radio Renewal/Periodical Survey required (prior 3-month survey cannot be credited per PR28 3.5).';
          v_stat_clause := '3.2 / 3.5';
        elsif v_done_within_3m then
          v_stat_scope := format('PR28 3.5 (%s): Survey completed within prior 3 months may be credited subject to verification.', v_cert_code);
          v_stat_clause := '3.5';
        elsif v_cert_code = 'SPP' then
          v_stat_scope := 'PR28 3.2 (SPP): MARPOL Annex IV Sewage Pollution Prevention requires Renewal Survey.';
          v_stat_clause := '3.2';
        elsif v_cert_code = 'PSS' then
          v_stat_scope := 'PR28 3.2 (PSS): Passenger Ship Safety requires Construction Annual + LSA/Fire-fighting + Safety Radio.';
          v_stat_clause := '3.2';
        elsif v_in_window then
          v_stat_scope := format('PR28 3.4 (%s): Within periodic window — carry out appropriate Periodic/Renewal Survey.', v_cert_code);
          v_stat_clause := '3.4';
        else
          v_stat_scope := format('PR28 3.2 / 1.3 (%s): Out-of-window Change of Flag Annual scope (additional survey; does not replace periodic survey credit).', v_cert_code);
          v_stat_clause := '3.2 / 1.3';
        end if;

        v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
          'requirement_code', format('pr28_flag_%s', lower(v_cert_code)),
          'procedure_code', 'PR28', 'procedure_revision', 'Rev.2', 'clause_reference', v_stat_clause,
          'kind', 'statutory_survey', 'cert_code', v_cert_code, 'survey_catalog_id', v_cof_cat_id,
          'blocks_stage', 'statutory_certificate', 'owner_department_type', 'local_office', 'responsible_society', 'gaining',
          'mandatory', true, 'credit_periodical', v_in_window,
          'existing_cert_expiry', v_cert_expiry,
          'description', v_stat_scope,
          'evidence_required', 'Completed Change-of-Flag survey & gaining-flag instructions check'
        ));
      end loop;
    end if;
  end if;

  -- 4. Additive Society / Flag Standing Overlay Rules (Layer 3)
  -- Strictly additive on top of mandatory IACS PR1A/PR1C/PR1D/PR12/PR28 baseline.
  -- Ship predicates are evaluated via the unified 31-type condition engine (fail-open on UNKNOWN).
  for v_sr in
    select *
      from core.class_admission_standing_rule sr
     where sr.is_active is true
       and sr.effective_from <= v_req_date
       and (sr.effective_to is null or sr.effective_to >= v_req_date)
       and (sr.entry_route = 'any' or sr.entry_route = v_entry_route)
       and (sr.statutory_route = 'any' or sr.statutory_route = v_stat_route)
     order by sr.rule_code
  loop
    select * into v_sr_eval
      from private.eval_class_admission_standing_rule(p_ship_id, v_sr.id, v_req_date, v_new_flag);
    if not v_sr_eval.is_applicable then
      continue;
    end if;

    v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
      'requirement_code', 'standing_' || lower(v_sr.rule_code),
      'source', 'standing_rule',
      'standing_rule_id', v_sr.id,
      'procedure_code', v_sr.procedure_code,
      'procedure_revision', v_sr.procedure_revision,
      'clause_reference', v_sr.clause_reference,
      'kind', v_sr.kind,
      'survey_catalog_id', v_sr.survey_catalog_id,
      'cert_code', v_sr.cert_code,
      'blocks_stage', v_sr.blocks_stage,
      'owner_department_type', v_sr.owner_department_type,
      'responsible_society', v_sr.responsible_society,
      'mandatory', v_sr.mandatory,
      'credit_periodical', false,
      'description', case
        when v_sr_eval.missing_warning is not null
          then v_sr.description || ' [' || v_sr_eval.missing_warning || ']'
        else v_sr.description
      end,
      'evidence_required', v_sr.evidence_required
    ));
  end loop;

  return jsonb_build_object(
    'entryRoute', v_entry_route,
    'statutoryRoute', v_stat_route,
    'vesselAgeYears', v_age,
    'procedureManifest', v_manifest,
    'scopeHash', md5(v_entry_route || '|' || v_stat_route || '|' || v_reqs::text),
    'requirements', v_reqs
  );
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
  perform set_config('mms.posting_report_id', p_job_report_id::text, true);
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
      update fleet.ship_retroactive_requirement
         set closed_report_id = p_job_report_id
       where finding_comment_id = v_fl.finding_comment_id;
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
      and v_cl.action_code not in ('W', 'REG')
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

    if v_cl.action_code in ('I', 'RI', 'REG') and v_cl.ref_certificate_id is null then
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
        -- A1: Gate PR28 Full-Term statutory certificate posting until Change-of-Flag has been effected
        if v_is_statutory and v_cl.validity_type = 'F' and v_job.ship_id is not null then
          declare
            v_pr28_adm_id uuid;
          begin
            select a.id into v_pr28_adm_id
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
               and a.statutory_route = 'pr28'
               and a.status in ('scope_approved', 'interim_issued', 'final_entered')
             order by a.assessment_revision desc
             limit 1;

            if v_pr28_adm_id is not null and not exists (
              select 1 from fleet.ship_flag_history fh where fh.assessment_id = v_pr28_adm_id
            ) then
              raise exception 'flag_change_not_yet_effected: PR28 Full-Term statutory certificate % cannot be posted before api.ship_flag_change_effect is recorded for this assessment',
                v_cl.cert_code
                using errcode = '22023';
            end if;
          end;
        end if;

        insert into fleet.certificate (
          certificate_no, version, ship_id, org_id, certificate_template_code,
          status, issuing_society_code, cert_code, validity_type, category,
          internal_category, description, issue_date, expiry_date, extended_date,
          mlc_declaration_date, mlc_declaration_place, doc_administration,
          cert_document_id, draft_document_id,
          document_outcome_code, delegation_evaluation_id, flag_code_at_issuance,
          utn, place_of_issue, form_data, data_snapshot,
          pdf_sha256, signed_at, signer_subject, signature_level, issued_pdf_storage_key,
          is_active, created_by, updated_by
        ) values (
          v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
          'V', coalesce(nullif(btrim(v_cl.issuing_society_code), ''), private.own_society_code()), v_cl.cert_code, v_cl.validity_type, v_cl.category,
          v_cl.internal_category, v_cl.description, coalesce(v_cl.issue_date, (v_cl.issued_onboard_at at time zone 'UTC')::date, v_done_date),
          v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
          v_cl.mlc_declaration_place, v_cl.doc_administration,
          v_cl.cert_document_id, v_cl.draft_document_id,
          case when v_is_statutory then v_flag_eval->>'document_outcome_code' else v_cl.document_outcome_code end,
          v_eval_id,
          case when v_is_statutory then v_flag_eval->>'flag_code' else v_cl.flag_code_at_issuance end,
          v_cl.utn, v_cl.place_of_issue, coalesce(v_cl.form_data, '{}'::jsonb), v_cl.data_snapshot,
          v_cl.pdf_sha256, v_cl.signed_at, v_cl.signer_subject, v_cl.signature_level, v_cl.issued_pdf_storage_key,
          true, private.uid(), private.uid()
        ) returning id into v_new_cert_id;

        -- WS3: Auto-sync HSSC survey cycle & periodic obligations when an own-issued Full-Term certificate is posted
        if v_job.ship_id is not null and v_cl.action_code <> 'REG' and v_cl.validity_type = 'F' and v_cl.expiry_date is not null then
          declare
            v_sync_adm_id uuid;
            v_credited_renewals text[];
          begin
            select a.id into v_sync_adm_id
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
               and a.status in ('scope_approved', 'interim_issued', 'final_entered')
             order by a.assessment_revision desc
             limit 1;

            select coalesce(array_agg(distinct coalesce(sa.certificate_type_code, cat.certificate_type_code)), '{}'::text[])
              into v_credited_renewals
              from survey.survey_line sl
              left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
              left join core.survey_audit_catalog cat on cat.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
             where sl.job_id = v_job.id
               and sl.execution_status = 'completed'
               and sl.credit_periodical is true
               and coalesce(sa.obligation_kind, cat.obligation_kind,
                     case when cat.id is not null then private.infer_obligation_kind(cat.code, cat.survey_audit_type_code, cat.item_kind) end
                   ) in ('renewal', 'audit_renewal');

            perform private.sync_certificate_survey_obligations(
              v_job.ship_id,
              v_new_cert_id,
              v_sync_adm_id,
              v_credited_renewals
            );
          end;
        end if;

        -- Layer 2 write-back: persist living ship certificate technical data for future renewals/reissues
        if v_job.ship_id is not null and v_cl.form_data is not null and v_cl.form_data <> '{}'::jsonb then
          insert into fleet.ship_certificate_data (
            ship_id, cert_code, form_data, last_certificate_id, last_template_code, created_by, updated_by
          ) values (
            v_job.ship_id, v_cl.cert_code, v_cl.form_data, v_new_cert_id, v_cl.certificate_template_code, private.uid(), private.uid()
          )
          on conflict (ship_id, cert_code) do update
             set form_data = fleet.ship_certificate_data.form_data || excluded.form_data,
                 last_certificate_id = excluded.last_certificate_id,
                 last_template_code = coalesce(excluded.last_template_code, fleet.ship_certificate_data.last_template_code),
                 updated_by = private.uid(),
                 updated_at = now(),
                 row_version = fleet.ship_certificate_data.row_version + 1;
        end if;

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
    elsif v_cl.action_code not in ('I', 'RI', 'REG') then
      raise exception 'invalid_certificate_action: action % requires ref_certificate_id', v_cl.action_code
        using errcode = '22023';
    end if;
  end loop;

  -- 4. Breakdown credits (R3: moved from approve to release, idempotent per job)
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id, p_job_report_id);

  -- 4a. Sync PR28 Tonnage (TM) full-term due date when a previous-flag TM is registered under ITC 1969 Art. 10(3)
  update survey.class_admission_requirement r
     set due_date = coalesce(cl.expiry_date, r.due_date),
         resolution_remarks = coalesce(r.resolution_remarks, format('Previous-flag TM registered (REG) until %s under ITC 1969 Art. 10(3); HO Full-Term TM required before expiry.', cl.expiry_date)),
         updated_by = private.uid()
    from survey.certificate_line cl,
         survey.class_admission_assessment a
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.cert_code = 'TM'
     and cl.action_code = 'REG'
     and r.assessment_id = a.id
     and r.requirement_code = 'pr28_full_term_tm'
     and r.status in ('open', 'in_progress')
     and a.status in ('scope_approved', 'interim_issued')
     and (
       (v_job.survey_request_id is not null and a.survey_request_id = v_job.survey_request_id)
       or a.final_entry_job_id = v_job.id
       or exists (
         select 1
           from survey.class_admission_requirement r_sl
           join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
          where r_sl.assessment_id = a.id
            and sl.job_id = v_job.id
       )
     );

  -- 4b. Auto-satisfy completed TOCA / Change-of-Flag survey requirements and auto-issue Interim CL when all interim gates are clear
  update survey.class_admission_requirement r
     set status = 'satisfied',
         resolved_by = private.uid(),
         resolved_at = now(),
         resolution_remarks = coalesce(r.resolution_remarks, format('Completed via released job report rev %s', v_report.revision_no)),
         updated_by = private.uid()
    from survey.survey_line sl
   where r.linked_survey_line_id = sl.id
     and sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and r.status in ('open', 'in_progress');

  declare
    v_adm survey.class_admission_assessment;
    v_ship_flag varchar(3);
    v_open_interim integer;
    v_eff_date date := coalesce(v_report.last_attendance_date, current_date);
    v_dec_id uuid;
  begin
    for v_adm in
      select a.*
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
         and a.status = 'scope_approved'
         and a.entry_route <> 'flag_change_only'
       for update
    loop
      select count(*)::int into v_open_interim
        from survey.class_admission_requirement r
       where r.assessment_id = v_adm.id
         and r.blocks_stage = 'interim'
         and r.mandatory is true
         and r.status not in ('satisfied', 'waived');

      if v_open_interim = 0
         and not exists (
           select 1
             from fleet.finding_comment fc
            where fc.ship_id = v_adm.ship_id
              and fc.finding_type = 'C'
              and fc.is_active is true
              and fc.status = 'A'
              and coalesce(fc.postponed_due_date, fc.due_date) < current_date
         )
         and (
           private.active_role() in ('int_manager', 'int_compliance')
           or private.user_in_department('ho_toca')
         ) then
        insert into survey.class_admission_decision (
          assessment_id, decision, effective_date, decision_basis, decided_by_basis, approved_by, created_by
        ) values (
          v_adm.id, 'issue_interim', v_eff_date,
          format('Auto-issued Interim Certificate of Classification on release of TOCA job report rev %s', v_report.revision_no),
          'report_release_auto',
          private.uid(), private.uid()
        ) returning id into v_dec_id;

        update survey.class_admission_assessment
           set status = 'interim_issued',
               interim_issued_at = now(),
               updated_by = private.uid()
         where id = v_adm.id;

        select flag_code into v_ship_flag from fleet.ship where id = v_adm.ship_id;

        if not exists (
          select 1 from fleet.certificate c
           where c.ship_id = v_adm.ship_id
             and c.cert_code = 'CL'
             and c.validity_type = 'I'
             and c.is_active is true
        ) then
          insert into fleet.certificate (
            ship_id, status, issuing_society_code, cert_code, validity_type,
            category, internal_category, description, issue_date, expiry_date,
            flag_code_at_issuance, is_active, created_by
          ) values (
            v_adm.ship_id, 'V', private.own_society_code(), 'CL', 'I',
            'IC', 'CL',
            left('Interim Certificate of Classification (' || upper(v_adm.entry_route) || ')', 120),
            v_eff_date,
            (v_eff_date + interval '5 months')::date,
            coalesce(v_adm.proposed_flag_code, v_ship_flag),
            true, private.uid()
          );
        end if;

        perform private.emit_event(
          'survey.class_admission.decided', 'success', 'ship', v_adm.ship_id,
          v_unit_id, format('Auto-issued Interim CL via released job report rev %s', v_report.revision_no),
          jsonb_build_object('assessment_id', v_adm.id, 'decision_id', v_dec_id, 'decision', 'issue_interim', 'job_report_id', p_job_report_id)
        );
      end if;
    end loop;
  end;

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

CREATE OR REPLACE FUNCTION report_build_snapshot(
    p_job_id uuid,
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_ship fleet.ship;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  select * into v_job from survey.job where id = p_job_id;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  return jsonb_build_object(
    'reportId', p_job_report_id,
    'jobId', p_job_id,
    'revisionNo', v_report.revision_no,
    'workflowTypeCode', v_report.workflow_type_code,
    'jobType', v_job.job_type,
    'shipId', v_job.ship_id,
    'shipName', v_ship.name,
    'shipImoNumber', v_ship.imo_number,
    'location', v_job.location,
    'description', v_job.description,
    'amendmentReasonCode', v_report.amendment_reason_code,
    'amendmentReasonText', v_report.amendment_reason_text,
    'lastAttendanceDate', v_report.last_attendance_date,
    'surveyLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'surveyAuditId', sl.survey_audit_id,
        'surveyCatalogId', sl.survey_catalog_id,
        'description', sl.description,
        'executionStatus', sl.execution_status,
        'dueDate', sl.due_date,
        'postponementDate', sl.postponement_date,
        'windowFrom', sl.window_from,
        'windowTo', sl.window_to,
        'completedDate', sl.completed_date,
        'advanceMode', sl.advance_mode,
        'creditPeriodical', sl.credit_periodical,
        'isAdvanceSurvey', sl.is_advance_survey,
        'amendedAnniversaryDate', sl.amended_anniversary_date,
        'advanceReason', sl.advance_reason,
        'dispensationI14g', sl.dispensation_i_14_g,
        'initialized', sl.initialized,
        'postedReportId', sl.posted_report_id,
        'onboardLockedAt', sl.onboard_locked_at,
        'rowVersion', sl.row_version
      ) order by sl.created_at, sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'jobChecklists', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jc.id,
        'surveyLineId', jc.survey_line_id,
        'templateVersionId', jc.template_version_id,
        'templateCode', jc.template_code,
        'templateVersionNumber', jc.template_version_number,
        'targetFlagCode', jc.target_flag_code,
        'applicabilitySnapshot', jc.applicability_snapshot,
        'generatedAt', jc.generated_at
      ) order by jc.generated_at, jc.id)
      from survey.job_checklist jc
      where jc.job_id = p_job_id
    ), '[]'::jsonb),
    'checklistEntries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'surveyLineId', ce.survey_line_id,
        'jobChecklistId', ce.job_checklist_id,
        'itemId', ce.item_id,
        'isAdHoc', ce.is_ad_hoc,
        'itemCode', coalesce(ce.item_code, ci.code),
        'itemContent', coalesce(ce.item_content, ci.content),
        'regReference', coalesce(ce.reg_reference, ci.reg_reference),
        'sectionCode', coalesce(ce.section_code, cs.code),
        'sectionNumber', coalesce(ce.section_number, cs.section_number),
        'sectionTitle', coalesce(ce.section_title, cs.title),
        'isMandatory', ce.is_mandatory,
        'completionStage', ce.completion_stage,
        'isApplicable', ce.is_applicable,
        'applicableReason', ce.applicable_reason,
        'shipBreakdownNodeId', ce.ship_breakdown_node_id,
        'breakdownNodeCode', sbn.code,
        'breakdownNodeName', sbn.name,
        'result', ce.result,
        'remark', ce.remark,
        'notApplicableReason', ce.not_applicable_reason,
        'findingLineId', ce.finding_line_id,
        'completedBy', ce.completed_by,
        'completedByName', cu.display_name,
        'completedAt', ce.completed_at,
        'carriedFromJobId', ce.carried_from_job_id,
        'carriedFromJobNumber', coalesce(csr.request_no, left(cj.id::text, 8)),
        'carriedFromLocation', cj.location,
        'carriedFromOfficeName', cou.name,
        'sourceTemplateCode', ce.source_template_code,
        'scopeOrigin', ce.scope_origin,
        'rowVersion', ce.row_version,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', cep.id,
            'attrKey', cep.attr_key,
            'attrTitle', cep.attr_title,
            'dataType', cep.data_type,
            'unit', cep.unit,
            'selectionOptions', cep.selection_options,
            'minValue', cep.min_value,
            'maxValue', cep.max_value,
            'isRequired', cep.is_required,
            'attrResult', cep.attr_result,
            'rowVersion', cep.row_version
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', ev.id,
            'documentId', ev.document_id,
            'title', d.title,
            'caption', ev.caption,
            'uploadedAt', ev.uploaded_at
          ) order by ev.sort_order, ev.uploaded_at, ev.id)
          from survey.checklist_entry_evidence ev
          join core.document d on d.id = ev.document_id
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidenceCount', (
          select count(*)::int from survey.checklist_entry_evidence ev where ev.checklist_entry_id = ce.id
        )
      ) order by coalesce(ce.section_number, cs.section_number) nulls last, ce.sort_order, ce.id)
      from survey.checklist_entry ce
      left join core.checklist_item ci on ci.id = ce.item_id
      left join core.checklist_section cs on cs.id = ci.section_id
      left join fleet.ship_breakdown_node sbn on sbn.id = ce.ship_breakdown_node_id
      left join iam.app_user cu on cu.id = ce.completed_by
      left join survey.job cj on cj.id = ce.carried_from_job_id
      left join survey.survey_request csr on csr.id = cj.survey_request_id
      left join core.org_unit cou on cou.id = cj.office_unit_id
      where ce.job_id = p_job_id
    ), '[]'::jsonb),
    'findings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'isPrivate', fl.is_private,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'publicFindings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'findingCommentId', fl.finding_comment_id,
        'findingType', fl.finding_type,
        'status', fl.status,
        'severity', fl.severity,
        'dueDate', fl.due_date,
        'postponedDueDate', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'riskMitigation', fl.risk_mitigation,
        'regulatoryReference', fl.regulatory_reference,
        'shipBreakdownNodeId', fl.ship_breakdown_node_id,
        'breakdownNodeCode', bn.code,
        'breakdownNodeName', bn.name,
        'flagConcurrenceDocId', fl.flag_concurrence_doc_id,
        'flagConcurrenceDocTitle', fdoc.title,
        'issuedOnboardAt', fl.issued_onboard_at,
        'onboardLockedAt', fl.onboard_locked_at,
        'postedReportId', fl.posted_report_id,
        'rowVersion', fl.row_version
      ) order by fl.created_at, fl.id)
      from survey.finding_line fl
      left join fleet.ship_breakdown_node bn on bn.id = fl.ship_breakdown_node_id
      left join core.document fdoc on fdoc.id = fl.flag_concurrence_doc_id
      where fl.job_id = p_job_id
        and fl.is_private is false
    ), '[]'::jsonb),
    'certificateLines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificateNo', cl.certificate_no,
        'refCertificateId', cl.ref_certificate_id,
        'actionCode', cl.action_code,
        'certCode', cl.cert_code,
        'validityType', cl.validity_type,
        'category', cl.category,
        'internalCategory', cl.internal_category,
        'description', cl.description,
        'issueDate', cl.issue_date,
        'expiryDate', cl.expiry_date,
        'extendedDate', cl.extended_date,
        'endorsementKind', cl.endorsement_kind,
        'anniversaryIndex', cl.anniversary_index,
        'surveyAuditId', cl.survey_audit_id,
        'issuedOnboardAt', cl.issued_onboard_at,
        'onboardLockedAt', cl.onboard_locked_at,
        'postedReportId', cl.posted_report_id,
        'lineStatus', cl.line_status,
        'supersedesLineId', cl.supersedes_line_id,
        'supersededReason', cl.superseded_reason,
        'issuingSocietyCode', cl.issuing_society_code,
        'flagCodeAtIssuance', cl.flag_code_at_issuance,
        'certificateTemplateCode', cl.certificate_template_code,
        'documentOutcomeCode', cl.document_outcome_code,
        'formData', cl.form_data,
        'utn', cl.utn,
        'placeOfIssue', cl.place_of_issue,
        'pdfSha256', cl.pdf_sha256,
        'signedAt', cl.signed_at,
        'signerSubject', cl.signer_subject,
        'signatureLevel', cl.signature_level,
        'rowVersion', cl.row_version
      ) order by cl.created_at, cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb),
    'attendance', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id,
        'attendedFrom', a.attended_from,
        'attendedTo', a.attended_to,
        'attendanceMode', a.attendance_mode,
        'portCode', a.port_code,
        'locationDetail', a.location_detail
      ) order by a.attended_from)
      from survey.attendance_record a
      where a.job_id = p_job_id
    ), '[]'::jsonb),
    'continuousSurveyItems', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', jcsi.id,
        'shipBreakdownSurveyItemId', jcsi.ship_breakdown_survey_item_id,
        'shipBreakdownNodeId', sbsi.ship_breakdown_node_id,
        'nodeCode', sbn.code,
        'nodeName', sbn.name,
        'surveyCatalogId', sbsi.survey_catalog_id,
        'surveyCatalogCode', sac.code,
        'surveyCatalogName', sac.name,
        'scheme', sbsi.scheme,
        'intervalMonths', sbsi.interval_months,
        'ceEligible', (sbsi.ce_eligible or (sbsi.scheme = 'CMS' and coalesce(et.cms_eligible, false))),
        'lastCreditedDate', sbsi.last_credited_date,
        'nextDueDate', sbsi.next_due_date,
        'effectiveDueDate', coalesce(sbsi.postponed_to, sbsi.next_due_date),
        'postponementCount', sbsi.postponement_count,
        'action', jcsi.action,
        'creditMethod', jcsi.credit_method,
        'examinationDate', jcsi.examination_date,
        'ceOverhaulDate', jcsi.ce_overhaul_date,
        'postponeTo', jcsi.postpone_to,
        'postponementReason', jcsi.postponement_reason,
        'linkedFindingLineId', jcsi.linked_finding_line_id,
        'linkedFindingSubject', fl.subject,
        'evidenceDocumentId', jcsi.evidence_document_id,
        'evidenceDocumentTitle', doc.title,
        'remarks', jcsi.remarks,
        'postedReportId', jcsi.posted_report_id,
        'updatedByName', upd.display_name,
        'rowVersion', jcsi.row_version
      ) order by sbn.code, sac.code, jcsi.id)
      from survey.job_continuous_survey_item jcsi
      join fleet.ship_breakdown_survey_item sbsi on sbsi.id = jcsi.ship_breakdown_survey_item_id
      join fleet.ship_breakdown_node sbn on sbn.id = sbsi.ship_breakdown_node_id
      join core.survey_audit_catalog sac on sac.id = sbsi.survey_catalog_id
      left join core.equipment_type et on et.code = sbn.equipment_type
      left join survey.finding_line fl on fl.id = jcsi.linked_finding_line_id
      left join core.document doc on doc.id = jcsi.evidence_document_id
      left join iam.app_user upd on upd.id = jcsi.updated_by
      where jcsi.job_id = p_job_id
    ), '[]'::jsonb),
    'retroactiveRequirements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', srr.id,
        'requirementCode', rr.code,
        'subject', rr.title,
        'sourceAuthority', rr.source_authority,
        'regulatoryReference', rr.regulatory_reference,
        'applicabilityStatus', srr.applicability_status,
        'computedDueDate', srr.computed_due_date,
        'closedAt', srr.closed_at,
        'closedJobId', srr.closed_job_id
      ) order by srr.computed_due_date nulls last, rr.code)
      from fleet.ship_retroactive_requirement srr
      join core.retroactive_requirement rr on rr.id = srr.retroactive_requirement_id
      where v_job.ship_id is not null
        and srr.ship_id = v_job.ship_id
        and srr.applicability_status in ('applicable', 'exempted')
    ), '[]'::jsonb),
    'mandatoryAdmissionCertificates', private.job_admission_mandatory_certificates(p_job_id)
  );
end;
$$;

CREATE OR REPLACE FUNCTION report_completeness_issues(
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_wf core.report_workflow_type;
  v_ship fleet.ship;
  v_issues jsonb := '[]'::jsonb;
  v_cnt integer;
  v_req record;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  select * into v_job from survey.job where id = v_report.job_id;
  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  -- 1. Attendance check
  if v_wf.requires_attendance then
    select count(*)::int into v_cnt
      from survey.attendance_record a
     where a.job_id = v_job.id;
    if v_cnt = 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'attendance_required',
        'message', 'At least one attendance record is required before submission.'
      ));
    end if;
  end if;

  -- 2. Survey line execution status check
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'survey_line_status_missing',
      'count', v_cnt,
      'message', format('%s survey line(s) are missing an execution status.', v_cnt)
    ));
  end if;

  -- 3. Statutory completed survey lines require at least one certificate action
  if v_wf.code = 'statutory' then
    select count(*)::int into v_cnt
      from survey.survey_line sl
      join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
     where sl.job_id = v_job.id
       and sac.is_statutory is true
       and sl.execution_status = 'completed';
    if v_cnt > 0 and not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'statutory_certificate_action_required',
        'message', 'Completed statutory survey lines require at least one certificate action.'
      ));
    end if;
  end if;

  -- 4. Finding lines completeness (type, subject, and narrative)
  select count(*)::int into v_cnt
    from survey.finding_line fl
   where fl.job_id = v_job.id
     and (
       fl.finding_type is null
       or nullif(btrim(coalesce(fl.subject, '')), '') is null
       or nullif(btrim(coalesce(fl.body, '')), '') is null
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'finding_incomplete',
      'count', v_cnt,
      'message', format('%s finding line(s) are missing required type, subject, or narrative.', v_cnt)
    ));
  end if;

  -- 5. MC testing requires a certificate line
  if v_wf.code = 'mc_testing' then
    if not exists (select 1 from survey.certificate_line cl where cl.job_id = v_job.id) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'product_certificate_required',
        'message', 'M&C testing reports require at least one product certificate line.'
      ));
    end if;
  end if;

  -- 6. Conditional required clean documents (e.g. ESP thickness measurement report, PAC approval letter)
  for v_req in
    select r.id, r.doc_type, r.description
      from core.report_document_requirement r
     where r.workflow_type_code = v_wf.code
       and r.is_active is true
       and (r.vessel_type_mms is null or r.vessel_type_mms = v_ship.type_mms)
       and (
         r.survey_audit_type_code is null
         or exists (
           select 1
             from survey.survey_line sl
             join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
            where sl.job_id = v_job.id
              and sac.survey_audit_type_code = r.survey_audit_type_code
         )
       )
  loop
    if not exists (
      select 1
        from core.document d
       where d.entity_type in ('survey_job', 'job_report')
         and d.entity_id in (v_job.id, v_report.id)
         and d.doc_type = v_req.doc_type
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'required_document_missing',
        'docType', v_req.doc_type,
        'message', format('Clean required document missing: %s (%s).', v_req.description, v_req.doc_type)
      ));
    end if;
  end loop;

  -- 7. ADR-0040: Checklist completeness gates (data-driven via core.checklist_result)
  -- 7a. Mandatory applicable before_approval entries still unexamined on COMPLETED survey lines (F16: postponed/partial exempt)
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'before_approval'
     and coalesce(sl.execution_status::text, 'completed') = 'completed'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_mandatory_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory applicable checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  -- 7a-partial. Partial (part-held) survey lines with an initialized checklist must examine at least 1 applicable item (F16)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'partial'
     and exists (
       select 1 from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
         join core.checklist_result cr on cr.code = ce.result
        where ce.survey_line_id = sl.id
          and ce.is_applicable is true
          and cr.outcome <> 'not_examined'
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_partial_none_examined',
      'count', v_cnt,
      'message', format('%s partial survey line(s) have no examined checklist items.', v_cnt)
    ));
  end if;

  -- 7b. Split remark vs N/A justification gates (F17) on non-postponed lines
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.requires_remark is true
     and cr.outcome = 'not_applicable'
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_na_reason_required',
      'count', v_cnt,
      'message', format('%s not-applicable checklist item(s) require an N/A justification.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.requires_remark is true
     and cr.outcome <> 'not_applicable'
     and nullif(btrim(coalesce(ce.remark, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_remark_required',
      'count', v_cnt,
      'message', format('%s checklist item(s) require a remark.', v_cnt)
    ));
  end if;

  -- 7c. Deficient entries requiring a linked finding/condition
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_finding_required',
      'count', v_cnt,
      'message', format('%s deficient checklist item(s) require a linked finding or condition.', v_cnt)
    ));
  end if;

  -- 7d. Required particulars missing on answered applicable checklist entries
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and ce.completion_stage = 'before_approval'
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_required',
      'count', v_cnt,
      'message', format('%s required checklist measurement/particular field(s) are empty.', v_cnt)
    ));
  end if;

  -- 7d-range. Out-of-range numeric particulars require an explanatory remark or linked finding (F18)
  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join survey.survey_line sl on sl.id = ce.survey_line_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = v_job.id
     and coalesce(sl.execution_status::text, 'completed') <> 'postponed'
     and ce.is_applicable is true
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.data_type in ('integer', 'decimal')
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is not null
     and btrim(cep.attr_result) ~ '^-?[0-9]+(\.[0-9]+)?$'
     and (
       (cep.min_value is not null and btrim(cep.attr_result)::numeric < cep.min_value)
       or (cep.max_value is not null and btrim(cep.attr_result)::numeric > cep.max_value)
     )
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_particular_out_of_range_remark_required',
      'count', v_cnt,
      'message', format('%s out-of-range checklist measurement(s) require a remark or linked finding.', v_cnt)
    ));
  end if;

  -- 7e. Completed periodical survey lines that have an active published checklist template but no initialized checklist entries
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.survey_catalog_id is not null
     and (
       sl.credit_periodical is true
       or exists (
         select 1 from core.survey_audit_catalog c_occ
          where c_occ.id = sl.survey_catalog_id
            and c_occ.code in ('OCC-TOCA', 'OCC-COF')
       )
     )
     and exists (
       select 1
         from core.checklist_template rt
         join core.checklist_template_version v
           on v.checklist_template_code = rt.code
          and v.status = 'published'
          and (v.effective_from is null or v.effective_from <= current_date)
        where rt.survey_catalog_id = sl.survey_catalog_id
          and rt.is_active is true
     )
     and not exists (
       select 1
         from survey.checklist_entry ce
        where ce.survey_line_id = sl.id
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'checklist_not_initialized',
      'count', v_cnt,
      'message', format('%s completed periodical survey line(s) have a published checklist template but no initialized checklist.', v_cnt)
    ));
  end if;

  -- 7f. Advance periodical survey amended anniversary date must be within [completed_date, completed_date + 3 months] (SOLAS I/14(h), V21)
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sl.amended_anniversary_date is not null
     and (
       sl.amended_anniversary_date < coalesce(sl.completed_date, v_report.last_attendance_date, current_date)
       or sl.amended_anniversary_date > (coalesce(sl.completed_date, v_report.last_attendance_date, current_date) + interval '3 months')::date
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'advance_anniversary_out_of_range',
      'count', v_cnt,
      'message', format('%s advance periodical survey line(s) have an amended anniversary date outside the SOLAS I/14(h) 3-month limit after completion.', v_cnt)
    ));
  end if;

  -- 7g. Postponed survey lines must have an approved extension granted via api.survey_extension_grant (V6)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'postponed'
     and (sa.extension_until is null or sa.extension_basis is null);
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'postponement_extension_required',
      'count', v_cnt,
      'message', format('%s postponed survey line(s) lack an approved extension/postponement record.', v_cnt)
    ));
  end if;

  -- 7h. Overdue statutory completion without extension requires a certificate line on the report (SOLAS I/14(i), Option B, V12)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join core.survey_audit_catalog sac on sac.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sac.is_statutory is true
     and coalesce(sa.extension_until, sa.window_to, sa.due_date) is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > coalesce(sa.extension_until, sa.window_to, sa.due_date)
     and not exists (
       select 1
         from survey.certificate_line cl
        where cl.job_id = v_job.id
          and cl.line_status = 'active'
          and cl.action_code in ('I', 'RI', 'EN')
          and (
            (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
            or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
          )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'overdue_statutory_certificate_action_required',
      'count', v_cnt,
      'message', format('%s overdue statutory survey line(s) require a certificate endorsement or re-issue line on the report (SOLAS I/14(i)).', v_cnt)
    ));
  end if;

  -- 7i. Renewal certificate line expiry must match calculated renewal expiry via private.renewal_new_expiry (C-5 / V14)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
    join fleet.survey_cycle sc on sc.id = sa.survey_cycle_id
    join survey.certificate_line cl
      on cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.action_code in ('I', 'RI')
     and (
       (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
       or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
     )
    cross join lateral private.renewal_new_expiry(
      coalesce(sl.completed_date, v_report.last_attendance_date, current_date),
      sc.cycle_expiry_date,
      coalesce(sl.dispensation_i_14_g, false),
      sa.obligation_kind,
      coalesce(sa.certificate_type_code, cl.cert_code)
    ) rne
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and cl.expiry_date is not null
     and cl.expiry_date <> rne.new_expiry;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_certificate_expiry_mismatch',
      'count', v_cnt,
      'message', format('%s renewal certificate line(s) have an expiry date that disagrees with the calculated SOLAS I/14(b) expiry.', v_cnt)
    ));
  end if;

  -- 7j. Renewal survey completion must be within 15 months of commencement (IACS UR Z7, V15)
  select count(*)::int into v_cnt
    from survey.survey_line sl
    join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'completed'
     and sl.credit_periodical is true
     and sa.obligation_kind in ('renewal', 'audit_renewal')
     and sa.commenced_date is not null
     and coalesce(sl.completed_date, v_report.last_attendance_date, current_date) > (sa.commenced_date + interval '15 months')::date;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_exceeds_15_month_commencement',
      'count', v_cnt,
      'message', format('%s renewal survey line(s) exceed the 15-month maximum completion period from commencement.', v_cnt)
    ));
  end if;

  -- 8. TOCA / Class Admission HO & Plan Approval prerequisite blocker (PR1A / PR1D / PR1C)
  select count(*)::int into v_cnt
    from survey.class_admission_assessment a
    join survey.class_admission_requirement r on r.assessment_id = a.id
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
     and a.status in ('draft', 'submitted', 'scope_approved')
     and r.blocks_stage = 'interim'
     and r.mandatory is true
     and r.owner_department_type in ('ho_toca', 'plan_approval_centre')
     and r.status not in ('satisfied', 'waived');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'toca_ho_initiation_incomplete',
      'count', v_cnt,
      'message', format('%s mandatory HO TOCA / Plan Approval prerequisite(s) (e.g. Form L confirmation, Flag 3-day notice, or Plan Appraisal) must be confirmed before approving this TOCA job report.', v_cnt)
    ));
  end if;

  -- 8b. TOCA / Change-of-Flag mandatory certificates must all be issued, recommended to Flag, or registered (e.g. TM Art. 10(3)) before Onboard Statement
  declare
    v_missing_certs text[];
  begin
    select array_agg(elem->>'certCode' order by elem->>'certCode')
      into v_missing_certs
      from jsonb_array_elements(private.job_admission_mandatory_certificates(v_job.id)) elem
     where elem->>'coverageStatus' = 'missing';

    if coalesce(array_length(v_missing_certs, 1), 0) > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'mandatory_admission_certificates_unaddressed',
        'count', array_length(v_missing_certs, 1),
        'missingCertCodes', to_jsonb(v_missing_certs),
        'message', format(
          '%s mandatory TOCA / Change-of-Flag certificate(s) must be issued, recommended to Flag, or registered before Onboard Statement approval: %s.',
          array_length(v_missing_certs, 1),
          array_to_string(v_missing_certs, ', ')
        )
      ));
    end if;
  end;

  -- 7k. Endorsing an existing certificate (EN) requires the matching periodical survey line to credit the schedule (SOLAS I/14)
  select count(distinct cl.id)::int into v_cnt
    from survey.certificate_line cl
    join survey.survey_line sl
      on sl.job_id = v_job.id
     and sl.survey_audit_id is not null
     and sl.credit_periodical is false
    join fleet.survey_audit sa
      on sa.id = sl.survey_audit_id
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.action_code = 'EN'
     and (
       (sa.certificate_id is not null and cl.ref_certificate_id = sa.certificate_id)
       or (sa.certificate_type_code is not null and cl.cert_code = sa.certificate_type_code)
     )
     and not exists (
       select 1
         from survey.survey_line sl_ok
         join fleet.survey_audit sa_ok on sa_ok.id = sl_ok.survey_audit_id
        where sl_ok.job_id = v_job.id
          and sl_ok.credit_periodical is true
          and (
            (sa_ok.certificate_id is not null and cl.ref_certificate_id = sa_ok.certificate_id)
            or (sa_ok.certificate_type_code is not null and cl.cert_code = sa_ok.certificate_type_code)
          )
          and (
            cl.endorsement_kind is null
            or cl.endorsement_kind not in ('annual', 'intermediate', 'periodical')
            or sa_ok.obligation_kind is null
            or sa_ok.obligation_kind = cl.endorsement_kind
          )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'endorsement_requires_periodical_credit',
      'count', v_cnt,
      'message', format('%s certificate endorsement line(s) (EN) match a non-crediting or mismatched periodical survey; set Credit Periodical = Yes with matching survey kind or remove the endorsement.', v_cnt)
    ));
  end if;

  -- 7l. ADR-0041: Full-Term certificate endorsement slot validity (HSSC 3 Annual + 1 Intermediate/Periodical, etc.)
  select count(*) into v_cnt
    from survey.certificate_line cl
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.posted_report_id is null
     and cl.action_code = 'EN'
     and cl.ref_certificate_id is not null
     and private.certificate_endorsement_slot_error(
       v_job.id, cl.id, cl.ref_certificate_id, cl.action_code, cl.endorsement_kind, cl.anniversary_index
     ) is not null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'endorsement_slot_invalid',
      'count', v_cnt,
      'message', format('%s certificate endorsement line(s) (EN) have a missing, duplicate, or out-of-rule HSSC endorsement slot.', v_cnt)
    ));
  end if;

  -- 7m. ADR-0041 / IACS PR1C: 3-month Class Renewal extension requires a completed Annual-scope survey on the job
  select count(*) into v_cnt
    from survey.certificate_line cl
    join fleet.certificate c on c.id = cl.ref_certificate_id
   where cl.job_id = v_job.id
     and cl.line_status = 'active'
     and cl.posted_report_id is null
     and cl.action_code = 'EX'
     and c.validity_type = 'F'
     and (c.cert_code = 'CL' or c.internal_category = 'CL')
     and c.expiry_date is not null
     and cl.extended_date is not null
     and cl.extended_date > c.expiry_date
     and (
       cl.extended_date > (c.expiry_date + interval '3 months')::date
       or not exists (
         select 1
           from survey.survey_line sl
           left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
           left join core.survey_audit_catalog cat on cat.id = coalesce(sl.survey_catalog_id, sa.survey_catalog_id)
          where sl.job_id = v_job.id
            and sl.execution_status = 'completed'
            and (
              cat.code in ('CL-EXT-A', 'CL-A')
              or (sa.obligation_kind = 'annual' and coalesce(sa.certificate_type_code, cat.certificate_type_code) = 'CL')
            )
       )
     );
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'renewal_extension_requires_annual_scope_survey',
      'count', v_cnt,
      'message', format('%s Class renewal extension(s) (EX) exceed 3 months or lack a completed Annual-scope survey (CL-EXT-A / CL-A) required under IACS PR1C.', v_cnt)
    ));
  end if;

  -- 7n. ADR-0042: Staged continuous survey item completeness checks
  select count(*)::int into v_cnt
    from survey.job_continuous_survey_item jcsi
   where jcsi.job_id = v_job.id
     and jcsi.action = 'defer_with_coc'
     and jcsi.linked_finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'continuous_survey_coc_required',
      'count', v_cnt,
      'message', format('%s deferred continuous survey item(s) require a linked Condition of Class / Finding.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.job_continuous_survey_item jcsi
   where jcsi.job_id = v_job.id
     and jcsi.action = 'credit'
     and jcsi.credit_method = 'ce_confirmatory'
     and jcsi.evidence_document_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'continuous_survey_ce_evidence_required',
      'count', v_cnt,
      'message', format('%s Chief Engineer confirmatory credit item(s) require an attached CE overhaul report document.', v_cnt)
    ));
  end if;

  -- 7o. ADR-0043: Overdue retroactive requirements block full-term issuance/endorsement
  -- of affected certificates unless closed or validly postponed in this report.
  if v_job.ship_id is not null then
    select count(distinct srr.id)::int into v_cnt
      from fleet.ship_retroactive_requirement srr
      join fleet.finding_comment fc on fc.id = srr.finding_comment_id
      join core.retroactive_requirement_certificate rrc
        on rrc.retroactive_requirement_id = srr.retroactive_requirement_id
      join survey.certificate_line cl
        on cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.cert_code = rrc.certificate_type_code
       and cl.validity_type = 'F'
       and cl.action_code in ('I', 'RI', 'EN')
     where srr.ship_id = v_job.ship_id
       and srr.applicability_status = 'applicable'
       and fc.finding_type = 'R'
       and fc.is_active is true
       and (
         fc.status = 'O'
         or (fc.status in ('A', 'P') and coalesce(fc.postponed_due_date, fc.due_date) < current_date)
       )
       and not exists (
         select 1
           from survey.finding_line fl
          where fl.job_id = v_job.id
            and fl.finding_comment_id = fc.id
            and (
              fl.status = 'C'
              or (fl.status = 'P' and fl.postponed_due_date >= current_date)
            )
       );
    if v_cnt > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'overdue_retroactive_requirement',
        'count', v_cnt,
        'message', format('%s overdue retroactive requirement(s) affect full-term certificate(s) in this report. Close or postpone with concurrence, or issue a short-term/conditional certificate.', v_cnt)
      ));
    end if;
  end if;

  -- 7p. Certificate issuance validation (linked survey completed for I/RI, issue/job dates <= approval UTC date, expiry caps)
  declare
    v_cert_ref_date date := (coalesce(v_report.onboard_approved_at, now()) at time zone 'UTC')::date;
    v_cert_line_id uuid;
    v_cert_line_issues jsonb;
    v_cert_issue jsonb;
  begin
    for v_cert_line_id in
      select cl.id
        from survey.certificate_line cl
       where cl.job_id = v_job.id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
       order by cl.created_at, cl.id
    loop
      v_cert_line_issues := private.certificate_line_issuance_issues(v_cert_line_id, v_cert_ref_date);
      for v_cert_issue in select value from jsonb_array_elements(v_cert_line_issues)
      loop
        v_issues := v_issues || jsonb_build_array(jsonb_build_object(
          'code', v_cert_issue->>'code',
          'count', 1,
          'message', v_cert_issue->>'message'
        ));
      end loop;
    end loop;
  end;

  -- 9. TOCA / Class Admission: block submission/release if any active overdue Condition of Class remains open (IACS PR1A)
  if v_job.ship_id is not null and exists (
    select 1
      from survey.class_admission_assessment a
     where a.ship_id = v_job.ship_id
       and a.status in ('scope_approved', 'interim_issued')
       and (
         a.survey_request_id = v_job.survey_request_id
         or exists (
           select 1
             from survey.class_admission_requirement r_sl
             join survey.survey_line sl on sl.id = r_sl.linked_survey_line_id
            where r_sl.assessment_id = a.id
              and sl.job_id = v_job.id
         )
       )
  ) then
    select count(*)::int into v_cnt
      from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.finding_type = 'C'
       and fl.status = 'A'
       and coalesce(fl.postponed_due_date, fl.due_date) < current_date;
    if v_cnt > 0 then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'toca_overdue_coc_open',
        'count', v_cnt,
        'message', format('%s active overdue Condition(s) of Class remain open on this TOCA report. Rectify/close onboard or obtain valid postponement before submission.', v_cnt)
      ));
    end if;
  end if;

  return v_issues;
end;
$$;

CREATE OR REPLACE FUNCTION report_content_hash(
    p_job_id uuid,
    p_include_after_approval boolean DEFAULT true
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_canonical jsonb;
begin
  v_canonical := jsonb_build_object(
    'survey_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'survey_audit_id', sl.survey_audit_id,
        'survey_catalog_id', sl.survey_catalog_id,
        'description', sl.description,
        'execution_status', sl.execution_status,
        'due_date', sl.due_date,
        'postponement_date', sl.postponement_date,
        'window_from', sl.window_from,
        'window_to', sl.window_to,
        'completed_date', sl.completed_date,
        'advance_mode', sl.advance_mode,
        'credit_periodical', sl.credit_periodical,
        'is_advance_survey', sl.is_advance_survey,
        'amended_anniversary_date', sl.amended_anniversary_date,
        'advance_reason', sl.advance_reason,
        'dispensation_i_14_g', sl.dispensation_i_14_g
      ) order by sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'checklist_entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'survey_line_id', ce.survey_line_id,
        'job_checklist_id', ce.job_checklist_id,
        'item_id', ce.item_id,
        'is_ad_hoc', ce.is_ad_hoc,
        'section_code', ce.section_code,
        'item_code', ce.item_code,
        'item_content', ce.item_content,
        'reg_reference', ce.reg_reference,
        'is_mandatory', ce.is_mandatory,
        'completion_stage', ce.completion_stage,
        'is_applicable', ce.is_applicable,
        'applicable_reason', ce.applicable_reason,
        'ship_breakdown_node_id', ce.ship_breakdown_node_id,
        'result', ce.result,
        'result_outcome', ce.result_outcome,
        'remark', ce.remark,
        'not_applicable_reason', ce.not_applicable_reason,
        'finding_line_id', ce.finding_line_id,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attr_key', cep.attr_key,
            'attr_title', cep.attr_title,
            'unit', cep.unit,
            'attr_result', cep.attr_result,
            'ship_breakdown_node_id', cep.ship_breakdown_node_id
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence_doc_ids', coalesce((
          select jsonb_agg(ev.document_id order by ev.sort_order, ev.id)
          from survey.checklist_entry_evidence ev
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb)
      ) order by ce.id)
      from survey.checklist_entry ce
      where ce.job_id = p_job_id
        and (p_include_after_approval is true or ce.completion_stage = 'before_approval')
    ), '[]'::jsonb),
    'finding_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'finding_comment_id', fl.finding_comment_id,
        'finding_type', fl.finding_type,
        'is_private', fl.is_private,
        'due_date', fl.due_date,
        'status', fl.status,
        'postponed_due_date', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatory_reference', fl.regulatory_reference,
        'severity', fl.severity,
        'ship_breakdown_node_id', fl.ship_breakdown_node_id,
        'issued_onboard_at', fl.issued_onboard_at
      ) order by fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'certificate_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificate_no', cl.certificate_no,
        'ref_certificate_id', cl.ref_certificate_id,
        'action_code', cl.action_code,
        'cert_code', cl.cert_code,
        'validity_type', cl.validity_type,
        'category', cl.category,
        'internal_category', cl.internal_category,
        'description', cl.description,
        'expiry_date', cl.expiry_date,
        'extended_date', cl.extended_date,
        'issued_onboard_at', cl.issued_onboard_at,
        'issuing_society_code', cl.issuing_society_code,
        'flag_code_at_issuance', cl.flag_code_at_issuance,
        'line_status', cl.line_status,
        'supersedes_line_id', cl.supersedes_line_id
      ) order by cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb)
  );

  return encode(sha256(convert_to(v_canonical::text, 'UTF8')), 'hex');
end;
$$;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE certificate_line
ADD COLUMN issuing_society_code varchar(20) CONSTRAINT certificate_line_issuing_society_fk REFERENCES core.classification_society (code);

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) FROM int_surveyor;

DROP FUNCTION IF EXISTS job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz, text, smallint, uuid, integer, text, jsonb, text, date);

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
    p_place_of_issue text DEFAULT NULL,
    p_issue_date date DEFAULT NULL,
    p_issuing_society_code text DEFAULT NULL,
    p_flag_code_at_issuance text DEFAULT NULL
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
      category, internal_category, document_outcome_code, issuing_society_code, flag_code_at_issuance,
      issued_by_user_id, issued_onboard_at,
      description, issue_date, expiry_date, extended_date,
      endorsement_kind, anniversary_index, survey_audit_id,
      form_data, place_of_issue,
      created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, v_action, nullif(btrim(p_certificate_template_code), ''), v_eff_cert_code,
      v_eff_validity, v_category, v_internal_category, v_doc_outcome,
      nullif(upper(btrim(p_issuing_society_code)), ''),
      nullif(upper(btrim(p_flag_code_at_issuance)), ''),
      private.uid(), p_issued_onboard_at, left(p_description, 120),
      p_issue_date, p_expiry_date, p_extended_date,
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
           document_outcome_code = coalesce(v_doc_outcome, document_outcome_code),
           issuing_society_code = case
             when p_issuing_society_code is not null then nullif(upper(btrim(p_issuing_society_code)), '')
             else issuing_society_code
           end,
           flag_code_at_issuance = case
             when p_flag_code_at_issuance is not null then nullif(upper(btrim(p_flag_code_at_issuance)), '')
             else flag_code_at_issuance
           end,
           issued_onboard_at = p_issued_onboard_at,
           description = left(p_description, 120),
           issue_date = p_issue_date,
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

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date, p_issuing_society_code text, p_flag_code_at_issuance text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date, p_issuing_society_code text, p_flag_code_at_issuance text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date, p_issuing_society_code text, p_flag_code_at_issuance text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date, p_issuing_society_code text, p_flag_code_at_issuance text) TO int_surveyor;

-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION eval_class_admission_standing_rule(
    p_ship_id uuid,
    p_standing_rule_id uuid,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_target_flag_code text DEFAULT NULL
)
RETURNS TABLE(is_applicable boolean, missing_warning text)
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_has_conditions boolean;
  v_grp integer;
  v_cond record;
  v_eval record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_group_missing text[];
begin
  select exists (
    select 1
      from core.class_admission_standing_rule_condition c
     where c.standing_rule_id = p_standing_rule_id
  ) into v_has_conditions;

  if not v_has_conditions then
    return query select true, null::text;
    return;
  end if;

  for v_grp in
    select distinct c.condition_group
      from core.class_admission_standing_rule_condition c
     where c.standing_rule_id = p_standing_rule_id
     order by c.condition_group
  loop
    v_group_pass := true;
    v_group_missing := array[]::text[];

    for v_cond in
      select *
        from core.class_admission_standing_rule_condition c
       where c.standing_rule_id = p_standing_rule_id
         and c.condition_group = v_grp
       order by c.id
    loop
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id,
          v_cond.condition_type,
          v_cond.condition_operator,
          v_cond.condition_value,
          p_effective_date,
          p_target_flag_code
        );

      if v_eval.state = 'TRUE' then
        v_cond_pass := true;
      elsif v_eval.state = 'FALSE' then
        v_cond_pass := false;
      else
        if v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code') then
          v_cond_pass := v_cond.condition_operator in ('neq', 'not_in');
        else
          v_cond_pass := true;
          if v_eval.missing_field is not null then
            v_group_missing := array_append(v_group_missing, v_eval.missing_field);
          end if;
        end if;
      end if;

      if not v_cond_pass then
        v_group_pass := false;
        exit;
      end if;
    end loop;

    if v_group_pass then
      if array_length(v_group_missing, 1) > 0 then
        return query select
          true,
          'Verify applicability: ship particular missing (' ||
          array_to_string(array(select distinct x from unnest(v_group_missing) x order by x), ', ') ||
          ')';
      else
        return query select true, null::text;
      end if;
      return;
    end if;
  end loop;

  return query select false, null::text;
end;
$$;

REVOKE EXECUTE ON FUNCTION eval_class_admission_standing_rule(p_ship_id uuid, p_standing_rule_id uuid, p_effective_date date, p_target_flag_code text) FROM PUBLIC;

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
  v_has_overdue boolean := coalesce((p_inputs->>'has_overdue_surveys_or_cocs')::boolean, false);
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
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  v_delivery_date := coalesce(nullif(p_inputs->>'delivery_date', '')::date, p_ship.delivery_date, p_ship.build_date);
  v_prev_soc := nullif(upper(btrim(coalesce(
    p_inputs->>'previous_society',
    p_ship.previous_society,
    case when p_ship.classed_by is not null and p_ship.classed_by <> 'RINA' then p_ship.classed_by end,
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
    v_prev_soc = 'RINA'
    or (v_prev_soc is null and p_ship.classed_by = 'RINA')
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
      v_reqs := v_reqs || jsonb_build_array(jsonb_build_object(
        'requirement_code', 'pr1a_overdue_clearance',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.4.1',
        'kind', 'overdue_clearance', 'blocks_stage', 'interim', 'owner_department_type', case when v_resp_soc = 'losing' then 'ho_toca' else 'local_office' end, 'responsible_society', v_resp_soc,
        'mandatory', true, 'credit_periodical', false,
        'description', case
          when v_resp_soc = 'gaining' then format('Vessel age %s (< 15 yrs): Gaining Society must complete all overdue surveys and clear all overdue Conditions of Class prior to Interim Certificate of Class.', coalesce(v_age::text, 'unknown'))
          else format('Vessel age %s (>= 15 yrs): Losing Society must complete all overdue surveys and clear all overdue Conditions of Class (evidenced by updated Form L) prior to Interim Certificate of Class.', coalesce(v_age::text, 'unknown'))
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

CREATE OR REPLACE FUNCTION sync_request_class_admission(
    p_request_id uuid,
    p_inputs jsonb DEFAULT '{}'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_ship fleet.ship;
  v_has_toca boolean := false;
  v_has_cof boolean := false;
  v_existing survey.class_admission_assessment;
  v_merged jsonb;
  v_plan jsonb;
  v_assess_id uuid;
  v_rev integer;
  v_prev_soc text;
  v_prev_qscs boolean := null;
  v_r jsonb;
  v_codes text[] := '{}'::text[];
  v_sri_id uuid;
  v_cat_code text;
begin
  select * into v_req from survey.survey_request where id = p_request_id for update;
  if not found or v_req.ship_id is null then
    return null;
  end if;

  v_has_toca := ('OCC-TOCA' = any(coalesce(v_req.survey_types, '{}'::text[])))
    or exists (
      select 1
        from survey.survey_request_item sri
        join core.survey_audit_catalog c on c.id = sri.survey_catalog_id
       where sri.survey_request_id = p_request_id
         and c.code = 'OCC-TOCA'
    );

  v_has_cof := ('OCC-COF' = any(coalesce(v_req.survey_types, '{}'::text[])))
    or exists (
      select 1
        from survey.survey_request_item sri
        join core.survey_audit_catalog c on c.id = sri.survey_catalog_id
       where sri.survey_request_id = p_request_id
         and c.code = 'OCC-COF'
    );

  if not v_has_toca and not v_has_cof then
    return null;
  end if;

  select * into v_ship from fleet.ship where id = v_req.ship_id;
  if not found then
    return null;
  end if;

  select * into v_existing
    from survey.class_admission_assessment
   where survey_request_id = p_request_id
   for update;

  if found and v_existing.status not in ('draft', 'submitted', 'scope_approved') then
    return v_existing.id;
  end if;

  v_merged := coalesce(v_existing.input_snapshot, '{}'::jsonb) || coalesce(p_inputs, '{}'::jsonb);
  if not (v_merged ? 'flag_change_only') then
    v_merged := v_merged || jsonb_build_object('flag_change_only', (v_has_cof and not v_has_toca));
  end if;

  v_prev_soc := coalesce(
    nullif(upper(btrim(coalesce(v_merged->>'previous_society', ''))), ''),
    v_ship.previous_society,
    case when v_ship.classed_by is not null and v_ship.classed_by <> 'RINA' then v_ship.classed_by end
  );
  if v_prev_soc is not null then
    select cs.is_qscs_compliant into v_prev_qscs
      from core.classification_society cs
     where cs.code = v_prev_soc;
  end if;

  v_plan := private.compute_class_admission_plan(v_ship.id, v_merged);

  if v_existing.id is null then
    select coalesce(max(assessment_revision), 0) + 1
      into v_rev
      from survey.class_admission_assessment
     where ship_id = v_ship.id;

    insert into survey.class_admission_assessment (
      ship_id, survey_request_id, assessment_revision, entry_route, statutory_route, status,
      request_received_date, delivery_date, vessel_age_years,
      previous_society, previous_society_qscs, previous_class_status, previous_class_withdrawn_date,
      losing_society_compliant_report, previous_flag_code, proposed_flag_code,
      altered_since_withdrawal, credit_as_periodical, direct_voyage_only,
      status_source, input_snapshot, procedure_manifest, scope_digest, created_by
    ) values (
      v_ship.id, p_request_id, v_rev,
      v_plan->>'entryRoute',
      v_plan->>'statutoryRoute',
      'scope_approved',
      coalesce(nullif(v_merged->>'request_received_date', '')::date, current_date),
      coalesce(nullif(v_merged->>'delivery_date', '')::date, v_ship.delivery_date, v_ship.build_date),
      nullif(v_plan->>'vesselAgeYears', '')::numeric,
      v_prev_soc,
      coalesce(case when v_merged ? 'previous_society_qscs' then (v_merged->>'previous_society_qscs')::boolean else null end, v_prev_qscs),
      nullif(v_merged->>'previous_class_status', ''),
      nullif(v_merged->>'previous_class_withdrawn_date', '')::date,
      case when v_merged ? 'losing_society_compliant_report' then (v_merged->>'losing_society_compliant_report')::boolean else null end,
      coalesce(nullif(upper(btrim(v_merged->>'previous_flag_code')), ''), v_ship.flag_code),
      coalesce(nullif(upper(btrim(v_merged->>'proposed_flag_code')), ''), v_ship.flag_code),
      coalesce((v_merged->>'altered_since_withdrawal')::boolean, false),
      coalesce((v_merged->>'credit_as_periodical')::boolean, false),
      coalesce((v_merged->>'direct_voyage_only')::boolean, false),
      nullif(v_merged->>'status_source', ''),
      v_merged,
      v_plan->'procedureManifest',
      v_plan->>'scopeHash',
      private.uid()
    ) returning id into v_assess_id;
  else
    v_assess_id := v_existing.id;
    update survey.class_admission_assessment
       set entry_route = v_plan->>'entryRoute',
           statutory_route = v_plan->>'statutoryRoute',
           request_received_date = coalesce(nullif(v_merged->>'request_received_date', '')::date, request_received_date),
           delivery_date = coalesce(nullif(v_merged->>'delivery_date', '')::date, v_ship.delivery_date, v_ship.build_date),
           vessel_age_years = nullif(v_plan->>'vesselAgeYears', '')::numeric,
           previous_society = v_prev_soc,
           previous_society_qscs = coalesce(case when v_merged ? 'previous_society_qscs' then (v_merged->>'previous_society_qscs')::boolean else null end, v_prev_qscs),
           previous_class_status = nullif(v_merged->>'previous_class_status', ''),
           previous_class_withdrawn_date = nullif(v_merged->>'previous_class_withdrawn_date', '')::date,
           losing_society_compliant_report = case when v_merged ? 'losing_society_compliant_report' then (v_merged->>'losing_society_compliant_report')::boolean else null end,
           previous_flag_code = coalesce(nullif(upper(btrim(v_merged->>'previous_flag_code')), ''), v_ship.flag_code),
           proposed_flag_code = coalesce(nullif(upper(btrim(v_merged->>'proposed_flag_code')), ''), v_ship.flag_code),
           altered_since_withdrawal = coalesce((v_merged->>'altered_since_withdrawal')::boolean, false),
           credit_as_periodical = coalesce((v_merged->>'credit_as_periodical')::boolean, false),
           direct_voyage_only = coalesce((v_merged->>'direct_voyage_only')::boolean, false),
           status_source = nullif(v_merged->>'status_source', ''),
           input_snapshot = v_merged,
           procedure_manifest = v_plan->'procedureManifest',
           scope_digest = v_plan->>'scopeHash',
           updated_by = private.uid()
     where id = v_assess_id;
  end if;

  for v_r in select * from jsonb_array_elements(v_plan->'requirements') loop
    v_codes := array_append(v_codes, v_r->>'requirement_code');
    insert into survey.class_admission_requirement (
      assessment_id, requirement_code, source, standing_rule_id, procedure_code, procedure_revision, clause_reference,
      kind, survey_catalog_id, cert_code, description, mandatory, status,
      blocks_stage, owner_department_type, responsible_society, credit_periodical,
      existing_cert_state, existing_cert_expiry, due_date, evidence_required, created_by
    ) values (
      v_assess_id,
      v_r->>'requirement_code',
      coalesce(nullif(v_r->>'source', ''), 'baseline'),
      nullif(v_r->>'standing_rule_id', '')::uuid,
      v_r->>'procedure_code',
      v_r->>'procedure_revision',
      v_r->>'clause_reference',
      v_r->>'kind',
      nullif(v_r->>'survey_catalog_id', '')::integer,
      nullif(v_r->>'cert_code', ''),
      v_r->>'description',
      coalesce((v_r->>'mandatory')::boolean, true),
      case when v_r->>'kind' = 'condition_carryover' then 'carried_over' else 'open' end,
      coalesce(v_r->>'blocks_stage', 'interim'),
      coalesce(v_r->>'owner_department_type', 'local_office'),
      coalesce(v_r->>'responsible_society', 'gaining'),
      coalesce((v_r->>'credit_periodical')::boolean, false),
      nullif(v_r->>'existing_cert_state', ''),
      nullif(v_r->>'existing_cert_expiry', '')::date,
      nullif(v_r->>'due_date', '')::date,
      nullif(v_r->>'evidence_required', ''),
      private.uid()
    )
    on conflict (assessment_id, requirement_code) do update
      set procedure_code = excluded.procedure_code,
          procedure_revision = excluded.procedure_revision,
          clause_reference = excluded.clause_reference,
          kind = excluded.kind,
          survey_catalog_id = excluded.survey_catalog_id,
          cert_code = excluded.cert_code,
          description = excluded.description,
          mandatory = excluded.mandatory,
          blocks_stage = excluded.blocks_stage,
          owner_department_type = excluded.owner_department_type,
          responsible_society = excluded.responsible_society,
          credit_periodical = excluded.credit_periodical,
          existing_cert_state = excluded.existing_cert_state,
          existing_cert_expiry = excluded.existing_cert_expiry,
          due_date = excluded.due_date,
          evidence_required = excluded.evidence_required,
          updated_by = private.uid();

    -- Auto-insert derived class/statutory survey scope into survey.survey_request_item
    if nullif(v_r->>'survey_catalog_id', '') is not null then
      select id into v_sri_id
        from survey.survey_request_item
       where survey_request_id = p_request_id
         and survey_catalog_id = (v_r->>'survey_catalog_id')::integer
       limit 1;

      if v_sri_id is null then
        insert into survey.survey_request_item (
          survey_request_id, survey_catalog_id, created_by
        ) values (
          p_request_id, (v_r->>'survey_catalog_id')::integer, private.uid()
        ) returning id into v_sri_id;
      end if;

      update survey.class_admission_requirement
         set linked_request_item_id = v_sri_id,
             updated_by = private.uid()
       where assessment_id = v_assess_id
         and requirement_code = v_r->>'requirement_code'
         and linked_request_item_id is null;

      -- Keep survey_request.survey_types synchronized with derived catalog codes
      select c.code into v_cat_code
        from core.survey_audit_catalog c
       where c.id = (v_r->>'survey_catalog_id')::integer;
      if v_cat_code is not null and not (v_cat_code = any(coalesce(v_req.survey_types, '{}'::text[]))) then
        update survey.survey_request
           set survey_types = array_append(coalesce(survey_types, '{}'::text[]), v_cat_code),
               updated_by = private.uid()
         where id = p_request_id;
        v_req.survey_types := array_append(coalesce(v_req.survey_types, '{}'::text[]), v_cat_code);
      end if;
    end if;
  end loop;

  -- Remove obsolete open requirements if re-scoped (preserve resolved/waived rows for audit)
  delete from survey.class_admission_requirement
   where assessment_id = v_assess_id
     and status = 'open'
     and source <> 'custom'
     and not (requirement_code = any(v_codes));

  return v_assess_id;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS class_admission_standing_rule (
    id uuid DEFAULT uuidv7(),
    rule_code varchar(60) NOT NULL,
    entry_route text DEFAULT 'any' NOT NULL,
    statutory_route text DEFAULT 'any' NOT NULL,
    procedure_code varchar(20) NOT NULL,
    procedure_revision varchar(20) DEFAULT 'Society Policy' NOT NULL,
    clause_reference varchar(60) NOT NULL,
    kind text NOT NULL,
    blocks_stage text DEFAULT 'interim' NOT NULL,
    owner_department_type text DEFAULT 'ho_toca' NOT NULL,
    responsible_society text DEFAULT 'gaining' NOT NULL,
    mandatory boolean DEFAULT true NOT NULL,
    survey_catalog_id integer,
    cert_code varchar(10),
    description text NOT NULL,
    evidence_required text,
    effective_from date DEFAULT CURRENT_DATE NOT NULL,
    effective_to date,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT class_adm_sr_pk PRIMARY KEY (id),
    CONSTRAINT class_adm_sr_code_uk UNIQUE (rule_code),
    CONSTRAINT class_adm_sr_blocks_ck CHECK (blocks_stage IN ('interim'::text, 'full_term'::text, 'statutory_certificate'::text, 'none'::text)),
    CONSTRAINT class_adm_sr_dept_ck CHECK (owner_department_type IN ('ho_toca'::text, 'plan_approval_centre'::text, 'local_office'::text)),
    CONSTRAINT class_adm_sr_eff_ck CHECK (effective_to IS NULL OR effective_from <= effective_to),
    CONSTRAINT class_adm_sr_entry_ck CHECK (entry_route IN ('any'::text, 'pr1a'::text, 'pr1a_delivery'::text, 'pr1d'::text, 'readmission'::text, 'flag_change_only'::text, 'ho_review'::text)),
    CONSTRAINT class_adm_sr_kind_ck CHECK (kind IN ('class_survey'::text, 'statutory_survey'::text, 'plan_appraisal'::text, 'document_review'::text, 'overdue_clearance'::text, 'condition_carryover'::text, 'flag_notification'::text, 'record_review'::text)),
    CONSTRAINT class_adm_sr_resp_ck CHECK (responsible_society IN ('gaining'::text, 'losing'::text, 'flag'::text, 'owner'::text)),
    CONSTRAINT class_adm_sr_stat_ck CHECK (statutory_route IN ('any'::text, 'pr12'::text, 'pr28'::text, 'none'::text))
);

CREATE INDEX IF NOT EXISTS class_adm_sr_active_ix ON class_admission_standing_rule (is_active, entry_route, statutory_route);

ALTER TABLE class_admission_standing_rule ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_adm_sr_read ON class_admission_standing_rule FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_admission_standing_rule_condition (
    id integer GENERATED ALWAYS AS IDENTITY,
    standing_rule_id uuid NOT NULL,
    condition_type varchar(40) NOT NULL,
    condition_operator varchar(10) DEFAULT 'eq' NOT NULL,
    condition_value text NOT NULL,
    condition_group integer DEFAULT 1 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    created_by uuid,
    CONSTRAINT class_admission_standing_rule_condition_pkey PRIMARY KEY (id),
    CONSTRAINT class_admission_standing_rule_condition_standing_rule_id_fkey FOREIGN KEY (standing_rule_id) REFERENCES class_admission_standing_rule (id) ON DELETE CASCADE,
    CONSTRAINT class_adm_sr_cond_grp_ck CHECK (condition_group > 0),
    CONSTRAINT class_adm_sr_cond_op_ck CHECK (condition_operator::text IN ('eq'::character varying, 'neq'::character varying, 'in'::character varying, 'not_in'::character varying)),
    CONSTRAINT class_adm_sr_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'propulsion_power_kw_gt'::character varying))
);

CREATE INDEX IF NOT EXISTS class_adm_sr_cond_rule_grp_ix ON class_admission_standing_rule_condition (standing_rule_id, condition_group);

ALTER TABLE class_admission_standing_rule_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_adm_sr_cond_read ON class_admission_standing_rule_condition FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

ALTER TABLE class_admission_standing_rule
ADD CONSTRAINT class_admission_standing_rule_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES certificate_type (code) ON DELETE SET NULL;

ALTER TABLE class_admission_standing_rule
ADD CONSTRAINT class_admission_standing_rule_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE SET NULL;

GRANT SELECT ON TABLE class_admission_standing_rule TO int_auditor;

GRANT SELECT ON TABLE class_admission_standing_rule TO int_compliance;

GRANT SELECT ON TABLE class_admission_standing_rule TO int_coordinator;

GRANT SELECT ON TABLE class_admission_standing_rule TO int_manager;

GRANT SELECT ON TABLE class_admission_standing_rule TO int_surveyor;

GRANT SELECT ON TABLE class_admission_standing_rule TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_standing_rule TO int_viewer;

GRANT SELECT ON TABLE class_admission_standing_rule_condition TO int_auditor;

GRANT SELECT ON TABLE class_admission_standing_rule_condition TO int_compliance;

GRANT SELECT ON TABLE class_admission_standing_rule_condition TO int_coordinator;

GRANT SELECT ON TABLE class_admission_standing_rule_condition TO int_manager;

GRANT SELECT ON TABLE class_admission_standing_rule_condition TO int_surveyor;

GRANT SELECT ON TABLE class_admission_standing_rule_condition TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_standing_rule_condition TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE class_admission_requirement
ADD COLUMN source text DEFAULT 'baseline' NOT NULL CONSTRAINT class_adm_req_source_ck CHECK (source IN ('baseline'::text, 'standing_rule'::text, 'custom'::text));

ALTER TABLE class_admission_requirement
ADD COLUMN standing_rule_id uuid CONSTRAINT class_admission_requirement_standing_rule_id_fkey REFERENCES core.class_admission_standing_rule (id) ON DELETE SET NULL;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION class_admission_add_requirement(
    p_assessment_id uuid,
    p_procedure_code text,
    p_clause_reference text,
    p_kind text,
    p_blocks_stage text,
    p_owner_department_type text,
    p_responsible_society text,
    p_description text,
    p_reason text,
    p_procedure_revision text DEFAULT 'Case Instruction',
    p_mandatory boolean DEFAULT true,
    p_evidence_required text DEFAULT NULL,
    p_due_date date DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_cert_code text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION class_admission_remove_requirement(
    p_requirement_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION class_admission_standing_rule_condition_create(
    p_standing_rule_id uuid,
    p_condition_type text,
    p_condition_operator text DEFAULT 'eq',
    p_condition_value text DEFAULT NULL,
    p_condition_group integer DEFAULT 1,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION class_admission_standing_rule_condition_delete(
    p_id integer,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION class_admission_standing_rule_toggle(
    p_id uuid,
    p_is_active boolean,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION class_admission_standing_rule_upsert(
    p_rule_code text,
    p_procedure_code text,
    p_clause_reference text,
    p_kind text,
    p_blocks_stage text,
    p_owner_department_type text,
    p_responsible_society text,
    p_description text,
    p_reason text,
    p_id uuid DEFAULT NULL,
    p_entry_route text DEFAULT 'any',
    p_statutory_route text DEFAULT 'any',
    p_procedure_revision text DEFAULT 'Society Policy',
    p_mandatory boolean DEFAULT true,
    p_survey_catalog_id integer DEFAULT NULL,
    p_cert_code text DEFAULT NULL,
    p_evidence_required text DEFAULT NULL,
    p_effective_from date DEFAULT CURRENT_DATE,
    p_effective_to date DEFAULT NULL,
    p_is_active boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE VIEW class_admission_standing_rule_conditions WITH (security_invoker=true) AS
 SELECT c.id,
    c.standing_rule_id,
    r.rule_code,
    c.condition_type,
    c.condition_operator,
    c.condition_value,
    c.condition_group,
    c.created_at
   FROM core.class_admission_standing_rule_condition c
     JOIN core.class_admission_standing_rule r ON r.id = c.standing_rule_id;

CREATE OR REPLACE VIEW class_admission_standing_rules WITH (security_invoker=true) AS
 SELECT id,
    rule_code,
    entry_route,
    statutory_route,
    procedure_code,
    procedure_revision,
    clause_reference,
    kind,
    blocks_stage,
    owner_department_type,
    responsible_society,
    mandatory,
    survey_catalog_id,
    cert_code,
    description,
    evidence_required,
    effective_from,
    effective_to,
    is_active,
    created_at,
    updated_at,
    row_version
   FROM core.class_admission_standing_rule r;

REVOKE EXECUTE ON FUNCTION class_admission_add_requirement(p_assessment_id uuid, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_procedure_revision text, p_mandatory boolean, p_evidence_required text, p_due_date date, p_survey_catalog_id integer, p_cert_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_remove_requirement(p_requirement_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_standing_rule_condition_create(p_standing_rule_id uuid, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_standing_rule_condition_delete(p_id integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_standing_rule_toggle(p_id uuid, p_is_active boolean, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_standing_rule_upsert(p_rule_code text, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_id uuid, p_entry_route text, p_statutory_route text, p_procedure_revision text, p_mandatory boolean, p_survey_catalog_id integer, p_cert_code text, p_evidence_required text, p_effective_from date, p_effective_to date, p_is_active boolean) FROM PUBLIC;

DROP VIEW IF EXISTS class_admission_requirements RESTRICT;

CREATE OR REPLACE VIEW class_admission_requirements WITH (security_invoker=true) AS
 SELECT id,
    assessment_id,
    requirement_code,
    source,
    standing_rule_id,
    procedure_code,
    procedure_revision,
    clause_reference,
    kind,
    blocks_stage,
    owner_department_type,
    responsible_society,
    mandatory,
    credit_periodical,
    cert_code,
    survey_catalog_id,
    description,
    evidence_required,
    status,
    resolution_remarks,
    evidence_document_id,
    linked_request_item_id,
    linked_survey_line_id,
    resolved_by,
    resolved_at,
    created_at,
    updated_at
   FROM survey.class_admission_requirement r;

CREATE OR REPLACE FUNCTION class_admission_create(
    p_ship_id uuid,
    p_inputs jsonb DEFAULT '{}',
    p_reason text DEFAULT 'Created class admission / transfer assessment'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

GRANT EXECUTE ON FUNCTION class_admission_add_requirement(p_assessment_id uuid, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_procedure_revision text, p_mandatory boolean, p_evidence_required text, p_due_date date, p_survey_catalog_id integer, p_cert_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_add_requirement(p_assessment_id uuid, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_procedure_revision text, p_mandatory boolean, p_evidence_required text, p_due_date date, p_survey_catalog_id integer, p_cert_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_add_requirement(p_assessment_id uuid, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_procedure_revision text, p_mandatory boolean, p_evidence_required text, p_due_date date, p_survey_catalog_id integer, p_cert_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_add_requirement(p_assessment_id uuid, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_procedure_revision text, p_mandatory boolean, p_evidence_required text, p_due_date date, p_survey_catalog_id integer, p_cert_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION class_admission_remove_requirement(p_requirement_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_remove_requirement(p_requirement_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_condition_create(p_standing_rule_id uuid, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_condition_create(p_standing_rule_id uuid, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_condition_create(p_standing_rule_id uuid, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_condition_delete(p_id integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_condition_delete(p_id integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_condition_delete(p_id integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_toggle(p_id uuid, p_is_active boolean, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_toggle(p_id uuid, p_is_active boolean, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_toggle(p_id uuid, p_is_active boolean, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_upsert(p_rule_code text, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_id uuid, p_entry_route text, p_statutory_route text, p_procedure_revision text, p_mandatory boolean, p_survey_catalog_id integer, p_cert_code text, p_evidence_required text, p_effective_from date, p_effective_to date, p_is_active boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_upsert(p_rule_code text, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_id uuid, p_entry_route text, p_statutory_route text, p_procedure_revision text, p_mandatory boolean, p_survey_catalog_id integer, p_cert_code text, p_evidence_required text, p_effective_from date, p_effective_to date, p_is_active boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_standing_rule_upsert(p_rule_code text, p_procedure_code text, p_clause_reference text, p_kind text, p_blocks_stage text, p_owner_department_type text, p_responsible_society text, p_description text, p_reason text, p_id uuid, p_entry_route text, p_statutory_route text, p_procedure_revision text, p_mandatory boolean, p_survey_catalog_id integer, p_cert_code text, p_evidence_required text, p_effective_from date, p_effective_to date, p_is_active boolean) TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_requirements TO int_auditor;

GRANT SELECT ON TABLE class_admission_requirements TO int_compliance;

GRANT SELECT ON TABLE class_admission_requirements TO int_coordinator;

GRANT SELECT ON TABLE class_admission_requirements TO int_manager;

GRANT SELECT ON TABLE class_admission_requirements TO int_surveyor;

GRANT SELECT ON TABLE class_admission_requirements TO int_viewer;

GRANT SELECT ON TABLE class_admission_standing_rule_conditions TO int_auditor;

GRANT SELECT ON TABLE class_admission_standing_rule_conditions TO int_compliance;

GRANT SELECT ON TABLE class_admission_standing_rule_conditions TO int_coordinator;

GRANT SELECT ON TABLE class_admission_standing_rule_conditions TO int_manager;

GRANT SELECT ON TABLE class_admission_standing_rule_conditions TO int_surveyor;

GRANT SELECT ON TABLE class_admission_standing_rule_conditions TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_standing_rule_conditions TO int_viewer;

GRANT SELECT ON TABLE class_admission_standing_rules TO int_auditor;

GRANT SELECT ON TABLE class_admission_standing_rules TO int_compliance;

GRANT SELECT ON TABLE class_admission_standing_rules TO int_coordinator;

GRANT SELECT ON TABLE class_admission_standing_rules TO int_manager;

GRANT SELECT ON TABLE class_admission_standing_rules TO int_surveyor;

GRANT SELECT ON TABLE class_admission_standing_rules TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_standing_rules TO int_viewer;

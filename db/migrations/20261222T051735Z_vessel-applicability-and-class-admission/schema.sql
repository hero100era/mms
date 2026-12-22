-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  v_delivery_date := coalesce(nullif(p_inputs->>'delivery_date', '')::date, p_ship.delivery_date, p_ship.build_date);
  v_prev_soc := nullif(upper(btrim(coalesce(p_inputs->>'previous_society', p_ship.previous_society, ''))), '');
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
        'kind', 'document_review', 'blocks_stage', 'interim', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Obtain Owner written transfer request with authorization and losing-society Form L survey status (notify losing society within 2 working days; owner-supplied status permitted after 3 working days for interim only with statement).',
        'evidence_required', 'Signed Owner TOC request + Form G + Form L (Parts A/A-1)'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_flag_notification',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.4.3',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'responsible_society', 'flag',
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
        'kind', 'overdue_clearance', 'blocks_stage', 'interim', 'responsible_society', v_resp_soc,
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
        'blocks_stage', 'interim', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', v_credit_periodical,
        'description', v_hull_desc,
        'evidence_required', 'Completed OCC-TOCA checklist & hull survey report'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_machinery_entry_survey',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'B.2.1.2(i-ix)',
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', v_credit_periodical,
        'description', 'Class Entry Machinery Survey (B.2.1.2 items i-ix: general examination, bilge/fire/steering, boilers, pressure vessels, electrical/insulation, automation/UMS).',
        'evidence_required', 'Completed machinery examination items in OCC-TOCA checklist'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_annex3_record_review',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'A.1.8',
        'kind', 'record_review', 'blocks_stage', 'full_term', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Documented review of losing-society classification records (PR1A Annex 3) by authorized HO person prior to final entry into class.',
        'evidence_required', 'Signed Annex 3 record review + Form L Part B'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1a_section_c_plans',
        'procedure_code', 'PR1A', 'procedure_revision', 'Rev.11', 'clause_reference', 'B.1.1 / Section C',
        'kind', 'plan_appraisal', 'blocks_stage', 'full_term', 'responsible_society', 'owner',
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
        'kind', 'document_review', 'blocks_stage', 'interim', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Written notice to Owner of PR1D surveys & plan appraisal prerequisites; signed Owner written request for classification.',
        'evidence_required', 'Written notice + signed Owner request'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_flag_notification',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'A.1.3',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Provide Flag Administration 3 working days to supply any further instructions prior to Interim Certificate of Class.',
        'evidence_required', 'Flag notification log'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_plan_appraisal',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', 'B.1.1 / B.1.3-B.1.4',
        'kind', 'plan_appraisal', 'blocks_stage', 'interim', 'responsible_society', 'gaining',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Complete plan appraisal verifying compliance with RINA Rules (minor outstanding items permitted only via PR35 time-limited CoC; equivalent technical data mandatory before Full Term).',
        'evidence_required', 'Plan Appraisal Approval Report'
      ),
      jsonb_build_object(
        'requirement_code', 'pr1d_special_hull_machinery_utm',
        'procedure_code', 'PR1D', 'procedure_revision', 'Rev.3', 'clause_reference', case when v_prior_qscs_5y and not v_altered then 'B.2.3 (Special Consideration)' else 'B.2.1.1' end,
        'kind', 'class_survey', 'survey_catalog_id', v_toca_cat_id,
        'blocks_stage', 'interim', 'responsible_society', 'gaining',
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
        'kind', 'document_review', 'blocks_stage', 'interim', 'responsible_society', 'owner',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Written Owner request for RINA Class Readmission with declaration of any alterations, casualties, or repairs carried out since class withdrawal.',
        'evidence_required', 'Signed Owner Readmission Request & Alteration Declaration'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_flag_notification',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'PR1C / Flag Instructions',
        'kind', 'flag_notification', 'blocks_stage', 'interim', 'responsible_society', 'flag',
        'mandatory', true, 'credit_periodical', false,
        'description', 'Notify Flag Administration of RINA Class Readmission and confirm statutory certificate reinstatement instructions.',
        'evidence_required', 'Flag Administration notification / instruction record'
      ),
      jsonb_build_object(
        'requirement_code', 'readmission_internal_history_clearance',
        'procedure_code', 'PR1C', 'procedure_revision', 'RINA Pt.A Ch.2 Sec.3', 'clause_reference', 'Pt.A Ch.2 Sec.3 [1.2]',
        'kind', 'overdue_clearance', 'blocks_stage', 'interim', 'responsible_society', 'gaining',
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
        'blocks_stage', 'interim', 'responsible_society', 'gaining',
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
        'kind', 'record_review', 'blocks_stage', 'full_term', 'responsible_society', 'gaining',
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
          'kind', 'plan_appraisal', 'blocks_stage', 'interim', 'responsible_society', 'gaining',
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
  if v_stat_route = 'pr12' then
    v_manifest := v_manifest || jsonb_build_array(jsonb_build_object('procedure', 'PR12', 'revision', 'Rev.5'));
    if jsonb_typeof(p_inputs->'statutory_certificates') = 'array' then
      for v_cert in select * from jsonb_array_elements(p_inputs->'statutory_certificates') loop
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
          'blocks_stage', 'statutory_certificate', 'responsible_society', 'gaining',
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
      'blocks_stage', 'statutory_certificate', 'responsible_society', 'gaining',
      'mandatory', true, 'credit_periodical', false,
      'description', 'Verify updated Flag, Port of Registry, Vessel Name, Call Sign/MMSI/EPIRB/AIS/LRIT on statutory documents and life-saving appliances.',
      'evidence_required', 'Completed OCC-COF checklist'
    ));

    if jsonb_typeof(p_inputs->'statutory_certificates') = 'array' then
      for v_cert in select * from jsonb_array_elements(p_inputs->'statutory_certificates') loop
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
          'blocks_stage', 'statutory_certificate', 'responsible_society', 'gaining',
          'mandatory', true, 'credit_periodical', v_in_window,
          'existing_cert_expiry', v_cert_expiry,
          'description', v_stat_scope,
          'evidence_required', 'Completed Change-of-Flag survey & gaining-flag instructions check'
        ));
      end loop;
    end if;
  end if;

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

CREATE OR REPLACE FUNCTION evaluate_ship_condition(
    p_ship_id uuid,
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text,
    p_effective_date date DEFAULT CURRENT_DATE,
    p_target_flag_code text DEFAULT NULL
)
RETURNS TABLE(state text, missing_field text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  p_ship fleet.ship;
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(coalesce(nullif(btrim(p_condition_operator), ''), 'eq'));
  v_raw text := btrim(coalesce(p_condition_value, ''));
  v_vals text[];
  v_eff_flag text;
  v_eff_len numeric;
  v_eff_build_date date;
  v_ship_age numeric;
  v_bool boolean;
  v_match boolean;
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select 'UNKNOWN'::text, 'ship'::text;
    return;
  end if;

  v_vals := array(
    select upper(btrim(x))
      from unnest(string_to_array(v_raw, ',')) as x
     where btrim(x) <> ''
  );

  v_eff_flag := upper(nullif(btrim(coalesce(p_target_flag_code, p_ship.flag_code, '')), ''));
  v_eff_len := coalesce(p_ship.length, p_ship.length_bp, p_ship.length_oa);
  v_eff_build_date := coalesce(
    p_ship.build_date,
    case when p_ship.build_year is not null then make_date(p_ship.build_year, 1, 1) end
  );
  v_ship_age := case
    when v_eff_build_date is not null
      then greatest(0, extract(year from age(coalesce(p_effective_date, current_date), v_eff_build_date))::numeric)
  end;

  case v_type
    -- 1. Vessel identity & flag
    when 'vessel_type_iacs' then
      if p_ship.type_iacs is null then
        return query select 'UNKNOWN'::text, 'type_iacs'::text;
        return;
      end if;
      v_match := upper(btrim(p_ship.type_iacs)) = any (v_vals);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'vessel_type_mms' then
      if p_ship.type_mms is null then
        return query select 'UNKNOWN'::text, 'type_mms'::text;
        return;
      end if;
      v_match := upper(btrim(p_ship.type_mms)) = any (v_vals);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'flag_code' then
      if v_eff_flag is null then
        return query select 'UNKNOWN'::text, 'flag_code'::text;
        return;
      end if;
      v_match := v_eff_flag = any (v_vals);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    -- 2. Dimensions & tonnage
    when 'gt_gte' then
      if p_ship.gross_tonnage is null then
        return query select 'UNKNOWN'::text, 'gross_tonnage'::text;
        return;
      end if;
      return query select case when p_ship.gross_tonnage >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'gt_lt' then
      if p_ship.gross_tonnage is null then
        return query select 'UNKNOWN'::text, 'gross_tonnage'::text;
        return;
      end if;
      return query select case when p_ship.gross_tonnage < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'dwt_gte' then
      if p_ship.deadweight is null then
        return query select 'UNKNOWN'::text, 'deadweight'::text;
        return;
      end if;
      return query select case when p_ship.deadweight >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'dwt_lt' then
      if p_ship.deadweight is null then
        return query select 'UNKNOWN'::text, 'deadweight'::text;
        return;
      end if;
      return query select case when p_ship.deadweight < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_gte' then
      if v_eff_len is null then
        return query select 'UNKNOWN'::text, 'length'::text;
        return;
      end if;
      return query select case when v_eff_len >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_lt' then
      if v_eff_len is null then
        return query select 'UNKNOWN'::text, 'length'::text;
        return;
      end if;
      return query select case when v_eff_len < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_oa_gte' then
      if p_ship.length_oa is null then
        return query select 'UNKNOWN'::text, 'length_oa'::text;
        return;
      end if;
      return query select case when p_ship.length_oa >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'length_oa_lt' then
      if p_ship.length_oa is null then
        return query select 'UNKNOWN'::text, 'length_oa'::text;
        return;
      end if;
      return query select case when p_ship.length_oa < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    -- 3. Dates & age
    when 'keel_laid_on_or_after' then
      if p_ship.keel_laid_date is null then
        return query select 'UNKNOWN'::text, 'keel_laid_date'::text;
        return;
      end if;
      return query select case when p_ship.keel_laid_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'keel_laid_before' then
      if p_ship.keel_laid_date is null then
        return query select 'UNKNOWN'::text, 'keel_laid_date'::text;
        return;
      end if;
      return query select case when p_ship.keel_laid_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'contract_date_on_or_after' then
      if p_ship.contract_date is null then
        return query select 'UNKNOWN'::text, 'contract_date'::text;
        return;
      end if;
      return query select case when p_ship.contract_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'contract_date_before' then
      if p_ship.contract_date is null then
        return query select 'UNKNOWN'::text, 'contract_date'::text;
        return;
      end if;
      return query select case when p_ship.contract_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'build_date_on_or_after' then
      if p_ship.build_date is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when p_ship.build_date >= v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'build_date_before' then
      if p_ship.build_date is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when p_ship.build_date < v_raw::date then 'TRUE' else 'FALSE' end, null::text;

    when 'ship_age_gte' then
      if v_ship_age is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when v_ship_age >= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'ship_age_lt' then
      if v_ship_age is null then
        return query select 'UNKNOWN'::text, 'build_date'::text;
        return;
      end if;
      return query select case when v_ship_age < v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    -- 4. Class, certificates & ship breakdown
    when 'certificate_code' then
      v_match := exists (
        select 1
          from fleet.certificate fc
         where fc.ship_id = p_ship.id
           and fc.is_active = true
           and fc.superseded_by_id is null
           and fc.status = 'V'
           and upper(fc.cert_code) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'notation_code' then
      v_match := exists (
        select 1
          from fleet.ship_class_notation scn
          join core.class_notation cn on cn.id = scn.notation_id
         where scn.ship_id = p_ship.id
           and scn.status = 'active'
           and scn.is_current is true
           and upper(cn.notation_code) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'space_type' then
      v_match := exists (
        select 1
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = p_ship.id
           and sbn.status = 'active'
           and upper(coalesce(sbn.space_type, '')) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'equipment_type' then
      v_match := exists (
        select 1
          from fleet.ship_breakdown_node sbn
         where sbn.ship_id = p_ship.id
           and sbn.status = 'active'
           and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
      );
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    -- 5. Statutory / operational particulars
    when 'is_international_voyage' then
      if p_ship.is_international_voyage is null then
        return query select 'UNKNOWN'::text, 'is_international_voyage'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_international_voyage = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_commercial' then
      if p_ship.is_commercial is null then
        return query select 'UNKNOWN'::text, 'is_commercial'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_commercial = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'is_inland_waterway' then
      if p_ship.is_inland_waterway is null then
        return query select 'UNKNOWN'::text, 'is_inland_waterway'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_inland_waterway = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'max_passengers_gt' then
      if p_ship.max_passengers is null then
        return query select 'UNKNOWN'::text, 'max_passengers'::text;
        return;
      end if;
      return query select case when p_ship.max_passengers > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'max_passengers_lte' then
      if p_ship.max_passengers is null then
        return query select 'UNKNOWN'::text, 'max_passengers'::text;
        return;
      end if;
      return query select case when p_ship.max_passengers <= v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'certified_persons_gt' then
      if p_ship.certified_persons_count is null then
        return query select 'UNKNOWN'::text, 'certified_persons_count'::text;
        return;
      end if;
      return query select case when p_ship.certified_persons_count > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    when 'has_ballast_water_tanks' then
      if p_ship.has_ballast_water_tanks is null then
        return query select 'UNKNOWN'::text, 'has_ballast_water_tanks'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.has_ballast_water_tanks = v_bool);
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'propulsion_power_kw_gt' then
      if p_ship.propulsion_power_kw is null then
        return query select 'UNKNOWN'::text, 'propulsion_power_kw'::text;
        return;
      end if;
      return query select case when p_ship.propulsion_power_kw > v_raw::numeric then 'TRUE' else 'FALSE' end, null::text;

    else
      return query select 'UNKNOWN'::text, null::text;
  end case;
end;
$$;

CREATE OR REPLACE FUNCTION eval_ship_cert_applicability(
    p_ship_id uuid,
    p_cert_code text,
    p_effective_date date DEFAULT CURRENT_DATE
)
RETURNS TABLE(decision text, reason_code text, explanation text, clause_reference text, missing_inputs jsonb)
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  p_ship fleet.ship;
  v_has_rules boolean := false;
  v_grp integer;
  v_cond record;
  v_eval record;
  v_grp_state text;
  v_overall_true boolean := false;
  v_overall_unknown boolean := false;
  v_missing jsonb := '[]'::jsonb;
  v_clause text := null;
  v_matched_clause text := null;
begin
  select * into p_ship from fleet.ship where id = p_ship_id;
  select exists (
    select 1 from core.certificate_type_applicability_condition c
     where c.certificate_type_code = p_cert_code
  ) into v_has_rules;

  if not v_has_rules then
    return query select
      'OPTIONAL'::text,
      'no_statutory_rule'::text,
      'No automated applicability rule configured for this certificate type; review manually if required.'::text,
      null::text,
      '[]'::jsonb;
    return;
  end if;

  for v_grp in
    select distinct c.condition_group
      from core.certificate_type_applicability_condition c
     where c.certificate_type_code = p_cert_code
     order by c.condition_group
  loop
    v_grp_state := 'TRUE';
    v_clause := null;

    for v_cond in
      select *
        from core.certificate_type_applicability_condition c
       where c.certificate_type_code = p_cert_code
         and c.condition_group = v_grp
       order by c.id
    loop
      if v_cond.clause_reference is not null then
        v_clause := coalesce(v_clause || '; ', '') || v_cond.clause_reference;
      end if;

      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          p_effective_date, null
        );

      if v_eval.state = 'UNKNOWN' and v_eval.missing_field is not null then
        v_missing := v_missing || to_jsonb(v_eval.missing_field);
      end if;

      -- Kleene 3-valued AND within condition_group
      if v_eval.state = 'FALSE' then
        v_grp_state := 'FALSE';
        exit;
      elsif v_eval.state = 'UNKNOWN' then
        v_grp_state := 'UNKNOWN';
      end if;
    end loop;

    if v_grp_state = 'TRUE' then
      v_overall_true := true;
      v_matched_clause := v_clause;
      exit;
    elsif v_grp_state = 'UNKNOWN' then
      v_overall_unknown := true;
      v_matched_clause := coalesce(v_matched_clause, v_clause);
    end if;
  end loop;

  -- Deduplicate missing_inputs
  select coalesce(jsonb_agg(distinct val order by val), '[]'::jsonb)
    into v_missing
    from jsonb_array_elements_text(v_missing) as t(val);

  if v_overall_true then
    return query select
      'REQUIRED'::text,
      'rule_matched'::text,
      'Vessel particulars satisfy convention applicability criteria.'::text,
      v_matched_clause,
      '[]'::jsonb;
  elsif v_overall_unknown then
    return query select
      'UNDETERMINED'::text,
      'missing_required_particulars'::text,
      'Required vessel particulars are missing; cannot conclude NOT_APPLICABLE.'::text,
      v_matched_clause,
      v_missing;
  else
    return query select
      'NOT_APPLICABLE'::text,
      'threshold_not_met'::text,
      'Vessel particulars do not trigger applicability thresholds.'::text,
      v_matched_clause,
      '[]'::jsonb;
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION compute_class_admission_plan(p_ship_id uuid, p_inputs jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION eval_ship_cert_applicability(p_ship_id uuid, p_cert_code text, p_effective_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION evaluate_ship_condition(p_ship_id uuid, p_condition_type text, p_condition_operator text, p_condition_value text, p_effective_date date, p_target_flag_code text) FROM PUBLIC;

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
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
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

CREATE OR REPLACE FUNCTION evaluate_item_applicability(
    p_item_id integer,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL,
    p_host_section_id integer DEFAULT NULL
)
RETURNS TABLE(is_applicable boolean, reason text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_item core.checklist_item;
  v_eval_section_id integer;
  v_has_sec_conditions boolean := false;
  v_sec_passed boolean := false;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
  v_eval record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_fail_reasons text[] := array[]::text[];
  v_missing_warnings text[] := array[]::text[];
begin
  select * into v_item from core.checklist_item where id = p_item_id;
  if not found then
    return query select false, 'Checklist item not found';
    return;
  end if;

  if p_ship_id is null then
    return query select true, null::text;
    return;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select true, null::text;
    return;
  end if;

  -- 1. Evaluate section-level applicability conditions first (OR across groups, AND within group).
  -- For composed/inherited items, if the host section defines its own conditions, those govern applicability.
  if p_host_section_id is not null and exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = p_host_section_id
  ) then
    v_eval_section_id := p_host_section_id;
  else
    v_eval_section_id := v_item.section_id;
  end if;

  select exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = v_eval_section_id
  ) into v_has_sec_conditions;

  if v_has_sec_conditions then
    for v_grp in
      select distinct sc.condition_group
        from core.checklist_section_condition sc
       where sc.section_id = v_eval_section_id
       order by sc.condition_group
    loop
      v_group_pass := true;
      for v_cond in
        select *
          from core.checklist_section_condition sc
         where sc.section_id = v_eval_section_id
           and sc.condition_group = v_grp
         order by sc.id
      loop
        select * into v_eval
          from private.evaluate_ship_condition(
            p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
            current_date, p_target_flag_code
          );
        if v_eval.state = 'TRUE' then
          v_cond_pass := true;
        elsif v_eval.state = 'FALSE' then
          v_cond_pass := false;
        else
          -- UNKNOWN: preserve fail-closed on missing vessel_type/flag for eq/in, fail-open with missing-particular notice otherwise
          if v_cond.condition_type in ('vessel_type_iacs', 'vessel_type_mms', 'flag_code') then
            v_cond_pass := v_cond.condition_operator in ('neq', 'not_in');
          else
            v_cond_pass := true;
            if v_eval.missing_field is not null then
              v_missing_warnings := array_append(v_missing_warnings, v_eval.missing_field);
            end if;
          end if;
        end if;
        if not v_cond_pass then
          v_group_pass := false;
          v_fail_reasons := array_append(
            v_fail_reasons,
            format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
          );
        end if;
      end loop;
      if v_group_pass then
        v_sec_passed := true;
        exit;
      end if;
    end loop;

    if not v_sec_passed then
      return query select false, 'Section not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
      return;
    end if;
  end if;

  -- 2. Legacy required_notation_id gate (if set on item)
  if v_item.required_notation_id is not null then
    if not exists (
      select 1
        from fleet.ship_class_notation scn
       where scn.ship_id = p_ship_id
         and scn.notation_id = v_item.required_notation_id
         and scn.status = 'active'
    ) then
      return query select false, 'Required class notation not active on ship';
      return;
    end if;
  end if;

  -- 3. Evaluate item-level applicability conditions (OR across groups, AND within group)
  select exists (
    select 1 from core.checklist_item_condition c where c.checklist_item_id = p_item_id
  ) into v_has_conditions;

  if not v_has_conditions then
    if array_length(v_missing_warnings, 1) > 0 then
      return query select true, 'Warning: ship particular missing (' ||
        array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
        ') — verify applicability';
    else
      return query select true, null::text;
    end if;
    return;
  end if;

  v_fail_reasons := array[]::text[];
  for v_grp in
    select distinct c.condition_group
      from core.checklist_item_condition c
     where c.checklist_item_id = p_item_id
     order by c.condition_group
  loop
    v_group_pass := true;
    for v_cond in
      select *
        from core.checklist_item_condition c
       where c.checklist_item_id = p_item_id
         and c.condition_group = v_grp
       order by c.id
    loop
      select * into v_eval
        from private.evaluate_ship_condition(
          p_ship_id, v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value,
          current_date, p_target_flag_code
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
            v_missing_warnings := array_append(v_missing_warnings, v_eval.missing_field);
          end if;
        end if;
      end if;
      if not v_cond_pass then
        v_group_pass := false;
        v_fail_reasons := array_append(
          v_fail_reasons,
          format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
        );
      end if;
    end loop;

    if v_group_pass then
      if array_length(v_missing_warnings, 1) > 0 then
        return query select true, 'Warning: ship particular missing (' ||
          array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
          ') — verify applicability';
      else
        return query select true, null::text;
      end if;
      return;
    end if;
  end loop;

  return query select false, 'Not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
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
       and cl.validity_type = 'FT'
       and cl.action_code in ('IS', 'EN')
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

  return v_issues;
end;
$$;

CREATE OR REPLACE FUNCTION validate_condition_definition(
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text
)
RETURNS void
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  p_ship fleet.ship;
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(coalesce(nullif(btrim(p_condition_operator), ''), 'eq'));
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_num numeric;
  v_dt date;
begin
  if v_type not in (
    -- Vessel identity & flag
    'vessel_type_iacs', 'vessel_type_mms', 'flag_code',
    -- Dimensions & tonnage
    'gt_gte', 'gt_lt', 'dwt_gte', 'dwt_lt',
    'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt',
    -- Dates & age
    'keel_laid_on_or_after', 'keel_laid_before',
    'contract_date_on_or_after', 'contract_date_before',
    'build_date_on_or_after', 'build_date_before',
    'ship_age_gte', 'ship_age_lt',
    -- Class, certificates & breakdown
    'certificate_code', 'notation_code', 'space_type', 'equipment_type',
    -- Statutory / operational particulars
    'is_international_voyage', 'is_commercial', 'is_inland_waterway',
    'max_passengers_gt', 'max_passengers_lte', 'certified_persons_gt',
    'has_ballast_water_tanks', 'propulsion_power_kw_gt'
  ) then
    raise exception 'invalid_condition_type: %', v_type using errcode = '22023';
  end if;

  if v_op not in ('eq', 'neq', 'in', 'not_in') then
    raise exception 'invalid_condition_operator: %', v_op using errcode = '22023';
  end if;

  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;

  if v_type in (
    'gt_gte', 'gt_lt', 'dwt_gte', 'dwt_lt',
    'length_gte', 'length_lt', 'length_oa_gte', 'length_oa_lt',
    'ship_age_gte', 'ship_age_lt',
    'max_passengers_gt', 'max_passengers_lte',
    'certified_persons_gt', 'propulsion_power_kw_gt'
  ) then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_condition_numeric_value: % requires a numeric threshold', v_type using errcode = '22023';
    end;
    if v_num < 0 then
      raise exception 'invalid_condition_numeric_value: threshold must be non-negative' using errcode = '22023';
    end if;
  elsif v_type in (
    'keel_laid_on_or_after', 'keel_laid_before',
    'contract_date_on_or_after', 'contract_date_before',
    'build_date_on_or_after', 'build_date_before'
  ) then
    begin
      v_dt := v_val::date;
    exception when others then
      raise exception 'invalid_condition_date_value: % requires a YYYY-MM-DD date', v_type using errcode = '22023';
    end;
  elsif v_type in (
    'is_international_voyage', 'is_commercial', 'is_inland_waterway', 'has_ballast_water_tanks'
  ) then
    if lower(v_val) not in ('true', 'false') then
      raise exception 'invalid_condition_boolean_value: % requires true or false', v_type using errcode = '22023';
    end if;
  end if;
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS certificate_type_applicability_condition (
    id integer GENERATED ALWAYS AS IDENTITY,
    certificate_type_code varchar(10) NOT NULL,
    condition_type varchar(40) NOT NULL,
    condition_operator varchar(10) DEFAULT 'eq' NOT NULL,
    condition_value text NOT NULL,
    condition_group integer DEFAULT 1 NOT NULL,
    clause_reference varchar(120),
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT certificate_type_applicability_condition_pkey PRIMARY KEY (id),
    CONSTRAINT cert_type_app_cond_group_ck CHECK (condition_group >= 1),
    CONSTRAINT cert_type_app_cond_op_ck CHECK (condition_operator::text IN ('eq'::character varying, 'neq'::character varying, 'in'::character varying, 'not_in'::character varying)),
    CONSTRAINT cert_type_app_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'propulsion_power_kw_gt'::character varying))
);

CREATE INDEX IF NOT EXISTS cert_type_app_cond_cert_ix ON certificate_type_applicability_condition (certificate_type_code, condition_group);

ALTER TABLE certificate_type_applicability_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY cert_type_app_cond_read ON certificate_type_applicability_condition FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE certificate_type_applicability_condition
ADD CONSTRAINT certificate_type_applicability_condi_certificate_type_code_fkey FOREIGN KEY (certificate_type_code) REFERENCES certificate_type (code) ON DELETE CASCADE;

ALTER TABLE checklist_item_condition DROP CONSTRAINT checklist_item_condition_type_ck;

ALTER TABLE core.checklist_item_condition
ADD CONSTRAINT checklist_item_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.checklist_item_condition VALIDATE CONSTRAINT checklist_item_condition_type_ck;

ALTER TABLE checklist_section_condition DROP CONSTRAINT checklist_section_condition_type_ck;

ALTER TABLE core.checklist_section_condition
ADD CONSTRAINT checklist_section_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.checklist_section_condition VALIDATE CONSTRAINT checklist_section_condition_type_ck;

ALTER TABLE classification_society ADD COLUMN is_iacs_member boolean DEFAULT false NOT NULL;

ALTER TABLE classification_society ADD COLUMN is_qscs_compliant boolean DEFAULT false NOT NULL;

ALTER TABLE retroactive_requirement_condition DROP CONSTRAINT retroactive_req_cond_type_ck;

ALTER TABLE core.retroactive_requirement_condition
ADD CONSTRAINT retroactive_req_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'flag_code'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'length_oa_gte'::character varying, 'length_oa_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'ship_age_gte'::character varying, 'ship_age_lt'::character varying, 'certificate_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying, 'is_international_voyage'::character varying, 'is_commercial'::character varying, 'is_inland_waterway'::character varying, 'max_passengers_gt'::character varying, 'max_passengers_lte'::character varying, 'certified_persons_gt'::character varying, 'has_ballast_water_tanks'::character varying, 'propulsion_power_kw_gt'::character varying)) NOT VALID;

ALTER TABLE core.retroactive_requirement_condition VALIDATE CONSTRAINT retroactive_req_cond_type_ck;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO ext_user;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_auditor;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_compliance;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_coordinator;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_finance;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_hr;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_manager;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_surveyor;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_sysadmin;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_training;

GRANT SELECT ON TABLE certificate_type_applicability_condition TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS ship_applicability_assessment (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    context text DEFAULT 'registration' NOT NULL,
    revision_no integer DEFAULT 1 NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    effective_date date DEFAULT CURRENT_DATE NOT NULL,
    input_snapshot jsonb DEFAULT '{}' NOT NULL,
    input_digest text NOT NULL,
    evaluated_at timestamptz DEFAULT now() NOT NULL,
    submitted_by uuid,
    submitted_at timestamptz,
    approved_by uuid,
    approved_at timestamptz,
    activated_by uuid,
    activated_at timestamptz,
    activation_ref text,
    supersedes_id uuid,
    remarks text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_app_assess_pk PRIMARY KEY (id),
    CONSTRAINT ship_app_assess_ship_ctx_rev_uk UNIQUE (ship_id, context, revision_no),
    CONSTRAINT ship_app_assess_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT,
    CONSTRAINT ship_app_assess_supersedes_fk FOREIGN KEY (supersedes_id) REFERENCES ship_applicability_assessment (id) ON DELETE SET NULL,
    CONSTRAINT ship_app_assess_ctx_ck CHECK (context IN ('registration'::text, 'class_admission'::text, 'flag_change'::text, 'reassessment'::text)),
    CONSTRAINT ship_app_assess_sod_ck CHECK (submitted_by IS NULL OR approved_by IS NULL OR submitted_by <> approved_by),
    CONSTRAINT ship_app_assess_status_ck CHECK (status IN ('draft'::text, 'evaluated'::text, 'needs_information'::text, 'submitted'::text, 'approved'::text, 'activated'::text, 'superseded'::text, 'rejected'::text))
);

CREATE INDEX IF NOT EXISTS ship_app_assess_ship_ix ON ship_applicability_assessment (ship_id, created_at DESC);

ALTER TABLE ship_applicability_assessment ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_app_assess_ext_read ON ship_applicability_assessment FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_app_assess_staff_read ON ship_applicability_assessment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS ship_applicability_decision (
    id uuid DEFAULT uuidv7(),
    assessment_id uuid NOT NULL,
    target_kind text DEFAULT 'certificate' NOT NULL,
    target_code varchar(30) NOT NULL,
    decision text NOT NULL,
    delegation_route text,
    reason_code text NOT NULL,
    explanation text NOT NULL,
    clause_reference text,
    missing_inputs jsonb DEFAULT '[]' NOT NULL,
    override_reason text,
    evidence_document_id uuid,
    materialized_survey_cycle_id uuid,
    materialized_survey_audit_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_app_dec_pk PRIMARY KEY (id),
    CONSTRAINT ship_app_dec_uk UNIQUE (assessment_id, target_kind, target_code),
    CONSTRAINT ship_app_dec_assess_fk FOREIGN KEY (assessment_id) REFERENCES ship_applicability_assessment (id) ON DELETE CASCADE,
    CONSTRAINT ship_app_dec_kind_ck CHECK (target_kind IN ('certificate'::text, 'survey'::text, 'notation'::text, 'plan'::text, 'other'::text)),
    CONSTRAINT ship_app_dec_val_ck CHECK (decision IN ('REQUIRED'::text, 'NOT_APPLICABLE'::text, 'CONDITIONAL'::text, 'OPTIONAL'::text, 'UNDETERMINED'::text))
);

CREATE INDEX IF NOT EXISTS ship_app_dec_assess_ix ON ship_applicability_decision (assessment_id);

ALTER TABLE ship_applicability_decision ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_app_dec_staff_read ON ship_applicability_decision FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_applicability_decision
ADD CONSTRAINT ship_app_dec_cycle_fk FOREIGN KEY (materialized_survey_cycle_id) REFERENCES survey_cycle (id) ON DELETE SET NULL;

ALTER TABLE ship_applicability_decision
ADD CONSTRAINT ship_app_dec_doc_fk FOREIGN KEY (evidence_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE ship_applicability_decision
ADD CONSTRAINT ship_app_dec_sa_fk FOREIGN KEY (materialized_survey_audit_id) REFERENCES survey_audit (id) ON DELETE SET NULL;

CREATE POLICY ship_app_dec_ext_read ON ship_applicability_decision FOR SELECT TO ext_user USING (EXISTS ( SELECT 1 FROM ship_applicability_assessment a WHERE ((a.id = ship_applicability_decision.assessment_id) AND private.ext_can_read_ship(a.ship_id))));

CREATE OR REPLACE TRIGGER ship_app_assess_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_applicability_assessment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_app_assess_stamp
    BEFORE INSERT OR UPDATE ON ship_applicability_assessment
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER ship_app_dec_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_applicability_decision
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_app_dec_stamp
    BEFORE INSERT OR UPDATE ON ship_applicability_decision
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE ship ADD COLUMN delivery_date date;

ALTER TABLE ship ADD COLUMN is_international_voyage boolean;

ALTER TABLE ship ADD COLUMN is_commercial boolean;

ALTER TABLE ship ADD COLUMN is_inland_waterway boolean;

ALTER TABLE ship ADD COLUMN max_passengers integer;

ALTER TABLE ship ADD COLUMN certified_persons_count integer;

ALTER TABLE ship ADD COLUMN has_ballast_water_tanks boolean;

ALTER TABLE ship ADD COLUMN propulsion_power_kw integer;

GRANT SELECT ON TABLE ship_applicability_assessment TO ext_user;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_auditor;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_compliance;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_coordinator;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_finance;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_hr;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_manager;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_surveyor;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_sysadmin;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_training;

GRANT SELECT ON TABLE ship_applicability_assessment TO int_viewer;

GRANT SELECT ON TABLE ship_applicability_decision TO ext_user;

GRANT SELECT ON TABLE ship_applicability_decision TO int_auditor;

GRANT SELECT ON TABLE ship_applicability_decision TO int_compliance;

GRANT SELECT ON TABLE ship_applicability_decision TO int_coordinator;

GRANT SELECT ON TABLE ship_applicability_decision TO int_finance;

GRANT SELECT ON TABLE ship_applicability_decision TO int_hr;

GRANT SELECT ON TABLE ship_applicability_decision TO int_manager;

GRANT SELECT ON TABLE ship_applicability_decision TO int_surveyor;

GRANT SELECT ON TABLE ship_applicability_decision TO int_sysadmin;

GRANT SELECT ON TABLE ship_applicability_decision TO int_training;

GRANT SELECT ON TABLE ship_applicability_decision TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

CREATE TABLE IF NOT EXISTS class_admission_assessment (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    assessment_revision integer DEFAULT 1 NOT NULL,
    entry_route text NOT NULL,
    statutory_route text DEFAULT 'none' NOT NULL,
    status text DEFAULT 'draft' NOT NULL,
    request_received_date date NOT NULL,
    delivery_date date,
    vessel_age_years numeric(6,2),
    previous_society varchar(20),
    previous_society_qscs boolean,
    previous_class_status text,
    previous_class_withdrawn_date date,
    losing_society_compliant_report boolean,
    previous_flag_code varchar(3),
    proposed_flag_code varchar(3),
    altered_since_withdrawal boolean DEFAULT false NOT NULL,
    credit_as_periodical boolean DEFAULT false NOT NULL,
    direct_voyage_only boolean DEFAULT false NOT NULL,
    losing_society_notified_at timestamptz,
    status_received_at timestamptz,
    status_source text,
    flag_notified_at timestamptz,
    input_snapshot jsonb DEFAULT '{}' NOT NULL,
    procedure_manifest jsonb DEFAULT '[]' NOT NULL,
    scope_digest text NOT NULL,
    submitted_by uuid,
    submitted_at timestamptz,
    approved_by uuid,
    approved_at timestamptz,
    interim_issued_at timestamptz,
    final_entry_at timestamptz,
    supersedes_id uuid,
    remarks text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT class_adm_pk PRIMARY KEY (id),
    CONSTRAINT class_adm_ship_rev_uk UNIQUE (ship_id, assessment_revision),
    CONSTRAINT class_adm_supersedes_fk FOREIGN KEY (supersedes_id) REFERENCES class_admission_assessment (id) ON DELETE SET NULL,
    CONSTRAINT class_adm_entry_route_ck CHECK (entry_route IN ('pr1a'::text, 'pr1a_delivery'::text, 'pr1d'::text, 'readmission'::text, 'flag_change_only'::text, 'ho_review'::text)),
    CONSTRAINT class_adm_sod_ck CHECK (submitted_by IS NULL OR approved_by IS NULL OR submitted_by <> approved_by),
    CONSTRAINT class_adm_stat_route_ck CHECK (statutory_route IN ('pr12'::text, 'pr28'::text, 'none'::text)),
    CONSTRAINT class_adm_status_ck CHECK (status IN ('draft'::text, 'submitted'::text, 'scope_approved'::text, 'interim_issued'::text, 'final_entered'::text, 'rejected'::text, 'withdrawn'::text, 'superseded'::text)),
    CONSTRAINT class_adm_status_source_ck CHECK (status_source IS NULL OR (status_source IN ('losing_society'::text, 'owner'::text)))
);

CREATE INDEX IF NOT EXISTS class_adm_ship_ix ON class_admission_assessment (ship_id, created_at DESC);

ALTER TABLE class_admission_assessment ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_adm_staff_read ON class_admission_assessment FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_admission_decision (
    id uuid DEFAULT uuidv7(),
    assessment_id uuid NOT NULL,
    decision text NOT NULL,
    effective_date date DEFAULT CURRENT_DATE NOT NULL,
    decision_basis text NOT NULL,
    decision_document_id uuid,
    approved_by uuid NOT NULL,
    approved_at timestamptz DEFAULT now() NOT NULL,
    prior_decision_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT class_adm_dec_pk PRIMARY KEY (id),
    CONSTRAINT class_adm_dec_assess_fk FOREIGN KEY (assessment_id) REFERENCES class_admission_assessment (id) ON DELETE RESTRICT,
    CONSTRAINT class_admission_decision_prior_decision_id_fkey FOREIGN KEY (prior_decision_id) REFERENCES class_admission_decision (id) ON DELETE RESTRICT,
    CONSTRAINT class_adm_dec_type_ck CHECK (decision IN ('issue_interim'::text, 'withdraw_interim'::text, 'final_entry'::text, 'reject'::text, 'defer'::text))
);

CREATE INDEX IF NOT EXISTS class_adm_dec_assess_ix ON class_admission_decision (assessment_id, approved_at DESC);

ALTER TABLE class_admission_decision ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_adm_dec_staff_read ON class_admission_decision FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_admission_requirement (
    id uuid DEFAULT uuidv7(),
    assessment_id uuid NOT NULL,
    requirement_code text NOT NULL,
    procedure_code varchar(20) NOT NULL,
    procedure_revision varchar(20) NOT NULL,
    clause_reference varchar(60) NOT NULL,
    kind text NOT NULL,
    survey_catalog_id integer,
    cert_code varchar(10),
    description text NOT NULL,
    mandatory boolean DEFAULT true NOT NULL,
    status text DEFAULT 'open' NOT NULL,
    blocks_stage text DEFAULT 'interim' NOT NULL,
    responsible_society text DEFAULT 'gaining' NOT NULL,
    credit_periodical boolean DEFAULT false NOT NULL,
    existing_cert_state text,
    existing_cert_expiry date,
    due_date date,
    evidence_required text,
    evidence_document_id uuid,
    linked_request_item_id uuid,
    linked_survey_line_id uuid,
    resolution_remarks text,
    resolved_by uuid,
    resolved_at timestamptz,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT class_adm_req_pk PRIMARY KEY (id),
    CONSTRAINT class_adm_req_uk UNIQUE (assessment_id, requirement_code),
    CONSTRAINT class_adm_req_assess_fk FOREIGN KEY (assessment_id) REFERENCES class_admission_assessment (id) ON DELETE CASCADE,
    CONSTRAINT class_adm_req_blocks_ck CHECK (blocks_stage IN ('interim'::text, 'full_term'::text, 'statutory_certificate'::text, 'none'::text)),
    CONSTRAINT class_adm_req_kind_ck CHECK (kind IN ('class_survey'::text, 'statutory_survey'::text, 'plan_appraisal'::text, 'document_review'::text, 'overdue_clearance'::text, 'condition_carryover'::text, 'flag_notification'::text, 'record_review'::text)),
    CONSTRAINT class_adm_req_resp_ck CHECK (responsible_society IN ('gaining'::text, 'losing'::text, 'flag'::text, 'owner'::text)),
    CONSTRAINT class_adm_req_status_ck CHECK (status IN ('open'::text, 'in_progress'::text, 'satisfied'::text, 'waived'::text, 'carried_over'::text))
);

CREATE INDEX IF NOT EXISTS class_adm_req_assess_ix ON class_admission_requirement (assessment_id, blocks_stage, status);

ALTER TABLE class_admission_requirement ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_adm_req_staff_read ON class_admission_requirement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE class_admission_assessment
ADD CONSTRAINT class_adm_ship_fk FOREIGN KEY (ship_id) REFERENCES fleet.ship (id) ON DELETE RESTRICT;

ALTER TABLE class_admission_assessment
ADD CONSTRAINT class_admission_assessment_previous_flag_code_fkey FOREIGN KEY (previous_flag_code) REFERENCES core.flag (code);

ALTER TABLE class_admission_assessment
ADD CONSTRAINT class_admission_assessment_previous_society_fkey FOREIGN KEY (previous_society) REFERENCES core.classification_society (code);

ALTER TABLE class_admission_assessment
ADD CONSTRAINT class_admission_assessment_proposed_flag_code_fkey FOREIGN KEY (proposed_flag_code) REFERENCES core.flag (code);

ALTER TABLE class_admission_decision
ADD CONSTRAINT class_admission_decision_decision_document_id_fkey FOREIGN KEY (decision_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE class_admission_requirement
ADD CONSTRAINT class_admission_requirement_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES core.certificate_type (code) ON DELETE SET NULL;

ALTER TABLE class_admission_requirement
ADD CONSTRAINT class_admission_requirement_evidence_document_id_fkey FOREIGN KEY (evidence_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE class_admission_requirement
ADD CONSTRAINT class_admission_requirement_linked_request_item_id_fkey FOREIGN KEY (linked_request_item_id) REFERENCES survey_request_item (id) ON DELETE SET NULL;

ALTER TABLE class_admission_requirement
ADD CONSTRAINT class_admission_requirement_linked_survey_line_id_fkey FOREIGN KEY (linked_survey_line_id) REFERENCES survey_line (id) ON DELETE SET NULL;

ALTER TABLE class_admission_requirement
ADD CONSTRAINT class_admission_requirement_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE SET NULL;

CREATE OR REPLACE TRIGGER class_adm_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_admission_assessment
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_adm_dec_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_admission_decision
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_adm_req_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_admission_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_adm_req_stamp
    BEFORE INSERT OR UPDATE ON class_admission_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER class_adm_stamp
    BEFORE INSERT OR UPDATE ON class_admission_assessment
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE class_admission_assessment TO int_auditor;

GRANT SELECT ON TABLE class_admission_assessment TO int_compliance;

GRANT SELECT ON TABLE class_admission_assessment TO int_coordinator;

GRANT SELECT ON TABLE class_admission_assessment TO int_finance;

GRANT SELECT ON TABLE class_admission_assessment TO int_hr;

GRANT SELECT ON TABLE class_admission_assessment TO int_manager;

GRANT SELECT ON TABLE class_admission_assessment TO int_surveyor;

GRANT SELECT ON TABLE class_admission_assessment TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_assessment TO int_training;

GRANT SELECT ON TABLE class_admission_assessment TO int_viewer;

GRANT SELECT ON TABLE class_admission_decision TO int_auditor;

GRANT SELECT ON TABLE class_admission_decision TO int_compliance;

GRANT SELECT ON TABLE class_admission_decision TO int_coordinator;

GRANT SELECT ON TABLE class_admission_decision TO int_finance;

GRANT SELECT ON TABLE class_admission_decision TO int_hr;

GRANT SELECT ON TABLE class_admission_decision TO int_manager;

GRANT SELECT ON TABLE class_admission_decision TO int_surveyor;

GRANT SELECT ON TABLE class_admission_decision TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_decision TO int_training;

GRANT SELECT ON TABLE class_admission_decision TO int_viewer;

GRANT SELECT ON TABLE class_admission_requirement TO int_auditor;

GRANT SELECT ON TABLE class_admission_requirement TO int_compliance;

GRANT SELECT ON TABLE class_admission_requirement TO int_coordinator;

GRANT SELECT ON TABLE class_admission_requirement TO int_finance;

GRANT SELECT ON TABLE class_admission_requirement TO int_hr;

GRANT SELECT ON TABLE class_admission_requirement TO int_manager;

GRANT SELECT ON TABLE class_admission_requirement TO int_surveyor;

GRANT SELECT ON TABLE class_admission_requirement TO int_sysadmin;

GRANT SELECT ON TABLE class_admission_requirement TO int_training;

GRANT SELECT ON TABLE class_admission_requirement TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION certificate_applicability_rule_create(
    p_certificate_type_code text,
    p_condition_type text,
    p_condition_operator text DEFAULT 'eq',
    p_condition_value text DEFAULT NULL,
    p_condition_group integer DEFAULT 1,
    p_clause_reference text DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(coalesce(p_certificate_type_code, '')));
  v_type text := lower(btrim(coalesce(p_condition_type, '')));
  v_op text := lower(btrim(coalesce(p_condition_operator, 'eq')));
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_reason text := nullif(btrim(p_reason), '');
  v_id integer;
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if v_code = '' or not exists (select 1 from core.certificate_type where code = v_code) then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;
  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;
  if p_condition_group is null or p_condition_group < 1 then
    raise exception 'invalid_condition_group' using errcode = '22023';
  end if;
  perform private.validate_condition_definition(v_type, v_op, v_val);

  perform private.set_change_context(v_reason);

  insert into core.certificate_type_applicability_condition (
    certificate_type_code, condition_type, condition_operator,
    condition_value, condition_group, clause_reference
  ) values (
    v_code, v_type, v_op, v_val, p_condition_group, nullif(left(btrim(coalesce(p_clause_reference, '')), 120), '')
  ) returning id into v_id;

  perform private.emit_event(
    'core.certificate_applicability_rule.created', 'success', 'certificate_applicability_rule', null,
    null, v_reason,
    jsonb_build_object(
      'rule_id', v_id,
      'certificate_type_code', v_code,
      'condition_type', v_type,
      'condition_operator', v_op,
      'condition_value', v_val,
      'condition_group', p_condition_group
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION certificate_applicability_rule_delete(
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
  v_row core.certificate_type_applicability_condition;
  v_reason text := nullif(btrim(p_reason), '');
begin
  perform private.assert_role_in(array['int_compliance', 'int_manager', 'int_sysadmin']);

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row
    from core.certificate_type_applicability_condition
   where id = p_id
   for update;
  if not found then
    raise exception 'applicability_rule_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(v_reason);

  delete from core.certificate_type_applicability_condition where id = p_id;

  perform private.emit_event(
    'core.certificate_applicability_rule.deleted', 'success', 'certificate_applicability_rule', null,
    null, v_reason,
    jsonb_build_object(
      'rule_id', p_id,
      'certificate_type_code', v_row.certificate_type_code,
      'condition_type', v_row.condition_type,
      'condition_value', v_row.condition_value,
      'condition_group', v_row.condition_group
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_approve_scope(
    p_assessment_id uuid,
    p_expected_version integer,
    p_reason text DEFAULT 'Approved class admission survey scope'
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status <> 'submitted' then
    raise exception 'admission_must_be_submitted' using errcode = '22023';
  end if;
  if v_a.submitted_by = private.uid() then
    raise exception 'sod_violation: HO scope approver cannot be the submitter' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason);

  update survey.class_admission_assessment
     set status = 'superseded', updated_by = private.uid()
   where ship_id = v_a.ship_id
     and id <> p_assessment_id
     and status in ('scope_approved');

  update survey.class_admission_assessment
     set status = 'scope_approved',
         approved_by = private.uid(),
         approved_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'survey.class_admission.scope_approved', 'success', 'ship', v_a.ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', p_assessment_id, 'revision', v_a.assessment_revision)
  );

  return v_new_ver;
end;
$$;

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
      assessment_id, requirement_code, procedure_code, procedure_revision, clause_reference,
      kind, survey_catalog_id, cert_code, description, mandatory, status,
      blocks_stage, responsible_society, credit_periodical,
      existing_cert_state, existing_cert_expiry, due_date, evidence_required, created_by
    ) values (
      v_id,
      v_req->>'requirement_code',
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

CREATE OR REPLACE FUNCTION class_admission_decide(
    p_assessment_id uuid,
    p_decision text,
    p_effective_date date,
    p_decision_basis text,
    p_expected_version integer,
    p_decision_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_prior_id uuid;
  v_dec_id uuid;
  v_open_blockers integer;
  v_new_status text;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  if p_decision not in ('issue_interim', 'withdraw_interim', 'final_entry', 'reject', 'defer') then
    raise exception 'invalid_admission_decision' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_decision_basis, '')), '') is null then
    raise exception 'decision_basis_required' using errcode = '22023';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  -- Enforce stage gates
  if p_decision = 'issue_interim' then
    if v_a.status <> 'scope_approved' then
      raise exception 'scope_must_be_approved_before_interim' using errcode = '22023';
    end if;
    select count(*)::int into v_open_blockers
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and blocks_stage = 'interim'
       and mandatory is true
       and status not in ('satisfied', 'waived');
    if v_open_blockers > 0 then
      raise exception 'interim_blockers_remaining: % mandatory interim requirement(s) not yet satisfied', v_open_blockers
        using errcode = '22023';
    end if;
    v_new_status := 'interim_issued';

  elsif p_decision = 'final_entry' then
    if v_a.status <> 'interim_issued' then
      raise exception 'interim_must_be_issued_before_final_entry' using errcode = '22023';
    end if;
    if v_a.status_source = 'owner' and v_a.entry_route not in ('readmission', 'flag_change_only') then
      raise exception 'cannot_finalize_on_owner_status_only: losing society Form L records required before final entry (PR1A A.1.3 / A.1.8)'
        using errcode = '22023';
    end if;
    select count(*)::int into v_open_blockers
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and blocks_stage in ('interim', 'full_term')
       and mandatory is true
       and status not in ('satisfied', 'waived');
    if v_open_blockers > 0 then
      raise exception 'full_term_blockers_remaining: % mandatory requirement(s) not yet satisfied', v_open_blockers
        using errcode = '22023';
    end if;
    v_new_status := 'final_entered';

  elsif p_decision = 'withdraw_interim' then
    if v_a.status <> 'interim_issued' then
      raise exception 'no_active_interim_to_withdraw' using errcode = '22023';
    end if;
    v_new_status := 'withdrawn';

  elsif p_decision = 'reject' then
    v_new_status := 'rejected';
  else
    v_new_status := v_a.status;
  end if;

  select id into v_prior_id
    from survey.class_admission_decision
   where assessment_id = p_assessment_id
   order by approved_at desc, id desc
   limit 1;

  perform private.set_change_context(p_decision_basis);

  insert into survey.class_admission_decision (
    assessment_id, decision, effective_date, decision_basis,
    decision_document_id, approved_by, prior_decision_id, created_by
  ) values (
    p_assessment_id, p_decision, coalesce(p_effective_date, current_date), btrim(p_decision_basis),
    p_decision_document_id, private.uid(), v_prior_id, private.uid()
  ) returning id into v_dec_id;

  update survey.class_admission_assessment
     set status = v_new_status,
         interim_issued_at = case when p_decision = 'issue_interim' then now() else interim_issued_at end,
         final_entry_at = case when p_decision = 'final_entry' then now() else final_entry_at end,
         updated_by = private.uid()
   where id = p_assessment_id;

  -- Controlled staged certificate issuance and fleet.ship class transition
  if p_decision = 'issue_interim' and v_a.entry_route <> 'flag_change_only' then
    insert into fleet.certificate (
      ship_id, status, issuing_society_code, cert_code, validity_type,
      category, internal_category, description, issue_date, expiry_date,
      flag_code_at_issuance, is_active, created_by
    ) values (
      v_ship.id, 'V', 'RINA', 'CL', 'I',
      'IC', 'CL',
      left('Interim Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      (coalesce(p_effective_date, current_date) + interval '5 months')::date,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    );
  elsif p_decision = 'final_entry' and v_a.entry_route <> 'flag_change_only' then
    update fleet.certificate
       set is_active = false,
           updated_by = private.uid()
     where ship_id = v_ship.id
       and cert_code = 'CL'
       and validity_type = 'I'
       and is_active is true;

    insert into fleet.certificate (
      ship_id, status, issuing_society_code, cert_code, validity_type,
      category, internal_category, description, issue_date, expiry_date,
      flag_code_at_issuance, is_active, created_by
    ) values (
      v_ship.id, 'V', 'RINA', 'CL', 'F',
      'IC', 'CL',
      left('Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      (coalesce(p_effective_date, current_date) + interval '5 years')::date,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    );

    update fleet.ship
       set classed_by = 'RINA',
           previous_society = coalesce(v_a.previous_society, previous_society),
           class_status = 'V',
           class_entry_date = coalesce(p_effective_date, current_date),
           flag_code = coalesce(v_a.proposed_flag_code, flag_code),
           updated_by = private.uid()
     where id = v_ship.id;
  elsif p_decision = 'withdraw_interim' and v_a.entry_route <> 'flag_change_only' then
    update fleet.certificate
       set status = 'W',
           is_active = false,
           updated_by = private.uid()
     where ship_id = v_ship.id
       and cert_code = 'CL'
       and validity_type = 'I'
       and is_active is true;

    update fleet.ship
       set class_status = 'W',
           updated_by = private.uid()
     where id = v_ship.id;
  end if;

  perform private.emit_event(
    'survey.class_admission.decided', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_decision_basis,
    jsonb_build_object('assessment_id', p_assessment_id, 'decision_id', v_dec_id, 'decision', p_decision, 'effective_date', coalesce(p_effective_date, current_date))
  );

  return v_dec_id;
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_preview(
    p_ship_id uuid,
    p_inputs jsonb DEFAULT '{}'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
begin
  perform private.assert_role_in(array['int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  return private.compute_class_admission_plan(v_ship.id, coalesce(p_inputs, '{}'::jsonb));
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_submit(
    p_assessment_id uuid,
    p_expected_version integer,
    p_reason text DEFAULT 'Submitted class admission scope for HO approval'
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status <> 'draft' then
    raise exception 'invalid_admission_transition' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);
  update survey.class_admission_assessment
     set status = 'submitted',
         submitted_by = private.uid(),
         submitted_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  return v_new_ver;
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_update_requirement(
    p_requirement_id uuid,
    p_status text,
    p_reason text,
    p_evidence_document_id uuid DEFAULT NULL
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
  v_role text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager', 'int_compliance']);
  if p_status not in ('open', 'in_progress', 'satisfied', 'waived', 'carried_over') then
    raise exception 'invalid_requirement_status' using errcode = '22023';
  end if;
  if p_status = 'waived' and v_role not in ('int_manager', 'int_compliance') then
    raise exception 'waiver_requires_ho_manager' using errcode = '42501';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.class_admission_requirement where id = p_requirement_id for update;
  if not found then
    raise exception 'requirement_not_found' using errcode = 'P0002';
  end if;
  select * into v_a from survey.class_admission_assessment where id = v_req.assessment_id;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  perform private.set_change_context(p_reason);

  update survey.class_admission_requirement
     set status = p_status,
         evidence_document_id = coalesce(p_evidence_document_id, evidence_document_id),
         resolution_remarks = left(btrim(p_reason), 500),
         resolved_by = case when p_status in ('satisfied', 'waived') then private.uid() else resolved_by end,
         resolved_at = case when p_status in ('satisfied', 'waived') then now() else resolved_at end,
         updated_by = private.uid()
   where id = p_requirement_id;

  -- When losing-society Annex 3 records are verified, upgrade status_source from 'owner' to 'losing_society'
  if v_req.requirement_code = 'pr1a_annex3_record_review' and p_status = 'satisfied' and v_a.status_source = 'owner' then
    update survey.class_admission_assessment
       set status_source = 'losing_society',
           updated_by = private.uid()
     where id = v_a.id;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION ship_applicability_activate(
    p_assessment_id uuid,
    p_idempotency_key text,
    p_reason text DEFAULT 'Activated approved vessel regulatory applicability'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a fleet.ship_applicability_assessment;
  v_ship fleet.ship;
  v_dec record;
  v_cat record;
  v_cycle_id uuid;
  v_cycle_kind text;
  v_sa_id uuid;
  v_created integer := 0;
  v_reused integer := 0;
  v_skipped integer := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  select * into v_a from fleet.ship_applicability_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'assessment_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- Idempotency check
  if v_a.status = 'activated' and v_a.activation_ref = p_idempotency_key then
    return jsonb_build_object(
      'assessmentId', p_assessment_id,
      'idempotentReplay', true,
      'created', 0,
      'reused', 0,
      'skipped', 0
    );
  end if;

  if v_a.status <> 'approved' then
    raise exception 'assessment_must_be_approved' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);

  for v_dec in
    select *
      from fleet.ship_applicability_decision
     where assessment_id = p_assessment_id
       and target_kind = 'certificate'
       and decision = 'REQUIRED'
     order by target_code
  loop
    -- Only materialize periodic cycles for delegated statutory certs or Class (CL)
    if v_dec.target_code <> 'CL' and coalesce(v_dec.delegation_route, 'not_delegated') = 'not_delegated' then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    v_cycle_kind := case v_dec.target_code
      when 'CL' then 'class'
      when 'SMC' then 'ism'
      when 'ISPS' then 'isps'
      when 'MLC' then 'mlc'
      else 'hssc'
    end;

    -- Reuse existing active cycle for this ship + cycle_kind if present (never overwrite historical credits)
    select id into v_cycle_id
      from fleet.survey_cycle
     where ship_id = v_ship.id
       and cycle_kind = v_cycle_kind
       and certificate_id is null
       and status = 'active'
     order by created_at desc
     limit 1;

    if v_cycle_id is null then
      insert into fleet.survey_cycle (
        ship_id, cycle_kind, anniversary_month, anniversary_day,
        cycle_start_date, cycle_expiry_date, status, is_provisional,
        basis_note, created_by
      ) values (
        v_ship.id, v_cycle_kind,
        extract(month from v_a.effective_date)::smallint,
        extract(day from v_a.effective_date)::smallint,
        v_a.effective_date,
        (v_a.effective_date + interval '5 years')::date,
        'active', true,
        'Materialized from approved applicability assessment rev ' || v_a.revision_no,
        private.uid()
      ) returning id into v_cycle_id;
    end if;

    -- Materialize scheduled periodic catalog obligations if not already present on this ship
    for v_cat in
      select id, name, obligation_kind
        from core.survey_audit_catalog
       where certificate_type_code = v_dec.target_code
         and is_periodical is true
         and is_active is true
       order by id
    loop
      select id into v_sa_id
        from fleet.survey_audit
       where ship_id = v_ship.id
         and survey_catalog_id = v_cat.id
         and is_active is true
       limit 1;

      if v_sa_id is not null then
        v_reused := v_reused + 1;
      else
        insert into fleet.survey_audit (
          ship_id, certificate_type_code, survey_cycle_id, survey_catalog_id,
          obligation_kind, description, place_held, schedule_status, is_active, created_by
        ) values (
          v_ship.id, v_dec.target_code, v_cycle_id, v_cat.id,
          v_cat.obligation_kind, left(v_cat.name, 120),
          coalesce(v_ship.port_of_registry, 'TBD'), 'B', true, private.uid()
        ) returning id into v_sa_id;
        v_created := v_created + 1;
      end if;

      update fleet.ship_applicability_decision
         set materialized_survey_cycle_id = v_cycle_id,
             materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_sa_id),
             updated_by = private.uid()
       where id = v_dec.id;
    end loop;
  end loop;

  update fleet.ship_applicability_assessment
     set status = 'activated',
         activated_by = private.uid(),
         activated_at = now(),
         activation_ref = p_idempotency_key,
         updated_by = private.uid()
   where id = p_assessment_id;

  perform private.emit_event(
    'fleet.ship.applicability_activated', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', p_assessment_id, 'created', v_created, 'reused', v_reused, 'skipped', v_skipped)
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'idempotentReplay', false,
    'created', v_created,
    'reused', v_reused,
    'skipped', v_skipped
  );
end;
$$;

CREATE OR REPLACE FUNCTION ship_applicability_approve(
    p_assessment_id uuid,
    p_expected_version integer,
    p_reason text DEFAULT 'Approved vessel regulatory applicability assessment'
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a fleet.ship_applicability_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  select * into v_a from fleet.ship_applicability_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'assessment_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status <> 'submitted' then
    raise exception 'assessment_must_be_submitted' using errcode = '22023';
  end if;
  if v_a.submitted_by = private.uid() then
    raise exception 'sod_violation: approver cannot be the same user who submitted the assessment' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason);

  -- Supersede any prior approved/activated assessment for same (ship, context)
  update fleet.ship_applicability_assessment
     set status = 'superseded', updated_by = private.uid()
   where ship_id = v_a.ship_id
     and context = v_a.context
     and id <> p_assessment_id
     and status in ('approved', 'activated');

  update fleet.ship_applicability_assessment
     set status = 'approved',
         approved_by = private.uid(),
         approved_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  perform private.emit_event(
    'fleet.ship.applicability_approved', 'success', 'ship', v_a.ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', p_assessment_id, 'revision_no', v_a.revision_no)
  );

  return v_new_ver;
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
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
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
         and fca.effective_period @> p_effective_date::timestamptz;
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
         and rdi.effective_period @> p_effective_date::timestamptz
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

CREATE OR REPLACE FUNCTION ship_applicability_create(
    p_ship_id uuid,
    p_context text DEFAULT 'registration',
    p_effective_date date DEFAULT CURRENT_DATE,
    p_reason text DEFAULT 'Created regulatory applicability assessment'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_preview jsonb;
  v_rev integer;
  v_id uuid;
  v_item jsonb;
  v_has_unknown boolean := false;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.create');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  v_preview := api.ship_applicability_preview(p_ship_id, p_effective_date);

  select coalesce(max(revision_no), 0) + 1
    into v_rev
    from fleet.ship_applicability_assessment
   where ship_id = p_ship_id
     and context = p_context;

  select exists (
    select 1 from jsonb_array_elements(v_preview->'decisions') d
     where d->>'decision' = 'UNDETERMINED'
  ) into v_has_unknown;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Created applicability assessment'));

  insert into fleet.ship_applicability_assessment (
    ship_id, context, revision_no, status, effective_date,
    input_snapshot, input_digest, created_by
  ) values (
    p_ship_id, p_context, v_rev,
    case when v_has_unknown then 'needs_information' else 'evaluated' end,
    p_effective_date,
    v_preview->'inputSnapshot',
    v_preview->>'inputHash',
    private.uid()
  ) returning id into v_id;

  for v_item in select * from jsonb_array_elements(v_preview->'decisions') loop
    insert into fleet.ship_applicability_decision (
      assessment_id, target_kind, target_code, decision, delegation_route,
      reason_code, explanation, clause_reference, missing_inputs, created_by
    ) values (
      v_id,
      v_item->>'targetKind',
      v_item->>'targetCode',
      v_item->>'decision',
      v_item->>'delegationRoute',
      v_item->>'reasonCode',
      v_item->>'explanation',
      v_item->>'clauseReference',
      coalesce(v_item->'missingInputs', '[]'::jsonb),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'fleet.ship.applicability_assessed', 'success', 'ship', p_ship_id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object('assessment_id', v_id, 'context', p_context, 'revision_no', v_rev)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_applicability_submit(
    p_assessment_id uuid,
    p_expected_version integer,
    p_reason text DEFAULT 'Submitted applicability assessment for HO approval'
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a fleet.ship_applicability_assessment;
  v_ship fleet.ship;
  v_new_ver integer;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_coordinator', 'int_manager']);
  select * into v_a from fleet.ship_applicability_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'assessment_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if exists (
    select 1 from fleet.ship_applicability_decision
     where assessment_id = p_assessment_id
       and decision = 'UNDETERMINED'
  ) then
    raise exception 'undetermined_applicability_rows_remain: resolve missing ship particulars before submitting'
      using errcode = '22023';
  end if;
  if v_a.status not in ('draft', 'evaluated') then
    raise exception 'invalid_assessment_transition' using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason);
  update fleet.ship_applicability_assessment
     set status = 'submitted',
         submitted_by = private.uid(),
         submitted_at = now(),
         updated_by = private.uid()
   where id = p_assessment_id
   returning row_version into v_new_ver;

  return v_new_ver;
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
    p_mmsi_number text DEFAULT NULL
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

  perform private.set_change_context(v_reason);

  update fleet.ship
     set flag_code = coalesce(v_flag, flag_code),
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

CREATE OR REPLACE FUNCTION survey_request_item_add(
    p_request_id uuid,
    p_survey_audit_id uuid DEFAULT NULL,
    p_survey_catalog_id integer DEFAULT NULL,
    p_finding_comment_id uuid DEFAULT NULL,
    p_ship_breakdown_survey_item_id uuid DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_id uuid;
begin
  if num_nonnulls(p_survey_audit_id, p_survey_catalog_id, p_finding_comment_id, p_ship_breakdown_survey_item_id) <> 1 then
    raise exception 'exactly_one_request_item_target_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_request_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;
  if v_req.status not in ('draft', 'clarification_requested', 'submitted') then
    raise exception 'survey_request_not_editable' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor') then
    perform private.assert_in_scope(v_req.office_unit_id);
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  -- Cross-ship guard
  if p_survey_audit_id is not null and not exists (
    select 1 from fleet.survey_audit sa where sa.id = p_survey_audit_id and sa.ship_id = v_req.ship_id
  ) then
    raise exception 'survey_audit_ship_mismatch' using errcode = '22023';
  end if;
  if p_finding_comment_id is not null and not exists (
    select 1 from fleet.finding_comment fc where fc.id = p_finding_comment_id and fc.ship_id = v_req.ship_id
  ) then
    raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
  end if;

  -- Idempotent deduplication by target
  select id into v_id
    from survey.survey_request_item
   where survey_request_id = p_request_id
     and (
       (p_survey_audit_id is not null and survey_audit_id = p_survey_audit_id)
       or (p_survey_catalog_id is not null and survey_catalog_id = p_survey_catalog_id)
       or (p_finding_comment_id is not null and finding_comment_id = p_finding_comment_id)
       or (p_ship_breakdown_survey_item_id is not null and ship_breakdown_survey_item_id = p_ship_breakdown_survey_item_id)
     )
   limit 1;
  if v_id is not null then
    return v_id;
  end if;

  -- Idempotently reuse an existing identical request item if already attached to this request
  select id into v_id
    from survey.survey_request_item
   where survey_request_id = p_request_id
     and survey_audit_id is not distinct from p_survey_audit_id
     and survey_catalog_id is not distinct from p_survey_catalog_id
     and finding_comment_id is not distinct from p_finding_comment_id
     and ship_breakdown_survey_item_id is not distinct from p_ship_breakdown_survey_item_id
   limit 1;

  if v_id is null then
    insert into survey.survey_request_item (
      survey_request_id, survey_audit_id, survey_catalog_id,
      finding_comment_id, ship_breakdown_survey_item_id, created_by
    ) values (
      p_request_id, p_survey_audit_id, p_survey_catalog_id,
      p_finding_comment_id, p_ship_breakdown_survey_item_id, private.uid()
    ) returning id into v_id;
  end if;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_add_to_request(
    p_assessment_id uuid,
    p_request_id uuid,
    p_reason text DEFAULT 'Added approved class admission scope to survey request'
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a survey.class_admission_assessment;
  v_req survey.survey_request;
  v_item record;
  v_sri_id uuid;
  v_added integer := 0;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  if v_a.status not in ('scope_approved', 'interim_issued') then
    raise exception 'admission_scope_not_approved' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_request_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;
  if v_req.ship_id is distinct from v_a.ship_id then
    raise exception 'cross_ship_request_linkage_denied' using errcode = '42501';
  end if;
  perform private.assert_in_scope(v_req.office_unit_id);

  perform private.set_change_context(p_reason);

  for v_item in
    select *
      from survey.class_admission_requirement
     where assessment_id = p_assessment_id
       and survey_catalog_id is not null
       and status in ('open', 'in_progress')
     order by id
  loop
    v_sri_id := api.survey_request_item_add(
      p_request_id => p_request_id,
      p_survey_catalog_id => v_item.survey_catalog_id,
      p_notes => format('[%s %s] %s', v_item.procedure_code, v_item.clause_reference, left(v_item.description, 350))
    );

    update survey.class_admission_requirement
       set linked_request_item_id = v_sri_id,
           updated_by = private.uid()
     where id = v_item.id;

    v_added := v_added + 1;
  end loop;

  return v_added;
end;
$$;

CREATE OR REPLACE VIEW certificate_type_applicability_conditions WITH (security_invoker=true) AS
 SELECT c.id,
    c.certificate_type_code,
    ct.description AS certificate_type_name,
    c.condition_type,
    c.condition_operator,
    c.condition_value,
    c.condition_group,
    c.clause_reference,
    c.created_at
   FROM core.certificate_type_applicability_condition c
     JOIN core.certificate_type ct ON ct.code::text = c.certificate_type_code::text;

CREATE OR REPLACE VIEW class_admission_assessments WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    assessment_revision,
    entry_route,
    statutory_route,
    status,
    request_received_date,
    delivery_date,
    previous_society,
    previous_society_qscs,
    previous_class_status,
    previous_flag_code,
    proposed_flag_code,
    status_source,
    vessel_age_years,
    input_snapshot,
    procedure_manifest,
    scope_digest,
    submitted_by,
    submitted_at,
    approved_by,
    approved_at,
    interim_issued_at,
    final_entry_at,
    created_at,
    updated_at,
    row_version
   FROM survey.class_admission_assessment a;

CREATE OR REPLACE VIEW class_admission_decisions WITH (security_invoker=true) AS
 SELECT id,
    assessment_id,
    decision,
    effective_date,
    decision_basis,
    decision_document_id,
    approved_by,
    approved_at,
    prior_decision_id
   FROM survey.class_admission_decision d;

CREATE OR REPLACE VIEW class_admission_requirements WITH (security_invoker=true) AS
 SELECT id,
    assessment_id,
    requirement_code,
    procedure_code,
    procedure_revision,
    clause_reference,
    kind,
    blocks_stage,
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

CREATE OR REPLACE VIEW ship_applicability_assessments WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    context,
    revision_no,
    status,
    effective_date,
    input_snapshot,
    input_digest,
    submitted_by,
    submitted_at,
    approved_by,
    approved_at,
    activated_by,
    activated_at,
    activation_ref,
    created_at,
    updated_at,
    row_version
   FROM fleet.ship_applicability_assessment a;

CREATE OR REPLACE VIEW ship_applicability_decisions WITH (security_invoker=true) AS
 SELECT id,
    assessment_id,
    target_kind,
    target_code,
    decision,
    delegation_route,
    reason_code,
    explanation,
    clause_reference,
    missing_inputs,
    materialized_survey_cycle_id,
    materialized_survey_audit_id,
    created_at,
    updated_at
   FROM fleet.ship_applicability_decision d;

REVOKE EXECUTE ON FUNCTION certificate_applicability_rule_create(p_certificate_type_code text, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_clause_reference text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_applicability_rule_delete(p_id integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_add_to_request(p_assessment_id uuid, p_request_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_approve_scope(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_create(p_ship_id uuid, p_inputs jsonb, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_preview(p_ship_id uuid, p_inputs jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_update_requirement(p_requirement_id uuid, p_status text, p_reason text, p_evidence_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_applicability_activate(p_assessment_id uuid, p_idempotency_key text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_applicability_approve(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_applicability_create(p_ship_id uuid, p_context text, p_effective_date date, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_item_add(p_request_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_finding_comment_id uuid, p_ship_breakdown_survey_item_id uuid, p_notes text) FROM PUBLIC;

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
    s.row_version
   FROM fleet.ship s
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
  if upper(coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS')) = 'RINA' then
    raise exception 'rina_certificate_requires_released_report' using errcode = '42501';
  end if;
  if upper(coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS')) = 'MMS' then
    raise exception 'mms_certificate_requires_released_report' using errcode = '42501';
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

CREATE OR REPLACE FUNCTION ship_create(
    p_imo_number text,
    p_name text,
    p_flag_code text DEFAULT 'PA',
    p_type_iacs text DEFAULT 'BC',
    p_type_mms text DEFAULT 'OC',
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
    p_responsible_office_unit_id uuid DEFAULT NULL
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
  v_imo text := btrim(coalesce(p_imo_number, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_previous_names text := left(nullif(btrim(p_previous_names), ''), 500);
  v_flag text := coalesce(nullif(upper(btrim(p_flag_code)), ''), 'PA');
  v_type_iacs text := coalesce(nullif(upper(btrim(p_type_iacs)), ''), 'BC');
  v_type_mms text := coalesce(nullif(upper(btrim(p_type_mms)), ''), 'OC');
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
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.ship.create');

  if v_name = '' then
    raise exception 'ship_name_required' using errcode = '22023';
  end if;
  if v_imo !~ '^[0-9]{7}$' then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;

  if not exists (select 1 from core.flag where code = v_flag and is_active is true) then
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
  if v_classed_by = 'RINA' then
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
    v_responsible_office_unit_id,
    private.uid(),
    private.uid()
  ) returning id into v_id;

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
    'fleet.ship.registered',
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

CREATE OR REPLACE FUNCTION ship_set_classification_society(
    p_ship_id uuid,
    p_field text,
    p_society_code text,
    p_reason text DEFAULT 'Updated vessel classification society'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_field text := lower(btrim(coalesce(p_field, '')));
  v_society_code text := nullif(upper(btrim(p_society_code)), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated vessel classification society');
  v_ship fleet.ship;
  v_previous_society_code text;
begin
  v_role := private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager']);
  perform private.assert_authority('fleet.ship.classification_society.set');

  if v_field not in ('classed_by', 'previous_society', 'dual_class') then
    raise exception 'invalid_classification_society_field' using errcode = '22023';
  end if;

  if v_society_code is not null
     and not exists (select 1 from core.classification_society where code = v_society_code) then
    raise exception 'classification_society_not_found' using errcode = 'P0002';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- ADR-0046 (WP2): Prevent bypassing Class Admission / TOCA to self-assign RINA class.
  if v_field = 'classed_by' and v_society_code = 'RINA' then
    raise exception 'rina_class_requires_admission: direct RINA class assignment requires an approved Class Admission decision'
      using errcode = '42501';
  end if;

  v_previous_society_code := case v_field
    when 'classed_by' then v_ship.classed_by
    when 'previous_society' then v_ship.previous_society
    when 'dual_class' then v_ship.dual_class
  end;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set classed_by = case when v_field = 'classed_by' then v_society_code else classed_by end,
         previous_society = case when v_field = 'previous_society' then v_society_code else previous_society end,
         dual_class = case when v_field = 'dual_class' then v_society_code else dual_class end,
         updated_by = private.uid()
   where id = p_ship_id;

  perform private.emit_event(
    'fleet.ship.classification_society_changed',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'field', v_field,
      'previous_society_code', v_previous_society_code,
      'new_society_code', v_society_code
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_accept(
    p_id uuid,
    p_reason text,
    p_triage_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req survey.survey_request;
  v_job_id uuid;
  v_has_survey boolean := false;
  v_has_audit boolean := false;
begin
  perform private.survey_request_triage_transition(
    p_id, 'accepted', 'survey.request.accepted', p_reason, p_triage_notes
  );

  select * into v_req from survey.survey_request where id = p_id;
  if not found then
    return;
  end if;

  -- Idempotency guard: do not duplicate spawned jobs if already created
  if exists (select 1 from survey.job j where j.survey_request_id = p_id) then
    return;
  end if;

  if v_req.request_kind = 'doc' then
    insert into survey.job (
      job_type, survey_request_id, ship_id, org_id, office_unit_id,
      job_status, description, location, created_by
    ) values (
      'audit', p_id, null, v_req.org_id, v_req.office_unit_id,
      'draft', left(coalesce(v_req.scope_description, 'Company DOC Audit (' || v_req.request_no || ')'), 200),
      left(v_req.port_name, 100), private.uid()
    ) returning id into v_job_id;

    insert into survey.survey_line (job_id, survey_catalog_id, description, created_by)
    select v_job_id, cat.id, left(coalesce(cat.name, st.code), 120), private.uid()
      from unnest(v_req.survey_types) with ordinality as st(code, ord)
      left join core.survey_audit_catalog cat on cat.code = st.code
     order by st.ord;

    perform private.emit_event(
      'survey.job.created', 'success', 'survey_job', v_job_id, v_req.office_unit_id, p_reason,
      jsonb_build_object('job_type', 'audit', 'survey_request_id', p_id, 'request_no', v_req.request_no)
    );
  else
    if exists (select 1 from survey.survey_request_item sri where sri.survey_request_id = p_id) then
      select
        coalesce(bool_or(coalesce(cat.item_kind, 'survey') = 'survey'), false),
        coalesce(bool_or(cat.item_kind in ('audit', 'doc')), false)
        into v_has_survey, v_has_audit
        from survey.survey_request_item sri
        left join fleet.survey_audit sa on sa.id = sri.survey_audit_id
        left join core.survey_audit_catalog cat on cat.id = coalesce(sri.survey_catalog_id, sa.survey_catalog_id)
       where sri.survey_request_id = p_id;

      if not v_has_survey and not v_has_audit then
        v_has_survey := true;
      end if;

      if v_has_survey then
        insert into survey.job (
          job_type, survey_request_id, ship_id, org_id, office_unit_id,
          job_status, description, location, created_by
        ) values (
          'survey', p_id, v_req.ship_id, v_req.org_id, v_req.office_unit_id,
          'draft', left(coalesce(v_req.scope_description, 'Ship Survey (' || v_req.request_no || ')'), 200),
          left(v_req.port_name, 100), private.uid()
        ) returning id into v_job_id;

        insert into survey.survey_line (
          job_id, survey_audit_id, survey_catalog_id, description,
          due_date, window_from, window_to, credit_periodical, created_by
        )
        select
          v_job_id,
          sri.survey_audit_id,
          coalesce(sri.survey_catalog_id, sa.survey_catalog_id),
          left(coalesce(sa.description, cat.name, 'Survey Item'), 120),
          sa.due_date,
          sa.window_from,
          sa.window_to,
          (sri.survey_audit_id is not null and coalesce(cat.is_periodical, false)),
          private.uid()
          from survey.survey_request_item sri
          left join fleet.survey_audit sa on sa.id = sri.survey_audit_id
          left join core.survey_audit_catalog cat on cat.id = coalesce(sri.survey_catalog_id, sa.survey_catalog_id)
         where sri.survey_request_id = p_id
           and (sri.survey_audit_id is not null or sri.survey_catalog_id is not null)
           and coalesce(cat.item_kind, 'survey') = 'survey'
         order by sri.created_at, sri.id;

        -- Link any class_admission_requirement pointing to these request items to the spawned survey_line
        update survey.class_admission_requirement car
           set linked_survey_line_id = sl.id,
               status = case when car.status = 'open' then 'in_progress' else car.status end,
               updated_by = private.uid()
          from survey.survey_request_item sri
          join survey.survey_line sl
            on sl.job_id = v_job_id
           and (
             (sri.survey_audit_id is not null and sl.survey_audit_id = sri.survey_audit_id)
             or (sri.survey_audit_id is null and sri.survey_catalog_id is not null and sl.survey_catalog_id = sri.survey_catalog_id)
           )
         where car.linked_request_item_id = sri.id
           and sri.survey_request_id = p_id
           and car.linked_survey_line_id is null;

        perform private.emit_event(
          'survey.job.created', 'success', 'survey_job', v_job_id, v_req.office_unit_id, p_reason,
          jsonb_build_object('job_type', 'survey', 'survey_request_id', p_id, 'request_no', v_req.request_no)
        );
      end if;

      if v_has_audit then
        insert into survey.job (
          job_type, survey_request_id, ship_id, org_id, office_unit_id,
          job_status, description, location, created_by
        ) values (
          'audit', p_id, v_req.ship_id, v_req.org_id, v_req.office_unit_id,
          'draft', left(coalesce(v_req.scope_description, 'Shipboard Audit (' || v_req.request_no || ')'), 200),
          left(v_req.port_name, 100), private.uid()
        ) returning id into v_job_id;

        insert into survey.survey_line (
          job_id, survey_audit_id, survey_catalog_id, description,
          due_date, window_from, window_to, credit_periodical, created_by
        )
        select
          v_job_id,
          sri.survey_audit_id,
          coalesce(sri.survey_catalog_id, sa.survey_catalog_id),
          left(coalesce(sri.notes, sa.description, cat.name, 'Audit Item'), 120),
          sa.due_date,
          sa.window_from,
          sa.window_to,
          (sri.survey_audit_id is not null and coalesce(cat.is_periodical, false)),
          private.uid()
          from survey.survey_request_item sri
          left join fleet.survey_audit sa on sa.id = sri.survey_audit_id
          left join core.survey_audit_catalog cat on cat.id = coalesce(sri.survey_catalog_id, sa.survey_catalog_id)
         where sri.survey_request_id = p_id
           and (sri.survey_audit_id is not null or sri.survey_catalog_id is not null)
           and cat.item_kind in ('audit', 'doc')
         order by sri.created_at, sri.id;

        perform private.emit_event(
          'survey.job.created', 'success', 'survey_job', v_job_id, v_req.office_unit_id, p_reason,
          jsonb_build_object('job_type', 'audit', 'survey_request_id', p_id, 'request_no', v_req.request_no)
        );
      end if;
    else
      select
        coalesce(bool_or(coalesce(cat.item_kind, 'survey') = 'survey'), false),
        coalesce(bool_or(cat.item_kind in ('audit', 'doc')), false)
        into v_has_survey, v_has_audit
        from unnest(v_req.survey_types) as st(code)
        left join core.survey_audit_catalog cat on cat.code = st.code;

      if not v_has_survey and not v_has_audit then
        v_has_survey := true;
      end if;

      if v_has_survey then
        insert into survey.job (
          job_type, survey_request_id, ship_id, org_id, office_unit_id,
          job_status, description, location, created_by
        ) values (
          'survey', p_id, v_req.ship_id, v_req.org_id, v_req.office_unit_id,
          'draft', left(coalesce(v_req.scope_description, 'Ship Survey (' || v_req.request_no || ')'), 200),
          left(v_req.port_name, 100), private.uid()
        ) returning id into v_job_id;

        insert into survey.survey_line (job_id, survey_catalog_id, description, credit_periodical, created_by)
        select v_job_id, cat.id, left(coalesce(cat.name, st.code), 120), coalesce(cat.is_periodical, false), private.uid()
          from unnest(v_req.survey_types) with ordinality as st(code, ord)
          left join core.survey_audit_catalog cat on cat.code = st.code
         where coalesce(cat.item_kind, 'survey') = 'survey'
         order by st.ord;

        perform private.emit_event(
          'survey.job.created', 'success', 'survey_job', v_job_id, v_req.office_unit_id, p_reason,
          jsonb_build_object('job_type', 'survey', 'survey_request_id', p_id, 'request_no', v_req.request_no)
        );
      end if;

      if v_has_audit then
        insert into survey.job (
          job_type, survey_request_id, ship_id, org_id, office_unit_id,
          job_status, description, location, created_by
        ) values (
          'audit', p_id, v_req.ship_id, v_req.org_id, v_req.office_unit_id,
          'draft', left(coalesce(v_req.scope_description, 'Shipboard Audit (' || v_req.request_no || ')'), 200),
          left(v_req.port_name, 100), private.uid()
        ) returning id into v_job_id;

        insert into survey.survey_line (job_id, survey_catalog_id, description, credit_periodical, created_by)
        select v_job_id, cat.id, left(coalesce(cat.name, st.code), 120), coalesce(cat.is_periodical, false), private.uid()
          from unnest(v_req.survey_types) with ordinality as st(code, ord)
          left join core.survey_audit_catalog cat on cat.code = st.code
         where cat.item_kind in ('audit', 'doc')
         order by st.ord;

        perform private.emit_event(
          'survey.job.created', 'success', 'survey_job', v_job_id, v_req.office_unit_id, p_reason,
          jsonb_build_object('job_type', 'audit', 'survey_request_id', p_id, 'request_no', v_req.request_no)
        );
      end if;
    end if;
  end if;
end;
$$;

GRANT EXECUTE ON FUNCTION certificate_applicability_rule_create(p_certificate_type_code text, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_clause_reference text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_applicability_rule_create(p_certificate_type_code text, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_clause_reference text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_applicability_rule_create(p_certificate_type_code text, p_condition_type text, p_condition_operator text, p_condition_value text, p_condition_group integer, p_clause_reference text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_applicability_rule_delete(p_id integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_applicability_rule_delete(p_id integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_applicability_rule_delete(p_id integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_admission_add_to_request(p_assessment_id uuid, p_request_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_add_to_request(p_assessment_id uuid, p_request_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_approve_scope(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_approve_scope(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_create(p_ship_id uuid, p_inputs jsonb, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_create(p_ship_id uuid, p_inputs jsonb, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_create(p_ship_id uuid, p_inputs jsonb, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_preview(p_ship_id uuid, p_inputs jsonb) TO int_auditor;

GRANT EXECUTE ON FUNCTION class_admission_preview(p_ship_id uuid, p_inputs jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_preview(p_ship_id uuid, p_inputs jsonb) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_preview(p_ship_id uuid, p_inputs jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_preview(p_ship_id uuid, p_inputs jsonb) TO int_surveyor;

GRANT EXECUTE ON FUNCTION class_admission_preview(p_ship_id uuid, p_inputs jsonb) TO int_viewer;

GRANT EXECUTE ON FUNCTION class_admission_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION class_admission_update_requirement(p_requirement_id uuid, p_status text, p_reason text, p_evidence_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_update_requirement(p_requirement_id uuid, p_status text, p_reason text, p_evidence_document_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_update_requirement(p_requirement_id uuid, p_status text, p_reason text, p_evidence_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_update_requirement(p_requirement_id uuid, p_status text, p_reason text, p_evidence_document_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_applicability_activate(p_assessment_id uuid, p_idempotency_key text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_applicability_activate(p_assessment_id uuid, p_idempotency_key text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_applicability_approve(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_applicability_approve(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_applicability_create(p_ship_id uuid, p_context text, p_effective_date date, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_applicability_create(p_ship_id uuid, p_context text, p_effective_date date, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_applicability_create(p_ship_id uuid, p_context text, p_effective_date date, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_applicability_preview(p_ship_id uuid, p_effective_date date) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_applicability_submit(p_assessment_id uuid, p_expected_version integer, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_update_particulars(p_ship_id uuid, p_expected_row_version integer, p_reason text, p_flag_code text, p_delivery_date date, p_gross_tonnage numeric, p_deadweight integer, p_length numeric, p_type_iacs text, p_type_mms text, p_is_international_voyage boolean, p_is_commercial boolean, p_is_inland_waterway boolean, p_max_passengers integer, p_certified_persons_count integer, p_has_ballast_water_tanks boolean, p_propulsion_power_kw integer, p_port_of_registry text, p_call_sign text, p_mmsi_number text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION survey_request_item_add(p_request_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_finding_comment_id uuid, p_ship_breakdown_survey_item_id uuid, p_notes text) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_item_add(p_request_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_finding_comment_id uuid, p_ship_breakdown_survey_item_id uuid, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION survey_request_item_add(p_request_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_finding_comment_id uuid, p_ship_breakdown_survey_item_id uuid, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_item_add(p_request_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_finding_comment_id uuid, p_ship_breakdown_survey_item_id uuid, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_item_add(p_request_id uuid, p_survey_audit_id uuid, p_survey_catalog_id integer, p_finding_comment_id uuid, p_ship_breakdown_survey_item_id uuid, p_notes text) TO int_surveyor;

GRANT SELECT ON TABLE certificate_type_applicability_conditions TO int_auditor;

GRANT SELECT ON TABLE certificate_type_applicability_conditions TO int_compliance;

GRANT SELECT ON TABLE certificate_type_applicability_conditions TO int_coordinator;

GRANT SELECT ON TABLE certificate_type_applicability_conditions TO int_manager;

GRANT SELECT ON TABLE certificate_type_applicability_conditions TO int_surveyor;

GRANT SELECT ON TABLE certificate_type_applicability_conditions TO int_sysadmin;

GRANT SELECT ON TABLE certificate_type_applicability_conditions TO int_viewer;

GRANT SELECT ON TABLE class_admission_assessments TO int_auditor;

GRANT SELECT ON TABLE class_admission_assessments TO int_compliance;

GRANT SELECT ON TABLE class_admission_assessments TO int_coordinator;

GRANT SELECT ON TABLE class_admission_assessments TO int_manager;

GRANT SELECT ON TABLE class_admission_assessments TO int_surveyor;

GRANT SELECT ON TABLE class_admission_assessments TO int_viewer;

GRANT SELECT ON TABLE class_admission_decisions TO int_auditor;

GRANT SELECT ON TABLE class_admission_decisions TO int_compliance;

GRANT SELECT ON TABLE class_admission_decisions TO int_coordinator;

GRANT SELECT ON TABLE class_admission_decisions TO int_manager;

GRANT SELECT ON TABLE class_admission_decisions TO int_surveyor;

GRANT SELECT ON TABLE class_admission_decisions TO int_viewer;

GRANT SELECT ON TABLE class_admission_requirements TO int_auditor;

GRANT SELECT ON TABLE class_admission_requirements TO int_compliance;

GRANT SELECT ON TABLE class_admission_requirements TO int_coordinator;

GRANT SELECT ON TABLE class_admission_requirements TO int_manager;

GRANT SELECT ON TABLE class_admission_requirements TO int_surveyor;

GRANT SELECT ON TABLE class_admission_requirements TO int_viewer;

GRANT SELECT ON TABLE ship_applicability_assessments TO ext_user;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_auditor;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_compliance;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_coordinator;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_manager;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_surveyor;

GRANT SELECT ON TABLE ship_applicability_assessments TO int_viewer;

GRANT SELECT ON TABLE ship_applicability_decisions TO ext_user;

GRANT SELECT ON TABLE ship_applicability_decisions TO int_auditor;

GRANT SELECT ON TABLE ship_applicability_decisions TO int_compliance;

GRANT SELECT ON TABLE ship_applicability_decisions TO int_coordinator;

GRANT SELECT ON TABLE ship_applicability_decisions TO int_manager;

GRANT SELECT ON TABLE ship_applicability_decisions TO int_surveyor;

GRANT SELECT ON TABLE ship_applicability_decisions TO int_viewer;

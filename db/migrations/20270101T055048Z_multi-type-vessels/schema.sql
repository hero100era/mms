-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM ext_user;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_finance;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_hr;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_surveyor;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_sysadmin;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_training;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM int_viewer;

REVOKE EXECUTE ON FUNCTION pa_scope_col(p_type_mms text) FROM worker;

DROP VIEW IF EXISTS api.pa_project_vessels;

DROP FUNCTION IF EXISTS pa_scope_col(text);

DROP FUNCTION IF EXISTS evaluate_condition_clause(uuid, text, text, numeric, date, text, numeric, text, text, text, numeric, numeric, date, date, numeric);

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
  select coalesce(array_agg(distinct code order by code), '{}'::text[])
    into v_codes
    from (
      select upper(btrim(s.type_iacs::text)) as code
        from fleet.ship s
       where s.id = p_ship_id
         and s.type_iacs is not null
      union
      select upper(btrim(sat.type_iacs::text)) as code
        from fleet.ship_additional_type sat
       where sat.ship_id = p_ship_id
         and sat.type_iacs is not null
    ) t;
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
  select coalesce(array_agg(distinct code order by code), '{}'::text[])
    into v_codes
    from (
      select upper(btrim(s.type_mms::text)) as code
        from fleet.ship s
       where s.id = p_ship_id
         and s.type_mms is not null
      union
      select upper(btrim(sat.type_mms::text)) as code
        from fleet.ship_additional_type sat
       where sat.ship_id = p_ship_id
         and sat.type_mms is not null
    ) t;
  return v_codes;
end;
$$;

CREATE OR REPLACE FUNCTION pa_ship_scope_cols(
    p_ship_id uuid
)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cols text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct m.col_code order by m.col_code), '{}'::text[])
    into v_cols
    from pa.ship_scope_map m
   where m.type_mms = any (private.ship_all_types_mms(p_ship_id));
  return v_cols;
end;
$$;

CREATE OR REPLACE FUNCTION pa_ship_applicable_scope_cols(
    p_ship_id uuid,
    p_discipline_row_code text
)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cols text[];
begin
  if p_ship_id is null or p_discipline_row_code is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(u.col_code order by u.col_code), '{}'::text[])
    into v_cols
    from unnest(private.pa_ship_scope_cols(p_ship_id)) as u(col_code)
   where not exists (
     select 1
       from qual.matrix_cell_rule cr
      where cr.row_code = p_discipline_row_code
        and cr.col_code = u.col_code
        and cr.is_applicable is false
   );
  return v_cols;
end;
$$;

REVOKE EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) FROM PUBLIC;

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
  v_is_esp := coalesce((p_inputs->>'is_esp')::boolean, private.ship_all_types_iacs(p_ship.id) && array['BC', 'OT', 'CT']);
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
    -- 1. Vessel identity & flag (multi-type aware: primary + additional ship types)
    when 'vessel_type_iacs' then
      if coalesce(array_length(private.ship_all_types_iacs(p_ship.id), 1), 0) = 0 then
        return query select 'UNKNOWN'::text, 'type_iacs'::text;
        return;
      end if;
      v_match := private.ship_all_types_iacs(p_ship.id) && v_vals;
      if v_op in ('neq', 'not_in') then v_match := not v_match; end if;
      return query select case when v_match then 'TRUE' else 'FALSE' end, null::text;

    when 'vessel_type_mms' then
      if coalesce(array_length(private.ship_all_types_mms(p_ship.id), 1), 0) = 0 then
        return query select 'UNKNOWN'::text, 'type_mms'::text;
        return;
      end if;
      v_match := private.ship_all_types_mms(p_ship.id) && v_vals;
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

    when 'is_self_propelled' then
      if p_ship.is_self_propelled is null then
        return query select 'UNKNOWN'::text, 'is_self_propelled'::text;
        return;
      end if;
      v_bool := v_raw::boolean;
      v_match := (p_ship.is_self_propelled = v_bool);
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

CREATE OR REPLACE FUNCTION instantiate_breakdown(
    p_ship_id uuid,
    p_template_id integer,
    p_quantities jsonb DEFAULT '{}',
    p_excluded_template_node_ids integer[] DEFAULT '{}'::integer[]
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
  v_ship record;
  v_bd_id uuid;
  v_uid uuid := private.uid();
  v_excluded integer[] := coalesce(p_excluded_template_node_ids, '{}'::integer[]);
  v_qtys jsonb := coalesce(p_quantities, '{}'::jsonb);
  v_node record;
  v_parent_ship_ids uuid[];
  v_parent_ship_id uuid;
  v_qty integer;
  v_i integer;
  v_code text;
  v_name text;
  v_new_node_id uuid;
  v_map jsonb := '{}'::jsonb; -- template_node_id::text -> jsonb array of created ship_node_ids
  v_created_for_tpl uuid[];
  v_part record;
  v_base_date date;
begin
  select * into v_tpl from core.breakdown_template where id = p_template_id;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'published' or not v_tpl.is_active then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_breakdown where ship_id = p_ship_id) then
    raise exception 'ship_breakdown_already_exists' using errcode = '23505';
  end if;

  -- Check vessel type applicability if the template restricts ship types
  if exists (select 1 from core.breakdown_template_ship_type where template_id = p_template_id) then
    if not exists (
      select 1 from core.breakdown_template_ship_type
       where template_id = p_template_id
         and vessel_type_mms = any (private.ship_all_types_mms(p_ship_id))
    ) then
      raise exception 'breakdown_template_ship_type_mismatch' using errcode = '22023';
    end if;
  end if;

  -- Refuse excluding mandatory nodes
  if exists (
    select 1 from core.breakdown_template_node
     where template_id = p_template_id
       and id = any(v_excluded)
       and is_mandatory is true
  ) then
    raise exception 'cannot_exclude_mandatory_node' using errcode = '22023';
  end if;

  v_base_date := coalesce(v_ship.build_date, current_date);

  insert into fleet.ship_breakdown (ship_id, template_id, instantiated_at, instantiated_by)
  values (p_ship_id, p_template_id, now(), v_uid)
  returning id into v_bd_id;

  -- Traverse template nodes top-down (ordered by level, sort_order, id)
  for v_node in
    select *
      from core.breakdown_template_node
     where template_id = p_template_id
       and is_active is true
     order by level asc, sort_order asc, id asc
  loop
    if v_node.id = any(v_excluded) then
      continue;
    end if;

    if v_node.parent_node_id is null then
      v_parent_ship_ids := array[null::uuid];
    else
      if not (v_map ? v_node.parent_node_id::text) then
        -- Parent was excluded; skip descendants
        continue;
      end if;
      select array_agg(elem::uuid)
        into v_parent_ship_ids
        from jsonb_array_elements_text(v_map -> v_node.parent_node_id::text) as elem;
    end if;

    v_qty := v_node.default_quantity;
    if v_node.is_instantiable and (v_qtys ? v_node.id::text) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.id::text)::integer));
    elsif v_node.is_instantiable and (v_qtys ? v_node.code) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.code)::integer));
    elsif not v_node.is_instantiable then
      v_qty := 1;
    end if;

    v_created_for_tpl := '{}'::uuid[];

    foreach v_parent_ship_id in array v_parent_ship_ids loop
      for v_i in 1..v_qty loop
        if v_qty = 1 and coalesce(array_length(v_parent_ship_ids, 1), 1) = 1 then
          v_code := v_node.code;
          v_name := v_node.name;
        else
          if v_node.instance_code_pattern is not null and position('{n}' in v_node.instance_code_pattern) > 0 then
            v_code := replace(v_node.instance_code_pattern, '{n}', lpad(v_i::text, 2, '0'));
          else
            v_code := v_node.code || '-' || lpad(v_i::text, 2, '0');
          end if;
          if coalesce(array_length(v_parent_ship_ids, 1), 1) > 1 then
            v_code := v_code || '-' || substr(replace(v_parent_ship_id::text, '-', ''), 29, 4);
          end if;
          v_name := format('%s #%s', v_node.name, v_i);
        end if;

        insert into fleet.ship_breakdown_node (
          ship_breakdown_id, ship_id, parent_node_id, template_node_id,
          node_kind, space_type, equipment_type, code, instance_no, name, description,
          sort_order, status, installed_date, is_from_template
        ) values (
          v_bd_id, p_ship_id, v_parent_ship_id, v_node.id,
          v_node.node_kind, v_node.space_type, v_node.equipment_type, left(v_code, 50),
          case when v_qty > 1 then v_i else null end,
          left(v_name, 200), v_node.description,
          v_node.sort_order * 100 + v_i, 'active', v_base_date, true
        )
        returning id into v_new_node_id;

        v_created_for_tpl := array_append(v_created_for_tpl, v_new_node_id);

        -- Copy template particulars
        for v_part in
          select * from core.breakdown_template_node_particular
           where template_node_id = v_node.id
           order by sort_order, id
        loop
          insert into fleet.ship_breakdown_node_particular (
            ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
            attr_value, data_type, unit, selection_options, is_internal, sort_order
          ) values (
            v_new_node_id, v_part.id, v_part.attr_key, v_part.attr_title,
            v_part.default_value, v_part.data_type, v_part.unit,
            v_part.selection_options, v_part.is_internal, v_part.sort_order
          );
        end loop;

        -- Seed CMS/CHS/periodic survey items
        perform private.seed_node_survey_items(p_ship_id, v_new_node_id, v_node.id, v_base_date);
      end loop;
    end loop;

    v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_created_for_tpl));
  end loop;

  return v_bd_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_missing_competence_cells(
    p_job_id uuid,
    p_user_id uuid
)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_missing text[];
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found or v_job.job_type not in ('survey', 'newbuilding', 'audit') then
    return '{}'::text[];
  end if;

  with job_catalog_items as (
    select distinct
      sac.code as catalog_code,
      sac.certificate_type_code,
      sac.survey_audit_type_code
    from survey.survey_line sl
    join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
    where sl.job_id = p_job_id
    union
    select distinct
      sac.code as catalog_code,
      sac.certificate_type_code,
      sac.survey_audit_type_code
    from survey.survey_request_item sri
    join core.survey_audit_catalog sac on sac.id = sri.survey_catalog_id
    where v_job.survey_request_id is not null
      and sri.survey_request_id = v_job.survey_request_id
  ),
  job_ship as (
    select
      private.ship_all_types_iacs(v_job.ship_id) as types_iacs,
      private.ship_all_types_mms(v_job.ship_id) as types_mms
     where v_job.ship_id is not null
  ),
  job_required_cells as (
    select distinct r.code as row_code, c.code as col_code, (r.code || ':' || c.code) as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'statutory' and r.active and r.certificate_type_code = jci.certificate_type_code
    join qual.matrix_column c
      on c.section = 'statutory' and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    join qual.matrix_cell_rule cr
      on cr.row_code = r.code and cr.col_code = c.code and cr.is_applicable
    union
    select distinct r.code as row_code, 'MODULE'::text as col_code, (r.code || ':MODULE') as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'class_module' and r.active
     and (
       jci.catalog_code = any (r.survey_catalog_codes)
       or (r.certificate_type_code is not null and r.certificate_type_code = jci.certificate_type_code)
     )
    union
    select distinct r.code as row_code, c.code as col_code, (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on r.section = 'class' and r.active
     and (js.types_mms && r.vessel_type_mms_codes or js.types_iacs && r.vessel_type_iacs_codes)
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL' and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class' and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    select distinct r.code as row_code, c.code as col_code, (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding' and r.section = 'class' and r.active
     and (js.types_mms && r.vessel_type_mms_codes or js.types_iacs && r.vessel_type_iacs_codes)
    join qual.matrix_column c
      on c.section = 'class' and c.code in ('NB_HULL', 'NB_MACHINERY')
  )
  select coalesce(array_agg(distinct jrc.cell_key order by jrc.cell_key), '{}'::text[])
    into v_missing
    from job_required_cells jrc
   where not exists (
     select 1
       from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.row_code = jrc.row_code
        and e.col_code = jrc.col_code
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
        and e.level in ('Q', 'L')
   );

  return coalesce(v_missing, '{}'::text[]);
end;
$$;

CREATE OR REPLACE FUNCTION pa_assert_qualified_for_revision(
    p_user_id uuid,
    p_revision_id uuid,
    p_at timestamptz DEFAULT now()
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_doc record;
  v_v record;
  v_all_cols text[];
  v_app_cols text[];
  v_col text;
  v_count int := 0;
begin
  select d.discipline_row_code, d.project_id
    into v_doc
    from pa.document_revision r
    join pa.document d on d.id = r.document_id
   where r.id = p_revision_id;
  if not found then
    raise exception 'revision_not_found' using errcode = 'P0002';
  end if;

  if private.user_has_overdue_monitoring(p_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;

  for v_v in
    select s.id as ship_id
      from pa.revision_vessel rv
      join pa.project_vessel pv on pv.id = rv.project_vessel_id
      join fleet.ship s on s.id = pv.ship_id
     where rv.revision_id = p_revision_id
  loop
    v_count := v_count + 1;
    v_all_cols := private.pa_ship_scope_cols(v_v.ship_id);
    if coalesce(array_length(v_all_cols, 1), 0) = 0 then
      raise exception 'ship_scope_unmapped' using errcode = '22023';
    end if;
    v_app_cols := private.pa_ship_applicable_scope_cols(v_v.ship_id, v_doc.discipline_row_code);
    if coalesce(array_length(v_app_cols, 1), 0) = 0 then
      raise exception 'unqualified_for_discipline_scope' using errcode = '42501';
    end if;
    foreach v_col in array v_app_cols loop
      if not private.qual_has_matrix_cell(p_user_id, v_doc.discipline_row_code, v_col, array['Q', 'L'], p_at) then
        raise exception 'unqualified_for_discipline_scope' using errcode = '42501';
      end if;
    end loop;
  end loop;

  if v_count = 0 then
    raise exception 'revision_has_no_vessels' using errcode = '22023';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION pa_user_qualified_for_project_discipline(
    p_user_id uuid,
    p_project_id uuid,
    p_discipline_row_code text,
    p_at timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_user_id is null or p_project_id is null or p_discipline_row_code is null then
    return false;
  end if;
  if exists (
    select 1 from pa.project_vessel pv
     where pv.project_id = p_project_id
       and pv.is_active is true
  ) then
    return exists (
      select 1
        from pa.project_vessel pv
        cross join lateral (
          select private.pa_ship_applicable_scope_cols(pv.ship_id, p_discipline_row_code) as cols
        ) sc
       where pv.project_id = p_project_id
         and pv.is_active is true
         and coalesce(array_length(sc.cols, 1), 0) > 0
         and not exists (
           select 1
             from unnest(sc.cols) as col_code
            where not private.qual_has_matrix_cell(
              p_user_id,
              p_discipline_row_code,
              col_code,
              array['Q', 'L'],
              p_at
            )
         )
    );
  end if;
  -- No active vessels linked yet: require any active Q/L cell in this discipline
  return exists (
    select 1
      from qual.staff_matrix_entry e
      join qual.matrix_row r
        on r.section = 'plan_approval'
       and r.code = e.row_code
     where e.user_id = p_user_id
       and e.row_code = p_discipline_row_code
       and e.status = 'active'
       and e.revoked_at is null
       and e.valid @> coalesce(p_at, now())
       and e.level in ('Q', 'L')
       and r.active is true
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

  -- 2b. Survey lines must reach a final attendance outcome before Onboard Statement / submission
  select count(*)::int into v_cnt
    from survey.survey_line sl
   where sl.job_id = v_job.id
     and sl.execution_status in ('scheduled', 'executing');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'survey_line_status_not_final',
      'count', v_cnt,
      'message', format('%s survey line(s) are still Scheduled or Executing; set each to Completed, Part-Held, or Postponed (or remove from scope).', v_cnt)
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
       and (r.vessel_type_mms is null or r.vessel_type_mms = any (private.ship_all_types_mms(v_job.ship_id)))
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
    left join fleet.survey_audit sa on sa.id = sl.survey_audit_id
   where sl.job_id = v_job.id
     and sl.execution_status = 'postponed'
     and (sa.id is null or sa.extension_until is null or sa.extension_basis is null);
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
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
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
  select s.id, s.classed_by, s.dual_class, s.type_mms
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

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_training;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_ship_applicable_scope_cols(p_ship_id uuid, p_discipline_row_code text) TO worker;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION pa_ship_scope_cols(p_ship_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_all_types_iacs(p_ship_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_all_types_mms(p_ship_id uuid) TO worker;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS ship_additional_type (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    type_iacs varchar(2) NOT NULL,
    type_mms varchar(2) NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_additional_type_pk PRIMARY KEY (id),
    CONSTRAINT ship_additional_type_uk UNIQUE (ship_id, type_iacs, type_mms)
);

CREATE INDEX IF NOT EXISTS ship_additional_type_ship_ix ON ship_additional_type (ship_id);

ALTER TABLE ship_additional_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_additional_type_ext_read ON ship_additional_type FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_additional_type_staff_read ON ship_additional_type FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_additional_type
ADD CONSTRAINT ship_additional_type_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE;

ALTER TABLE ship_additional_type
ADD CONSTRAINT ship_additional_type_type_iacs_fkey FOREIGN KEY (type_iacs) REFERENCES core.vessel_type_iacs (code);

ALTER TABLE ship_additional_type
ADD CONSTRAINT ship_additional_type_type_mms_fkey FOREIGN KEY (type_mms) REFERENCES core.vessel_type_mms (code);

CREATE OR REPLACE TRIGGER ship_additional_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_additional_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_additional_type_stamp
    BEFORE INSERT OR UPDATE ON ship_additional_type
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE ship_additional_type TO ext_user;

GRANT SELECT ON TABLE ship_additional_type TO int_auditor;

GRANT SELECT ON TABLE ship_additional_type TO int_compliance;

GRANT SELECT ON TABLE ship_additional_type TO int_coordinator;

GRANT SELECT ON TABLE ship_additional_type TO int_finance;

GRANT SELECT ON TABLE ship_additional_type TO int_hr;

GRANT SELECT ON TABLE ship_additional_type TO int_manager;

GRANT SELECT ON TABLE ship_additional_type TO int_surveyor;

GRANT SELECT ON TABLE ship_additional_type TO int_sysadmin;

GRANT SELECT ON TABLE ship_additional_type TO int_training;

GRANT SELECT ON TABLE ship_additional_type TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION ship_additional_type_add(
    p_ship_id uuid,
    p_type_iacs text,
    p_type_mms text,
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
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Added additional vessel type');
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

  if v_type_iacs = v_ship.type_iacs and v_type_mms = v_ship.type_mms then
    raise exception 'additional_type_matches_primary' using errcode = '22023';
  end if;

  if exists (
    select 1
      from fleet.ship_additional_type
     where ship_id = p_ship_id
       and type_iacs = v_type_iacs
       and type_mms = v_type_mms
  ) then
    raise exception 'additional_type_already_exists' using errcode = '23505';
  end if;

  perform private.set_change_context(v_reason);

  insert into fleet.ship_additional_type (ship_id, type_iacs, type_mms, created_by, updated_by)
  values (p_ship_id, v_type_iacs, v_type_mms, private.uid(), private.uid())
  returning id into v_id;

  perform private.emit_event(
    'fleet.ship.additional_type_updated',
    'success',
    'ship',
    p_ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'add',
      'additional_type_id', v_id,
      'type_iacs', v_type_iacs,
      'type_mms', v_type_mms
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_additional_type_remove(
    p_additional_type_id uuid,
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
  v_row fleet.ship_additional_type;
  v_ship fleet.ship;
  v_reason text := nullif(btrim(p_reason), '');
begin
  v_role := private.assert_role_in(array['int_coordinator', 'int_manager', 'int_surveyor']);
  perform private.assert_authority('fleet.ship.create');

  if v_reason is null then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from fleet.ship_additional_type where id = p_additional_type_id for update;
  if not found then
    raise exception 'additional_type_not_found' using errcode = 'P0002';
  end if;

  select * into v_ship from fleet.ship where id = v_row.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  perform private.set_change_context(v_reason);

  delete from fleet.ship_additional_type where id = p_additional_type_id;

  perform private.emit_event(
    'fleet.ship.additional_type_updated',
    'success',
    'ship',
    v_row.ship_id,
    v_ship.responsible_office_unit_id,
    v_reason,
    jsonb_build_object(
      'action', 'remove',
      'additional_type_id', p_additional_type_id,
      'type_iacs', v_row.type_iacs,
      'type_mms', v_row.type_mms
    )
  );

  return true;
end;
$$;

CREATE OR REPLACE VIEW ship_additional_types WITH (security_invoker=true) AS
 SELECT sat.id,
    sat.ship_id,
    sat.type_iacs,
    vt.name AS type_iacs_name,
    sat.type_mms,
    vtm.name AS type_mms_name,
    sat.created_at,
    sat.created_by,
    sat.updated_at
   FROM fleet.ship_additional_type sat
     JOIN core.vessel_type_iacs vt ON vt.code::text = sat.type_iacs::text
     JOIN core.vessel_type_mms vtm ON vtm.code::text = sat.type_mms::text;

REVOKE EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) FROM PUBLIC;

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
    s.type_iacs,
    s.type_mms,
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

CREATE OR REPLACE FUNCTION job_assignable_staff(
    p_job_id uuid
)
RETURNS TABLE(id uuid, display_name text, unit_id uuid, unit_code text, unit_name text, job_title_code text, job_title_label text, job_family text, grade integer, scope_tier text, can_lead boolean, can_review boolean, has_countersign_qual boolean, has_release_qual boolean, qualifications text[], monitoring_status text, next_monitoring_due date, flag_codes text[], matrix_match_status text, matrix_matched_cells text[], matrix_missing_cells text[], has_suspended_matrix boolean)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_target_unit uuid;
  v_parent_unit uuid;
  v_req_created_by uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_job from survey.job j where j.id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  v_target_unit := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  if v_role <> 'int_sysadmin' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(v_target_unit);
    end if;
  end if;

  select u.parent_id into v_parent_unit from core.org_unit u where u.id = v_target_unit;

  if v_job.survey_request_id is not null then
    select sr.created_by into v_req_created_by
      from survey.survey_request sr
      join iam.app_user u on u.id = sr.created_by and u.kind = 'internal'
     where sr.id = v_job.survey_request_id;
  elsif v_job.job_type = 'manual_support' then
    v_req_created_by := v_job.created_by;
  end if;

  return query
  with active_pos as (
    select distinct on (sp.user_id)
      sp.user_id,
      sp.unit_id,
      ou.code as unit_code,
      ou.name as unit_name,
      ou.parent_id as unit_parent_id,
      sp.job_title_code,
      jt.label_en as job_title_label,
      sp.job_family,
      jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
    join core.org_unit ou on ou.id = sp.unit_id
    where sp.valid @> now()
    order by sp.user_id, jt.grade desc, sp.unit_id
  ),
  active_roles as (
    select
      ra.user_id,
      coalesce(bool_or(ra.db_role = 'int_surveyor'), false) as has_surveyor_role,
      coalesce(bool_or(ra.db_role = 'int_auditor'), false) as has_auditor_role,
      coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false) as has_ops_role
    from iam.role_assignment ra
    where ra.valid @> now()
      and ra.revoked_at is null
    group by ra.user_id
  ),
  active_quals as (
    select
      sme.user_id,
      array_agg(distinct sme.row_code || ':' || sme.col_code || ':' || sme.level order by sme.row_code || ':' || sme.col_code || ':' || sme.level) as qual_codes,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level in ('Q', 'L')), false) as has_survey_release,
      coalesce(bool_or(r.section in ('class', 'class_module', 'statutory') and sme.level = 'L'), false) as has_survey_countersign,
      coalesce(bool_or(r.code in ('ISM', 'ISPS', 'MLC') and sme.level in ('Q', 'L')), false) as has_audit_release,
      coalesce(bool_or(r.section = 'plan_approval' and sme.level in ('Q', 'L')), false) as has_any_pa_qual
    from qual.staff_matrix_entry sme
    join qual.matrix_row r on r.code = sme.row_code
    where sme.revoked_at is null
      and sme.status = 'active'
      and sme.valid @> now()
    group by sme.user_id
  ),
  active_flags as (
    select
      fa.user_id,
      array_agg(distinct fa.flag_code order by fa.flag_code) as flag_codes
    from qual.flag_authorization fa
    where fa.authority_kind = 'flag_state'
      and fa.status = 'active'
      and fa.revoked_at is null
      and fa.valid @> now()
    group by fa.user_id
  ),
  latest_monitoring as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id as user_id,
      mr.outcome,
      mr.next_monitoring_due,
      case
        when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
        when mr.next_monitoring_due < current_date then 'overdue'
        when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
        else 'current'
      end as monitoring_status
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  ),
  job_catalog_items as (
    select distinct
      cat.code as catalog_code,
      cat.certificate_type_code,
      cat.survey_audit_type_code,
      cat.is_statutory
    from (
      select sl.survey_catalog_id
        from survey.survey_line sl
       where sl.job_id = v_job.id and sl.survey_catalog_id is not null
      union
      select sri.survey_catalog_id
        from survey.survey_request_item sri
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sri.survey_catalog_id is not null
      union
      select sa.survey_catalog_id
        from survey.survey_request_item sri
        join fleet.survey_audit sa on sa.id = sri.survey_audit_id
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sa.survey_catalog_id is not null
    ) ids
    join core.survey_audit_catalog cat on cat.id = ids.survey_catalog_id
  ),
  job_ship as (
    select
      private.ship_all_types_iacs(v_job.ship_id) as types_iacs,
      private.ship_all_types_mms(v_job.ship_id) as types_mms
     where v_job.ship_id is not null
  ),
  job_required_cells as (
    -- Statutory cells from job survey lines / request items
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'statutory'
     and r.active
     and r.certificate_type_code = jci.certificate_type_code
    join qual.matrix_column c
      on c.section = 'statutory'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    join qual.matrix_cell_rule cr
      on cr.row_code = r.code and cr.col_code = c.code and cr.is_applicable
    union
    -- Class Specific Modules from job survey lines / request items
    select distinct
      r.code as row_code,
      'MODULE'::text as col_code,
      (r.code || ':MODULE') as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'class_module'
     and r.active
     and (
       jci.catalog_code = any (r.survey_catalog_codes)
       or (r.certificate_type_code is not null and r.certificate_type_code = jci.certificate_type_code)
     )
    union
    -- Class Fleet In Service cells from ship type + CL survey lines
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on r.section = 'class'
     and r.active
     and (js.types_mms && r.vessel_type_mms_codes or js.types_iacs && r.vessel_type_iacs_codes)
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL'
     and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    -- Newbuilding jobs require New Building Hull/Machinery for the ship's vessel group
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding'
     and r.section = 'class'
     and r.active
     and (js.types_mms && r.vessel_type_mms_codes or js.types_iacs && r.vessel_type_iacs_codes)
    join qual.matrix_column c
      on c.section = 'class'
     and c.code in ('NB_HULL', 'NB_MACHINERY')
  ),
  req_summary as (
    select
      count(*)::int as req_count,
      coalesce(array_agg(distinct cell_key order by cell_key), '{}'::text[]) as req_cells
    from job_required_cells
  ),
  staff_matrix_eval as (
    select
      e.user_id,
      coalesce(array_agg(distinct jrc.cell_key order by jrc.cell_key), '{}'::text[]) as matched_cells
    from job_required_cells jrc
    join qual.staff_matrix_entry e
      on e.row_code = jrc.row_code
     and e.col_code = jrc.col_code
     and e.status = 'active'
     and e.revoked_at is null
     and e.valid @> now()
     and e.level in ('Q', 'L')
    group by e.user_id
  ),
  evaluated as (
    select
      u.id,
      u.display_name,
      ap.unit_id,
      ap.unit_code,
      ap.unit_name,
      ap.job_title_code,
      ap.job_title_label,
      ap.job_family,
      ap.grade,
      case
        when ap.unit_id = v_target_unit then 'station'
        when v_parent_unit is not null and (ap.unit_parent_id = v_parent_unit or ap.unit_id = v_parent_unit) then 'region'
        else 'other'
      end as scope_tier,
      case
        when v_job.job_type in ('survey', 'newbuilding', 'audit')
             and coalesce(lm.monitoring_status, 'none') in ('overdue', 'unsatisfactory') then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (
            coalesce(ap.grade, 2) <= 1
            or coalesce(aq.has_survey_release, false)
            or coalesce(aq.has_survey_countersign, false)
          )
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_lead,
      case
        when v_req_created_by is not null and u.id = v_req_created_by then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (coalesce(aq.has_survey_countersign, false) or coalesce(aq.has_survey_release, false))
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
        else coalesce(aq.has_survey_release, false)
      end as has_release_qual,
      coalesce(aq.qual_codes, '{}'::text[]) as qualifications,
      coalesce(lm.monitoring_status, 'none') as monitoring_status,
      lm.next_monitoring_due,
      coalesce(af.flag_codes, '{}'::text[]) as flag_codes,
      case
        when rs.req_count = 0 then 'not_applicable'
        when coalesce(cardinality(sme.matched_cells), 0) = rs.req_count then 'matched'
        when coalesce(cardinality(sme.matched_cells), 0) > 0 then 'partial'
        else 'missing'
      end as matrix_match_status,
      coalesce(sme.matched_cells, '{}'::text[]) as matrix_matched_cells,
      coalesce((
        select array_agg(rc order by rc)
          from unnest(rs.req_cells) as rc
         where not (rc = any (coalesce(sme.matched_cells, '{}'::text[])))
      ), '{}'::text[]) as matrix_missing_cells,
      exists (
        select 1
          from qual.staff_matrix_entry smes
         where smes.user_id = u.id
           and smes.status = 'suspended'
           and smes.revoked_at is null
      ) as has_suspended_matrix
    from iam.app_user u
    cross join req_summary rs
    left join active_pos ap on ap.user_id = u.id
    left join active_roles ar on ar.user_id = u.id
    left join active_quals aq on aq.user_id = u.id
    left join active_flags af on af.user_id = u.id
    left join latest_monitoring lm on lm.user_id = u.id
    left join staff_matrix_eval sme on sme.user_id = u.id
    where u.kind = 'internal'
      and u.status = 'active'
  )
  select
    e.id,
    e.display_name,
    e.unit_id,
    e.unit_code,
    e.unit_name,
    e.job_title_code,
    e.job_title_label,
    e.job_family,
    e.grade,
    e.scope_tier,
    e.can_lead,
    e.can_review,
    e.has_countersign_qual,
    e.has_release_qual,
    e.qualifications,
    e.monitoring_status,
    e.next_monitoring_due,
    e.flag_codes,
    e.matrix_match_status,
    e.matrix_matched_cells,
    e.matrix_missing_cells,
    e.has_suspended_matrix
  from evaluated e
  where e.can_lead or e.can_review
  order by
    case e.scope_tier when 'station' then 1 when 'region' then 2 else 3 end asc,
    coalesce(e.grade, -1) desc,
    e.display_name asc;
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
      'typeIacs', v_ship.type_iacs,
      'typeMms', v_ship.type_mms,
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
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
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
        'additionalTypes', coalesce((
          select jsonb_agg(to_jsonb(at) order by at.type_iacs, at.type_mms, at.created_at)
          from api.ship_additional_types at
          where at.ship_id = p_ship_id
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
    p_mmsi_number text DEFAULT NULL,
    p_is_self_propelled boolean DEFAULT NULL,
    p_status text DEFAULT NULL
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
  if v_type_iacs is not null and not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if v_type_mms is not null and not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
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
         type_iacs = coalesce(v_type_iacs, type_iacs),
         type_mms = coalesce(v_type_mms, type_mms),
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

  -- Keep additional ship types disjoint from updated primary type pair.
  if v_type_iacs is not null or v_type_mms is not null then
    delete from fleet.ship_additional_type
     where ship_id = p_ship_id
       and type_iacs = coalesce(v_type_iacs, v_ship.type_iacs)
       and type_mms = coalesce(v_type_mms, v_ship.type_mms);
  end if;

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

GRANT EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_additional_type_add(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_reason text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_additional_type_remove(p_additional_type_id uuid, p_reason text) TO int_surveyor;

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

GRANT SELECT ON TABLE ship_additional_types TO ext_user;

GRANT SELECT ON TABLE ship_additional_types TO int_auditor;

GRANT SELECT ON TABLE ship_additional_types TO int_compliance;

GRANT SELECT ON TABLE ship_additional_types TO int_coordinator;

GRANT SELECT ON TABLE ship_additional_types TO int_finance;

GRANT SELECT ON TABLE ship_additional_types TO int_hr;

GRANT SELECT ON TABLE ship_additional_types TO int_manager;

GRANT SELECT ON TABLE ship_additional_types TO int_surveyor;

GRANT SELECT ON TABLE ship_additional_types TO int_sysadmin;

GRANT SELECT ON TABLE ship_additional_types TO int_training;

GRANT SELECT ON TABLE ship_additional_types TO int_viewer;

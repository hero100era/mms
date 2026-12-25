-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION own_society_code()
RETURNS varchar
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(
    (select cs.code from core.classification_society cs where cs.is_own_society is true limit 1),
    'RINA'::varchar(20)
  );
$$;

CREATE OR REPLACE FUNCTION sync_certificate_survey_obligations(
    p_ship_id uuid,
    p_certificate_id uuid,
    p_assessment_id uuid DEFAULT NULL,
    p_credited_renewal_certs text[] DEFAULT '{}'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cert fleet.certificate;
  v_own_soc varchar(20) := private.own_society_code();
  v_adm_id uuid := p_assessment_id;
  v_lss_expiry date;
  v_cat record;
  v_obligation_kind text;
  v_anniv_idx smallint;
  v_last_completed date;
  v_cycle_id uuid;
  v_cycle fleet.survey_cycle;
  v_exp_year integer;
  v_anniv_k date;
  v_anniv2 date;
  v_interm_done date;
  v_eff_last_annual date;
  v_completed_for_cycle boolean := false;
  v_max_done_k integer := 0;
  v_k integer;
  v_win record;
  v_sched_status varchar(2);
  v_existing_sa_id uuid;
  v_created integer := 0;
  v_reused integer := 0;
  v_deactivated integer := 0;
  v_has_periodical boolean := false;
begin
  select * into v_cert
    from fleet.certificate
   where id = p_certificate_id
     and ship_id = p_ship_id;

  if not found
     or v_cert.is_active is not true
     or v_cert.status <> 'V'
     or v_cert.validity_type <> 'F'
     or v_cert.expiry_date is null
     or upper(coalesce(v_cert.issuing_society_code, '')) <> upper(v_own_soc) then
    return jsonb_build_object(
      'created', 0,
      'reused', 0,
      'deactivated', 0,
      'skipped', true
    );
  end if;

  if v_adm_id is null then
    select a.id into v_adm_id
      from survey.class_admission_assessment a
     where a.ship_id = p_ship_id
       and a.status in ('scope_approved', 'interim_issued', 'final_entered')
     order by a.assessment_revision desc
     limit 1;
  end if;

  -- Close superseded / old-regime un-ordered obligations for the same certificate type
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
    from fleet.certificate old_c
   where sa.ship_id = p_ship_id
     and sa.certificate_type_code = v_cert.cert_code
     and sa.is_active is true
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false
     and sa.certificate_id = old_c.id
     and old_c.id <> v_cert.id
     and (
       old_c.is_active is not true
       or upper(coalesce(old_c.issuing_society_code, '')) <> upper(v_own_soc)
       or (
         old_c.flag_code_at_issuance is not null
         and v_cert.flag_code_at_issuance is not null
         and old_c.flag_code_at_issuance <> v_cert.flag_code_at_issuance
       )
     );
  get diagnostics v_deactivated = row_count;

  for v_cat in
    select c.id, c.code, c.name, c.description, c.survey_audit_type_code, c.item_kind,
           c.obligation_kind, c.window_rule
      from core.survey_audit_catalog c
     where c.certificate_type_code = v_cert.cert_code
       and c.is_active is true
       and c.is_periodical is true
     order by c.id
  loop
    v_has_periodical := true;

    select sa.id into v_existing_sa_id
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.survey_catalog_id = v_cat.id
       and sa.certificate_id = v_cert.id
       and sa.is_active is true
     limit 1;

    if v_existing_sa_id is not null then
      v_reused := v_reused + 1;
      continue;
    end if;

    v_obligation_kind := coalesce(
      v_cat.obligation_kind,
      private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
    );
    v_anniv_idx := case
      when v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then 1::smallint
      when v_obligation_kind in ('intermediate', 'audit_intermediate')
           or v_cat.window_rule = 'second_or_third_anniversary' then 3::smallint
      when v_obligation_kind in ('renewal', 'audit_renewal') then 5::smallint
      else null
    end;

    -- Look up Form G / Form L prior survey date captured on released (or currently posting) TOCA/COF job report
    v_last_completed := null;
    select ps.last_held_date into v_last_completed
      from survey.job_report_prior_survey ps
      join survey.job_report jr on jr.id = ps.report_id
      join survey.job j on j.id = jr.job_id
     where j.ship_id = p_ship_id
       and ps.survey_catalog_id = v_cat.id
       and (
         jr.status = 'released'
         or jr.id = nullif(current_setting('mms.posting_report_id', true), '')::uuid
       )
     order by coalesce(jr.released_at, jr.updated_at, jr.created_at) desc, ps.updated_at desc
     limit 1;
    if v_last_completed is null then
      select max(sa.last_held_date) into v_last_completed
        from fleet.survey_audit sa
       where sa.ship_id = p_ship_id
         and sa.survey_catalog_id = v_cat.id
         and sa.last_held_date is not null;
    end if;

    v_cycle_id := private.ensure_ship_survey_cycle(
      p_ship_id,
      v_cert.id,
      v_cat.id,
      v_cert.expiry_date,
      v_last_completed
    );

    if v_cycle_id is null then
      continue;
    end if;

    -- Dynamic mid-cycle HSSC/audit anniversary advancement from losing-society / prior survey history
    v_completed_for_cycle := false;
    select * into v_cycle from fleet.survey_cycle where id = v_cycle_id;
    if v_cycle.id is not null and v_cycle.cycle_expiry_date is not null then
      v_exp_year := extract(year from v_cycle.cycle_expiry_date)::integer;
      if private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year) > v_cycle.cycle_expiry_date then
        v_exp_year := v_exp_year - 1;
      end if;

      if v_obligation_kind = 'annual' or v_cat.window_rule = 'each_anniversary' then
        -- Under HSSC, an Intermediate/Periodical survey credited in Year 2 or 3 also satisfies that year's Annual
        v_interm_done := null;
        select max(ps.last_held_date) into v_interm_done
          from survey.job_report_prior_survey ps
          join survey.job_report jr on jr.id = ps.report_id
          join survey.job j on j.id = jr.job_id
          join core.survey_audit_catalog sc_i on sc_i.id = ps.survey_catalog_id
         where j.ship_id = p_ship_id
           and sc_i.certificate_type_code = v_cert.cert_code
           and (sc_i.obligation_kind in ('intermediate', 'periodical') or sc_i.window_rule = 'second_or_third_anniversary')
           and (
             jr.status = 'released'
             or jr.id = nullif(current_setting('mms.posting_report_id', true), '')::uuid
           );
        v_eff_last_annual := greatest(v_last_completed, v_interm_done);
        if v_eff_last_annual is not null then
          v_max_done_k := 0;
          for v_k in 1..4 loop
            v_anniv_k := private.anniversary_in_year(
              v_cycle.anniversary_month,
              v_cycle.anniversary_day,
              v_exp_year - (5 - v_k)
            );
            if v_eff_last_annual >= (v_anniv_k - interval '3 months')::date then
              v_max_done_k := v_k;
            end if;
          end loop;
          if v_max_done_k >= 4 then
            v_anniv_idx := 4::smallint;
            v_completed_for_cycle := true;
          elsif v_max_done_k >= 1 then
            v_anniv_idx := (v_max_done_k + 1)::smallint;
          else
            v_anniv_idx := 1::smallint;
          end if;
        end if;
      elsif v_obligation_kind in ('intermediate', 'audit_intermediate')
            or v_cat.window_rule in ('second_or_third_anniversary', 'audit_2nd_3rd') then
        v_anniv2 := private.anniversary_in_year(
          v_cycle.anniversary_month,
          v_cycle.anniversary_day,
          v_exp_year - 3
        );
        if v_last_completed is not null and (
          (v_cat.window_rule = 'audit_2nd_3rd' and v_last_completed >= v_anniv2)
          or (coalesce(v_cat.window_rule, '') <> 'audit_2nd_3rd' and v_last_completed >= (v_anniv2 - interval '3 months')::date)
        ) then
          v_completed_for_cycle := true;
        end if;
      end if;
    end if;

    select w.due_date, w.window_from, w.window_to
      into v_win
      from private.survey_window(
        v_cycle_id,
        v_obligation_kind,
        v_anniv_idx,
        v_last_completed,
        v_cat.id
      ) w;

    if v_completed_for_cycle then
      v_sched_status := 'B';
    elsif coalesce(v_win.window_to, v_win.due_date) is not null
       and current_date > coalesce(v_win.window_to, v_win.due_date) then
      v_sched_status := 'O';
    elsif (v_win.window_from is not null and current_date >= v_win.window_from)
          or (v_win.due_date is not null and current_date >= v_win.due_date) then
      v_sched_status := 'D';
    else
      v_sched_status := 'B';
    end if;

    insert into fleet.survey_audit (
      ship_id,
      certificate_type_code,
      certificate_id,
      survey_catalog_id,
      survey_cycle_id,
      obligation_kind,
      cycle_anniversary_index,
      completed_for_cycle,
      description,
      place_held,
      last_held_date,
      due_date,
      window_from,
      window_to,
      schedule_status,
      is_ordered,
      is_active,
      created_by
    ) values (
      p_ship_id,
      v_cert.cert_code,
      v_cert.id,
      v_cat.id,
      v_cycle_id,
      v_obligation_kind,
      v_anniv_idx,
      v_completed_for_cycle,
      left(coalesce(v_cat.name, v_cat.description, v_cat.code), 120),
      coalesce((select s.port_of_registry from fleet.ship s where s.id = p_ship_id), 'TBD'),
      v_last_completed,
      v_win.due_date,
      v_win.window_from,
      v_win.window_to,
      v_sched_status,
      false,
      true,
      private.uid()
    );
    v_created := v_created + 1;
  end loop;

  return jsonb_build_object(
    'created', v_created,
    'reused', v_reused,
    'deactivated', v_deactivated,
    'skipped', (not v_has_periodical)
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION own_society_code() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION sync_certificate_survey_obligations(p_ship_id uuid, p_certificate_id uuid, p_assessment_id uuid, p_credited_renewal_certs text[]) FROM PUBLIC;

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
          'V', private.own_society_code(), v_cl.cert_code, v_cl.validity_type, v_cl.category,
          v_cl.internal_category, v_cl.description, coalesce(v_cl.issued_onboard_at::date, v_done_date),
          v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
          v_cl.mlc_declaration_place, v_cl.doc_administration,
          v_cl.cert_document_id, v_cl.draft_document_id,
          case when v_is_statutory then v_flag_eval->>'document_outcome_code' else null end,
          v_eval_id,
          case when v_is_statutory then v_flag_eval->>'flag_code' else null end,
          v_cl.utn, v_cl.place_of_issue, coalesce(v_cl.form_data, '{}'::jsonb), v_cl.data_snapshot,
          v_cl.pdf_sha256, v_cl.signed_at, v_cl.signer_subject, v_cl.signature_level, v_cl.issued_pdf_storage_key,
          true, private.uid(), private.uid()
        ) returning id into v_new_cert_id;

        -- WS3: Auto-sync HSSC survey cycle & periodic obligations when a Full-Term certificate is posted
        if v_job.ship_id is not null and v_cl.validity_type = 'F' and v_cl.expiry_date is not null then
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
    elsif v_cl.action_code not in ('I', 'RI') then
      raise exception 'invalid_certificate_action: action % requires ref_certificate_id', v_cl.action_code
        using errcode = '22023';
    end if;
  end loop;

  -- 4. Breakdown credits (R3: moved from approve to release, idempotent per job)
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id, p_job_report_id);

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
  v_stale survey.class_admission_assessment;
  v_supersedes_id uuid := null;
  v_merged jsonb;
  v_plan jsonb;
  v_assess_id uuid;
  v_rev integer;
  v_own_soc varchar(20) := private.own_society_code();
  v_prev_soc text;
  v_prev_qscs boolean := null;
  v_proposed_flag varchar(3);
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

  -- G2: Serialize per-ship assessment lookup/creation to prevent revision collisions
  perform pg_advisory_xact_lock(hashtext(v_ship.id::text));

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
    case when v_ship.classed_by is not null and v_ship.classed_by <> v_own_soc then v_ship.classed_by end
  );
  if v_prev_soc is not null then
    select cs.is_qscs_compliant into v_prev_qscs
      from core.classification_society cs
     where cs.code = v_prev_soc;
  end if;

  v_proposed_flag := coalesce(nullif(upper(btrim(v_merged->>'proposed_flag_code')), ''), v_ship.flag_code);
  v_plan := private.compute_class_admission_plan(v_ship.id, v_merged);

  -- G2: If no assessment is linked to this request yet, check for an open unlinked standalone assessment
  if v_existing.id is null then
    select * into v_stale
      from survey.class_admission_assessment
     where ship_id = v_ship.id
       and survey_request_id is null
       and status in ('draft', 'submitted', 'scope_approved')
     order by assessment_revision desc
     limit 1
     for update;

    if found then
      if v_stale.entry_route = (v_plan->>'entryRoute')
         and (
           not (coalesce(p_inputs, '{}'::jsonb) ? 'proposed_flag_code')
           or coalesce(v_stale.proposed_flag_code, '') = coalesce(v_proposed_flag, '')
         ) then
        -- Same transaction: attach to existing unlinked assessment and preserve its approval status & proposed flag
        v_existing := v_stale;
        v_merged := coalesce(v_existing.input_snapshot, '{}'::jsonb) || coalesce(p_inputs, '{}'::jsonb);
        if not (v_merged ? 'flag_change_only') then
          v_merged := v_merged || jsonb_build_object('flag_change_only', (v_has_cof and not v_has_toca));
        end if;
        v_proposed_flag := coalesce(nullif(upper(btrim(v_merged->>'proposed_flag_code')), ''), v_stale.proposed_flag_code, v_ship.flag_code);
        v_plan := private.compute_class_admission_plan(v_ship.id, v_merged);
      else
        -- Different transaction (route or proposed flag changed): supersede stale unlinked assessment
        v_supersedes_id := v_stale.id;
        update survey.class_admission_assessment
           set status = 'superseded',
               updated_by = private.uid()
         where id = v_stale.id;
      end if;
    end if;
  end if;

  if v_existing.id is null then
    select coalesce(max(assessment_revision), 0) + 1
      into v_rev
      from survey.class_admission_assessment
     where ship_id = v_ship.id;

    -- D1 extended: all request-driven assessments start in 'submitted' for auditable HO four-eyes approval
    insert into survey.class_admission_assessment (
      ship_id, survey_request_id, assessment_revision, entry_route, statutory_route, status,
      supersedes_id, submitted_by, submitted_at,
      request_received_date, delivery_date, vessel_age_years,
      previous_society, previous_society_qscs, previous_class_status, previous_class_withdrawn_date,
      losing_society_compliant_report, previous_flag_code, proposed_flag_code,
      altered_since_withdrawal, credit_as_periodical, direct_voyage_only,
      status_source, input_snapshot, procedure_manifest, scope_digest, created_by
    ) values (
      v_ship.id, p_request_id, v_rev,
      v_plan->>'entryRoute',
      v_plan->>'statutoryRoute',
      'submitted',
      v_supersedes_id,
      private.uid(),
      now(),
      coalesce(nullif(v_merged->>'request_received_date', '')::date, current_date),
      coalesce(nullif(v_merged->>'delivery_date', '')::date, v_ship.delivery_date, v_ship.build_date),
      nullif(v_plan->>'vesselAgeYears', '')::numeric,
      v_prev_soc,
      coalesce(case when v_merged ? 'previous_society_qscs' then (v_merged->>'previous_society_qscs')::boolean else null end, v_prev_qscs),
      nullif(v_merged->>'previous_class_status', ''),
      nullif(v_merged->>'previous_class_withdrawn_date', '')::date,
      case when v_merged ? 'losing_society_compliant_report' then (v_merged->>'losing_society_compliant_report')::boolean else null end,
      coalesce(nullif(upper(btrim(v_merged->>'previous_flag_code')), ''), v_ship.flag_code),
      v_proposed_flag,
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
       set survey_request_id = p_request_id,
           entry_route = v_plan->>'entryRoute',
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

    -- Auto-insert derived class/statutory survey scope into survey.survey_request_item (survey kinds only)
    if nullif(v_r->>'survey_catalog_id', '') is not null
       and coalesce(v_r->>'kind', '') in ('class_survey', 'statutory_survey', 'overdue_clearance') then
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

ALTER TABLE classification_society ADD COLUMN is_own_society boolean DEFAULT false NOT NULL;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS ship_flag_history (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    assessment_id uuid,
    previous_flag_code varchar(3) NOT NULL,
    new_flag_code varchar(3) NOT NULL,
    effective_date date NOT NULL,
    registry_evidence_doc_id uuid NOT NULL,
    effected_by uuid,
    effected_at timestamptz DEFAULT now() NOT NULL,
    remarks text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT ship_flag_history_pk PRIMARY KEY (id),
    CONSTRAINT ship_flag_history_diff_ck CHECK (previous_flag_code::text <> new_flag_code::text)
);

CREATE UNIQUE INDEX IF NOT EXISTS ship_flag_history_assess_uk ON ship_flag_history (assessment_id) WHERE (assessment_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS ship_flag_history_ship_ix ON ship_flag_history (ship_id, effective_date DESC);

ALTER TABLE ship_flag_history ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_flag_history_ext_read ON ship_flag_history FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_flag_history_staff_read ON ship_flag_history FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_flag_history
ADD CONSTRAINT ship_flag_history_effected_by_fkey FOREIGN KEY (effected_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_flag_history
ADD CONSTRAINT ship_flag_history_new_flag_code_fkey FOREIGN KEY (new_flag_code) REFERENCES core.flag (code);

ALTER TABLE ship_flag_history
ADD CONSTRAINT ship_flag_history_previous_flag_code_fkey FOREIGN KEY (previous_flag_code) REFERENCES core.flag (code);

ALTER TABLE ship_flag_history
ADD CONSTRAINT ship_flag_history_registry_evidence_doc_id_fkey FOREIGN KEY (registry_evidence_doc_id) REFERENCES core.document (id) ON DELETE RESTRICT;

ALTER TABLE ship_flag_history
ADD CONSTRAINT ship_flag_history_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

CREATE OR REPLACE TRIGGER ship_flag_history_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_flag_history
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

GRANT SELECT ON TABLE ship_flag_history TO ext_user;

GRANT SELECT ON TABLE ship_flag_history TO int_auditor;

GRANT SELECT ON TABLE ship_flag_history TO int_compliance;

GRANT SELECT ON TABLE ship_flag_history TO int_coordinator;

GRANT SELECT ON TABLE ship_flag_history TO int_finance;

GRANT SELECT ON TABLE ship_flag_history TO int_hr;

GRANT SELECT ON TABLE ship_flag_history TO int_manager;

GRANT SELECT ON TABLE ship_flag_history TO int_surveyor;

GRANT SELECT ON TABLE ship_flag_history TO int_sysadmin;

GRANT SELECT ON TABLE ship_flag_history TO int_training;

GRANT SELECT ON TABLE ship_flag_history TO int_viewer;

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

CREATE TABLE IF NOT EXISTS job_report_prior_survey (
    id uuid DEFAULT uuidv7(),
    report_id uuid NOT NULL,
    survey_catalog_id integer NOT NULL,
    last_held_date date NOT NULL,
    notes text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_report_prior_survey_pk PRIMARY KEY (id),
    CONSTRAINT job_report_prior_survey_uk UNIQUE (report_id, survey_catalog_id)
);

CREATE INDEX IF NOT EXISTS job_report_prior_survey_report_ix ON job_report_prior_survey (report_id);

ALTER TABLE job_report_prior_survey ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_report_prior_survey_staff_read ON job_report_prior_survey FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE job_report_prior_survey
ADD CONSTRAINT job_report_prior_survey_report_id_fkey FOREIGN KEY (report_id) REFERENCES job_report (id) ON DELETE CASCADE;

ALTER TABLE job_report_prior_survey
ADD CONSTRAINT job_report_prior_survey_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES core.survey_audit_catalog (id) ON DELETE RESTRICT;

CREATE OR REPLACE TRIGGER job_report_prior_survey_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_report_prior_survey
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_report_prior_survey_stamp
    BEFORE INSERT OR UPDATE ON job_report_prior_survey
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE class_admission_assessment
ADD COLUMN final_entry_job_id uuid CONSTRAINT class_adm_final_job_fk REFERENCES job (id) ON DELETE SET NULL;

ALTER TABLE class_admission_assessment ADD COLUMN request_idempotency_key text;



ALTER TABLE class_admission_decision
ADD COLUMN decided_by_basis text DEFAULT 'manual' NOT NULL CONSTRAINT class_adm_dec_basis_ck CHECK (decided_by_basis IN ('manual'::text, 'report_release_auto'::text, 'ms_job_approval'::text));

GRANT SELECT ON TABLE job_report_prior_survey TO int_auditor;

GRANT SELECT ON TABLE job_report_prior_survey TO int_compliance;

GRANT SELECT ON TABLE job_report_prior_survey TO int_coordinator;

GRANT SELECT ON TABLE job_report_prior_survey TO int_finance;

GRANT SELECT ON TABLE job_report_prior_survey TO int_hr;

GRANT SELECT ON TABLE job_report_prior_survey TO int_manager;

GRANT SELECT ON TABLE job_report_prior_survey TO int_surveyor;

GRANT SELECT ON TABLE job_report_prior_survey TO int_sysadmin;

GRANT SELECT ON TABLE job_report_prior_survey TO int_training;

GRANT SELECT ON TABLE job_report_prior_survey TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION class_admission_add_to_request(p_assessment_id uuid, p_request_id uuid, p_reason text) TO PUBLIC;

GRANT EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_add_to_request(p_assessment_id uuid, p_request_id uuid, p_reason text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION class_admission_add_to_request(p_assessment_id uuid, p_request_id uuid, p_reason text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid) FROM int_manager;

DROP FUNCTION IF EXISTS class_admission_decide(uuid, text, date, text, integer, uuid);

DROP FUNCTION IF EXISTS class_admission_add_to_request(uuid, uuid, text);

CREATE OR REPLACE FUNCTION class_admission_create_final_entry_ms_job(
    p_assessment_id uuid,
    p_full_term_expiry_date date DEFAULT NULL,
    p_upgrade_interim_statutory boolean DEFAULT true,
    p_description text DEFAULT NULL,
    p_reason text DEFAULT 'Registered Final Class Entry Manual Support (MS) job'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_existing_job survey.job;
  v_parent_job_id uuid;
  v_org_id uuid;
  v_office_unit_id uuid;
  v_handling_unit_id uuid;
  v_job_id uuid;
  v_payload jsonb;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  if v_a.status <> 'interim_issued' then
    raise exception 'interim_must_be_issued_before_final_entry' using errcode = '22023';
  end if;

  if v_a.final_entry_job_id is not null then
    select * into v_existing_job from survey.job where id = v_a.final_entry_job_id;
    if found and v_existing_job.job_status <> 'cancelled' then
      raise exception 'final_entry_ms_job_already_exists: MS job % is already linked to this assessment',
        v_existing_job.id
        using errcode = '22023';
    end if;
  end if;

  select * into v_ship from fleet.ship where id = v_a.ship_id;
  if private.active_role() <> 'int_compliance' and not private.user_in_department('ho_toca') then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  if v_a.survey_request_id is not null then
    select j.id into v_parent_job_id
      from survey.job j
     where j.survey_request_id = v_a.survey_request_id
     order by j.created_at desc
     limit 1;
  end if;

  select sp.org_id
    into v_org_id
    from fleet.ship_party sp
   where sp.ship_id = v_ship.id
     and (upper(sp.valid) is null or sp.valid @> now())
   order by case sp.party_role
              when 'ism_manager' then 1
              when 'doc_company' then 2
              when 'registered_owner' then 3
              else 4
            end,
            sp.created_at
   limit 1;
  if v_org_id is null then
    select sp.org_id into v_org_id from fleet.ship_party sp where sp.ship_id = v_ship.id order by sp.created_at desc limit 1;
  end if;

  v_office_unit_id := coalesce(
    v_ship.responsible_office_unit_id,
    (select u.id from core.org_unit u where u.active is true order by u.code limit 1)
  );
  v_handling_unit_id := private.resolve_job_handling_unit('manual_support', v_office_unit_id);

  v_payload := jsonb_strip_nulls(jsonb_build_object(
    'action_kind', 'class_admission_final_entry',
    'assessment_id', p_assessment_id,
    'full_term_expiry_date', p_full_term_expiry_date,
    'upgrade_interim_statutory', coalesce(p_upgrade_interim_statutory, true),
    'decision_basis', coalesce(nullif(btrim(p_reason), ''), 'Final Class Entry and Full-Term certificate issuance')
  ));

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Registered Final Class Entry MS job'), v_org_id);

  insert into survey.job (
    job_type, parent_job_id, ship_id, org_id, office_unit_id, handling_unit_id,
    job_status, description, staged_payload, created_by
  ) values (
    'manual_support',
    v_parent_job_id,
    v_ship.id,
    v_org_id,
    v_office_unit_id,
    v_handling_unit_id,
    'draft',
    left(coalesce(nullif(btrim(p_description), ''), format('Final Class Entry & Full-Term Issuance (%s rev %s)', upper(v_a.entry_route), v_a.assessment_revision)), 200),
    v_payload,
    private.uid()
  ) returning id into v_job_id;

  update survey.class_admission_assessment
     set final_entry_job_id = v_job_id,
         updated_by = private.uid()
   where id = p_assessment_id;

  perform private.emit_event(
    'survey.job.created', 'success', 'survey_job', v_job_id, coalesce(v_handling_unit_id, v_office_unit_id),
    coalesce(nullif(btrim(p_reason), ''), 'Registered Final Class Entry MS job'),
    jsonb_build_object('job_type', 'manual_support', 'action_kind', 'class_admission_final_entry', 'assessment_id', p_assessment_id, 'ship_id', v_ship.id)
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'jobId', v_job_id
  );
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_create_survey_request(
    p_assessment_id uuid,
    p_port_name text,
    p_requested_date date DEFAULT CURRENT_DATE,
    p_scope_description text DEFAULT NULL,
    p_auto_accept boolean DEFAULT false,
    p_idempotency_key text DEFAULT NULL,
    p_reason text DEFAULT 'Created TOCA survey request from approved class admission scope'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_a survey.class_admission_assessment;
  v_ship fleet.ship;
  v_existing_req survey.survey_request;
  v_idem text := nullif(btrim(coalesce(p_idempotency_key, '')), '');
  v_survey_types text[];
  v_req_id uuid;
  v_req_no text;
  v_items_added integer := 0;
  v_job_id uuid := null;
  v_org_id uuid;
begin
  perform private.assert_role_in(array['int_coordinator', 'int_manager']);
  if nullif(btrim(coalesce(p_port_name, '')), '') is null then
    raise exception 'port_name_required' using errcode = '22023';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  select * into v_ship from fleet.ship where id = v_a.ship_id;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  -- Idempotent replay by client key
  if v_idem is not null and v_a.request_idempotency_key = v_idem and v_a.survey_request_id is not null then
    select * into v_existing_req from survey.survey_request where id = v_a.survey_request_id;
    select j.id into v_job_id from survey.job j where j.survey_request_id = v_a.survey_request_id order by j.created_at desc limit 1;
    select count(*)::int into v_items_added from survey.survey_request_item where survey_request_id = v_a.survey_request_id;
    return jsonb_build_object(
      'assessmentId', p_assessment_id,
      'requestId', v_existing_req.id,
      'requestNo', v_existing_req.request_no,
      'itemsAdded', v_items_added,
      'autoAccepted', (v_job_id is not null),
      'jobId', v_job_id,
      'idempotentReplay', true
    );
  end if;

  if v_a.status not in ('scope_approved', 'interim_issued') then
    raise exception 'admission_scope_not_approved' using errcode = '22023';
  end if;

  if v_a.survey_request_id is not null then
    select * into v_existing_req from survey.survey_request where id = v_a.survey_request_id;
    if found and v_existing_req.status not in ('cancelled', 'rejected') then
      raise exception 'admission_request_already_exists: request % is already linked to this assessment',
        v_existing_req.request_no
        using errcode = '22023';
    end if;
  end if;

  -- WS2 guardrail: auto-accept is strictly restricted to receiving local_office staff
  if coalesce(p_auto_accept, false) and not private.user_in_department('local_office') then
    raise exception 'auto_accept_requires_local_office: only receiving local_office staff may auto-accept a TOCA request into a job'
      using errcode = '42501';
  end if;

  -- Derive survey types strictly from survey requirement kinds (no document_review / flag_notification)
  select coalesce(array_agg(distinct c.code order by c.code), '{}'::text[])
    into v_survey_types
    from survey.class_admission_requirement r
    join core.survey_audit_catalog c on c.id = r.survey_catalog_id
   where r.assessment_id = p_assessment_id
     and r.kind in ('class_survey', 'statutory_survey', 'overdue_clearance')
     and r.status in ('open', 'in_progress');

  if v_a.entry_route = 'flag_change_only' then
    if not ('OCC-COF' = any(v_survey_types)) then
      v_survey_types := array_append(v_survey_types, 'OCC-COF');
    end if;
  else
    if not ('OCC-TOCA' = any(v_survey_types)) then
      v_survey_types := array_append(v_survey_types, 'OCC-TOCA');
    end if;
    if v_a.statutory_route = 'pr28' and not ('OCC-COF' = any(v_survey_types)) then
      v_survey_types := array_append(v_survey_types, 'OCC-COF');
    end if;
  end if;

  select sp.org_id
    into v_org_id
    from fleet.ship_party sp
   where sp.ship_id = v_ship.id
     and (upper(sp.valid) is null or sp.valid @> now())
   order by case sp.party_role
              when 'ism_manager' then 1
              when 'doc_company' then 2
              when 'registered_owner' then 3
              when 'bareboat_charterer' then 4
              when 'commercial_operator' then 5
              else 6
            end,
            sp.created_at
   limit 1;
  if v_org_id is null then
    select sp.org_id
      into v_org_id
      from fleet.ship_party sp
     where sp.ship_id = v_ship.id
     order by sp.created_at desc
     limit 1;
  end if;
  if v_org_id is null then
    raise exception 'Assign an active managing company or registered owner to the vessel before creating a survey request'
      using errcode = '22023',
            detail = jsonb_build_object('code', 'ship_party_org_required', 'shipId', v_ship.id)::text;
  end if;

  perform private.set_change_context(p_reason, v_org_id);

  v_req_id := api.survey_request_create(
    p_ship_id => v_ship.id,
    p_org_id => v_org_id,
    p_office_unit_id => coalesce(
      v_ship.responsible_office_unit_id,
      (select u.id from core.org_unit u where u.active is true order by u.code limit 1)
    ),
    p_port_name => btrim(p_port_name),
    p_estimated_arrival => coalesce(p_requested_date::timestamptz, now() + interval '7 days'),
    p_estimated_departure => (coalesce(p_requested_date, current_date) + 3)::timestamptz,
    p_survey_types => v_survey_types,
    p_scope_description => coalesce(
      nullif(btrim(p_scope_description), ''),
      format('TOCA / Class Admission (%s) rev %s', upper(v_a.entry_route), v_a.assessment_revision)
    ),
    p_request_kind => 'ship'
  );

  update survey.class_admission_assessment
     set request_idempotency_key = coalesce(v_idem, request_idempotency_key),
         updated_by = private.uid()
   where id = p_assessment_id;

  perform api.survey_request_submit(v_req_id, p_reason);

  if coalesce(p_auto_accept, false) then
    perform api.survey_request_accept(v_req_id, p_reason, 'Auto-accepted from approved class admission scope (local_office)');
    select j.id into v_job_id
      from survey.job j
     where j.survey_request_id = v_req_id
     order by j.created_at desc
     limit 1;
  end if;

  select request_no into v_req_no from survey.survey_request where id = v_req_id;
  select count(*)::int into v_items_added from survey.survey_request_item where survey_request_id = v_req_id;

  perform private.emit_event(
    'survey.class_admission.request_created', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id, p_reason,
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'request_id', v_req_id,
      'request_no', v_req_no,
      'items_added', v_items_added,
      'auto_accepted', coalesce(p_auto_accept, false),
      'job_id', v_job_id
    )
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'requestId', v_req_id,
    'requestNo', v_req_no,
    'itemsAdded', v_items_added,
    'autoAccepted', coalesce(p_auto_accept, false),
    'jobId', v_job_id,
    'idempotentReplay', false
  );
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_decide(
    p_assessment_id uuid,
    p_decision text,
    p_effective_date date,
    p_decision_basis text,
    p_expected_version integer,
    p_decision_document_id uuid DEFAULT NULL,
    p_full_term_expiry_date date DEFAULT NULL,
    p_upgrade_interim_statutory boolean DEFAULT true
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
  v_overdue_cocs integer;
  v_new_status text;
  v_from_ms_job boolean := (current_setting('mms.internal_ms_job_final_entry', true) = '1');
  v_decided_by_basis text := 'manual';
  v_has_released_report boolean := false;
  v_has_cl_renewal boolean := false;
  v_ft_expiry date;
  v_own_soc varchar(20) := private.own_society_code();
  v_ft_cert_id uuid;
  v_stat_cert record;
  v_stat_ft_id uuid;
begin
  if not (p_decision = 'final_entry' and v_from_ms_job) then
    perform private.assert_role_in(array['int_manager', 'int_compliance']);
  end if;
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
  if not (p_decision = 'final_entry' and v_from_ms_job) then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;

  -- Check for active overdue Conditions of Class on the vessel
  select count(*)::int into v_overdue_cocs
    from fleet.finding_comment fc
   where fc.ship_id = v_ship.id
     and fc.finding_type = 'C'
     and fc.is_active is true
     and fc.status = 'A'
     and coalesce(fc.postponed_due_date, fc.due_date) < current_date;

  -- Enforce stage gates
  if p_decision = 'issue_interim' then
    if v_a.status <> 'scope_approved' then
      raise exception 'scope_must_be_approved_before_interim' using errcode = '22023';
    end if;

    -- Interim Class requires a linked survey request and a released survey job report
    if v_a.survey_request_id is not null then
      select exists (
        select 1
          from survey.job j
          join survey.job_report jr on jr.job_id = j.id
         where j.survey_request_id = v_a.survey_request_id
           and jr.status = 'released'
      ) into v_has_released_report;
    end if;
    if not v_has_released_report then
      raise exception 'interim_requires_completed_survey: interim certificate of classification cannot be issued without a completed and released TOCA survey report'
        using errcode = '22023';
    end if;

    if v_overdue_cocs > 0 then
      raise exception 'toca_overdue_coc_open: % active overdue Condition(s) of Class must be rectified or postponed before interim issuance', v_overdue_cocs
        using errcode = '22023';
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
    if not v_from_ms_job then
      raise exception 'final_entry_requires_ms_job: Final Class Entry and Full-Term issuance must be completed by approving a Manual Support (MS) job'
        using errcode = '22023';
    end if;
    v_decided_by_basis := 'ms_job_approval';

    if v_a.status <> 'interim_issued' then
      raise exception 'interim_must_be_issued_before_final_entry' using errcode = '22023';
    end if;
    if v_a.status_source = 'owner' and v_a.entry_route not in ('readmission', 'flag_change_only') then
      raise exception 'cannot_finalize_on_owner_status_only: losing society Form L records required before final entry (PR1A A.1.3 / A.1.8)'
        using errcode = '22023';
    end if;
    if v_overdue_cocs > 0 then
      raise exception 'toca_overdue_coc_open: % active overdue Condition(s) of Class remain open on the vessel', v_overdue_cocs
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
    if exists (
      select 1
        from survey.class_admission_requirement
       where assessment_id = p_assessment_id
         and mandatory is true
         and status = 'waived'
         and (resolved_by = private.uid() or waived_by = private.uid())
    ) then
      raise exception 'waiver_decider_sod_violation: final_entry decider cannot have waived a mandatory requirement on this assessment'
        using errcode = '42501';
    end if;

    -- Determine harmonized Full-Term Class Certificate expiry date
    if v_a.entry_route <> 'flag_change_only' then
      select exists (
        select 1
          from survey.job j
          join survey.job_report jr on jr.job_id = j.id and jr.status = 'released'
          join survey.survey_line sl on sl.job_id = j.id and sl.execution_status = 'completed'
          join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
         where j.ship_id = v_ship.id
           and (v_a.survey_request_id is null or j.survey_request_id = v_a.survey_request_id)
           and sac.certificate_type_code = 'CL'
           and sac.obligation_kind = 'renewal'
      ) into v_has_cl_renewal;

      if p_full_term_expiry_date is not null then
        v_ft_expiry := p_full_term_expiry_date;
      elsif v_a.entry_route = 'pr1a' and not v_has_cl_renewal then
        raise exception 'full_term_expiry_date_required: harmonized Full-Term Class Certificate expiry date is required for PR1A transfer without a credited Class Renewal'
          using errcode = '22023';
      else
        v_ft_expiry := (coalesce(p_effective_date, current_date) + interval '5 years')::date;
      end if;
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
    assessment_id, decision, effective_date, decision_basis, decided_by_basis,
    decision_document_id, approved_by, prior_decision_id, created_by
  ) values (
    p_assessment_id, p_decision, coalesce(p_effective_date, current_date), btrim(p_decision_basis), v_decided_by_basis,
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
      v_ship.id, 'V', v_own_soc, 'CL', 'I',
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
      v_ship.id, 'V', v_own_soc, 'CL', 'F',
      'IC', 'CL',
      left('Certificate of Classification (' || upper(v_a.entry_route) || ')', 120),
      coalesce(p_effective_date, current_date),
      v_ft_expiry,
      coalesce(v_a.proposed_flag_code, v_ship.flag_code),
      true, private.uid()
    ) returning id into v_ft_cert_id;

    update fleet.ship
       set classed_by = v_own_soc,
           previous_society = coalesce(v_a.previous_society, previous_society),
           class_status = 'V',
           class_entry_date = coalesce(p_effective_date, current_date),
           flag_code = coalesce(v_a.proposed_flag_code, flag_code),
           updated_by = private.uid()
     where id = v_ship.id;

    perform private.sync_certificate_survey_obligations(v_ship.id, v_ft_cert_id, p_assessment_id, '{}'::text[]);

    -- Optionally upgrade active Interim statutory certificates to Full-Term (preserving harmonized expiry dates)
    if coalesce(p_upgrade_interim_statutory, true) then
      for v_stat_cert in
        select c.*
          from fleet.certificate c
         where c.ship_id = v_ship.id
           and c.cert_code <> 'CL'
           and c.validity_type = 'I'
           and c.is_active is true
           and c.status = 'V'
           and upper(coalesce(c.issuing_society_code, '')) = upper(v_own_soc)
         order by c.cert_code, c.created_at
      loop
        update fleet.certificate
           set is_active = false,
               updated_by = private.uid()
         where id = v_stat_cert.id;

        insert into fleet.certificate (
          ship_id, status, issuing_society_code, cert_code, validity_type,
          category, internal_category, description, issue_date, expiry_date,
          flag_code_at_issuance, is_active, created_by
        ) values (
          v_ship.id, 'V', v_own_soc, v_stat_cert.cert_code, 'F',
          v_stat_cert.category, v_stat_cert.internal_category,
          left(coalesce(v_stat_cert.description, v_stat_cert.cert_code || ' Full-Term Certificate'), 120),
          coalesce(p_effective_date, current_date),
          v_stat_cert.expiry_date,
          coalesce(v_stat_cert.flag_code_at_issuance, v_a.proposed_flag_code, v_ship.flag_code),
          true, private.uid()
        ) returning id into v_stat_ft_id;

        perform private.sync_certificate_survey_obligations(v_ship.id, v_stat_ft_id, p_assessment_id, '{}'::text[]);
      end loop;
    end if;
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
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'decision_id', v_dec_id,
      'decision', p_decision,
      'decided_by_basis', v_decided_by_basis,
      'new_status', v_new_status
    )
  );

  return v_dec_id;
end;
$$;

CREATE OR REPLACE FUNCTION class_admission_gate_status(
    p_job_report_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rep survey.job_report;
  v_job survey.job;
  v_adm survey.class_admission_assessment;
  v_open_ho jsonb := '[]'::jsonb;
  v_open_survey_cnt integer := 0;
  v_interim_expiry date := null;
  v_flag_effected boolean := false;
begin
  perform private.assert_role_in(array[
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_sysadmin'
  ]);

  select * into v_rep from survey.job_report where id = p_job_report_id;
  if not found then
    return jsonb_build_object('hasAdmission', false);
  end if;

  select * into v_job from survey.job where id = v_rep.job_id;
  if not found then
    return jsonb_build_object('hasAdmission', false);
  end if;

  select a.* into v_adm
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
     and a.status in ('draft', 'submitted', 'scope_approved', 'interim_issued', 'final_entered')
   order by a.assessment_revision desc
   limit 1;

  if not found then
    return jsonb_build_object('hasAdmission', false);
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', r.id,
        'requirementCode', r.requirement_code,
        'ownerDepartmentType', r.owner_department_type,
        'procedureCode', r.procedure_code,
        'clauseReference', r.clause_reference,
        'description', r.description,
        'status', r.status,
        'dueDate', r.due_date
      ) order by r.owner_department_type, r.requirement_code
    ),
    '[]'::jsonb
  ) into v_open_ho
    from survey.class_admission_requirement r
   where r.assessment_id = v_adm.id
     and r.blocks_stage = 'interim'
     and r.mandatory is true
     and r.owner_department_type in ('ho_toca', 'plan_approval_centre')
     and r.status not in ('satisfied', 'waived');

  select count(*)::int into v_open_survey_cnt
    from survey.class_admission_requirement r
   where r.assessment_id = v_adm.id
     and r.linked_survey_line_id is not null
     and r.status in ('open', 'in_progress');

  select c.expiry_date into v_interim_expiry
    from fleet.certificate c
   where c.ship_id = v_adm.ship_id
     and c.cert_code = 'CL'
     and c.validity_type = 'I'
     and c.is_active is true
   order by c.issue_date desc
   limit 1;

  select exists (
    select 1 from fleet.ship_flag_history fh where fh.assessment_id = v_adm.id
  ) into v_flag_effected;

  return jsonb_build_object(
    'hasAdmission', true,
    'assessmentId', v_adm.id,
    'shipId', v_adm.ship_id,
    'status', v_adm.status,
    'entryRoute', v_adm.entry_route,
    'statutoryRoute', v_adm.statutory_route,
    'openHoBlockers', v_open_ho,
    'openHoCount', jsonb_array_length(v_open_ho),
    'openSurveyBlockersCount', v_open_survey_cnt,
    'interimExpiryDate', v_interim_expiry,
    'flagChangeEffected', v_flag_effected,
    'willAutoIssueInterim', (
      v_adm.status = 'scope_approved'
      and v_adm.entry_route <> 'flag_change_only'
      and jsonb_array_length(v_open_ho) = 0
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_report_prior_survey_delete(
    p_prior_survey_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ps survey.job_report_prior_survey;
  v_report survey.job_report;
  v_job survey.job;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);

  select * into v_ps from survey.job_report_prior_survey where id = p_prior_survey_id for update;
  if not found then
    raise exception 'prior_survey_not_found' using errcode = 'P0002';
  end if;

  select * into v_report from survey.job_report where id = v_ps.report_id for update;
  if v_report.status not in ('draft', 'returned') then
    raise exception 'report_not_editable' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id;
  if private.active_role() <> 'int_compliance' then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
  end if;

  perform private.set_change_context('Removed prior survey date from TOCA/COF job report', v_job.org_id);
  delete from survey.job_report_prior_survey where id = p_prior_survey_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_prior_survey_upsert(
    p_report_id uuid,
    p_survey_catalog_id integer,
    p_last_held_date date,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_id uuid;
begin
  perform private.assert_role_in(array['int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance']);
  if p_last_held_date is null then
    raise exception 'last_held_date_required' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.status not in ('draft', 'returned') then
    raise exception 'report_not_editable' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id;
  if private.active_role() <> 'int_compliance' then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
  end if;

  perform private.set_change_context('Recorded prior survey date on TOCA/COF job report', v_job.org_id);

  insert into survey.job_report_prior_survey (
    report_id, survey_catalog_id, last_held_date, notes, created_by
  ) values (
    p_report_id, p_survey_catalog_id, p_last_held_date, nullif(btrim(coalesce(p_notes, '')), ''), private.uid()
  )
  on conflict (report_id, survey_catalog_id) do update
    set last_held_date = excluded.last_held_date,
        notes = excluded.notes,
        updated_by = private.uid()
  returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_flag_change_effect(
    p_assessment_id uuid,
    p_effective_date date,
    p_registry_evidence_doc_id uuid,
    p_expected_version integer,
    p_remarks text DEFAULT NULL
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
  v_hist_id uuid;
  v_invalidated integer := 0;
  v_deactivated integer := 0;
begin
  perform private.assert_role_in(array['int_manager', 'int_compliance']);
  if not (private.user_in_department('ho_toca') or private.active_role() in ('int_manager', 'int_compliance')) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_a from survey.class_admission_assessment where id = p_assessment_id for update;
  if not found then
    raise exception 'class_admission_not_found' using errcode = 'P0002';
  end if;
  if v_a.row_version <> p_expected_version then
    raise exception 'stale_row_version' using errcode = '40001';
  end if;
  if v_a.status not in ('scope_approved', 'interim_issued', 'final_entered') then
    raise exception 'admission_scope_not_approved' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = v_a.ship_id for update;
  perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);

  if nullif(upper(btrim(coalesce(v_a.proposed_flag_code, ''))), '') is null
     or upper(btrim(v_a.proposed_flag_code)) = upper(btrim(coalesce(v_ship.flag_code, ''))) then
    raise exception 'cof_proposed_flag_required: proposed_flag_code must differ from current ship flag'
      using errcode = '22023';
  end if;
  if not exists (
    select 1 from core.flag f
     where f.code = upper(btrim(v_a.proposed_flag_code))
       and coalesce(f.is_active, true) is true
  ) then
    raise exception 'cof_invalid_proposed_flag' using errcode = '22023';
  end if;
  if p_effective_date is null then
    raise exception 'effective_date_required' using errcode = '22023';
  end if;
  if p_registry_evidence_doc_id is null
     or not exists (select 1 from core.document d where d.id = p_registry_evidence_doc_id) then
    raise exception 'registry_evidence_doc_required' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship_flag_history fh where fh.assessment_id = p_assessment_id) then
    raise exception 'flag_change_already_effected' using errcode = '22023';
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_remarks), ''), format('Change of flag from %s to %s effective %s', v_ship.flag_code, v_a.proposed_flag_code, p_effective_date)));

  insert into fleet.ship_flag_history (
    ship_id, assessment_id, previous_flag_code, new_flag_code,
    effective_date, registry_evidence_doc_id, effected_by, effected_at,
    remarks, created_by
  ) values (
    v_ship.id, p_assessment_id, v_ship.flag_code, upper(btrim(v_a.proposed_flag_code)),
    p_effective_date, p_registry_evidence_doc_id, private.uid(), now(),
    nullif(btrim(p_remarks), ''), private.uid()
  ) returning id into v_hist_id;

  update fleet.ship
     set flag_code = upper(btrim(v_a.proposed_flag_code)),
         updated_by = private.uid()
   where id = v_ship.id;

  -- Invalidate old-flag statutory certificates (SOLAS: statutory certs cease validity on flag transfer)
  update fleet.certificate c
     set is_active = false,
         status = 'W',
         remarks = left(trim(both ' ' from coalesce(c.remarks || '; ', '') || format('Change of flag effective %s', p_effective_date)), 500),
         updated_by = private.uid()
    from core.certificate_type ct
   where c.ship_id = v_ship.id
     and c.is_active is true
     and ct.code = c.cert_code
     and ct.convention_code is not null
     and coalesce(c.flag_code_at_issuance, v_ship.flag_code) = v_ship.flag_code;
  get diagnostics v_invalidated = row_count;

  -- Deactivate un-ordered obligations tied to those invalidated old-flag certificates
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
    from fleet.certificate c
   where sa.ship_id = v_ship.id
     and sa.certificate_id = c.id
     and c.is_active is false
     and sa.is_active is true
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false;
  get diagnostics v_deactivated = row_count;

  update survey.class_admission_assessment
     set updated_by = private.uid()
   where id = p_assessment_id;

  perform private.emit_event(
    'fleet.ship.flag_changed', 'success', 'ship', v_ship.id,
    v_ship.responsible_office_unit_id,
    coalesce(nullif(btrim(p_remarks), ''), format('Change of flag %s -> %s effective %s', v_ship.flag_code, v_a.proposed_flag_code, p_effective_date)),
    jsonb_build_object(
      'flag_history_id', v_hist_id,
      'assessment_id', p_assessment_id,
      'previous_flag_code', v_ship.flag_code,
      'new_flag_code', upper(btrim(v_a.proposed_flag_code)),
      'effective_date', p_effective_date,
      'registry_evidence_doc_id', p_registry_evidence_doc_id,
      'invalidated_statutory_certs', v_invalidated,
      'deactivated_obligations', v_deactivated
    )
  );

  return v_hist_id;
end;
$$;

CREATE OR REPLACE VIEW job_report_prior_surveys WITH (security_invoker=true) AS
 SELECT ps.id,
    ps.report_id,
    ps.survey_catalog_id,
    sac.code AS survey_code,
    sac.name AS survey_name,
    sac.certificate_type_code AS cert_code,
    ps.last_held_date,
    ps.notes,
    ps.created_at,
    ps.updated_at,
    ps.row_version
   FROM survey.job_report_prior_survey ps
     JOIN core.survey_audit_catalog sac ON sac.id = ps.survey_catalog_id;

CREATE OR REPLACE VIEW ship_flag_history WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    assessment_id,
    previous_flag_code,
    new_flag_code,
    effective_date,
    registry_evidence_doc_id,
    effected_by,
    effected_at,
    remarks,
    created_at
   FROM fleet.ship_flag_history fh;

REVOKE EXECUTE ON FUNCTION class_admission_create_final_entry_ms_job(p_assessment_id uuid, p_full_term_expiry_date date, p_upgrade_interim_statutory boolean, p_description text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_create_survey_request(p_assessment_id uuid, p_port_name text, p_requested_date date, p_scope_description text, p_auto_accept boolean, p_idempotency_key text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid, p_full_term_expiry_date date, p_upgrade_interim_statutory boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_prior_survey_delete(p_prior_survey_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_prior_survey_upsert(p_report_id uuid, p_survey_catalog_id integer, p_last_held_date date, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_flag_change_effect(p_assessment_id uuid, p_effective_date date, p_registry_evidence_doc_id uuid, p_expected_version integer, p_remarks text) FROM PUBLIC;

DROP VIEW IF EXISTS class_admission_assessments RESTRICT;

CREATE OR REPLACE VIEW class_admission_assessments WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    survey_request_id,
    final_entry_job_id,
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
  if p_status = 'satisfied'
     and (v_req.survey_catalog_id is not null or v_req.kind in ('class_survey', 'statutory_survey')) then
    raise exception 'survey_requirement_requires_report: survey requirements can only be satisfied by releasing a completed job report'
      using errcode = '22023';
  end if;
  select * into v_a from survey.class_admission_assessment where id = v_req.assessment_id;
  select * into v_ship from fleet.ship where id = v_a.ship_id;

  -- Enforce department-routed sign-off ownership (HO TOCA vs Regional Plan Approval Centre vs Local Office)
  if v_req.owner_department_type = 'ho_toca' then
    if not (private.user_in_department('ho_toca') or v_role = 'int_compliance') then
      raise exception 'ho_toca_department_required: only HO TOCA / Compliance department may update this requirement'
        using errcode = '42501';
    end if;
  elsif v_req.owner_department_type = 'plan_approval_centre' then
    if not private.user_in_department('plan_approval_centre') then
      raise exception 'plan_approval_centre_required: only Regional Plan Approval Centre may update this requirement'
        using errcode = '42501';
    end if;
  else
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  perform private.set_change_context(p_reason);

  update survey.class_admission_requirement
     set status = p_status,
         evidence_document_id = coalesce(p_evidence_document_id, evidence_document_id),
         resolution_remarks = left(btrim(p_reason), 500),
         resolved_by = case when p_status in ('satisfied', 'waived') then private.uid() else resolved_by end,
         waived_by = case when p_status = 'waived' then private.uid() else waived_by end,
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

CREATE OR REPLACE FUNCTION job_create(
    p_job_type text,
    p_office_unit_id uuid,
    p_ship_id uuid DEFAULT NULL,
    p_org_id uuid DEFAULT NULL,
    p_parent_job_id uuid DEFAULT NULL,
    p_handling_unit_id uuid DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_location text DEFAULT NULL,
    p_staged_payload jsonb DEFAULT NULL,
    p_reason text DEFAULT 'Job created'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_job_id uuid;
  v_handling_unit_id uuid := p_handling_unit_id;
  v_parent survey.job;
  v_action_kind text;
  v_ship_id uuid := p_ship_id;
  v_org_id uuid := p_org_id;
begin
  if p_job_type not in ('survey', 'audit', 'mc_testing', 'newbuilding', 'pac', 'manual_support') then
    raise exception 'invalid_job_type' using errcode = '22023';
  end if;

  if v_role in ('ext_user', 'int_viewer', 'int_compliance', 'int_hr', 'int_finance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.execute');
    if v_role = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot execute manual_support mutations' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.execute');
    if p_staged_payload is not null then
      v_action_kind := p_staged_payload ->> 'action_kind';
      if v_action_kind is null or v_action_kind not in (
        'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete', 'class_admission_final_entry'
      ) then
        raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
      end if;
    end if;
  end if;

  if p_parent_job_id is not null then
    select * into v_parent from survey.job where id = p_parent_job_id;
    if not found then
      raise exception 'parent_job_not_found' using errcode = 'P0002';
    end if;
    v_ship_id := coalesce(v_ship_id, v_parent.ship_id);
    v_org_id := coalesce(v_org_id, v_parent.org_id);
  end if;

  if v_ship_id is null and v_org_id is null then
    raise exception 'job_target_required: ship_id or org_id must be provided' using errcode = '22023';
  end if;

  if p_job_type = 'mc_testing' and v_org_id is null then
    raise exception 'mc_testing_requires_org_id' using errcode = '22023';
  end if;

  if v_handling_unit_id is null then
    v_handling_unit_id := private.resolve_job_handling_unit(p_job_type, p_office_unit_id);
  end if;

  if v_role <> 'int_sysadmin' then
    if not (
      p_office_unit_id = any (private.my_handling_offices())
      or (v_handling_unit_id is not null and v_handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(p_office_unit_id);
    end if;
  end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Job created'), v_org_id);

  insert into survey.job (
    job_type, parent_job_id, ship_id, org_id, office_unit_id, handling_unit_id,
    job_status, description, location, staged_payload, created_by
  ) values (
    p_job_type, p_parent_job_id, v_ship_id, v_org_id, p_office_unit_id, v_handling_unit_id,
    'draft', left(p_description, 200), left(p_location, 100), p_staged_payload, private.uid()
  ) returning id into v_job_id;

  perform private.emit_event(
    'survey.job.created', 'success', 'survey_job', v_job_id, coalesce(v_handling_unit_id, p_office_unit_id),
    coalesce(nullif(btrim(p_reason), ''), 'Job created'),
    jsonb_build_object(
      'job_type', p_job_type,
      'parent_job_id', p_parent_job_id,
      'ship_id', v_ship_id,
      'org_id', v_org_id,
      'office_unit_id', p_office_unit_id,
      'handling_unit_id', v_handling_unit_id
    )
  );

  return v_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_review_submit(
    p_job_id uuid,
    p_expected_row_version integer,
    p_decision text,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_round_no int;
  v_changed int;
  v_lead_grade int;
  v_reviewer_grade int;
  v_action_kind text;
  v_target_id uuid;
  v_new_status text;
  v_old_ship_status text;
  v_created_finding_id uuid;
begin
  if p_decision not in ('approve', 'request_revision') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_decision = 'request_revision' and (p_notes is null or btrim(p_notes) = '') then
    raise exception 'review_notes_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status <> 'pending_review' then
    raise exception 'invalid_state_transition: job must be in pending_review' using errcode = '22023';
  end if;

  -- Four-eyes & co-participant SoD checks
  if v_job.reviewer_user_id is null or private.uid() <> v_job.reviewer_user_id then
    raise exception 'only_designated_reviewer_can_review' using errcode = '42501';
  end if;
  if v_job.lead_user_id = private.uid() then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = private.uid()
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.approve');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot approve manual_support' using errcode = '42501';
    end if;
    perform private.assert_authority('manual_support.approve');
  elsif v_job.job_type = 'pac' then
    perform private.assert_not_break_glass('pac.job.review');
    perform private.assert_authority('pac.job.review');
  else
    perform private.assert_not_break_glass('survey.job.review');
    perform private.assert_authority('survey.job.review');
  end if;

  -- Re-verify reviewer grade and active qualification at sign-off (ADR-0029 §3.4)
  v_lead_grade := private.user_active_grade(v_job.lead_user_id);
  v_reviewer_grade := private.user_active_grade(private.uid());
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, private.uid(), 'reviewer', v_lead_grade);

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = p_job_id;

  insert into survey.job_review (
    job_id, round_no, reviewer_user_id, decision, reason, notes, created_by
  ) values (
    p_job_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid()
  );

  if p_decision = 'request_revision' then
    update survey.job
       set job_status = 'executing',
           review_status = 'revision_requested',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.revision_requested', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
    return p_job_id;
  end if;

  -- Decision = 'approve'
  if v_job.job_type = 'manual_support' then
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;

    v_action_kind := coalesce(v_job.staged_payload ->> 'action_kind', '');
    if v_action_kind = 'ship_status_change' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      v_new_status := v_job.staged_payload ->> 'new_status';
      if v_target_id is null or v_new_status is null then
        raise exception 'invalid_staged_payload: ship_id and new_status required' using errcode = '22023';
      end if;
      if v_job.ship_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      select status into v_old_ship_status from fleet.ship where id = v_target_id for update;
      if not found then
        raise exception 'ship_not_found' using errcode = 'P0002';
      end if;
      perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      update fleet.ship
         set status = v_new_status,
             updated_by = private.uid()
       where id = v_target_id;
      perform private.emit_event(
        'fleet.ship.status_changed', 'success', 'ship', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('previous_status', v_old_ship_status, 'new_status', v_new_status, 'manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_issue' then
      v_target_id := coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id);
      if v_job.ship_id is not null and v_target_id is not null and v_target_id <> v_job.ship_id then
        raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
      end if;
      if v_target_id is not null then
        perform private.assert_ship_in_scope((select responsible_office_unit_id from fleet.ship where id = v_target_id));
      end if;
      insert into fleet.finding_comment (
        ship_id, org_id, finding_type, is_private, date_issued, place_issued,
        due_date, status, subject, body, regulatory_reference, severity,
        raised_by, created_by
      ) values (
        coalesce((v_job.staged_payload ->> 'ship_id')::uuid, v_job.ship_id),
        coalesce((v_job.staged_payload ->> 'org_id')::uuid, v_job.org_id),
        coalesce(v_job.staged_payload ->> 'finding_type', 'CO'),
        coalesce((v_job.staged_payload ->> 'is_private')::boolean, false),
        coalesce((v_job.staged_payload ->> 'date_issued')::date, current_date),
        v_job.staged_payload ->> 'place_issued',
        (v_job.staged_payload ->> 'due_date')::date,
        coalesce(v_job.staged_payload ->> 'status', 'A'),
        coalesce(v_job.staged_payload ->> 'subject', 'Manual-support finding'),
        coalesce(v_job.staged_payload ->> 'body', p_reason),
        v_job.staged_payload ->> 'regulatory_reference',
        v_job.staged_payload ->> 'severity',
        v_job.lead_user_id,
        private.uid()
      ) returning id into v_created_finding_id;
      perform private.emit_event(
        'fleet.finding.created', 'success', 'finding_comment', v_created_finding_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_update' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set subject = coalesce(v_job.staged_payload ->> 'subject', subject),
             body = coalesce(v_job.staged_payload ->> 'body', body),
             due_date = coalesce((v_job.staged_payload ->> 'due_date')::date, due_date),
             postponed_due_date = coalesce((v_job.staged_payload ->> 'postponed_due_date')::date, postponed_due_date),
             status = coalesce(v_job.staged_payload ->> 'status', status),
             regulatory_reference = coalesce(v_job.staged_payload ->> 'regulatory_reference', regulatory_reference),
             severity = coalesce(v_job.staged_payload ->> 'severity', severity),
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.updated', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_close' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      if v_target_id is null then
        raise exception 'invalid_staged_payload: finding_id required' using errcode = '22023';
      end if;
      if not exists (
        select 1 from fleet.finding_comment fc
         where fc.id = v_target_id
           and (v_job.ship_id is null or fc.ship_id = v_job.ship_id)
      ) then
        raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
      end if;
      if exists (select 1 from fleet.finding_comment fc where fc.id = v_target_id and fc.ship_id is not null) then
        perform private.assert_ship_in_scope((
          select s.responsible_office_unit_id
            from fleet.finding_comment fc
            join fleet.ship s on s.id = fc.ship_id
           where fc.id = v_target_id
        ));
      end if;
      update fleet.finding_comment
         set status = 'C',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.closed', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'finding_delete' then
      v_target_id := (v_job.staged_payload ->> 'finding_id')::uuid;
      update fleet.finding_comment
         set status = 'X',
             closed_by = private.uid(),
             closed_at = now(),
             closing_job_id = p_job_id,
             is_active = false,
             updated_by = private.uid()
       where id = v_target_id;
      if not found then
        raise exception 'finding_comment_not_found' using errcode = 'P0002';
      end if;
      perform private.emit_event(
        'fleet.finding.deleted', 'success', 'finding_comment', v_target_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
        jsonb_build_object('manual_support_job_id', p_job_id)
      );
    elsif v_action_kind = 'class_admission_final_entry' then
      declare
        v_adm_id uuid := (v_job.staged_payload ->> 'assessment_id')::uuid;
        v_adm survey.class_admission_assessment;
        v_ft_exp date := nullif(btrim(coalesce(v_job.staged_payload ->> 'full_term_expiry_date', '')), '')::date;
        v_upgrade_stat boolean := coalesce((v_job.staged_payload ->> 'upgrade_interim_statutory')::boolean, true);
        v_dec_basis text := coalesce(nullif(btrim(v_job.staged_payload ->> 'decision_basis'), ''), p_reason);
      begin
        if v_adm_id is null then
          raise exception 'invalid_staged_payload: assessment_id required' using errcode = '22023';
        end if;
        select * into v_adm from survey.class_admission_assessment where id = v_adm_id;
        if not found then
          raise exception 'class_admission_not_found' using errcode = 'P0002';
        end if;
        if v_job.ship_id is not null and v_adm.ship_id <> v_job.ship_id then
          raise exception 'staged_payload_ship_mismatch' using errcode = '22023';
        end if;

        perform set_config('mms.internal_ms_job_final_entry', '1', true);
        perform api.class_admission_decide(
          p_assessment_id => v_adm.id,
          p_decision => 'final_entry',
          p_effective_date => current_date,
          p_decision_basis => v_dec_basis,
          p_expected_version => v_adm.row_version,
          p_decision_document_id => null,
          p_full_term_expiry_date => v_ft_exp,
          p_upgrade_interim_statutory => v_upgrade_stat
        );
      end;
    else
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;

    update survey.job
       set job_status = 'completed',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'action_kind', v_action_kind, 'notes', p_notes)
    );
    perform private.emit_event(
      'survey.job.completed', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('job_type', 'manual_support', 'action_kind', v_action_kind)
    );
  else
    update survey.job
       set job_status = 'approved',
           review_status = 'approved',
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = p_job_id
       and row_version = p_expected_row_version;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'workflow_conflict' using errcode = '40001';
    end if;

    -- ADR-0039 (R3): breakdown crediting now executes atomically in private.post_released_report at release.

    perform private.emit_event(
      'survey.job.review_approved', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
      jsonb_build_object('round_no', v_round_no, 'notes', p_notes)
    );
  end if;

  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_submit_for_review(
    p_job_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_staged_payload jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_payload jsonb;
  v_action_kind text;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status not in ('assigned', 'executing') then
    raise exception 'invalid_state_transition: job must be assigned or executing' using errcode = '22023';
  end if;
  if v_job.reviewer_user_id is null or v_job.lead_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if private.uid() <> v_job.lead_user_id and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only lead or manager can submit for review' using errcode = '42501';
  end if;

  v_payload := coalesce(p_staged_payload, v_job.staged_payload);

  if v_job.job_type = 'manual_support' then
    perform private.assert_not_break_glass('manual_support.execute');
    if private.active_role() = 'int_sysadmin' then
      raise exception 'insufficient_privilege: sysadmin cannot execute manual_support' using errcode = '42501';
    end if;
    if v_payload is null then
      raise exception 'staged_payload_required' using errcode = '22023';
    end if;
    v_action_kind := v_payload ->> 'action_kind';
    if v_action_kind is null or v_action_kind not in (
      'ship_status_change', 'finding_issue', 'finding_update', 'finding_close', 'finding_delete', 'class_admission_final_entry'
    ) then
      raise exception 'invalid_manual_support_action_kind' using errcode = '22023';
    end if;
    -- Clean supporting document gate (ADR-0029 §2 / R-07: latest revision must be clean)
    if not exists (
      select 1
        from core.document d
       where d.entity_type = 'survey_job'
         and d.entity_id = p_job_id
         and d.status = 'active'
         and private.document_latest_version_clean(d.id)
    ) then
      raise exception 'clean_supporting_document_required' using errcode = '22023';
    end if;
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job
     set job_status = 'pending_review',
         review_status = 'pending',
         staged_payload = v_payload,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.submitted_for_review', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_type', v_job.job_type, 'reviewer_user_id', v_job.reviewer_user_id)
  );
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_applicability_activate(
    p_assessment_id uuid,
    p_idempotency_key text,
    p_reason text DEFAULT 'Activated approved vessel regulatory profile and synced obligations'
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
  v_cert fleet.certificate;
  v_cat record;
  v_existing_sa record;
  v_cycle_id uuid;
  v_obl_kind text;
  v_win record;
  v_sched_status text;
  v_sa_id uuid;
  v_has_periodic boolean;
  v_active_cert_codes text[] := '{}'::text[];
  v_created integer := 0;
  v_reused integer := 0;
  v_awaiting_cert integer := 0;
  v_deactivated integer := 0;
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
      'awaitingCertificate', 0,
      'deactivated', 0,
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
    -- Only track periodic obligations for delegated statutory certs or Class (CL)
    if v_dec.target_code <> 'CL' and coalesce(v_dec.delegation_route, 'not_delegated') = 'not_delegated' then
      v_skipped := v_skipped + 1;
      continue;
    end if;

    v_active_cert_codes := array_append(v_active_cert_codes, v_dec.target_code);

    -- Check whether this certificate type carries any periodic survey/audit obligations
    -- (Permanent/one-off certificates such as TM, AFS, EE do not own a 5-year survey cycle.)
    select exists (
      select 1
        from core.survey_audit_catalog c
       where c.certificate_type_code = v_dec.target_code
         and c.is_periodical is true
         and c.is_active is true
    ) into v_has_periodic;

    if not v_has_periodic then
      continue;
    end if;

    -- Locate the vessel's authoritative active certificate with a real expiry date.
    -- Per IMO HSSC (Res. A.1207(34)) & IACS UR Z7, survey cycles must anchor to real
    -- certificate expiry/anniversary dates—never to the applicability assessment date.
    select * into v_cert
      from fleet.certificate fc
     where fc.ship_id = v_ship.id
       and fc.cert_code = v_dec.target_code
       and fc.is_active is true
       and fc.expiry_date is not null
     order by case fc.validity_type when 'F' then 0 when 'I' then 1 else 2 end,
              fc.expiry_date desc,
              fc.created_at desc
     limit 1;

    if not found then
      -- No active certificate issued yet (newbuild / pre-TOCA / newly applicable):
      -- reuse any already-scheduled active obligation, otherwise await certificate issuance.
      for v_cat in
        select id
          from core.survey_audit_catalog
         where certificate_type_code = v_dec.target_code
           and is_periodical is true
           and is_active is true
         order by id
      loop
        select id, survey_cycle_id into v_existing_sa
          from fleet.survey_audit
         where ship_id = v_ship.id
           and survey_catalog_id = v_cat.id
           and is_active is true
         limit 1;

        if found then
          v_reused := v_reused + 1;
          update fleet.ship_applicability_decision
             set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_existing_sa.survey_cycle_id),
                 materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_existing_sa.id),
                 updated_by = private.uid()
           where id = v_dec.id;
        end if;
      end loop;

      v_awaiting_cert := v_awaiting_cert + 1;
      continue;
    end if;

    -- Delegate periodic cycle & obligation materialization to shared WS3 helper
    declare
      v_sync jsonb;
    begin
      v_sync := private.sync_certificate_survey_obligations(v_ship.id, v_cert.id, null, '{}'::text[]);
      v_created := v_created + coalesce((v_sync->>'created')::integer, 0);
      v_reused := v_reused + coalesce((v_sync->>'reused')::integer, 0);

      select sa.id, sa.survey_cycle_id into v_existing_sa
        from fleet.survey_audit sa
       where sa.ship_id = v_ship.id
         and sa.certificate_id = v_cert.id
         and sa.is_active is true
       order by sa.id
       limit 1;

      if found then
        update fleet.ship_applicability_decision
           set materialized_survey_cycle_id = coalesce(materialized_survey_cycle_id, v_existing_sa.survey_cycle_id),
               materialized_survey_audit_id = coalesce(materialized_survey_audit_id, v_existing_sa.id),
               updated_by = private.uid()
         where id = v_dec.id;
      end if;
    end;
  end loop;

  -- Delta reconciliation: deactivate un-ordered, un-commenced obligations for certificates
  -- evaluated in this assessment that are now NOT_APPLICABLE or not_delegated.
  update fleet.survey_audit sa
     set is_active = false,
         updated_by = private.uid()
   where sa.ship_id = v_ship.id
     and sa.is_active is true
     and sa.certificate_type_code is not null
     and not (sa.certificate_type_code = any(v_active_cert_codes))
     and sa.is_ordered is false
     and sa.commenced_date is null
     and sa.completed_for_cycle is false
     and exists (
       select 1
         from fleet.ship_applicability_decision d
        where d.assessment_id = p_assessment_id
          and d.target_kind = 'certificate'
          and d.target_code = sa.certificate_type_code
     );
  get diagnostics v_deactivated = row_count;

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
    jsonb_build_object(
      'assessment_id', p_assessment_id,
      'created', v_created,
      'reused', v_reused,
      'awaiting_certificate', v_awaiting_cert,
      'deactivated', v_deactivated,
      'skipped', v_skipped
    )
  );

  return jsonb_build_object(
    'assessmentId', p_assessment_id,
    'idempotentReplay', false,
    'created', v_created,
    'reused', v_reused,
    'awaitingCertificate', v_awaiting_cert,
    'deactivated', v_deactivated,
    'skipped', v_skipped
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
  if v_classed_by = private.own_society_code() then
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
  if v_field = 'classed_by' and v_society_code = private.own_society_code() then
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
  -- D1 extended: No inline approval bypass in Triage; linked class admission must be scope_approved first
  if exists (
    select 1
      from survey.class_admission_assessment a
     where a.survey_request_id = p_id
       and a.status not in ('scope_approved', 'interim_issued', 'final_entered')
  ) then
    raise exception 'admission_scope_approval_required_before_accept: linked class admission assessment must be approved via api.class_admission_approve_scope before accepting this survey request'
      using errcode = '22023';
  end if;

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

CREATE OR REPLACE FUNCTION survey_request_submit(
    p_id uuid,
    p_reason text DEFAULT 'Submitted for station triage'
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
  v_changed int;
  v_ship_name text;
  v_ship_imo text;
  v_org_name text;
  v_station_name text;
  v_survey_items jsonb;
begin
  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  -- Idempotent submit
  if v_req.status = 'submitted' then
    return p_id;
  end if;

  if v_req.status not in ('draft', 'clarification_requested') then
    raise exception 'invalid_state_transition: cannot submit from %', v_req.status using errcode = '22023';
  end if;

  if v_req.survey_types is null or cardinality(v_req.survey_types) = 0 then
    raise exception 'survey_types_required' using errcode = '22023';
  end if;

  -- G1: Strict Change-of-Flag validation when OCC-COF is in scope
  if v_req.ship_id is not null and (
    'OCC-COF' = any(coalesce(v_req.survey_types, '{}'::text[]))
    or exists (
      select 1
        from survey.survey_request_item sri
        join core.survey_audit_catalog c on c.id = sri.survey_catalog_id
       where sri.survey_request_id = p_id
         and c.code = 'OCC-COF'
    )
  ) then
    declare
      v_ship_flag varchar(3);
      v_adm_cof survey.class_admission_assessment;
      v_flag_ok boolean := false;
    begin
      select s.flag_code into v_ship_flag from fleet.ship s where s.id = v_req.ship_id;
      select * into v_adm_cof from survey.class_admission_assessment where survey_request_id = p_id;
      if not found or nullif(upper(btrim(coalesce(v_adm_cof.proposed_flag_code, ''))), '') is null
         or upper(btrim(v_adm_cof.proposed_flag_code)) = upper(btrim(coalesce(v_ship_flag, ''))) then
        raise exception 'cof_proposed_flag_required: Change-of-Flag (OCC-COF) requires a distinct proposed_flag_code different from current ship flag %',
          coalesce(v_ship_flag, '(none)')
          using errcode = '22023';
      end if;
      if upper(btrim(coalesce(v_adm_cof.previous_flag_code, ''))) <> upper(btrim(coalesce(v_ship_flag, ''))) then
        raise exception 'cof_previous_flag_mismatch: assessment previous_flag_code % does not match current ship flag %',
          coalesce(v_adm_cof.previous_flag_code, '(none)'), coalesce(v_ship_flag, '(none)')
          using errcode = '22023';
      end if;
      select exists (
        select 1 from core.flag f
         where f.code = upper(btrim(v_adm_cof.proposed_flag_code))
           and coalesce(f.is_active, true) is true
      ) into v_flag_ok;
      if not v_flag_ok then
        raise exception 'cof_invalid_proposed_flag: proposed flag % is not an active flag in core.flag',
          v_adm_cof.proposed_flag_code
          using errcode = '22023';
      end if;
    end;
  end if;

  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = 'submitted',
         updated_by = private.uid()
   where id = p_id
     and status in ('draft', 'clarification_requested');
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.submitted', 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'status', 'submitted')
  );

  if coalesce(cardinality(v_req.additional_emails), 0) > 0 then
    if v_req.ship_id is not null then
      select s.name, s.imo_number
        into v_ship_name, v_ship_imo
        from fleet.ship s
       where s.id = v_req.ship_id;
    end if;

    select o.name
      into v_org_name
      from party.organization o
     where o.id = v_req.org_id;

    v_station_name := private.org_unit_name(v_req.office_unit_id);

    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'code', st.code,
          'name', cat.name,
          'description', cat.description
        )
        order by st.ord
      ),
      '[]'::jsonb
    )
      into v_survey_items
      from unnest(v_req.survey_types) with ordinality as st(code, ord)
      left join core.survey_audit_catalog cat on cat.code = st.code;

    insert into core.outbox (kind, payload, status, enqueued_by)
    select
      'survey_request_submitted_email',
      jsonb_build_object(
        'request_id', p_id,
        'request_no', v_req.request_no,
        'request_kind', v_req.request_kind,
        'recipient', rec.email,
        'is_resubmission', (v_req.status = 'clarification_requested'),
        'ship_name', v_ship_name,
        'ship_imo_number', v_ship_imo,
        'org_name', v_org_name,
        'station_name', v_station_name,
        'port_name', v_req.port_name,
        'port_country', v_req.port_country,
        'port_code', v_req.port_code,
        'estimated_arrival', v_req.estimated_arrival,
        'estimated_departure', v_req.estimated_departure,
        'survey_types', to_jsonb(v_req.survey_types),
        'survey_items', v_survey_items,
        'scope_description', v_req.scope_description,
        'agent_contact', v_req.agent_contact,
        'reason', p_reason
      ),
      'pending',
      private.uid()
    from unnest(v_req.additional_emails) with ordinality as rec(email, ord)
    order by rec.ord;
  end if;

  return p_id;
end;
$$;

GRANT EXECUTE ON FUNCTION class_admission_create_final_entry_ms_job(p_assessment_id uuid, p_full_term_expiry_date date, p_upgrade_interim_statutory boolean, p_description text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_create_final_entry_ms_job(p_assessment_id uuid, p_full_term_expiry_date date, p_upgrade_interim_statutory boolean, p_description text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_create_final_entry_ms_job(p_assessment_id uuid, p_full_term_expiry_date date, p_upgrade_interim_statutory boolean, p_description text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_create_survey_request(p_assessment_id uuid, p_port_name text, p_requested_date date, p_scope_description text, p_auto_accept boolean, p_idempotency_key text, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_create_survey_request(p_assessment_id uuid, p_port_name text, p_requested_date date, p_scope_description text, p_auto_accept boolean, p_idempotency_key text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid, p_full_term_expiry_date date, p_upgrade_interim_statutory boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_decide(p_assessment_id uuid, p_decision text, p_effective_date date, p_decision_basis text, p_expected_version integer, p_decision_document_id uuid, p_full_term_expiry_date date, p_upgrade_interim_statutory boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION class_admission_gate_status(p_job_report_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_delete(p_prior_survey_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_delete(p_prior_survey_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_delete(p_prior_survey_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_delete(p_prior_survey_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_delete(p_prior_survey_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_upsert(p_report_id uuid, p_survey_catalog_id integer, p_last_held_date date, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_upsert(p_report_id uuid, p_survey_catalog_id integer, p_last_held_date date, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_upsert(p_report_id uuid, p_survey_catalog_id integer, p_last_held_date date, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_upsert(p_report_id uuid, p_survey_catalog_id integer, p_last_held_date date, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_prior_survey_upsert(p_report_id uuid, p_survey_catalog_id integer, p_last_held_date date, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_flag_change_effect(p_assessment_id uuid, p_effective_date date, p_registry_evidence_doc_id uuid, p_expected_version integer, p_remarks text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_flag_change_effect(p_assessment_id uuid, p_effective_date date, p_registry_evidence_doc_id uuid, p_expected_version integer, p_remarks text) TO int_manager;

GRANT SELECT ON TABLE class_admission_assessments TO int_auditor;

GRANT SELECT ON TABLE class_admission_assessments TO int_compliance;

GRANT SELECT ON TABLE class_admission_assessments TO int_coordinator;

GRANT SELECT ON TABLE class_admission_assessments TO int_manager;

GRANT SELECT ON TABLE class_admission_assessments TO int_surveyor;

GRANT SELECT ON TABLE class_admission_assessments TO int_viewer;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_auditor;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_compliance;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_coordinator;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_finance;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_hr;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_manager;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_surveyor;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_sysadmin;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_training;

GRANT SELECT ON TABLE job_report_prior_surveys TO int_viewer;

GRANT SELECT ON TABLE ship_flag_history TO ext_user;

GRANT SELECT ON TABLE ship_flag_history TO int_auditor;

GRANT SELECT ON TABLE ship_flag_history TO int_compliance;

GRANT SELECT ON TABLE ship_flag_history TO int_coordinator;

GRANT SELECT ON TABLE ship_flag_history TO int_finance;

GRANT SELECT ON TABLE ship_flag_history TO int_hr;

GRANT SELECT ON TABLE ship_flag_history TO int_manager;

GRANT SELECT ON TABLE ship_flag_history TO int_surveyor;

GRANT SELECT ON TABLE ship_flag_history TO int_sysadmin;

GRANT SELECT ON TABLE ship_flag_history TO int_training;

GRANT SELECT ON TABLE ship_flag_history TO int_viewer;

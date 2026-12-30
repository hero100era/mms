-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

GRANT EXECUTE ON FUNCTION check_personnel_flag_authorization(p_personnel_user_id uuid, p_flag_code text, p_effective_at timestamp with time zone) TO PUBLIC;

DROP FUNCTION IF EXISTS check_personnel_flag_authorization(uuid, text, timestamptz);

CREATE OR REPLACE FUNCTION check_personnel_flag_authorization(
    p_personnel_user_id uuid,
    p_flag_code text,
    p_effective_at timestamptz,
    p_scope_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

REVOKE EXECUTE ON FUNCTION check_personnel_flag_authorization(p_personnel_user_id uuid, p_flag_code text, p_effective_at timestamp with time zone, p_scope_code text) FROM PUBLIC;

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
      and coalesce(v_cl.internal_category, 'ST') <> 'CL'
      and v_cl.action_code not in ('W', 'REG')
      and exists (
        select 1
          from core.certificate_type ct
         where ct.code = v_cl.cert_code
           and ct.is_statutory is true
      )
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

CREATE OR REPLACE FUNCTION resolve_plan_authorization(
    p_ship_id uuid,
    p_plan_type_code text,
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION resolve_survey_authorization(
    p_ship_id uuid,
    p_survey_catalog_id integer,
    p_effective_at timestamptz DEFAULT now(),
    p_personnel_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION user_has_flag_authorization(
    p_user_id uuid,
    p_flag_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.flag_authorization fa
     where fa.user_id = p_user_id
       and fa.authority_kind = 'flag_state'
       and fa.flag_code = upper(trim(p_flag_code))
       and fa.status = 'active'
       and fa.revoked_at is null
       and fa.valid @> now()
  );
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE certificate_type ADD COLUMN is_statutory boolean DEFAULT true NOT NULL;

ALTER TABLE plan_approval_type DROP CONSTRAINT plan_approval_type_category_check;

ALTER TABLE core.plan_approval_type
ADD CONSTRAINT plan_approval_type_category_check CHECK (category IN ('stability'::text, 'fire_safety'::text, 'lsa'::text, 'pollution'::text, 'security'::text, 'cargo'::text, 'structural'::text, 'energy_efficiency'::text, 'cyber_resilience'::text, 'other'::text)) NOT VALID;

ALTER TABLE core.plan_approval_type VALIDATE CONSTRAINT plan_approval_type_category_check;

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

ALTER TABLE flag_authorization
ADD COLUMN authority_kind text DEFAULT 'flag_state' NOT NULL CONSTRAINT flag_authorization_authority_kind_ck CHECK (authority_kind IN ('flag_state'::text, 'notified_body'::text, 'approved_body'::text));

ALTER TABLE flag_authorization ADD COLUMN suspended_at timestamptz;

ALTER TABLE flag_authorization
ADD COLUMN suspended_by uuid CONSTRAINT flag_authorization_suspended_by_fk REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD COLUMN suspend_reason text CONSTRAINT flag_authorization_suspend_reason_ck CHECK (suspend_reason IS NULL OR length(TRIM(BOTH FROM suspend_reason)) >= 3);

ALTER TABLE qual.flag_authorization
ADD CONSTRAINT flag_authorization_suspended_by_ck CHECK (suspended_by IS NULL OR suspended_by <> user_id) NOT VALID;

ALTER TABLE qual.flag_authorization VALIDATE CONSTRAINT flag_authorization_suspended_by_ck;

ALTER TABLE qual.flag_authorization
ADD CONSTRAINT flag_authorization_suspension_ck CHECK ((suspended_at IS NULL) = (suspended_by IS NULL) AND (suspended_at IS NULL) = (suspend_reason IS NULL)) NOT VALID;

ALTER TABLE qual.flag_authorization VALIDATE CONSTRAINT flag_authorization_suspension_ck;

ALTER TABLE flag_authorization DROP CONSTRAINT flag_authorization_flag_ck;

ALTER TABLE qual.flag_authorization
ADD CONSTRAINT flag_authorization_flag_ck CHECK (authority_kind = 'flag_state'::text AND flag_code ~ '^[A-Z]{2,3}$'::text OR (authority_kind IN ('notified_body'::text, 'approved_body'::text)) AND flag_code ~ '^[A-Z][A-Z0-9_]{1,15}$'::text) NOT VALID;

ALTER TABLE qual.flag_authorization VALIDATE CONSTRAINT flag_authorization_flag_ck;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) FROM int_hr;

DROP FUNCTION IF EXISTS flag_authorization_grant(uuid, text, text[], timestamptz, timestamptz, text);

CREATE OR REPLACE FUNCTION flag_authorization_grant(
    p_user_id uuid,
    p_authority_kind text,
    p_flag_code text,
    p_scope_codes text[] DEFAULT '{}',
    p_valid_from timestamptz DEFAULT now(),
    p_valid_until timestamptz DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_authority_kind text := lower(trim(coalesce(p_authority_kind, '')));
  v_flag text := upper(trim(coalesce(p_flag_code, '')));
  v_scopes text[];
  v_unknown_scope text;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_target_unit uuid;
  v_id uuid;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if v_authority_kind not in ('flag_state', 'notified_body', 'approved_body') then
    raise exception 'invalid_authority_kind' using errcode = '22023';
  end if;

  if v_authority_kind = 'flag_state' then
    if v_flag !~ '^[A-Z]{2,3}$'
       or not exists (select 1 from core.flag f where f.code = v_flag and f.is_active is true) then
      raise exception 'invalid_flag_code' using errcode = '22023';
    end if;
  elsif v_authority_kind = 'notified_body' then
    if v_flag <> 'EU_MED' and v_flag !~ '^EU_MED_[0-9]{4}$' then
      raise exception 'invalid_flag_code' using errcode = '22023';
    end if;
  elsif v_authority_kind = 'approved_body' then
    if v_flag <> 'UK_MER' and v_flag !~ '^UK_MER_[0-9]{4}$' then
      raise exception 'invalid_flag_code' using errcode = '22023';
    end if;
  end if;

  select coalesce(array_agg(distinct s order by s), '{}'::text[])
    into v_scopes
    from unnest(coalesce(p_scope_codes, '{}'::text[])) as raw(val)
    cross join lateral (select upper(trim(raw.val)) as s) norm
   where s <> '';

  select s
    into v_unknown_scope
    from unnest(v_scopes) as s
   where not exists (
     select 1 from qual.matrix_row mr where mr.code = s and mr.active is true
   )
   limit 1;

  if v_unknown_scope is not null then
    raise exception 'invalid_scope_code: unknown or inactive qualification scope %', v_unknown_scope using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  insert into qual.flag_authorization (
    user_id, authority_kind, flag_code, scope_codes, status, valid, granted_by, grant_reason
  ) values (
    p_user_id,
    v_authority_kind,
    v_flag,
    v_scopes,
    'active',
    tstzrange(v_valid_from, p_valid_until),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.flag.granted', 'success', 'flag_authorization', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', p_user_id, 'authority_kind', v_authority_kind, 'flag_code', v_flag, 'scope_codes', v_scopes)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_authorization_reinstate(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_row qual.flag_authorization;
  v_target_unit uuid;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);
  perform private.assert_authority('qual.grant');

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from qual.flag_authorization where id = p_id for update;
  if not found then
    raise exception 'flag_authorization_not_found' using errcode = 'P0002';
  end if;

  if v_row.user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if v_row.revoked_at is not null or v_row.status <> 'suspended' then
    raise exception 'flag_authorization_not_suspended' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_row.user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  update qual.flag_authorization
     set status = 'active',
         suspended_at = null,
         suspended_by = null,
         suspend_reason = null
   where id = p_id;

  perform private.emit_event(
    'qual.flag.reinstated', 'success', 'flag_authorization', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', v_row.user_id, 'authority_kind', v_row.authority_kind, 'flag_code', v_row.flag_code)
  );
end;
$$;

CREATE OR REPLACE FUNCTION flag_authorization_suspend(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_row qual.flag_authorization;
  v_target_unit uuid;
begin
  perform private.assert_role_in(array['int_hr', 'int_compliance', 'int_training']);
  perform private.assert_authority('qual.revoke');

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from qual.flag_authorization where id = p_id for update;
  if not found then
    raise exception 'flag_authorization_not_found' using errcode = 'P0002';
  end if;

  if v_row.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  if v_row.revoked_at is not null or v_row.status <> 'active' then
    raise exception 'flag_authorization_not_active' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_row.user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  update qual.flag_authorization
     set status = 'suspended',
         suspended_at = now(),
         suspended_by = private.uid(),
         suspend_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.flag.suspended', 'success', 'flag_authorization', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', v_row.user_id, 'authority_kind', v_row.authority_kind, 'flag_code', v_row.flag_code)
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_authority_kind text, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_authorization_reinstate(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_authorization_suspend(p_id uuid, p_reason text) FROM PUBLIC;

DROP VIEW IF EXISTS flag_authorizations RESTRICT;

CREATE OR REPLACE VIEW flag_authorizations WITH (security_invoker=true) AS
 SELECT fa.id,
    fa.user_id,
    private.user_display_name(fa.user_id) AS user_name,
    fa.authority_kind,
    fa.flag_code,
        CASE
            WHEN fa.authority_kind = 'flag_state'::text THEN f.fullname
            WHEN fa.authority_kind = 'notified_body'::text THEN 'EU Marine Equipment Directive (Notified Body)'::character varying
            WHEN fa.authority_kind = 'approved_body'::text THEN 'UK Marine Equipment Regulations (Approved Body)'::character varying
            ELSE NULL::character varying
        END AS flag_name,
    fa.scope_codes,
    fa.status,
    lower(fa.valid) AS valid_from,
    upper(fa.valid) AS valid_until,
    fa.granted_by,
    private.user_display_name(fa.granted_by) AS granted_by_name,
    fa.grant_reason,
    fa.suspended_at,
    fa.suspended_by,
    fa.suspend_reason,
    fa.revoked_at,
    fa.revoked_by,
    fa.revoke_reason,
    fa.status = 'active'::text AND fa.revoked_at IS NULL AND fa.valid @> now() AS is_currently_active,
    fa.created_at
   FROM qual.flag_authorization fa
     LEFT JOIN core.flag f ON fa.authority_kind = 'flag_state'::text AND f.code::text = fa.flag_code;

CREATE OR REPLACE VIEW certificate_types WITH (security_invoker=true) AS
 SELECT code,
    description,
    convention_code,
    flag_code,
    is_statutory
   FROM core.certificate_type
  ORDER BY flag_code NULLS FIRST, description, code;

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
      coalesce(bool_or((r.code like 'PA_%' or r.code = 'PLAN_APP') and sme.level in ('Q', 'L')), false) as has_plan_approve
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
    select s.type_iacs, s.type_mms
      from fleet.ship s
     where s.id = v_job.ship_id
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
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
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
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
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
        when v_job.job_type in ('survey', 'newbuilding', 'audit', 'pac')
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
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and (coalesce(ap.grade, 2) <= 1 or coalesce(aq.has_plan_approve, false))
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
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and coalesce(aq.has_plan_approve, false)
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then coalesce(aq.has_plan_approve, false)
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

CREATE OR REPLACE FUNCTION staff_competency_dossier(
    p_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_staff jsonb;
  v_quals jsonb;
  v_flags jsonb;
  v_training jsonb;
  v_practical jsonb;
  v_monitoring jsonb;
  v_matrix jsonb;
begin
  if v_uid <> p_user_id
     and v_role not in ('int_hr', 'int_training', 'int_compliance', 'int_sysadmin')
     and not (v_role = 'int_manager' and p_user_id in (select private.my_reports())) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status,
    'job_title', jt.label_en,
    'job_family', sp.job_family,
    'grade', jt.grade,
    'unit_code', ou.code,
    'unit_name', ou.name
  )
  into v_staff
  from iam.app_user u
  left join lateral (
    select sp1.job_title_code, sp1.job_family, sp1.unit_id
      from iam.staff_position sp1
     where sp1.user_id = u.id and sp1.valid @> now()
     order by lower(sp1.valid) desc
     limit 1
  ) sp on true
  left join iam.job_title jt on jt.code = sp.job_title_code
  left join core.org_unit ou on ou.id = sp.unit_id
  where u.id = p_user_id and u.kind = 'internal';

  if v_staff is null then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', sme.id,
    'qualification_code', sme.row_code || ':' || sme.col_code || ' (' || sme.level || ')',
    'qualification_name', r.label || ' — ' || coalesce(c.group_label || ' ', '') || coalesce(c.label, sme.col_code),
    'category', r.section,
    'status', sme.status,
    'valid_from', lower(sme.valid),
    'valid_until', upper(sme.valid),
    'vessel_type_codes', r.vessel_type_iacs_codes,
    'flag_codes', '{}'::text[],
    'granted_by_name', private.user_display_name(sme.granted_by),
    'grant_reason', sme.grant_reason,
    'is_currently_active', (sme.status = 'active' and sme.revoked_at is null and sme.valid @> now())
  ) order by sme.created_at desc), '[]'::jsonb)
  into v_quals
  from qual.staff_matrix_entry sme
  join qual.matrix_row r on r.code = sme.row_code
  left join qual.matrix_column c on c.section = r.section and c.code = sme.col_code
  where sme.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', fa.id,
    'authority_kind', fa.authority_kind,
    'flag_code', fa.flag_code,
    'scope_codes', fa.scope_codes,
    'status', fa.status,
    'valid_from', lower(fa.valid),
    'valid_until', upper(fa.valid),
    'granted_by_name', private.user_display_name(fa.granted_by),
    'grant_reason', fa.grant_reason,
    'is_currently_active', (fa.status = 'active' and fa.revoked_at is null and fa.valid @> now())
  ) order by fa.flag_code, fa.created_at desc), '[]'::jsonb)
  into v_flags
  from qual.flag_authorization fa
  where fa.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', tr.id,
    'course_code', tc.code,
    'course_title', tc.title,
    'training_kind', tc.training_kind,
    'provider_name', tr.provider_name,
    'completed_on', tr.completed_on,
    'valid_until', tr.valid_until,
    'duration_hours', tr.duration_hours,
    'exam_score', tr.exam_score,
    'passed', tr.passed,
    'status', tr.status,
    'verified_by_name', case when tr.verified_by is not null then private.user_display_name(tr.verified_by) else null end,
    'verified_at', tr.verified_at
  ) order by tr.completed_on desc), '[]'::jsonb)
  into v_training
  from qual.staff_training_record tr
  join qual.training_course tc on tc.id = tr.course_id
  where tr.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', ptl.id,
    'activity_kind', ptl.activity_kind,
    'activity_ref', ptl.activity_ref,
    'job_description', j.description,
    'qualification_code', coalesce(ptl.matrix_row_code, ptl.qualification_code),
    'qualification_name', coalesce(mr.label, ptl.matrix_row_code, ptl.qualification_code),
    'activity_date', ptl.activity_date,
    'vessel_type_code', ptl.vessel_type_code,
    'role_performed', ptl.role_performed,
    'competency_rating', ptl.competency_rating,
    'mentor_name', private.user_display_name(ptl.mentor_user_id),
    'signed_off_at', ptl.signed_off_at,
    'signed_off_by_name', case when ptl.signed_off_by is not null then private.user_display_name(ptl.signed_off_by) else null end,
    'remarks', ptl.remarks
  ) order by ptl.activity_date desc), '[]'::jsonb)
  into v_practical
  from qual.practical_training_log ptl
  left join qual.matrix_row mr on mr.code = coalesce(ptl.matrix_row_code, ptl.qualification_code)
  left join survey.job j on j.id = ptl.job_id
  where ptl.trainee_user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', mr.id,
    'job_description', j.description,
    'qualification_code', mr.qualification_code,
    'monitoring_date', mr.monitoring_date,
    'monitoring_kind', mr.monitoring_kind,
    'outcome', mr.outcome,
    'next_monitoring_due', mr.next_monitoring_due,
    'monitor_name', private.user_display_name(mr.monitor_user_id),
    'findings_summary', mr.findings_summary,
    'corrective_action', mr.corrective_action,
    'eval_safety_awareness', mr.eval_safety_awareness,
    'eval_requirements_application', mr.eval_requirements_application,
    'eval_technical_capability', mr.eval_technical_capability,
    'eval_related_requirements', mr.eval_related_requirements,
    'eval_reporting_communication', mr.eval_reporting_communication,
    'conclusion_capability', mr.conclusion_capability,
    'conclusion_improvements', mr.conclusion_improvements,
    'conclusion_recommended_training', mr.conclusion_recommended_training
  ) order by mr.monitoring_date desc), '[]'::jsonb)
  into v_monitoring
  from qual.activity_monitoring_record mr
  left join survey.job j on j.id = mr.job_id
  where mr.monitored_user_id = p_user_id;

  v_matrix := jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', r.code,
        'section', r.section,
        'label', r.label,
        'description', r.description,
        'sort_order', r.sort_order,
        'certificate_type_code', r.certificate_type_code,
        'reverification_months', r.reverification_months
      ) order by r.section, r.sort_order, r.code)
      from qual.matrix_row r
      where r.active
    ), '[]'::jsonb),
    'columns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'section', c.section,
        'code', c.code,
        'group_label', c.group_label,
        'label', c.label,
        'sort_order', c.sort_order
      ) order by c.section, c.sort_order, c.code)
      from qual.matrix_column c
    ), '[]'::jsonb),
    'cellRules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', cr.row_code,
        'section', cr.section,
        'col_code', cr.col_code,
        'is_applicable', cr.is_applicable,
        'min_practical_count', cr.min_practical_count,
        'note', cr.note
      ))
      from qual.matrix_cell_rule cr
    ), '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'row_code', e.row_code,
        'col_code', e.col_code,
        'level', e.level,
        'status', e.status,
        'valid_from', lower(e.valid),
        'valid_until', upper(e.valid),
        'basis_type', e.basis_type,
        'evidence_note', e.evidence_note,
        'granted_by_name', private.user_display_name(e.granted_by),
        'grant_reason', e.grant_reason
      ) order by e.row_code, e.col_code)
      from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
    ), '[]'::jsonb)
  );

  return jsonb_build_object(
    'generated_at', now(),
    'staff', v_staff,
    'profile', coalesce((
      select jsonb_build_object(
        'is_exclusive', cp.is_exclusive,
        'staff_category', cp.staff_category,
        'education_pathway', cp.education_pathway,
        'radio_4b_verified', cp.radio_4b_verified,
        'academic_qualification', cp.academic_qualification,
        'prior_maritime_years', cp.prior_maritime_years,
        'prior_ro_name', cp.prior_ro_name,
        'english_proficiency_verified', cp.english_proficiency_verified,
        'english_proficiency_note', cp.english_proficiency_note,
        'entry_verified_at', cp.entry_verified_at,
        'is_authorized_trainer', cp.is_authorized_trainer,
        'is_authorized_tutor', cp.is_authorized_tutor,
        'is_authorized_monitor', cp.is_authorized_monitor,
        'monitoring_interval_months', cp.monitoring_interval_months,
        'grace_period_months', cp.grace_period_months
      )
      from qual.staff_competency_profile cp
      where cp.user_id = p_user_id
    ), jsonb_build_object(
      'is_exclusive', true,
      'staff_category', 'surveyor',
      'education_pathway', null,
      'radio_4b_verified', false,
      'english_proficiency_verified', false,
      'monitoring_interval_months', 24,
      'grace_period_months', 3,
      'is_authorized_trainer', false,
      'is_authorized_tutor', false,
      'is_authorized_monitor', false
    )),
    'qualifications', v_quals,
    'flagAuthorizations', v_flags,
    'trainingRecords', v_training,
    'practicalLogs', v_practical,
    'monitoringRecords', v_monitoring,
    'matrix', v_matrix,
    'trainingPlans', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', tp.id,
        'title', tp.title,
        'plan_kind', tp.plan_kind,
        'status', tp.status,
        'target_completion_date', tp.target_completion_date,
        'assigned_tutor_name', case when tp.assigned_tutor_id is not null then private.user_display_name(tp.assigned_tutor_id) else null end,
        'completed_at', tp.completed_at
      ) order by tp.created_at desc)
      from qual.training_plan tp
      where tp.user_id = p_user_id
    ), '[]'::jsonb),
    'courseEnrollments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sce.id,
        'course_code', sce.course_code,
        'course_title', tc.title,
        'enrollment_reason', sce.enrollment_reason,
        'due_date', sce.due_date,
        'grace_until', sce.grace_until,
        'status', sce.status,
        'completed_at', sce.completed_at
      ) order by sce.due_date nulls last, sce.created_at desc)
      from qual.staff_course_enrollment sce
      join qual.training_course tc on tc.code = sce.course_code
      where sce.user_id = p_user_id
    ), '[]'::jsonb),
    'remedialCases', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', rc.id,
        'source_type', rc.source_type,
        'affected_row_codes', rc.affected_row_codes,
        'status', rc.status,
        'reason', rc.reason,
        'opened_by_role', rc.opened_by_role,
        'created_at', rc.created_at,
        'closed_at', rc.closed_at
      ) order by rc.created_at desc)
      from qual.remedial_case rc
      where rc.user_id = p_user_id
    ), '[]'::jsonb),
    'moduleEnrollments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sme.id,
        'plan_id', sme.plan_id,
        'module_code', sme.module_code,
        'module_type', m.module_type,
        'title', m.title,
        'status', sme.status,
        'exam_date', sme.exam_date,
        'exam_score', sme.exam_score,
        'exam_method', sme.exam_method,
        'attempt_count', sme.attempt_count,
        'retraining_required', sme.retraining_required,
        'is_plan_addition', sme.is_plan_addition,
        'addition_reason', sme.addition_reason,
        'examined_by_name', case when sme.examined_by is not null then private.user_display_name(sme.examined_by) else null end,
        'examined_at', sme.examined_at,
        'tutor_confirmed_by_name', case when sme.tutor_confirmed_by is not null then private.user_display_name(sme.tutor_confirmed_by) else null end,
        'tutor_confirmed_at', sme.tutor_confirmed_at,
        'exemption_reason', sme.exemption_reason
      ) order by coalesce(sme.examined_at, sme.tutor_confirmed_at, sme.created_at) desc)
      from qual.staff_module_enrollment sme
      join qual.training_module m on m.code = sme.module_code
      where sme.user_id = p_user_id
    ), '[]'::jsonb),
    'positionHistory', coalesce((
      select jsonb_agg(jsonb_build_object(
        'job_title', jt.label_en,
        'job_family', sp.job_family,
        'grade', jt.grade,
        'unit_code', ou.code,
        'unit_name', ou.name,
        'valid_from', lower(sp.valid),
        'valid_until', upper(sp.valid),
        'is_current', (sp.valid @> now())
      ) order by lower(sp.valid) desc)
      from iam.staff_position sp
      left join iam.job_title jt on jt.code = sp.job_title_code
      left join core.org_unit ou on ou.id = sp.unit_id
      where sp.user_id = p_user_id
    ), '[]'::jsonb),
    'annualReviews', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', apr.id,
        'review_year', apr.review_year,
        'review_date', apr.review_date,
        'reviewer_name', private.user_display_name(apr.reviewer_id),
        'qualifications_maintained', apr.qualifications_maintained,
        'monitoring_evaluated', apr.monitoring_evaluated,
        'training_needs_notes', apr.training_needs_notes,
        'outcome', apr.outcome,
        'remarks', apr.remarks
      ) order by apr.review_year desc)
      from qual.annual_performance_review apr
      where apr.user_id = p_user_id
    ), '[]'::jsonb)
  );
end;
$$;

GRANT EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_authority_kind text, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_authority_kind text, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION flag_authorization_reinstate(p_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_authorization_reinstate(p_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION flag_authorization_suspend(p_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_authorization_suspend(p_id uuid, p_reason text) TO int_hr;

GRANT SELECT ON TABLE flag_authorizations TO int_auditor;

GRANT SELECT ON TABLE flag_authorizations TO int_compliance;

GRANT SELECT ON TABLE flag_authorizations TO int_coordinator;

GRANT SELECT ON TABLE flag_authorizations TO int_finance;

GRANT SELECT ON TABLE flag_authorizations TO int_hr;

GRANT SELECT ON TABLE flag_authorizations TO int_manager;

GRANT SELECT ON TABLE flag_authorizations TO int_surveyor;

GRANT SELECT ON TABLE flag_authorizations TO int_sysadmin;

GRANT SELECT ON TABLE flag_authorizations TO int_training;

GRANT SELECT ON TABLE flag_authorizations TO int_viewer;

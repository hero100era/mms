-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
        insert into fleet.certificate (
          certificate_no, version, ship_id, org_id, certificate_template_code,
          status, issuing_society_code, cert_code, validity_type, category,
          internal_category, description, issue_date, expiry_date, extended_date,
          mlc_declaration_date, mlc_declaration_place, doc_administration,
          cert_document_id, draft_document_id,
          document_outcome_code, delegation_evaluation_id, flag_code_at_issuance,
          utn, place_of_issue, form_data, data_snapshot,
          pdf_sha256, signed_at, signer_subject, signature_level,
          is_active, created_by, updated_by
        ) values (
          v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
          'V', 'MMS', v_cl.cert_code, v_cl.validity_type, v_cl.category,
          v_cl.internal_category, v_cl.description, coalesce(v_cl.issued_onboard_at::date, v_done_date),
          v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
          v_cl.mlc_declaration_place, v_cl.doc_administration,
          v_cl.cert_document_id, v_cl.draft_document_id,
          case when v_is_statutory then v_flag_eval->>'document_outcome_code' else null end,
          v_eval_id,
          case when v_is_statutory then v_flag_eval->>'flag_code' else null end,
          v_cl.utn, v_cl.place_of_issue, coalesce(v_cl.form_data, '{}'::jsonb), v_cl.data_snapshot,
          v_cl.pdf_sha256, v_cl.signed_at, v_cl.signer_subject, v_cl.signature_level,
          true, private.uid(), private.uid()
        ) returning id into v_new_cert_id;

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
        'onboardLockedAt', sl.onboard_locked_at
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
        'postedReportId', fl.posted_report_id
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
        'postedReportId', fl.posted_report_id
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
        'certificateTemplateCode', cl.certificate_template_code,
        'formData', cl.form_data,
        'utn', cl.utn,
        'placeOfIssue', cl.place_of_issue,
        'pdfSha256', cl.pdf_sha256,
        'signedAt', cl.signed_at,
        'signerSubject', cl.signer_subject,
        'signatureLevel', cl.signature_level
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
    ), '[]'::jsonb)
  );
end;
$$;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

ALTER TABLE certificate_template DROP COLUMN file_path_xml;

ALTER TABLE certificate_template DROP COLUMN file_path_html;

ALTER TABLE certificate_template DROP COLUMN file_path_pdf;

ALTER TABLE certificate_template
ADD COLUMN flag_code varchar(3) CONSTRAINT certificate_template_flag_code_fkey REFERENCES flag (code);

ALTER TABLE certificate_template
ADD COLUMN document_outcome_code text CONSTRAINT certificate_template_doc_outcome_fk REFERENCES certificate_document_outcome (code);

ALTER TABLE certificate_template
ADD COLUMN status text DEFAULT 'draft' NOT NULL CONSTRAINT certificate_template_status_ck CHECK (status IN ('draft'::text, 'published'::text, 'retired'::text));

ALTER TABLE certificate_template ADD COLUMN rml_content text;

ALTER TABLE certificate_template ADD COLUMN rml_sha256 text;

ALTER TABLE certificate_template
ADD COLUMN field_schema jsonb DEFAULT '[]' NOT NULL CONSTRAINT certificate_template_field_schema_ck CHECK (jsonb_typeof(field_schema) = 'array'::text);

ALTER TABLE certificate_template
ADD COLUMN parent_template_code varchar(32) CONSTRAINT certificate_template_parent_template_code_fkey REFERENCES certificate_template (code) ON DELETE SET NULL;

ALTER TABLE certificate_template ADD COLUMN published_at timestamptz;

ALTER TABLE certificate_template ADD COLUMN published_by uuid;

ALTER TABLE certificate_template ADD COLUMN retired_at timestamptz;

ALTER TABLE certificate_template ADD COLUMN retired_by uuid;

ALTER TABLE certificate_template ADD COLUMN created_by uuid;

ALTER TABLE certificate_template ADD COLUMN updated_by uuid;

ALTER TABLE certificate_template ADD COLUMN row_version integer DEFAULT 1 NOT NULL;

ALTER TABLE certificate_template ALTER COLUMN code TYPE varchar(32);

CREATE OR REPLACE TRIGGER certificate_template_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON certificate_template
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER certificate_template_stamp
    BEFORE INSERT OR UPDATE ON certificate_template
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE POLICY certificate_template_staff_read ON certificate_template FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS ship_certificate_data (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    cert_code varchar(10) NOT NULL,
    form_data jsonb DEFAULT '{}' NOT NULL,
    last_certificate_id uuid,
    last_template_code varchar(32),
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_certificate_data_pk PRIMARY KEY (id),
    CONSTRAINT ship_certificate_data_uk UNIQUE (ship_id, cert_code),
    CONSTRAINT ship_certificate_data_last_cert_fk FOREIGN KEY (last_certificate_id) REFERENCES certificate (id) ON DELETE SET NULL,
    CONSTRAINT ship_certificate_data_json_ck CHECK (jsonb_typeof(form_data) = 'object'::text)
);

CREATE INDEX IF NOT EXISTS ship_certificate_data_ship_ix ON ship_certificate_data (ship_id);

ALTER TABLE ship_certificate_data ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_certificate_data_staff_read ON ship_certificate_data FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_certificate_data
ADD CONSTRAINT ship_certificate_data_cert_type_fk FOREIGN KEY (cert_code) REFERENCES core.certificate_type (code) ON DELETE RESTRICT;

ALTER TABLE ship_certificate_data
ADD CONSTRAINT ship_certificate_data_last_tpl_fk FOREIGN KEY (last_template_code) REFERENCES core.certificate_template (code) ON DELETE SET NULL;

ALTER TABLE ship_certificate_data
ADD CONSTRAINT ship_certificate_data_ship_fk FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE RESTRICT;

CREATE OR REPLACE TRIGGER ship_certificate_data_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_certificate_data
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER ship_certificate_data_stamp
    BEFORE INSERT OR UPDATE ON ship_certificate_data
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE certificate ADD COLUMN utn text;

ALTER TABLE certificate ADD COLUMN place_of_issue varchar(100);

ALTER TABLE certificate
ADD COLUMN form_data jsonb DEFAULT '{}' NOT NULL CONSTRAINT certificate_form_data_ck CHECK (jsonb_typeof(form_data) = 'object'::text);

ALTER TABLE certificate ADD COLUMN data_snapshot jsonb;

ALTER TABLE certificate ADD COLUMN pdf_sha256 text;

ALTER TABLE certificate ADD COLUMN signed_at timestamptz;

ALTER TABLE certificate ADD COLUMN signer_subject text;

ALTER TABLE certificate ADD COLUMN signature_level text;

ALTER TABLE certificate ALTER COLUMN certificate_template_code TYPE varchar(32);

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE certificate_line ADD COLUMN utn text;

ALTER TABLE certificate_line ADD COLUMN place_of_issue varchar(100);

ALTER TABLE certificate_line ADD COLUMN form_data jsonb DEFAULT '{}' NOT NULL;

ALTER TABLE certificate_line ADD COLUMN data_snapshot jsonb;

ALTER TABLE certificate_line ADD COLUMN pdf_sha256 text;

ALTER TABLE certificate_line ADD COLUMN signed_at timestamptz;

ALTER TABLE certificate_line ADD COLUMN signer_subject text;

ALTER TABLE certificate_line ADD COLUMN signature_level text;

ALTER TABLE certificate_line ALTER COLUMN certificate_template_code TYPE varchar(32);

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer) FROM int_surveyor;

DROP FUNCTION IF EXISTS job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz, text, smallint, uuid, integer);

CREATE OR REPLACE FUNCTION certificate_record_issued_pdf(
    p_certificate_id uuid DEFAULT NULL,
    p_certificate_line_id uuid DEFAULT NULL,
    p_template_code text DEFAULT NULL,
    p_utn text DEFAULT NULL,
    p_data_snapshot jsonb DEFAULT NULL,
    p_form_data jsonb DEFAULT NULL,
    p_pdf_sha256 text DEFAULT NULL,
    p_signed_at timestamptz DEFAULT NULL,
    p_signer_subject text DEFAULT NULL,
    p_signature_level text DEFAULT NULL,
    p_place_of_issue text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cert fleet.certificate;
  v_line survey.certificate_line;
  v_job survey.job;
  v_ship_id uuid;
  v_cert_code text;
  v_utn text := nullif(upper(btrim(p_utn)), '');
begin
  if private.active_role() not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
    v_ship_id := v_cert.ship_id;
    v_cert_code := v_cert.cert_code;
    v_utn := coalesce(v_cert.utn, v_utn);

    perform private.set_change_context('Record issued e-Certificate PDF', v_cert.org_id);
    update fleet.certificate
       set certificate_template_code = coalesce(nullif(upper(btrim(p_template_code)), ''), certificate_template_code),
           utn = coalesce(utn, v_utn),
           data_snapshot = coalesce(p_data_snapshot, data_snapshot),
           form_data = coalesce(p_form_data, form_data),
           pdf_sha256 = coalesce(p_pdf_sha256, pdf_sha256),
           signed_at = coalesce(p_signed_at, signed_at),
           signer_subject = coalesce(p_signer_subject, signer_subject),
           signature_level = coalesce(p_signature_level, signature_level),
           place_of_issue = coalesce(left(nullif(btrim(p_place_of_issue), ''), 100), place_of_issue),
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_certificate_id;
  elsif p_certificate_line_id is not null then
    select * into v_line from survey.certificate_line where id = p_certificate_line_id;
    if not found then
      raise exception 'certificate_line_not_found' using errcode = 'P0002';
    end if;
    select * into v_job from survey.job where id = v_line.job_id;
    v_ship_id := v_job.ship_id;
    v_cert_code := v_line.cert_code;
    v_utn := coalesce(v_line.utn, v_utn);

    perform private.set_change_context('Record certificate line PDF metadata', v_job.org_id);
    update survey.certificate_line
       set certificate_template_code = coalesce(nullif(upper(btrim(p_template_code)), ''), certificate_template_code),
           utn = coalesce(utn, v_utn),
           data_snapshot = coalesce(p_data_snapshot, data_snapshot),
           form_data = coalesce(p_form_data, form_data),
           pdf_sha256 = coalesce(p_pdf_sha256, pdf_sha256),
           signed_at = coalesce(p_signed_at, signed_at),
           signer_subject = coalesce(p_signer_subject, signer_subject),
           signature_level = coalesce(p_signature_level, signature_level),
           place_of_issue = coalesce(left(nullif(btrim(p_place_of_issue), ''), 100), place_of_issue),
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where id = p_certificate_line_id;
  else
    raise exception 'certificate_target_required' using errcode = '22023';
  end if;

  if v_ship_id is not null and p_form_data is not null and p_form_data <> '{}'::jsonb then
    insert into fleet.ship_certificate_data (
      ship_id, cert_code, form_data, last_certificate_id, last_template_code, created_by, updated_by
    ) values (
      v_ship_id, v_cert_code, p_form_data, p_certificate_id, nullif(upper(btrim(p_template_code)), ''), private.uid(), private.uid()
    )
    on conflict (ship_id, cert_code) do update
       set form_data = fleet.ship_certificate_data.form_data || excluded.form_data,
           last_certificate_id = coalesce(excluded.last_certificate_id, fleet.ship_certificate_data.last_certificate_id),
           last_template_code = coalesce(excluded.last_template_code, fleet.ship_certificate_data.last_template_code),
           updated_by = private.uid(),
           updated_at = now(),
           row_version = fleet.ship_certificate_data.row_version + 1;
  end if;

  return jsonb_build_object(
    'utn', v_utn,
    'pdfSha256', p_pdf_sha256,
    'signatureLevel', p_signature_level
  );
end;
$$;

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
      'signatureLevel', v_cert.signature_level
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
      'issuingSocietyCode', 'MMS',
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
      'signatureLevel', v_line.signature_level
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

CREATE OR REPLACE FUNCTION certificate_template_clone(
    p_source_code text,
    p_new_code text,
    p_new_version text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_src_code text := upper(btrim(coalesce(p_source_code, '')));
  v_new_code text := upper(btrim(coalesce(p_new_code, '')));
  v_src core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager', 'int_sysadmin') then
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
    category, internal_category, status, rml_content, rml_sha256, field_schema,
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

CREATE OR REPLACE FUNCTION certificate_template_publish(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_row core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_row from core.certificate_template where code = v_code;
  if not found then
    raise exception 'certificate_template_not_found' using errcode = 'P0002';
  end if;
  if v_row.status <> 'draft' then
    raise exception 'template_not_draft: only draft templates can be published' using errcode = '22023';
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

CREATE OR REPLACE FUNCTION certificate_template_resolve(
    p_cert_code text,
    p_flag_code text DEFAULT NULL,
    p_validity_type text DEFAULT NULL,
    p_document_outcome_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION certificate_template_retire(
    p_code text
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_row core.certificate_template;
begin
  if private.active_role() not in ('int_compliance', 'int_manager', 'int_sysadmin') then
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

CREATE OR REPLACE FUNCTION certificate_template_upsert(
    p_code text,
    p_name text,
    p_version text DEFAULT '1.0',
    p_cert_code text DEFAULT NULL,
    p_flag_code text DEFAULT NULL,
    p_validity_type text DEFAULT NULL,
    p_document_outcome_code text DEFAULT NULL,
    p_category text DEFAULT NULL,
    p_internal_category text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_rml_content text DEFAULT NULL,
    p_rml_sha256 text DEFAULT NULL,
    p_field_schema jsonb DEFAULT NULL,
    p_expected_row_version integer DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
  if private.active_role() not in ('int_compliance', 'int_manager', 'int_sysadmin') then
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
      category, internal_category, status, rml_content, rml_sha256, field_schema,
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
           field_schema = case when p_field_schema is not null then v_schema else field_schema end,
           updated_by = private.uid(),
           updated_at = now(),
           row_version = row_version + 1
     where code = v_code;
  end if;

  return v_code;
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

  select * into v_cert from fleet.certificate where utn = v_utn;
  if not found then
    return jsonb_build_object('found', false);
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
    'signerSubject', v_cert.signer_subject,
    'signatureLevel', v_cert.signature_level,
    'supersededByUtn', v_superseded_utn,
    'endorsements', v_endorsements
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_report_certificate_line_upsert(
    p_job_id uuid,
    p_certificate_line_id uuid DEFAULT NULL,
    p_ref_certificate_id uuid DEFAULT NULL,
    p_action_code text DEFAULT 'I',
    p_cert_code text DEFAULT NULL,
    p_validity_type text DEFAULT 'F',
    p_category text DEFAULT 'IC',
    p_internal_category text DEFAULT 'CL',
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
  v_action text := coalesce(p_action_code, 'I');
  v_endorsement_kind text := nullif(lower(btrim(p_endorsement_kind)), '');
  v_anniv_idx smallint := p_anniversary_index;
  v_slot_err text;
  v_ref_cert fleet.certificate;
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

  select org_id into v_org_id from survey.job where id = p_job_id;
  perform private.set_change_context('Update report certificate line', v_org_id);

  if p_certificate_line_id is null then
    if p_cert_code is null then
      raise exception 'cert_code_required' using errcode = '22023';
    end if;
    insert into survey.certificate_line (
      job_id, ref_certificate_id, action_code, certificate_template_code, cert_code, validity_type,
      category, internal_category, issued_by_user_id, issued_onboard_at,
      description, expiry_date, extended_date,
      endorsement_kind, anniversary_index, survey_audit_id,
      form_data, place_of_issue,
      created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, v_action, nullif(btrim(p_certificate_template_code), ''), p_cert_code,
      coalesce(p_validity_type, 'F'), coalesce(p_category, 'IC'), coalesce(p_internal_category, 'CL'),
      private.uid(), p_issued_onboard_at, left(p_description, 120),
      p_expiry_date, p_extended_date,
      v_endorsement_kind, v_anniv_idx, p_survey_audit_id,
      coalesce(p_form_data, '{}'::jsonb), left(nullif(btrim(p_place_of_issue), ''), 100),
      private.uid(), private.uid()
    ) returning id into v_id;
  else
    if p_expected_row_version is not null and exists (
      select 1 from survey.certificate_line cl
       where cl.id = p_certificate_line_id
         and cl.job_id = p_job_id
         and cl.row_version <> p_expected_row_version
    ) then
      raise exception 'stale_row_version' using errcode = '40001';
    end if;
    update survey.certificate_line
       set ref_certificate_id = coalesce(p_ref_certificate_id, ref_certificate_id),
           action_code = coalesce(p_action_code, action_code),
           cert_code = coalesce(p_cert_code, cert_code),
           validity_type = coalesce(p_validity_type, validity_type),
           category = coalesce(p_category, category),
           internal_category = coalesce(p_internal_category, internal_category),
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

CREATE OR REPLACE FUNCTION ship_certificate_data_get(
    p_ship_id uuid,
    p_cert_code text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE VIEW certificate_templates WITH (security_invoker=true) AS
 SELECT t.code,
    t.name,
    t.version,
    t.cert_code,
    ct.description AS cert_type_description,
    t.flag_code,
    f.name AS flag_name,
    f.fullname AS flag_fullname,
    t.validity_type,
    vt.name AS validity_type_name,
    t.document_outcome_code,
    cdo.name AS document_outcome_name,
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
   FROM core.certificate_template t
     LEFT JOIN core.certificate_type ct ON ct.code::text = t.cert_code::text
     LEFT JOIN core.flag f ON f.code::text = t.flag_code::text
     LEFT JOIN core.certificate_validity_type vt ON vt.code::text = t.validity_type::text
     LEFT JOIN core.certificate_document_outcome cdo ON cdo.code = t.document_outcome_code;

CREATE OR REPLACE VIEW ship_certificate_data WITH (security_invoker=true) AS
 SELECT id,
    ship_id,
    cert_code,
    form_data,
    last_certificate_id,
    last_template_code,
    updated_at
   FROM fleet.ship_certificate_data d;

CREATE OR REPLACE VIEW ship_certificates WITH (security_invoker=true) AS
 SELECT c.id,
    c.certificate_no,
    c.version,
    c.ship_id,
    c.org_id,
    c.certificate_template_code,
    c.status,
    cs.name AS status_name,
    c.remarks,
    c.issuing_society_code,
    c.cert_code,
    c.validity_type,
    c.category,
    c.internal_category,
    c.description,
    c.issue_date,
    c.expiry_date,
    c.extended_date,
    c.doc_administration,
    c.class_notation_text,
    c.notation_reissue_required,
    c.utn,
    c.place_of_issue,
    c.form_data,
    c.pdf_sha256,
    c.signed_at,
    c.signer_subject,
    c.signature_level,
    c.cert_document_id,
    c.draft_document_id,
    c.document_outcome_code,
    c.flag_code_at_issuance,
    COALESCE(ct.endorsement_profile, 'none'::text) AS endorsement_profile,
    COALESCE(( SELECT jsonb_agg(jsonb_build_object('id', ce.id, 'endorsementKind', ce.endorsement_kind, 'anniversaryIndex', ce.anniversary_index, 'surveyAuditId', ce.survey_audit_id, 'endorsedDate', ce.endorsed_date, 'placeEndorsed', ce.place_endorsed, 'jobId', ce.job_id, 'jobReportId', ce.job_report_id, 'remarks', ce.remarks) ORDER BY ce.anniversary_index, ce.endorsed_date, ce.id) AS jsonb_agg
           FROM fleet.certificate_endorsement ce
          WHERE ce.certificate_id = c.id), '[]'::jsonb) AS endorsements,
    c.is_active,
    c.created_at,
    c.updated_at
   FROM fleet.certificate c
     LEFT JOIN core.certificate_status cs ON cs.code::text = c.status::text
     LEFT JOIN core.certificate_type ct ON ct.code::text = c.cert_code::text;

REVOKE EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_template_clone(p_source_code text, p_new_code text, p_new_version text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_template_publish(p_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_template_retire(p_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_template_upsert(p_code text, p_name text, p_version text, p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text, p_category text, p_internal_category text, p_description text, p_rml_content text, p_rml_sha256 text, p_field_schema jsonb, p_expected_row_version integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) TO int_auditor;

GRANT EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION certificate_record_issued_pdf(p_certificate_id uuid, p_certificate_line_id uuid, p_template_code text, p_utn text, p_data_snapshot jsonb, p_form_data jsonb, p_pdf_sha256 text, p_signed_at timestamp with time zone, p_signer_subject text, p_signature_level text, p_place_of_issue text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION certificate_render_context(p_certificate_id uuid, p_certificate_line_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION certificate_template_clone(p_source_code text, p_new_code text, p_new_version text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_template_clone(p_source_code text, p_new_code text, p_new_version text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_template_clone(p_source_code text, p_new_code text, p_new_version text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_template_publish(p_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_template_publish(p_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_template_publish(p_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_finance;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_hr;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_training;

GRANT EXECUTE ON FUNCTION certificate_template_resolve(p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text) TO int_viewer;

GRANT EXECUTE ON FUNCTION certificate_template_retire(p_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_template_retire(p_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_template_retire(p_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_template_upsert(p_code text, p_name text, p_version text, p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text, p_category text, p_internal_category text, p_description text, p_rml_content text, p_rml_sha256 text, p_field_schema jsonb, p_expected_row_version integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_template_upsert(p_code text, p_name text, p_version text, p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text, p_category text, p_internal_category text, p_description text, p_rml_content text, p_rml_sha256 text, p_field_schema jsonb, p_expected_row_version integer) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_template_upsert(p_code text, p_name text, p_version text, p_cert_code text, p_flag_code text, p_validity_type text, p_document_outcome_code text, p_category text, p_internal_category text, p_description text, p_rml_content text, p_rml_sha256 text, p_field_schema jsonb, p_expected_row_version integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO ext_user;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_auditor;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_compliance;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_finance;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_hr;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_manager;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_training;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO int_viewer;

GRANT EXECUTE ON FUNCTION certificate_verify_public(p_utn text, p_imo_number text) TO web_anon;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_training;

GRANT EXECUTE ON FUNCTION ship_certificate_data_get(p_ship_id uuid, p_cert_code text) TO int_viewer;

GRANT SELECT ON TABLE certificate_templates TO int_auditor;

GRANT SELECT ON TABLE certificate_templates TO int_compliance;

GRANT SELECT ON TABLE certificate_templates TO int_coordinator;

GRANT SELECT ON TABLE certificate_templates TO int_finance;

GRANT SELECT ON TABLE certificate_templates TO int_hr;

GRANT SELECT ON TABLE certificate_templates TO int_manager;

GRANT SELECT ON TABLE certificate_templates TO int_surveyor;

GRANT SELECT ON TABLE certificate_templates TO int_sysadmin;

GRANT SELECT ON TABLE certificate_templates TO int_training;

GRANT SELECT ON TABLE certificate_templates TO int_viewer;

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

GRANT SELECT ON TABLE ship_certificates TO ext_user;

GRANT SELECT ON TABLE ship_certificates TO int_auditor;

GRANT SELECT ON TABLE ship_certificates TO int_compliance;

GRANT SELECT ON TABLE ship_certificates TO int_coordinator;

GRANT SELECT ON TABLE ship_certificates TO int_finance;

GRANT SELECT ON TABLE ship_certificates TO int_hr;

GRANT SELECT ON TABLE ship_certificates TO int_manager;

GRANT SELECT ON TABLE ship_certificates TO int_surveyor;

GRANT SELECT ON TABLE ship_certificates TO int_sysadmin;

GRANT SELECT ON TABLE ship_certificates TO int_training;

GRANT SELECT ON TABLE ship_certificates TO int_viewer;

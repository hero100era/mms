-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

  -- (a) Only when issuing/reissuing a certificate, the linked survey must be completed (staged or already completed).
  if v_cl.action_code in ('I', 'RI') and v_cl.survey_audit_id is not null then
    if not (
      coalesce(v_sa.completed_for_cycle, false) is true
      or exists (
        select 1
          from survey.survey_line sl
         where sl.job_id = v_cl.job_id
           and sl.survey_audit_id = v_cl.survey_audit_id
           and sl.execution_status = 'completed'
      )
    ) then
      v_issues := v_issues || jsonb_build_array(jsonb_build_object(
        'code', 'linked_survey_not_completed',
        'certificateLineId', v_cl.id,
        'field', 'survey_audit_id',
        'message', format('Certificate %s cannot be issued until the linked survey is completed.', v_cl.cert_code)
      ));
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

REVOKE EXECUTE ON FUNCTION certificate_line_issuance_issues(p_certificate_line_id uuid, p_reference_date date) FROM PUBLIC;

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
          v_cl.internal_category, v_cl.description, coalesce(v_cl.issue_date, (v_cl.issued_onboard_at at time zone 'UTC')::date, v_done_date),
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
        'certificateTemplateCode', cl.certificate_template_code,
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
    ), '[]'::jsonb)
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

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE certificate_line ADD COLUMN issue_date date;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) FROM int_auditor;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text) FROM int_surveyor;

DROP FUNCTION IF EXISTS job_report_certificate_line_upsert(uuid, uuid, uuid, text, text, text, text, text, text, date, date, timestamptz, text, smallint, uuid, integer, text, jsonb, text);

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
    p_issue_date date DEFAULT NULL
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
      description, issue_date, expiry_date, extended_date,
      endorsement_kind, anniversary_index, survey_audit_id,
      form_data, place_of_issue,
      created_by, updated_by
    ) values (
      p_job_id, p_ref_certificate_id, v_action, nullif(btrim(p_certificate_template_code), ''), v_eff_cert_code,
      v_eff_validity, v_category, v_internal_category,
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

REVOKE EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) FROM PUBLIC;

CREATE OR REPLACE FUNCTION certificate_allocate_utn(
    p_certificate_id uuid DEFAULT NULL,
    p_certificate_line_id uuid DEFAULT NULL,
    p_ship_id uuid DEFAULT NULL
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

CREATE OR REPLACE FUNCTION job_report_onboard_approve(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_reason text,
    p_issued_place text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_master_name text DEFAULT NULL,
    p_master_rank text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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
  v_onboard_hash text;
  v_onboard_snap jsonb;
  v_last_att date;
  v_default_place text;
  v_class_status text;
  v_has_open_coc boolean;
  v_seq integer;
  v_statement_no text;
  v_statement_id uuid;
  v_now timestamptz := now();
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_report.status <> 'draft' then
    raise exception 'invalid_state_transition: only draft reports may receive Stage 1 onboard approval' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_job.lead_user_id is null or v_job.reviewer_user_id is null then
    raise exception 'dual_assignment_required' using errcode = '22023';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may grant onboard approval' using errcode = '42501';
  end if;

  -- Verify Stage 1 readiness (attendance, survey lines, mandatory before_approval checklists)
  perform private.assert_report_complete(p_job_report_id);

  -- Resolve & validate class_status (auto-derive when omitted)
  select exists (
    select 1 from survey.finding_line fl
     where fl.job_id = v_job.id
       and fl.is_private is false
       and fl.finding_type = 'C'
       and coalesce(fl.status, 'A') <> 'C'
  ) into v_has_open_coc;

  v_class_status := coalesce(
    nullif(btrim(p_class_status), ''),
    case when v_has_open_coc then 'maintained_with_conditions' else 'maintained' end
  );
  if v_class_status not in ('maintained', 'maintained_with_conditions', 'suspended', 'withdrawn', 'not_applicable') then
    raise exception 'invalid_class_status: %', v_class_status using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Lock onboard-committed survey actions, active certificates, and public findings
  update survey.survey_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id;

  update survey.certificate_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         issue_date = coalesce(issue_date, (v_now at time zone 'UTC')::date),
         updated_by = private.uid()
   where job_id = v_job.id
     and line_status = 'active';

  update survey.finding_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and is_private is false;

  select max(coalesce(a.attended_local_date, (a.attended_to at time zone 'UTC')::date)) into v_last_att
    from survey.attendance_record a
   where a.job_id = v_job.id;

  select coalesce(
    nullif(btrim(p_issued_place), ''),
    (
      select nullif(btrim(concat_ws(' — ', nullif(a.port_code, ''), nullif(a.location_detail, ''))), '')
        from survey.attendance_record a
       where a.job_id = v_job.id
       order by a.attended_to desc nulls last, a.created_at desc
       limit 1
    ),
    nullif(btrim(v_job.location), '')
  ) into v_default_place;

  v_onboard_hash := private.report_content_hash(v_job.id, false);
  v_onboard_snap := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set status = 'onboard_approved',
         onboard_approved_by = private.uid(),
         onboard_approved_at = v_now,
         onboard_content_hash = v_onboard_hash,
         onboard_snapshot = v_onboard_snap,
         last_attendance_date = coalesce(v_last_att, last_attendance_date),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- ADR-0044: Atomically issue the immutable Onboard Survey Statement record
  select coalesce(max(sequence_no), 0) + 1 into v_seq
    from survey.survey_statement
   where job_id = v_job.id;

  v_statement_no := 'STMT-' || upper(left(replace(v_job.id::text, '-', ''), 8)) || '-' || lpad(v_seq::text, 2, '0');

  -- Supersede any prior active statement on this report (defensive)
  update survey.survey_statement
     set status = 'superseded',
         superseded_at = v_now,
         superseded_reason = 'Superseded by new Stage 1 onboard approval',
         updated_by = private.uid()
   where job_report_id = p_job_report_id
     and status in ('issued', 'acknowledged');

  insert into survey.survey_statement (
    job_id, job_report_id, statement_no, sequence_no, statement_kind, status,
    class_status, issued_place, issued_at, issued_by, reason, remarks,
    master_name, master_rank, content_hash, content_snapshot, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_statement_no, v_seq, 'final_onboard', 'issued',
    v_class_status, v_default_place, v_now, private.uid(), btrim(p_reason), nullif(btrim(p_remarks), ''),
    nullif(btrim(p_master_name), ''), nullif(btrim(p_master_rank), ''),
    v_onboard_hash, v_onboard_snap, private.uid(), private.uid()
  )
  returning id into v_statement_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'onboard_approved', 'draft', 'onboard_approved', btrim(p_reason),
    'Issued ' || v_statement_no || ' (' || v_class_status || ')', private.uid()
  );

  perform private.emit_event(
    'survey.report.onboard_approved', 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'revision_no', v_report.revision_no,
      'statement_id', v_statement_id,
      'statement_no', v_statement_no,
      'class_status', v_class_status,
      'onboard_content_hash', v_onboard_hash
    )
  );

  return p_job_report_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_survey_statement_reissue(
    p_job_report_id uuid,
    p_reason text,
    p_issued_place text DEFAULT NULL,
    p_class_status text DEFAULT NULL,
    p_master_name text DEFAULT NULL,
    p_master_rank text DEFAULT NULL,
    p_remarks text DEFAULT NULL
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
  v_prev survey.survey_statement;
  v_onboard_hash text;
  v_onboard_snap jsonb;
  v_class_status text;
  v_seq integer;
  v_statement_no text;
  v_new_id uuid;
  v_now timestamptz := now();
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.report.prepare');
  perform private.assert_authority('survey.report.prepare');

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.status <> 'onboard_approved' then
    raise exception 'invalid_state_transition: revised statements may only be issued while report is onboard_approved' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if private.uid() <> coalesce(v_job.lead_user_id, v_report.prepared_by) and private.active_role() <> 'int_manager' then
    raise exception 'insufficient_privilege: only job lead or manager may reissue an onboard statement' using errcode = '42501';
  end if;

  select * into v_prev
    from survey.survey_statement
   where job_report_id = p_job_report_id
     and status in ('issued', 'acknowledged')
   for update;

  v_class_status := coalesce(
    nullif(btrim(p_class_status), ''),
    v_prev.class_status,
    'maintained'
  );
  if v_class_status not in ('maintained', 'maintained_with_conditions', 'suspended', 'withdrawn', 'not_applicable') then
    raise exception 'invalid_class_status: %', v_class_status using errcode = '22023';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Ensure any newly drafted active certificates or public findings are stamped & locked
  update survey.certificate_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         issue_date = coalesce(issue_date, (v_now at time zone 'UTC')::date),
         updated_by = private.uid()
   where job_id = v_job.id
     and line_status = 'active';

  update survey.finding_line
     set onboard_locked_at = coalesce(onboard_locked_at, v_now),
         issued_onboard_at = coalesce(issued_onboard_at, v_now),
         updated_by = private.uid()
   where job_id = v_job.id
     and is_private is false;

  if v_prev.id is not null then
    update survey.survey_statement
       set status = 'superseded',
           superseded_at = v_now,
           superseded_reason = btrim(p_reason),
           updated_by = private.uid()
     where id = v_prev.id;
  end if;

  v_onboard_hash := private.report_content_hash(v_job.id, false);
  v_onboard_snap := private.report_build_snapshot(v_job.id, p_job_report_id);

  update survey.job_report
     set onboard_content_hash = v_onboard_hash,
         onboard_snapshot = v_onboard_snap,
         updated_by = private.uid()
   where id = p_job_report_id;

  select coalesce(max(sequence_no), 0) + 1 into v_seq
    from survey.survey_statement
   where job_id = v_job.id;

  v_statement_no := 'STMT-' || upper(left(replace(v_job.id::text, '-', ''), 8)) || '-' || lpad(v_seq::text, 2, '0');

  insert into survey.survey_statement (
    job_id, job_report_id, statement_no, sequence_no, statement_kind, status,
    class_status, issued_place, issued_at, issued_by, reason, remarks,
    master_name, master_rank, supersedes_statement_id,
    content_hash, content_snapshot, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_statement_no, v_seq, 'revised', 'issued',
    v_class_status, coalesce(nullif(btrim(p_issued_place), ''), v_prev.issued_place, nullif(btrim(v_job.location), '')),
    v_now, private.uid(), btrim(p_reason), coalesce(nullif(btrim(p_remarks), ''), v_prev.remarks),
    coalesce(nullif(btrim(p_master_name), ''), v_prev.master_name),
    coalesce(nullif(btrim(p_master_rank), ''), v_prev.master_rank),
    v_prev.id,
    v_onboard_hash, v_onboard_snap, private.uid(), private.uid()
  )
  returning id into v_new_id;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, 'statement_revised', 'onboard_approved', 'onboard_approved', btrim(p_reason),
    'Issued revised statement ' || v_statement_no || coalesce(' superseding ' || v_prev.statement_no, ''),
    private.uid()
  );

  perform private.emit_event(
    'survey.statement.revised', 'success', 'survey_statement', v_new_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', p_job_report_id,
      'statement_no', v_statement_no,
      'supersedes_statement_id', v_prev.id,
      'supersedes_statement_no', v_prev.statement_no,
      'onboard_content_hash', v_onboard_hash
    )
  );

  return v_new_id;
end;
$$;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) TO int_auditor;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) TO int_manager;

GRANT EXECUTE ON FUNCTION job_report_certificate_line_upsert(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_cert_code text, p_validity_type text, p_category text, p_internal_category text, p_description text, p_expiry_date date, p_extended_date date, p_issued_onboard_at timestamp with time zone, p_endorsement_kind text, p_anniversary_index smallint, p_survey_audit_id uuid, p_expected_row_version integer, p_certificate_template_code text, p_form_data jsonb, p_place_of_issue text, p_issue_date date) TO int_surveyor;

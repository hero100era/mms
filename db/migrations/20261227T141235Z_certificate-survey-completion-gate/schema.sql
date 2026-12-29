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

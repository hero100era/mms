-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION compute_retroactive_due_date(
    p_ship_id uuid,
    p_req_id uuid
)
RETURNS TABLE(computed_due_date date, due_survey_audit_id uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req core.retroactive_requirement;
  v_sa_id uuid;
  v_sa_due date;
  v_due date;
begin
  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    return query select null::date, null::uuid;
    return;
  end if;

  if v_req.due_rule_type = 'fixed_date' then
    v_due := v_req.fixed_due_date;
  elsif v_req.due_rule_type = 'immediate' then
    v_due := v_req.effective_date;
  elsif v_req.due_rule_type = 'first_survey_on_or_after' then
    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and sa.survey_catalog_id = v_req.due_survey_catalog_id
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'next_drydock_on_or_after' then
    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.code in ('CL-DD', 'CL-BS', 'DD', 'BS', 'CL-IS')
         or upper(sa.description) like '%DRY%DOCK%'
         or upper(sa.description) like '%BOTTOM%'
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  else
    v_due := v_req.effective_date;
  end if;

  if v_req.not_later_than_date is not null and v_due is not null and v_due > v_req.not_later_than_date then
    v_due := v_req.not_later_than_date;
  end if;

  return query select v_due, v_sa_id;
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
  v_spaces text[];
  v_equips text[];
  v_snapshot jsonb;
  v_has_conds boolean;
  v_grp integer;
  v_grp_ok boolean;
  v_cond record;
  v_vals text[];
  v_val text;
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

  v_snapshot := jsonb_build_object(
    'imo_number', v_ship.imo_number,
    'flag_code', v_ship.flag_code,
    'type_iacs', v_ship.type_iacs,
    'type_mms', v_ship.type_mms,
    'gross_tonnage', v_ship.gross_tonnage,
    'deadweight', v_ship.deadweight,
    'length', v_ship.length,
    'keel_laid_date', v_ship.keel_laid_date,
    'contract_date', v_ship.contract_date,
    'build_date', v_ship.build_date,
    'notations', to_jsonb(v_notations),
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
      v_val := trim(v_cond.condition_value);
      v_vals := array(select trim(x) from unnest(string_to_array(v_val, ',')) as x where trim(x) <> '');
      v_cond_ok := false;

      case v_cond.condition_type
        when 'vessel_type_iacs' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_ship.type_iacs = v_val
            when 'neq' then v_ship.type_iacs is distinct from v_val
            when 'in' then v_ship.type_iacs = any(v_vals)
            when 'not_in' then v_ship.type_iacs is null or not (v_ship.type_iacs = any(v_vals))
            else false
          end;
        when 'vessel_type_mms' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_ship.type_mms = v_val
            when 'neq' then v_ship.type_mms is distinct from v_val
            when 'in' then v_ship.type_mms = any(v_vals)
            when 'not_in' then v_ship.type_mms is null or not (v_ship.type_mms = any(v_vals))
            else false
          end;
        when 'flag_code' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_ship.flag_code = v_val
            when 'neq' then v_ship.flag_code is distinct from v_val
            when 'in' then v_ship.flag_code = any(v_vals)
            when 'not_in' then v_ship.flag_code is null or not (v_ship.flag_code = any(v_vals))
            else false
          end;
        when 'gt_gte' then
          v_cond_ok := v_ship.gross_tonnage is not null and v_ship.gross_tonnage >= v_val::numeric;
        when 'gt_lt' then
          v_cond_ok := v_ship.gross_tonnage is not null and v_ship.gross_tonnage < v_val::numeric;
        when 'dwt_gte' then
          v_cond_ok := v_ship.deadweight is not null and v_ship.deadweight >= v_val::numeric;
        when 'dwt_lt' then
          v_cond_ok := v_ship.deadweight is not null and v_ship.deadweight < v_val::numeric;
        when 'length_gte' then
          v_cond_ok := v_ship.length is not null and v_ship.length >= v_val::numeric;
        when 'length_lt' then
          v_cond_ok := v_ship.length is not null and v_ship.length < v_val::numeric;
        when 'keel_laid_on_or_after' then
          v_cond_ok := v_ship.keel_laid_date is not null and v_ship.keel_laid_date >= v_val::date;
        when 'keel_laid_before' then
          v_cond_ok := v_ship.keel_laid_date is not null and v_ship.keel_laid_date < v_val::date;
        when 'contract_date_on_or_after' then
          v_cond_ok := v_ship.contract_date is not null and v_ship.contract_date >= v_val::date;
        when 'contract_date_before' then
          v_cond_ok := v_ship.contract_date is not null and v_ship.contract_date < v_val::date;
        when 'build_date_on_or_after' then
          v_cond_ok := v_ship.build_date is not null and v_ship.build_date >= v_val::date;
        when 'build_date_before' then
          v_cond_ok := v_ship.build_date is not null and v_ship.build_date < v_val::date;
        when 'notation_code' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_val = any(v_notations)
            when 'neq' then not (v_val = any(v_notations))
            when 'in' then v_notations && v_vals
            when 'not_in' then not (v_notations && v_vals)
            else false
          end;
        when 'space_type' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_val = any(v_spaces)
            when 'neq' then not (v_val = any(v_spaces))
            when 'in' then v_spaces && v_vals
            when 'not_in' then not (v_spaces && v_vals)
            else false
          end;
        when 'equipment_type' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then v_val = any(v_equips)
            when 'neq' then not (v_val = any(v_equips))
            when 'in' then v_equips && v_vals
            when 'not_in' then not (v_equips && v_vals)
            else false
          end;
        else
          v_cond_ok := false;
      end case;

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

CREATE OR REPLACE FUNCTION sync_ship_retroactive_requirement(
    p_ship_id uuid,
    p_req_id uuid,
    p_actor_id uuid DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_actor uuid := coalesce(p_actor_id, private.uid());
  v_req core.retroactive_requirement;
  v_eval record;
  v_due record;
  v_existing fleet.ship_retroactive_requirement;
  v_fc fleet.finding_comment;
  v_new_fc_id uuid;
  v_fc_status varchar(1);
  v_body text;
begin
  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  select * into v_existing
    from fleet.ship_retroactive_requirement
   where ship_id = p_ship_id
     and retroactive_requirement_id = p_req_id
   for update;

  -- Preserve manual N/A verification or Flag exemptions
  if v_existing.id is not null and v_existing.applicability_status in ('not_applicable_verified', 'exempted') then
    return 'skipped';
  end if;

  select * into v_eval from private.eval_retroactive_requirement_for_ship(p_ship_id, p_req_id);

  if v_req.status <> 'published' or not coalesce(v_eval.is_applicable, false) then
    if v_existing.id is not null and v_existing.applicability_status = 'applicable' then
      -- Only supersede if linked finding is not already closed
      if v_existing.finding_comment_id is not null then
        select * into v_fc from fleet.finding_comment where id = v_existing.finding_comment_id;
        if found and v_fc.status = 'C' then
          return 'skipped';
        end if;
        if found and v_fc.status <> 'X' then
          update fleet.finding_comment
             set status = 'X',
                 is_active = false,
                 updated_by = v_actor,
                 updated_at = now(),
                 row_version = row_version + 1
           where id = v_fc.id;
        end if;
      end if;

      update fleet.ship_retroactive_requirement
         set applicability_status = 'superseded',
             exclusion_reason = case
               when v_req.status <> 'published' then format('Requirement status changed to %s', v_req.status)
               else v_eval.reason
             end,
             applicability_snapshot = coalesce(v_eval.snapshot, '{}'::jsonb),
             evaluated_at = now(),
             evaluated_by = v_actor,
             updated_by = v_actor,
             updated_at = now(),
             row_version = row_version + 1
       where id = v_existing.id;
      return 'superseded';
    end if;
    return 'not_applicable';
  end if;

  -- Applicable: compute due date
  select * into v_due from private.compute_retroactive_due_date(p_ship_id, p_req_id);
  v_fc_status := case when v_due.computed_due_date is not null and v_due.computed_due_date < current_date then 'O' else 'A' end;
  v_body := v_req.description
    || case when nullif(trim(coalesce(v_req.verification_guidance, '')), '') is not null
            then E'\n\nVerification Guidance: ' || trim(v_req.verification_guidance)
            else '' end;

  if v_existing.id is null then
    insert into fleet.finding_comment (
      ship_id, finding_type, is_private, date_issued, due_date, status,
      mms_reference, subject, body, regulatory_reference, severity,
      raised_by, created_by, updated_by
    ) values (
      p_ship_id, 'R', false, current_date, v_due.computed_due_date, v_fc_status,
      left(v_req.code, 20), left(v_req.code || ': ' || v_req.title, 500),
      v_body, v_req.regulatory_reference, 'next_scheduled_survey',
      v_actor, v_actor, v_actor
    ) returning id into v_new_fc_id;

    insert into fleet.finding_comment_certificate (finding_comment_id, certificate_id)
    select v_new_fc_id, c.id
      from fleet.certificate c
      join core.retroactive_requirement_certificate rrc
        on rrc.certificate_type_code = c.cert_code
     where c.ship_id = p_ship_id
       and c.is_active is true
       and rrc.retroactive_requirement_id = p_req_id
    on conflict do nothing;

    if v_due.due_survey_audit_id is not null then
      insert into fleet.finding_comment_survey_audit (finding_comment_id, survey_audit_id)
      values (v_new_fc_id, v_due.due_survey_audit_id)
      on conflict do nothing;
    end if;

    insert into fleet.ship_retroactive_requirement (
      ship_id, retroactive_requirement_id, applicability_status,
      applicability_reason, applicability_snapshot,
      computed_due_date, due_survey_audit_id, finding_comment_id,
      evaluated_at, evaluated_by, created_by, updated_by
    ) values (
      p_ship_id, p_req_id, 'applicable',
      v_eval.reason, v_eval.snapshot,
      v_due.computed_due_date, v_due.due_survey_audit_id, v_new_fc_id,
      now(), v_actor, v_actor, v_actor
    );
    return 'created';
  end if;

  -- Existing row (applicable or superseded -> reactivate)
  if v_existing.finding_comment_id is not null then
    select * into v_fc from fleet.finding_comment where id = v_existing.finding_comment_id;
  end if;

  if v_existing.applicability_status = 'superseded' then
    if v_fc.id is not null and v_fc.status = 'X' then
      update fleet.finding_comment
         set status = v_fc_status,
             is_active = true,
             due_date = v_due.computed_due_date,
             updated_by = v_actor,
             updated_at = now(),
             row_version = row_version + 1
       where id = v_fc.id;
    elsif v_fc.id is null then
      insert into fleet.finding_comment (
        ship_id, finding_type, is_private, date_issued, due_date, status,
        mms_reference, subject, body, regulatory_reference, severity,
        raised_by, created_by, updated_by
      ) values (
        p_ship_id, 'R', false, current_date, v_due.computed_due_date, v_fc_status,
        left(v_req.code, 20), left(v_req.code || ': ' || v_req.title, 500),
        v_body, v_req.regulatory_reference, 'next_scheduled_survey',
        v_actor, v_actor, v_actor
      ) returning id into v_new_fc_id;
    end if;
  elsif v_fc.id is not null and v_fc.status in ('A', 'O') and v_fc.postponed_due_date is null then
    update fleet.finding_comment
       set due_date = coalesce(v_due.computed_due_date, due_date),
           status = case when coalesce(v_due.computed_due_date, due_date) < current_date then 'O' else 'A' end,
           updated_by = v_actor,
           updated_at = now(),
           row_version = row_version + 1
     where id = v_fc.id
       and (due_date is distinct from v_due.computed_due_date or status is distinct from v_fc_status);
  end if;

  update fleet.ship_retroactive_requirement
     set applicability_status = 'applicable',
         applicability_reason = v_eval.reason,
         applicability_snapshot = v_eval.snapshot,
         computed_due_date = v_due.computed_due_date,
         due_survey_audit_id = v_due.due_survey_audit_id,
         finding_comment_id = coalesce(v_new_fc_id, finding_comment_id),
         exclusion_reason = null,
         evaluated_at = now(),
         evaluated_by = v_actor,
         updated_by = v_actor,
         updated_at = now(),
         row_version = row_version + 1
   where id = v_existing.id;

  return 'updated';
end;
$$;

CREATE OR REPLACE FUNCTION sync_ship_all_retroactive_requirements(
    p_ship_id uuid,
    p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req_id uuid;
  v_res text;
  v_created int := 0;
  v_updated int := 0;
  v_superseded int := 0;
  v_skipped int := 0;
begin
  for v_req_id in
    select id
      from core.retroactive_requirement
     where status = 'published'
     order by effective_date asc, code asc
  loop
    v_res := private.sync_ship_retroactive_requirement(p_ship_id, v_req_id, p_actor_id);
    if v_res = 'created' then v_created := v_created + 1;
    elsif v_res = 'updated' then v_updated := v_updated + 1;
    elsif v_res = 'superseded' then v_superseded := v_superseded + 1;
    elsif v_res = 'skipped' then v_skipped := v_skipped + 1;
    end if;
  end loop;

  return jsonb_build_object(
    'ship_id', p_ship_id,
    'created', v_created,
    'updated', v_updated,
    'superseded', v_superseded,
    'skipped', v_skipped
  );
end;
$$;

REVOKE EXECUTE ON FUNCTION compute_retroactive_due_date(p_ship_id uuid, p_req_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION eval_retroactive_requirement_for_ship(p_ship_id uuid, p_req_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION sync_ship_all_retroactive_requirements(p_ship_id uuid, p_actor_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION sync_ship_retroactive_requirement(p_ship_id uuid, p_req_id uuid, p_actor_id uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION finding_comment_apply_close(
    p_finding_id uuid,
    p_closing_job_id uuid,
    p_reason text,
    p_evidence_doc_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_fc fleet.finding_comment;
  v_job survey.job;
begin
  select * into v_fc from fleet.finding_comment where id = p_finding_id for update;
  if not found then
    raise exception 'finding_comment_not_found' using errcode = 'P0002';
  end if;
  if v_fc.status in ('C', 'X') then
    return p_finding_id;
  end if;

  select * into v_job from survey.job where id = p_closing_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  update fleet.finding_comment
     set status = 'C',
         closed_by = private.uid(),
         closed_at = now(),
         closing_job_id = p_closing_job_id,
         is_active = false,
         updated_by = private.uid()
   where id = p_finding_id;

  update fleet.ship_retroactive_requirement
     set closed_job_id = p_closing_job_id,
         closed_at = now(),
         updated_by = private.uid(),
         updated_at = now(),
         row_version = row_version + 1
   where finding_comment_id = p_finding_id
     and closed_at is null;

  perform private.emit_event(
    'fleet.finding.closed', 'success', 'finding_comment', p_finding_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('closing_job_id', p_closing_job_id, 'evidence_doc_id', p_evidence_doc_id)
  );
  return p_finding_id;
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
          true, private.uid(), private.uid()
        ) returning id into v_new_cert_id;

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
     and sl.credit_periodical is true
     and sl.survey_catalog_id is not null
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

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TABLE IF NOT EXISTS retroactive_requirement (
    id uuid DEFAULT uuidv7(),
    code varchar(60) NOT NULL,
    title varchar(250) NOT NULL,
    description text NOT NULL,
    verification_guidance text,
    source_authority text NOT NULL,
    requirement_category text NOT NULL,
    convention_code text,
    flag_code varchar(3),
    regulatory_reference text NOT NULL,
    effective_date date NOT NULL,
    due_rule_type text NOT NULL,
    due_survey_catalog_id integer,
    fixed_due_date date,
    not_later_than_date date,
    requires_plan_approval boolean DEFAULT false NOT NULL,
    plan_approval_type_code text,
    status text DEFAULT 'draft' NOT NULL,
    supersedes_id uuid,
    approved_by uuid,
    approved_at timestamptz,
    approval_reason text,
    published_at timestamptz,
    withdrawn_by uuid,
    withdrawn_at timestamptz,
    withdrawal_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT retroactive_requirement_pk PRIMARY KEY (id),
    CONSTRAINT retroactive_requirement_code_uk UNIQUE (code),
    CONSTRAINT retroactive_requirement_supersedes_id_fkey FOREIGN KEY (supersedes_id) REFERENCES retroactive_requirement (id) ON DELETE SET NULL,
    CONSTRAINT retroactive_requirement_category_ck CHECK (requirement_category IN ('statutory'::text, 'class'::text)),
    CONSTRAINT retroactive_requirement_due_rule_ck CHECK (due_rule_type IN ('fixed_date'::text, 'first_survey_on_or_after'::text, 'next_drydock_on_or_after'::text, 'immediate'::text)),
    CONSTRAINT retroactive_requirement_due_rule_fields_ck CHECK (due_rule_type = 'fixed_date'::text AND fixed_due_date IS NOT NULL OR due_rule_type = 'first_survey_on_or_after'::text AND due_survey_catalog_id IS NOT NULL OR (due_rule_type IN ('next_drydock_on_or_after'::text, 'immediate'::text))),
    CONSTRAINT retroactive_requirement_four_eyes_ck CHECK (approved_by IS NULL OR created_by IS NULL OR approved_by <> created_by),
    CONSTRAINT retroactive_requirement_source_ck CHECK (source_authority IN ('imo'::text, 'iacs'::text, 'flag'::text, 'class_rule'::text)),
    CONSTRAINT retroactive_requirement_status_ck CHECK (status IN ('draft'::text, 'published'::text, 'superseded'::text, 'withdrawn'::text))
);

CREATE INDEX IF NOT EXISTS retroactive_requirement_effective_ix ON retroactive_requirement (effective_date);

CREATE INDEX IF NOT EXISTS retroactive_requirement_flag_ix ON retroactive_requirement (flag_code) WHERE (flag_code IS NOT NULL);

CREATE INDEX IF NOT EXISTS retroactive_requirement_status_ix ON retroactive_requirement (status);

ALTER TABLE retroactive_requirement ENABLE ROW LEVEL SECURITY;

CREATE POLICY retroactive_req_ext_read ON retroactive_requirement FOR SELECT TO ext_user USING (status = ANY (ARRAY['published', 'superseded']));

CREATE POLICY retroactive_req_staff_read ON retroactive_requirement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS retroactive_requirement_certificate (
    retroactive_requirement_id uuid,
    certificate_type_code varchar(10),
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT retroactive_req_cert_pk PRIMARY KEY (retroactive_requirement_id, certificate_type_code),
    CONSTRAINT retroactive_requirement_certifi_retroactive_requirement_id_fkey FOREIGN KEY (retroactive_requirement_id) REFERENCES retroactive_requirement (id) ON DELETE CASCADE
);

ALTER TABLE retroactive_requirement_certificate ENABLE ROW LEVEL SECURITY;

CREATE POLICY retroactive_req_cert_read ON retroactive_requirement_certificate FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS retroactive_requirement_condition (
    id integer GENERATED ALWAYS AS IDENTITY,
    retroactive_requirement_id uuid NOT NULL,
    condition_type varchar(40) NOT NULL,
    condition_operator varchar(10) DEFAULT 'eq' NOT NULL,
    condition_value text NOT NULL,
    condition_group integer DEFAULT 1 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT retroactive_requirement_condition_pkey PRIMARY KEY (id),
    CONSTRAINT retroactive_requirement_conditi_retroactive_requirement_id_fkey FOREIGN KEY (retroactive_requirement_id) REFERENCES retroactive_requirement (id) ON DELETE CASCADE,
    CONSTRAINT retroactive_req_cond_group_ck CHECK (condition_group >= 1),
    CONSTRAINT retroactive_req_cond_op_ck CHECK (condition_operator::text IN ('eq'::character varying, 'neq'::character varying, 'in'::character varying, 'not_in'::character varying)),
    CONSTRAINT retroactive_req_cond_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'dwt_gte'::character varying, 'dwt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'contract_date_on_or_after'::character varying, 'contract_date_before'::character varying, 'build_date_on_or_after'::character varying, 'build_date_before'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying))
);

CREATE INDEX IF NOT EXISTS retroactive_req_cond_req_ix ON retroactive_requirement_condition (retroactive_requirement_id);

ALTER TABLE retroactive_requirement_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY retroactive_req_cond_staff_read ON retroactive_requirement_condition FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE retroactive_requirement
ADD CONSTRAINT retroactive_requirement_convention_code_fkey FOREIGN KEY (convention_code) REFERENCES maritime_convention (code) ON DELETE RESTRICT;

ALTER TABLE retroactive_requirement
ADD CONSTRAINT retroactive_requirement_due_survey_catalog_id_fkey FOREIGN KEY (due_survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE RESTRICT;

ALTER TABLE retroactive_requirement
ADD CONSTRAINT retroactive_requirement_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE RESTRICT;

ALTER TABLE retroactive_requirement
ADD CONSTRAINT retroactive_requirement_plan_approval_type_code_fkey FOREIGN KEY (plan_approval_type_code) REFERENCES plan_approval_type (code) ON DELETE RESTRICT;

ALTER TABLE retroactive_requirement_certificate
ADD CONSTRAINT retroactive_requirement_certificate_certificate_type_code_fkey FOREIGN KEY (certificate_type_code) REFERENCES certificate_type (code) ON DELETE RESTRICT;

GRANT SELECT ON TABLE retroactive_requirement TO ext_user;

GRANT SELECT ON TABLE retroactive_requirement TO int_auditor;

GRANT SELECT ON TABLE retroactive_requirement TO int_compliance;

GRANT SELECT ON TABLE retroactive_requirement TO int_coordinator;

GRANT SELECT ON TABLE retroactive_requirement TO int_finance;

GRANT SELECT ON TABLE retroactive_requirement TO int_hr;

GRANT SELECT ON TABLE retroactive_requirement TO int_manager;

GRANT SELECT ON TABLE retroactive_requirement TO int_surveyor;

GRANT SELECT ON TABLE retroactive_requirement TO int_sysadmin;

GRANT SELECT ON TABLE retroactive_requirement TO int_training;

GRANT SELECT ON TABLE retroactive_requirement TO int_viewer;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO ext_user;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_auditor;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_compliance;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_coordinator;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_finance;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_hr;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_manager;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_surveyor;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_sysadmin;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_training;

GRANT SELECT ON TABLE retroactive_requirement_certificate TO int_viewer;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_auditor;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_compliance;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_coordinator;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_finance;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_hr;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_manager;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_surveyor;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_sysadmin;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_training;

GRANT SELECT ON TABLE retroactive_requirement_condition TO int_viewer;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

CREATE TABLE IF NOT EXISTS ship_retroactive_requirement (
    id uuid DEFAULT uuidv7(),
    ship_id uuid NOT NULL,
    retroactive_requirement_id uuid NOT NULL,
    applicability_status text DEFAULT 'applicable' NOT NULL,
    applicability_reason text,
    applicability_snapshot jsonb DEFAULT '{}' NOT NULL,
    computed_due_date date,
    due_survey_audit_id uuid,
    finding_comment_id uuid,
    exemption_document_id uuid,
    exclusion_reason text,
    evaluated_at timestamptz DEFAULT now() NOT NULL,
    evaluated_by uuid,
    closed_job_id uuid,
    closed_report_id uuid,
    closed_at timestamptz,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT ship_retroactive_req_pk PRIMARY KEY (id),
    CONSTRAINT ship_retroactive_req_uk UNIQUE (ship_id, retroactive_requirement_id),
    CONSTRAINT ship_retroactive_req_status_ck CHECK (applicability_status IN ('applicable'::text, 'not_applicable_verified'::text, 'exempted'::text, 'superseded'::text))
);

CREATE INDEX IF NOT EXISTS ship_retroactive_req_fc_ix ON ship_retroactive_requirement (finding_comment_id) WHERE (finding_comment_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS ship_retroactive_req_req_ix ON ship_retroactive_requirement (retroactive_requirement_id);

CREATE INDEX IF NOT EXISTS ship_retroactive_req_ship_ix ON ship_retroactive_requirement (ship_id);

ALTER TABLE ship_retroactive_requirement ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_retroactive_req_ext_read ON ship_retroactive_requirement FOR SELECT TO ext_user USING (private.ext_can_read_ship(ship_id));

CREATE POLICY ship_retroactive_req_staff_read ON ship_retroactive_requirement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_created_by_fkey FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_due_survey_audit_id_fkey FOREIGN KEY (due_survey_audit_id) REFERENCES survey_audit (id) ON DELETE SET NULL;

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_evaluated_by_fkey FOREIGN KEY (evaluated_by) REFERENCES iam.app_user (id);

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_exemption_document_id_fkey FOREIGN KEY (exemption_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_finding_comment_id_fkey FOREIGN KEY (finding_comment_id) REFERENCES finding_comment (id) ON DELETE SET NULL;

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_retroactive_requirement_id_fkey FOREIGN KEY (retroactive_requirement_id) REFERENCES core.retroactive_requirement (id) ON DELETE RESTRICT;

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_ship_id_fkey FOREIGN KEY (ship_id) REFERENCES ship (id) ON DELETE CASCADE;

ALTER TABLE ship_retroactive_requirement
ADD CONSTRAINT ship_retroactive_requirement_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER ship_retroactive_req_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON ship_retroactive_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

GRANT SELECT ON TABLE ship_retroactive_requirement TO ext_user;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_auditor;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_compliance;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_coordinator;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_finance;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_hr;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_manager;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_surveyor;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_sysadmin;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_training;

GRANT SELECT ON TABLE ship_retroactive_requirement TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION retroactive_requirement_preview_fleet(
    p_req_id uuid
)
RETURNS TABLE(ship_id uuid, imo_number text, ship_name text, flag_code varchar, type_iacs varchar, gross_tonnage numeric, keel_laid_date date, match_reason text, computed_due_date date, due_survey_catalog_code varchar, already_assigned boolean, current_applicability_status text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if v_role not in ('int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_compliance', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if not exists (select 1 from core.retroactive_requirement where id = p_req_id) then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  return query
  select
    s.id as ship_id,
    s.imo_number,
    s.name as ship_name,
    s.flag_code,
    s.type_iacs,
    s.gross_tonnage,
    s.keel_laid_date,
    ev.reason as match_reason,
    dd.computed_due_date,
    sac.code as due_survey_catalog_code,
    (srr.id is not null) as already_assigned,
    srr.applicability_status as current_applicability_status
  from fleet.ship s
  cross join lateral private.eval_retroactive_requirement_for_ship(s.id, p_req_id) ev
  left join lateral private.compute_retroactive_due_date(s.id, p_req_id) dd on true
  left join fleet.survey_audit sa on sa.id = dd.due_survey_audit_id
  left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
  left join fleet.ship_retroactive_requirement srr
    on srr.ship_id = s.id and srr.retroactive_requirement_id = p_req_id
  where s.is_active is true
    and ev.is_applicable is true
  order by dd.computed_due_date asc nulls last, s.name asc;
end;
$$;

CREATE OR REPLACE FUNCTION retroactive_requirement_publish(
    p_req_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.retroactive_requirement;
  v_reason text := trim(coalesce(p_reason, ''));
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: publishing retroactive requirements requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  if length(v_reason) < 5 then
    raise exception 'approval reason must be at least 5 characters' using errcode = '22023';
  end if;

  select * into v_row from core.retroactive_requirement where id = p_req_id for update;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  if v_row.status <> 'draft' then
    raise exception 'only draft retroactive requirements can be published (status=%)', v_row.status
      using errcode = '22023';
  end if;

  if v_row.created_by is not null and v_row.created_by = v_uid then
    raise exception 'four_eyes_violation: publisher must be different from creator'
      using errcode = '42501';
  end if;

  update core.retroactive_requirement
     set status = 'published',
         approved_by = v_uid,
         approved_at = now(),
         approval_reason = v_reason,
         published_at = now(),
         updated_by = v_uid,
         updated_at = now(),
         row_version = row_version + 1
   where id = p_req_id;

  perform private.emit_event(
    'core.retroactive_requirement.published', 'success', 'retroactive_requirement', p_req_id, null,
    v_reason, jsonb_build_object('code', v_row.code)
  );

  return p_req_id;
end;
$$;

CREATE OR REPLACE FUNCTION retroactive_requirement_rollout(
    p_req_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_req core.retroactive_requirement;
  v_ship_id uuid;
  v_res text;
  v_created int := 0;
  v_updated int := 0;
  v_superseded int := 0;
  v_skipped int := 0;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: fleet rollout requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  select * into v_req from core.retroactive_requirement where id = p_req_id;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;
  if v_req.status <> 'published' then
    raise exception 'only published retroactive requirements can be rolled out (status=%)', v_req.status
      using errcode = '22023';
  end if;

  for v_ship_id in
    select id from fleet.ship where is_active is true order by id
  loop
    v_res := private.sync_ship_retroactive_requirement(v_ship_id, p_req_id, v_uid);
    if v_res = 'created' then v_created := v_created + 1;
    elsif v_res = 'updated' then v_updated := v_updated + 1;
    elsif v_res = 'superseded' then v_superseded := v_superseded + 1;
    elsif v_res = 'skipped' then v_skipped := v_skipped + 1;
    end if;
  end loop;

  perform private.emit_event(
    'core.retroactive_requirement.rolled_out', 'success', 'retroactive_requirement', p_req_id, null,
    format('Rolled out %s to fleet (created=%s, updated=%s, superseded=%s, skipped=%s)',
           v_req.code, v_created, v_updated, v_superseded, v_skipped),
    jsonb_build_object(
      'code', v_req.code,
      'created', v_created,
      'updated', v_updated,
      'superseded', v_superseded,
      'skipped', v_skipped
    )
  );

  return jsonb_build_object(
    'retroactive_requirement_id', p_req_id,
    'code', v_req.code,
    'created', v_created,
    'updated', v_updated,
    'superseded', v_superseded,
    'skipped', v_skipped
  );
end;
$$;

CREATE OR REPLACE FUNCTION retroactive_requirement_save(
    p_id uuid DEFAULT NULL,
    p_code text DEFAULT NULL,
    p_title text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_verification_guidance text DEFAULT NULL,
    p_source_authority text DEFAULT NULL,
    p_requirement_category text DEFAULT NULL,
    p_convention_code text DEFAULT NULL,
    p_flag_code text DEFAULT NULL,
    p_regulatory_reference text DEFAULT NULL,
    p_effective_date date DEFAULT NULL,
    p_due_rule_type text DEFAULT NULL,
    p_due_survey_catalog_id integer DEFAULT NULL,
    p_fixed_due_date date DEFAULT NULL,
    p_not_later_than_date date DEFAULT NULL,
    p_requires_plan_approval boolean DEFAULT false,
    p_plan_approval_type_code text DEFAULT NULL,
    p_certificate_codes text[] DEFAULT NULL,
    p_conditions jsonb DEFAULT '[]'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_existing core.retroactive_requirement;
  v_id uuid;
  v_code text := upper(trim(coalesce(p_code, '')));
  v_title text := trim(coalesce(p_title, ''));
  v_desc text := trim(coalesce(p_description, ''));
  v_reg_ref text := trim(coalesce(p_regulatory_reference, ''));
  v_cond jsonb;
  v_cert text;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: retroactive requirement authoring requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  if v_code = '' or v_title = '' or v_desc = '' or v_reg_ref = '' then
    raise exception 'code, title, description, and regulatory_reference are required'
      using errcode = '22023';
  end if;

  if p_effective_date is null then
    raise exception 'effective_date is required' using errcode = '22023';
  end if;

  if p_due_rule_type = 'fixed_date' and p_fixed_due_date is null then
    raise exception 'fixed_due_date is required when due_rule_type is fixed_date' using errcode = '22023';
  end if;

  if p_due_rule_type = 'first_survey_on_or_after' and p_due_survey_catalog_id is null then
    raise exception 'due_survey_catalog_id is required when due_rule_type is first_survey_on_or_after' using errcode = '22023';
  end if;

  if p_id is null then
    insert into core.retroactive_requirement (
      code, title, description, verification_guidance,
      source_authority, requirement_category,
      convention_code, flag_code, regulatory_reference,
      effective_date, due_rule_type, due_survey_catalog_id,
      fixed_due_date, not_later_than_date,
      requires_plan_approval, plan_approval_type_code,
      status, created_by, updated_by
    ) values (
      v_code, v_title, v_desc, nullif(trim(coalesce(p_verification_guidance, '')), ''),
      p_source_authority, p_requirement_category,
      nullif(trim(coalesce(p_convention_code, '')), ''),
      nullif(upper(trim(coalesce(p_flag_code, ''))), ''),
      v_reg_ref,
      p_effective_date, p_due_rule_type, p_due_survey_catalog_id,
      p_fixed_due_date, p_not_later_than_date,
      coalesce(p_requires_plan_approval, false),
      nullif(trim(coalesce(p_plan_approval_type_code, '')), ''),
      'draft', v_uid, v_uid
    ) returning id into v_id;
  else
    select * into v_existing from core.retroactive_requirement where id = p_id for update;
    if not found then
      raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
    end if;
    if v_existing.status <> 'draft' then
      raise exception 'retroactive_requirement_immutable: only draft requirements can be edited (status=%)', v_existing.status
        using errcode = '42501';
    end if;

    update core.retroactive_requirement
       set code = v_code,
           title = v_title,
           description = v_desc,
           verification_guidance = nullif(trim(coalesce(p_verification_guidance, '')), ''),
           source_authority = p_source_authority,
           requirement_category = p_requirement_category,
           convention_code = nullif(trim(coalesce(p_convention_code, '')), ''),
           flag_code = nullif(upper(trim(coalesce(p_flag_code, ''))), ''),
           regulatory_reference = v_reg_ref,
           effective_date = p_effective_date,
           due_rule_type = p_due_rule_type,
           due_survey_catalog_id = p_due_survey_catalog_id,
           fixed_due_date = p_fixed_due_date,
           not_later_than_date = p_not_later_than_date,
           requires_plan_approval = coalesce(p_requires_plan_approval, false),
           plan_approval_type_code = nullif(trim(coalesce(p_plan_approval_type_code, '')), ''),
           updated_by = v_uid,
           updated_at = now(),
           row_version = row_version + 1
     where id = p_id;
    v_id := p_id;
  end if;

  -- Replace affected certificates if provided
  if p_certificate_codes is not null then
    delete from core.retroactive_requirement_certificate
     where retroactive_requirement_id = v_id;
    foreach v_cert in array p_certificate_codes loop
      if nullif(trim(v_cert), '') is not null then
        insert into core.retroactive_requirement_certificate (retroactive_requirement_id, certificate_type_code)
        values (v_id, upper(trim(v_cert)))
        on conflict do nothing;
      end if;
    end loop;
  end if;

  -- Replace DNF applicability conditions if provided
  if p_conditions is not null then
    if jsonb_typeof(p_conditions) <> 'array' then
      raise exception 'p_conditions must be a JSON array' using errcode = '22023';
    end if;
    delete from core.retroactive_requirement_condition
     where retroactive_requirement_id = v_id;
    for v_cond in select * from jsonb_array_elements(p_conditions) loop
      insert into core.retroactive_requirement_condition (
        retroactive_requirement_id,
        condition_type,
        condition_operator,
        condition_value,
        condition_group
      ) values (
        v_id,
        trim(coalesce(v_cond->>'condition_type', '')),
        coalesce(nullif(trim(v_cond->>'condition_operator'), ''), 'eq'),
        trim(coalesce(v_cond->>'condition_value', '')),
        coalesce((v_cond->>'condition_group')::int, 1)
      );
    end loop;
  end if;

  perform private.emit_event(
    case when p_id is null then 'core.retroactive_requirement.created' else 'core.retroactive_requirement.updated' end,
    'success', 'retroactive_requirement', v_id, null,
    format('Saved draft retroactive requirement %s', v_code),
    jsonb_build_object('code', v_code, 'source_authority', p_source_authority, 'due_rule_type', p_due_rule_type)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION retroactive_requirement_withdraw(
    p_req_id uuid,
    p_status text,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row core.retroactive_requirement;
  v_reason text := trim(coalesce(p_reason, ''));
  v_ship_id uuid;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
    raise exception 'forbidden: withdrawing retroactive requirements requires compliance, manager, or sysadmin role'
      using errcode = '42501';
  end if;

  if p_status not in ('withdrawn', 'superseded') then
    raise exception 'p_status must be withdrawn or superseded' using errcode = '22023';
  end if;

  if length(v_reason) < 5 then
    raise exception 'withdrawal reason must be at least 5 characters' using errcode = '22023';
  end if;

  select * into v_row from core.retroactive_requirement where id = p_req_id for update;
  if not found then
    raise exception 'retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  update core.retroactive_requirement
     set status = p_status,
         withdrawn_by = v_uid,
         withdrawn_at = now(),
         withdrawal_reason = v_reason,
         updated_by = v_uid,
         updated_at = now(),
         row_version = row_version + 1
   where id = p_req_id;

  -- Supersede open ship assignments for withdrawn/superseded requirements
  for v_ship_id in
    select ship_id
      from fleet.ship_retroactive_requirement
     where retroactive_requirement_id = p_req_id
       and applicability_status = 'applicable'
  loop
    perform private.sync_ship_retroactive_requirement(v_ship_id, p_req_id, v_uid);
  end loop;

  perform private.emit_event(
    'core.retroactive_requirement.' || p_status, 'success', 'retroactive_requirement', p_req_id, null,
    v_reason, jsonb_build_object('code', v_row.code)
  );

  return p_req_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_retroactive_requirement_set_status(
    p_ship_req_id uuid,
    p_status text,
    p_reason text,
    p_exemption_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_row fleet.ship_retroactive_requirement;
  v_req core.retroactive_requirement;
  v_reason text := trim(coalesce(p_reason, ''));
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_surveyor', 'int_sysadmin') then
    raise exception 'forbidden: updating ship retroactive requirement status requires compliance, manager, surveyor, or sysadmin role'
      using errcode = '42501';
  end if;

  if p_status not in ('applicable', 'not_applicable_verified', 'exempted') then
    raise exception 'p_status must be applicable, not_applicable_verified, or exempted' using errcode = '22023';
  end if;

  if length(v_reason) < 5 then
    raise exception 'reason must be at least 5 characters' using errcode = '22023';
  end if;

  select * into v_row from fleet.ship_retroactive_requirement where id = p_ship_req_id for update;
  if not found then
    raise exception 'ship_retroactive_requirement_not_found' using errcode = 'P0002';
  end if;

  select * into v_req from core.retroactive_requirement where id = v_row.retroactive_requirement_id;

  if p_exemption_document_id is not null then
    perform private.assert_clean_source_document(p_exemption_document_id);
  end if;

  if p_status in ('not_applicable_verified', 'exempted') then
    if v_row.finding_comment_id is not null then
      update fleet.finding_comment
         set status = 'X',
             is_active = false,
             flag_concurrence_doc_id = coalesce(p_exemption_document_id, flag_concurrence_doc_id),
             updated_by = v_uid,
             updated_at = now(),
             row_version = row_version + 1
       where id = v_row.finding_comment_id
         and status <> 'C';
    end if;

    update fleet.ship_retroactive_requirement
       set applicability_status = p_status,
           exclusion_reason = v_reason,
           exemption_document_id = coalesce(p_exemption_document_id, exemption_document_id),
           evaluated_at = now(),
           evaluated_by = v_uid,
           updated_by = v_uid,
           updated_at = now(),
           row_version = row_version + 1
     where id = p_ship_req_id;
  else
    -- Restore to applicable
    update fleet.ship_retroactive_requirement
       set applicability_status = 'superseded',
           exclusion_reason = null,
           updated_by = v_uid,
           updated_at = now(),
           row_version = row_version + 1
     where id = p_ship_req_id;
    perform private.sync_ship_retroactive_requirement(v_row.ship_id, v_row.retroactive_requirement_id, v_uid);
  end if;

  perform private.emit_event(
    'fleet.ship_retroactive_requirement.status_changed', 'success', 'ship_retroactive_requirement', p_ship_req_id, null,
    v_reason,
    jsonb_build_object(
      'ship_id', v_row.ship_id,
      'requirement_code', v_req.code,
      'new_status', p_status,
      'exemption_document_id', p_exemption_document_id
    )
  );

  return p_ship_req_id;
end;
$$;

CREATE OR REPLACE FUNCTION ship_retroactive_requirements_sync(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_uid uuid := private.uid();
  v_summary jsonb;
begin
  if v_role not in ('int_compliance', 'int_manager', 'int_coordinator', 'int_surveyor', 'int_sysadmin') then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if not exists (select 1 from fleet.ship where id = p_ship_id) then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  v_summary := private.sync_ship_all_retroactive_requirements(p_ship_id, v_uid);

  perform private.emit_event(
    'fleet.ship.retroactive_requirements_synced', 'success', 'ship', p_ship_id, null,
    'Re-evaluated published retroactive requirements for ship',
    v_summary
  );

  return v_summary;
end;
$$;

CREATE OR REPLACE VIEW retroactive_requirement_conditions WITH (security_invoker=true) AS
 SELECT id,
    retroactive_requirement_id,
    condition_type,
    condition_operator,
    condition_value,
    condition_group,
    created_at
   FROM core.retroactive_requirement_condition c
  ORDER BY retroactive_requirement_id, condition_group, id;

CREATE OR REPLACE VIEW retroactive_requirements WITH (security_invoker=true) AS
 SELECT rr.id,
    rr.code,
    rr.title,
    rr.description,
    rr.verification_guidance,
    rr.source_authority,
    rr.requirement_category,
    rr.convention_code,
    mc.short_name AS convention_short_name,
    rr.flag_code,
    f.name AS flag_name,
    rr.regulatory_reference,
    rr.effective_date,
    rr.due_rule_type,
    rr.due_survey_catalog_id,
    sac.code AS due_survey_catalog_code,
    sac.name AS due_survey_catalog_name,
    rr.fixed_due_date,
    rr.not_later_than_date,
    rr.requires_plan_approval,
    rr.plan_approval_type_code,
    rr.status,
    rr.supersedes_id,
    rr.approved_by,
    rr.approved_at,
    rr.approval_reason,
    rr.published_at,
    rr.withdrawn_by,
    rr.withdrawn_at,
    rr.withdrawal_reason,
    rr.created_at,
    rr.created_by,
    rr.updated_at,
    rr.updated_by,
    rr.row_version,
    COALESCE(( SELECT array_agg(rrc.certificate_type_code ORDER BY rrc.certificate_type_code) AS array_agg
           FROM core.retroactive_requirement_certificate rrc
          WHERE rrc.retroactive_requirement_id = rr.id), ARRAY[]::character varying[]) AS affected_certificate_codes,
    ( SELECT count(*)::integer AS count
           FROM core.retroactive_requirement_condition c
          WHERE c.retroactive_requirement_id = rr.id) AS condition_count,
    ( SELECT count(*)::integer AS count
           FROM fleet.ship_retroactive_requirement srr
          WHERE srr.retroactive_requirement_id = rr.id AND srr.applicability_status = 'applicable'::text) AS applicable_count,
    ( SELECT count(*)::integer AS count
           FROM fleet.ship_retroactive_requirement srr
             JOIN fleet.finding_comment fc ON fc.id = srr.finding_comment_id
          WHERE srr.retroactive_requirement_id = rr.id AND srr.applicability_status = 'applicable'::text AND fc.status::text = 'C'::text) AS closed_count,
    ( SELECT count(*)::integer AS count
           FROM fleet.ship_retroactive_requirement srr
             JOIN fleet.finding_comment fc ON fc.id = srr.finding_comment_id
          WHERE srr.retroactive_requirement_id = rr.id AND srr.applicability_status = 'applicable'::text AND (fc.status::text = 'O'::text OR (fc.status::text = 'A'::text OR fc.status::text = 'P'::text) AND COALESCE(fc.postponed_due_date, fc.due_date) < CURRENT_DATE)) AS overdue_count,
    ( SELECT count(*)::integer AS count
           FROM fleet.ship_retroactive_requirement srr
          WHERE srr.retroactive_requirement_id = rr.id AND srr.applicability_status = 'exempted'::text) AS exempted_count,
    ( SELECT count(*)::integer AS count
           FROM fleet.ship_retroactive_requirement srr
          WHERE srr.retroactive_requirement_id = rr.id AND srr.applicability_status = 'not_applicable_verified'::text) AS not_applicable_count
   FROM core.retroactive_requirement rr
     LEFT JOIN core.maritime_convention mc ON mc.code = rr.convention_code
     LEFT JOIN core.flag f ON f.code::text = rr.flag_code::text
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = rr.due_survey_catalog_id
  ORDER BY rr.effective_date DESC, rr.code;

CREATE OR REPLACE VIEW ship_retroactive_requirements WITH (security_invoker=true) AS
 SELECT srr.id,
    srr.ship_id,
    s.imo_number,
    s.name AS ship_name,
    srr.retroactive_requirement_id,
    rr.code AS requirement_code,
    rr.title AS requirement_title,
    rr.description AS requirement_description,
    rr.verification_guidance,
    rr.source_authority,
    rr.requirement_category,
    rr.convention_code,
    rr.flag_code AS requirement_flag_code,
    rr.regulatory_reference,
    rr.effective_date,
    rr.due_rule_type,
    rr.requires_plan_approval,
    rr.plan_approval_type_code,
    rr.status AS requirement_status,
    srr.applicability_status,
    srr.applicability_reason,
    srr.applicability_snapshot,
    srr.computed_due_date,
    srr.due_survey_audit_id,
    sa.description AS due_survey_description,
    sac.code AS due_survey_catalog_code,
    srr.finding_comment_id,
    fc.status AS finding_status,
    fc.due_date AS finding_due_date,
    fc.postponed_due_date AS finding_postponed_due_date,
    fc.flag_concurrence_doc_id,
        CASE
            WHEN srr.applicability_status = 'exempted'::text THEN 'exempted'::text
            WHEN srr.applicability_status = 'not_applicable_verified'::text THEN 'not_applicable'::text
            WHEN srr.applicability_status = 'superseded'::text THEN 'superseded'::text
            WHEN fc.status::text = 'C'::text OR srr.closed_at IS NOT NULL THEN 'closed'::text
            WHEN fc.status::text = 'O'::text OR (fc.status::text = 'A'::text OR fc.status::text = 'P'::text) AND COALESCE(fc.postponed_due_date, fc.due_date, srr.computed_due_date) < CURRENT_DATE THEN 'overdue'::text
            WHEN fc.status::text = 'P'::text THEN 'postponed'::text
            ELSE 'open'::text
        END AS compliance_state,
    srr.exemption_document_id,
    srr.exclusion_reason,
    srr.evaluated_at,
    srr.closed_job_id,
    srr.closed_report_id,
    srr.closed_at,
    srr.row_version
   FROM fleet.ship_retroactive_requirement srr
     JOIN fleet.ship s ON s.id = srr.ship_id
     JOIN core.retroactive_requirement rr ON rr.id = srr.retroactive_requirement_id
     LEFT JOIN fleet.finding_comment fc ON fc.id = srr.finding_comment_id
     LEFT JOIN fleet.survey_audit sa ON sa.id = srr.due_survey_audit_id
     LEFT JOIN core.survey_audit_catalog sac ON sac.id = sa.survey_catalog_id
  ORDER BY (COALESCE(fc.postponed_due_date, fc.due_date, srr.computed_due_date)), rr.code;

REVOKE EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION retroactive_requirement_publish(p_req_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION retroactive_requirement_rollout(p_req_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION retroactive_requirement_save(p_id uuid, p_code text, p_title text, p_description text, p_verification_guidance text, p_source_authority text, p_requirement_category text, p_convention_code text, p_flag_code text, p_regulatory_reference text, p_effective_date date, p_due_rule_type text, p_due_survey_catalog_id integer, p_fixed_due_date date, p_not_later_than_date date, p_requires_plan_approval boolean, p_plan_approval_type_code text, p_certificate_codes text[], p_conditions jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION retroactive_requirement_withdraw(p_req_id uuid, p_status text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_retroactive_requirement_set_status(p_ship_req_id uuid, p_status text, p_reason text, p_exemption_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_retroactive_requirements_sync(p_ship_id uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION retroactive_requirement_preview_fleet(p_req_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION retroactive_requirement_publish(p_req_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION retroactive_requirement_publish(p_req_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION retroactive_requirement_publish(p_req_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION retroactive_requirement_rollout(p_req_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION retroactive_requirement_rollout(p_req_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION retroactive_requirement_rollout(p_req_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION retroactive_requirement_save(p_id uuid, p_code text, p_title text, p_description text, p_verification_guidance text, p_source_authority text, p_requirement_category text, p_convention_code text, p_flag_code text, p_regulatory_reference text, p_effective_date date, p_due_rule_type text, p_due_survey_catalog_id integer, p_fixed_due_date date, p_not_later_than_date date, p_requires_plan_approval boolean, p_plan_approval_type_code text, p_certificate_codes text[], p_conditions jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION retroactive_requirement_save(p_id uuid, p_code text, p_title text, p_description text, p_verification_guidance text, p_source_authority text, p_requirement_category text, p_convention_code text, p_flag_code text, p_regulatory_reference text, p_effective_date date, p_due_rule_type text, p_due_survey_catalog_id integer, p_fixed_due_date date, p_not_later_than_date date, p_requires_plan_approval boolean, p_plan_approval_type_code text, p_certificate_codes text[], p_conditions jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION retroactive_requirement_save(p_id uuid, p_code text, p_title text, p_description text, p_verification_guidance text, p_source_authority text, p_requirement_category text, p_convention_code text, p_flag_code text, p_regulatory_reference text, p_effective_date date, p_due_rule_type text, p_due_survey_catalog_id integer, p_fixed_due_date date, p_not_later_than_date date, p_requires_plan_approval boolean, p_plan_approval_type_code text, p_certificate_codes text[], p_conditions jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION retroactive_requirement_withdraw(p_req_id uuid, p_status text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION retroactive_requirement_withdraw(p_req_id uuid, p_status text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION retroactive_requirement_withdraw(p_req_id uuid, p_status text, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirement_set_status(p_ship_req_id uuid, p_status text, p_reason text, p_exemption_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirement_set_status(p_ship_req_id uuid, p_status text, p_reason text, p_exemption_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirement_set_status(p_ship_req_id uuid, p_status text, p_reason text, p_exemption_document_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirement_set_status(p_ship_req_id uuid, p_status text, p_reason text, p_exemption_document_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirements_sync(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirements_sync(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirements_sync(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirements_sync(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_retroactive_requirements_sync(p_ship_id uuid) TO int_sysadmin;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_auditor;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_compliance;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_coordinator;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_finance;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_hr;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_manager;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_surveyor;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_sysadmin;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_training;

GRANT SELECT ON TABLE retroactive_requirement_conditions TO int_viewer;

GRANT SELECT ON TABLE retroactive_requirements TO int_auditor;

GRANT SELECT ON TABLE retroactive_requirements TO int_compliance;

GRANT SELECT ON TABLE retroactive_requirements TO int_coordinator;

GRANT SELECT ON TABLE retroactive_requirements TO int_finance;

GRANT SELECT ON TABLE retroactive_requirements TO int_hr;

GRANT SELECT ON TABLE retroactive_requirements TO int_manager;

GRANT SELECT ON TABLE retroactive_requirements TO int_surveyor;

GRANT SELECT ON TABLE retroactive_requirements TO int_sysadmin;

GRANT SELECT ON TABLE retroactive_requirements TO int_training;

GRANT SELECT ON TABLE retroactive_requirements TO int_viewer;

GRANT SELECT ON TABLE ship_retroactive_requirements TO ext_user;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_auditor;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_compliance;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_coordinator;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_finance;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_hr;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_manager;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_surveyor;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_sysadmin;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_training;

GRANT SELECT ON TABLE ship_retroactive_requirements TO int_viewer;

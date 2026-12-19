-- =============================================================================
-- ADR-0043: Retroactive Requirements Private Engine
-- Deterministic DNF applicability evaluation, dynamic due-date computation,
-- and idempotent fleet synchronization into fleet.ship_retroactive_requirement
-- and fleet.finding_comment (finding_type = 'R').
-- =============================================================================

create function private.eval_retroactive_requirement_for_ship(
  p_ship_id uuid,
  p_req_id uuid
)
returns table (
  is_applicable boolean,
  matched_group integer,
  reason text,
  snapshot jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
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
        when 'length_oa_gte' then
          v_cond_ok := v_ship.length_oa is not null and v_ship.length_oa >= v_val::numeric;
        when 'length_oa_lt' then
          v_cond_ok := v_ship.length_oa is not null and v_ship.length_oa < v_val::numeric;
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
        when 'ship_age_gte' then
          v_cond_ok := v_ship_age is not null and v_ship_age >= v_val::numeric;
        when 'ship_age_lt' then
          v_cond_ok := v_ship_age is not null and v_ship_age < v_val::numeric;
        when 'certificate_code' then
          v_cond_ok := case v_cond.condition_operator
            when 'eq' then upper(v_val) = any(v_certs)
            when 'neq' then not (upper(v_val) = any(v_certs))
            when 'in' then v_certs && array(select upper(x) from unnest(v_vals) as x)
            when 'not_in' then not (v_certs && array(select upper(x) from unnest(v_vals) as x))
            else false
          end;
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

create function private.compute_retroactive_due_date(
  p_ship_id uuid,
  p_req_id uuid
)
returns table (
  computed_due_date date,
  due_survey_audit_id uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_req core.retroactive_requirement;
  v_sa_id uuid;
  v_sa_due date;
  v_due date;
  v_has_certs boolean;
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
  elsif v_req.due_rule_type = 'first_survey_any_on_or_after' then
    -- IMO MSC.1/Circ.1290 "First Survey": first Annual, Intermediate, Periodical, or Renewal survey
    -- of the affected certificate(s) on or after effective_date (whichever comes first).
    select exists (
      select 1 from core.retroactive_requirement_certificate rrc
       where rrc.retroactive_requirement_id = p_req_id
    ) into v_has_certs;

    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.obligation_kind in ('annual', 'intermediate', 'periodical', 'renewal')
         or sac.survey_audit_type_code in ('A', 'In', 'P', 'R')
       )
       and (
         not v_has_certs
         or exists (
           select 1 from core.retroactive_requirement_certificate rrc
            where rrc.retroactive_requirement_id = p_req_id
              and rrc.certificate_type_code = sac.certificate_type_code
         )
       )
       and coalesce(sa.extension_until, sa.postponement_date, sa.due_date) >= v_req.effective_date
     order by coalesce(sa.extension_until, sa.postponement_date, sa.due_date) asc, sa.id asc
     limit 1;
    v_due := coalesce(v_sa_due, v_req.not_later_than_date, v_req.effective_date);
  elsif v_req.due_rule_type = 'first_intermediate_or_renewal_on_or_after' then
    -- IACS / MARPOL standard: first Intermediate or Renewal survey of the affected certificate(s)
    -- on or after effective_date (whichever comes first).
    select exists (
      select 1 from core.retroactive_requirement_certificate rrc
       where rrc.retroactive_requirement_id = p_req_id
    ) into v_has_certs;

    select sa.id, coalesce(sa.extension_until, sa.postponement_date, sa.due_date)
      into v_sa_id, v_sa_due
      from fleet.survey_audit sa
      join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
     where sa.ship_id = p_ship_id
       and sa.is_active is true
       and sa.completed_for_cycle is false
       and (
         sac.obligation_kind in ('intermediate', 'renewal')
         or sac.survey_audit_type_code in ('In', 'R')
       )
       and (
         not v_has_certs
         or exists (
           select 1 from core.retroactive_requirement_certificate rrc
            where rrc.retroactive_requirement_id = p_req_id
              and rrc.certificate_type_code = sac.certificate_type_code
         )
       )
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

create function private.sync_ship_retroactive_requirement(
  p_ship_id uuid,
  p_req_id uuid,
  p_actor_id uuid default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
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

create function private.sync_ship_all_retroactive_requirements(
  p_ship_id uuid,
  p_actor_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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

revoke all on function private.eval_retroactive_requirement_for_ship(uuid, uuid) from public;
revoke all on function private.compute_retroactive_due_date(uuid, uuid) from public;
revoke all on function private.sync_ship_retroactive_requirement(uuid, uuid, uuid) from public;
revoke all on function private.sync_ship_all_retroactive_requirements(uuid, uuid) from public;

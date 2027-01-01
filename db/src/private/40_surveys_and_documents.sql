-- Multi-type vessel helpers backed by fleet.ship_type.
create or replace function private.ship_all_types_iacs(p_ship_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_codes text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct upper(btrim(st.type_iacs::text)) order by upper(btrim(st.type_iacs::text))), '{}'::text[])
    into v_codes
    from fleet.ship_type st
   where st.ship_id = p_ship_id
     and st.type_iacs is not null;
  return v_codes;
end;
$$;

revoke all on function private.ship_all_types_iacs(uuid) from public;
grant execute on function private.ship_all_types_iacs(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.ship_all_types_mms(p_ship_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_codes text[];
begin
  if p_ship_id is null then
    return '{}'::text[];
  end if;
  select coalesce(array_agg(distinct upper(btrim(st.type_mms::text)) order by upper(btrim(st.type_mms::text))), '{}'::text[])
    into v_codes
    from fleet.ship_type st
   where st.ship_id = p_ship_id
     and st.type_mms is not null;
  return v_codes;
end;
$$;

revoke all on function private.ship_all_types_mms(uuid) from public;
grant execute on function private.ship_all_types_mms(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.ship_primary_type_iacs(p_ship_id uuid)
returns varchar(2)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_code varchar(2);
begin
  if p_ship_id is null then
    return null;
  end if;
  select st.type_iacs
    into v_code
    from fleet.ship_type st
   where st.ship_id = p_ship_id
   order by st.is_primary desc, st.created_at asc, st.id asc
   limit 1;
  return v_code;
end;
$$;

revoke all on function private.ship_primary_type_iacs(uuid) from public;
grant execute on function private.ship_primary_type_iacs(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;

create or replace function private.ship_primary_type_mms(p_ship_id uuid)
returns varchar(2)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_code varchar(2);
begin
  if p_ship_id is null then
    return null;
  end if;
  select st.type_mms
    into v_code
    from fleet.ship_type st
   where st.ship_id = p_ship_id
   order by st.is_primary desc, st.created_at asc, st.id asc
   limit 1;
  return v_code;
end;
$$;

revoke all on function private.ship_primary_type_mms(uuid) from public;
grant execute on function private.ship_primary_type_mms(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin, worker;


create function private.survey_request_office_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_type text;
begin
  select unit_type into v_type from core.org_unit where id = new.office_unit_id and active;
  if v_type is null or v_type not in ('station', 'regional_office') then
    raise exception 'office_unit_id must reference an active station or regional office' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function private.survey_request_office_check() from public;

-- ADR-0029 §1.2: Shared email-list normalizer and validator used by create & update.
create function private.normalize_additional_emails(p_emails text[])
returns text[]
language plpgsql
immutable
security definer
set search_path = ''
as $$
declare
  v_emails text[] := '{}'::text[];
begin
  if coalesce(cardinality(p_emails), 0) > 20 then
    raise exception 'too_many_additional_emails' using errcode = '22023';
  end if;

  select coalesce(array_agg(email order by first_ord), '{}'::text[])
    into v_emails
    from (
      select lower(btrim(e)) as email, min(ord) as first_ord
        from unnest(coalesce(p_emails, '{}'::text[])) with ordinality as t(e, ord)
       where nullif(btrim(e), '') is not null
       group by lower(btrim(e))
    ) s;

  if cardinality(v_emails) > 20 then
    raise exception 'too_many_additional_emails' using errcode = '22023';
  end if;

  if exists (
    select 1
      from unnest(v_emails) as e
     where length(e) < 3
        or length(e) > 254
        or e !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$'
  ) then
    raise exception 'invalid_additional_email' using errcode = '22023';
  end if;

  return v_emails;
end;
$$;

revoke all on function private.normalize_additional_emails(text[]) from public;

-- ADR-0029 §1.2: Shared station auto-routing helper used by create & update.
create function private.resolve_survey_request_office(
  p_request_kind text,
  p_ship_id uuid,
  p_org_id uuid,
  p_office_unit_id uuid,
  p_port_code text,
  p_port_name text,
  p_role text
)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_office_unit_id uuid := p_office_unit_id;
  v_port_code_upper text := nullif(upper(btrim(p_port_code)), '');
  v_port_name_lower text := nullif(lower(btrim(p_port_name)), '');
  v_station_type text;
begin
  if v_office_unit_id is null then
    -- Company-level DOC requests route directly to the company's responsible office when set.
    if p_request_kind = 'doc' then
      select o.responsible_office_unit_id
        into v_office_unit_id
        from party.organization o
        join core.org_unit u on u.id = o.responsible_office_unit_id
       where o.id = p_org_id
         and o.status = 'active'
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           p_role not in ('int_coordinator', 'int_manager')
           or u.id = any (private.my_handling_offices())
         );
    end if;

    -- 1. Try matching port information against active stations.
    if v_office_unit_id is null then
      select u.id into v_office_unit_id
        from core.org_unit u
       where u.unit_type = 'station'
         and u.active
         and (
           p_role not in ('int_coordinator', 'int_manager')
           or u.id = any (private.my_handling_offices())
         )
         and (
           (v_port_code_upper is not null and (v_port_code_upper = upper(u.code) or right(v_port_code_upper, 3) = upper(u.code)))
           or (
             v_port_name_lower is not null
             and (
               v_port_name_lower = lower(u.code)
               or (
                 length(regexp_replace(lower(u.name), '\s+station$', '')) >= 3
                 and v_port_name_lower like '%' || regexp_replace(lower(u.name), '\s+station$', '') || '%'
               )
             )
           )
         )
       order by
         case
           when v_port_code_upper is not null and (v_port_code_upper = upper(u.code) or right(v_port_code_upper, 3) = upper(u.code)) then 0
           else 1
         end,
         u.code asc
       limit 1;
    end if;

    -- 2. If port cannot be auto-assigned, route to vessel responsible office -> DOC company -> requesting org.
    if v_office_unit_id is null and p_request_kind = 'ship' then
      select u.id
        into v_office_unit_id
        from fleet.ship s
        join core.org_unit u on u.id = s.responsible_office_unit_id
       where s.id = p_ship_id
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           p_role not in ('int_coordinator', 'int_manager')
           or u.id = any (private.my_handling_offices())
         );

      if v_office_unit_id is null then
        select u.id
          into v_office_unit_id
          from fleet.ship_party sp
          join party.organization o on o.id = sp.org_id
          join core.org_unit u on u.id = o.responsible_office_unit_id
         where sp.ship_id = p_ship_id
           and sp.party_role = 'doc_company'
           and sp.valid @> now()
           and o.status = 'active'
           and u.active
           and u.unit_type in ('station', 'regional_office')
           and (
             p_role not in ('int_coordinator', 'int_manager')
             or u.id = any (private.my_handling_offices())
           )
         order by lower(sp.valid) desc
         limit 1;
      end if;

      if v_office_unit_id is null then
        select u.id
          into v_office_unit_id
          from party.organization o
          join core.org_unit u on u.id = o.responsible_office_unit_id
         where o.id = p_org_id
           and o.status = 'active'
           and u.active
           and u.unit_type in ('station', 'regional_office')
           and (
             p_role not in ('int_coordinator', 'int_manager')
             or u.id = any (private.my_handling_offices())
           );
      end if;
    end if;

    -- 3. Final fallback when neither port nor responsible office resolves an office.
    if v_office_unit_id is null and p_role in ('int_coordinator', 'int_manager') then
      select u.id into v_office_unit_id
        from core.org_unit u
       where u.active
         and u.unit_type in ('station', 'regional_office')
         and u.id = any (private.my_handling_offices())
       order by
         case when u.unit_type = 'station' then 0 else 1 end,
         u.code asc
       limit 1;
    end if;

    if v_office_unit_id is null then
      select u.id into v_office_unit_id
        from core.org_unit u
       where u.unit_type = 'station'
         and u.active
       order by
         case
           when exists (
             select 1 from core.routing_rule rr
              where rr.work_type = 'survey.request'
                and rr.handling_unit_id = u.id
                and rr.valid @> now()
           ) then 0
           when u.code = 'SHA' then 1
           else 2
         end,
         u.code asc
       limit 1;
    end if;
  end if;

  select unit_type into v_station_type from core.org_unit where id = v_office_unit_id and active;
  if v_station_type is null or v_station_type not in ('station', 'regional_office') then
    raise exception 'office_unit_id must reference an active station or regional office' using errcode = '23514';
  end if;

  return v_office_unit_id;
end;
$$;

revoke all on function private.resolve_survey_request_office(text, uuid, uuid, uuid, text, text, text) from public;

-- ADR-0029 §3.3: Prevent reviewer from appearing in survey.job_participant on the same job.
create function private.job_participant_sod_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_lead uuid;
  v_reviewer uuid;
begin
  select j.lead_user_id, j.reviewer_user_id
    into v_lead, v_reviewer
    from survey.job j
   where j.id = new.job_id;

  if v_reviewer is not null and new.user_id = v_reviewer then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if v_lead is not null and new.user_id = v_lead then
    raise exception 'lead_cannot_be_participant' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.job_participant_sod_check() from public;

create function private.job_reviewer_sod_check()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.reviewer_user_id is not null and exists (
    select 1
      from survey.job_participant jp
     where jp.job_id = new.id
       and jp.user_id = new.reviewer_user_id
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function private.job_reviewer_sod_check() from public;

-- ADR-0029 Phase 5: Resolve handling_unit_id for routed streams (routed manual_support).
create function private.resolve_job_handling_unit(
  p_job_type text,
  p_office_unit_id uuid
)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_unit_id uuid;
begin
  if p_job_type = 'manual_support' then
    select rr.handling_unit_id
      into v_unit_id
      from core.routing_rule rr
      join core.org_unit u on u.id = rr.handling_unit_id
     where rr.work_type = 'manual_support.job'
       and rr.valid @> now()
       and u.active is true
     order by u.code asc
     limit 1;
    return v_unit_id;
  end if;

  return null;
end;
$$;

revoke all on function private.resolve_job_handling_unit(text, uuid) from public;

create function private.user_active_grade(p_user_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
   where sp.user_id = p_user_id
     and sp.valid @> now()
   order by jt.grade desc
   limit 1;
$$;

revoke all on function private.user_active_grade(uuid) from public;

create function private.user_has_active_qualification(
  p_user_id uuid,
  p_action_code text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from qual.staff_matrix_entry sme
      join qual.matrix_row r on r.code = sme.row_code
     where sme.user_id = p_user_id
       and sme.revoked_at is null
       and sme.status = 'active'
       and sme.valid @> now()
       and (
         (p_action_code = 'survey.report.release'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level in ('Q', 'L'))
         or (p_action_code = 'survey.report.countersign'
           and r.section in ('class', 'class_module', 'statutory')
           and sme.level = 'L')
         or (p_action_code = 'audit_trail.report.release'
           and (r.section = 'auditor' or r.code in ('ISM', 'ISPS', 'MLC'))
           and sme.level in ('Q', 'L'))
         or (p_action_code in ('mts.report.technical_review', 'mts.condition_of_class.approve')
           and (
             ((r.section = 'plan_approval' or r.code like 'PA_%') and sme.level in ('Q', 'L'))
             or (r.section in ('class', 'class_module', 'statutory') and sme.level = 'L')
           ))
       )
  );
$$;

revoke all on function private.user_has_active_qualification(uuid, text) from public;

-- RO Code Phase 3/4: Returns true if the staff member has a recorded activity monitoring
-- result whose latest outcome is 'unsatisfactory' or whose next_monitoring_due has passed.
create function private.user_has_overdue_monitoring(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  with latest as (
    select outcome, next_monitoring_due
      from qual.activity_monitoring_record
     where monitored_user_id = p_user_id
     order by monitoring_date desc, created_at desc
     limit 1
  )
  select coalesce(
    (select outcome = 'unsatisfactory' or next_monitoring_due < current_date from latest),
    false
  );
$$;

revoke all on function private.user_has_overdue_monitoring(uuid) from public;

-- ADR-0030 Phase 4: Returns true if the staff member holds an active flag administration
-- delegation (either dedicated qual.flag_authorization or flag_codes on an active qualification).
create function private.user_has_flag_authorization(p_user_id uuid, p_flag_code text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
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

revoke all on function private.user_has_flag_authorization(uuid, text) from public;

-- ADR-0029 §3.4 & ADR-0030: Enforce job-family and active qualification eligibility
-- for both lead execution and independent technical review across all 6 job streams.
create function private.assert_job_assignee_eligible(
  p_job_type text,
  p_user_id uuid,
  p_role_slot text,
  p_lead_grade integer default null,
  p_job_id uuid default null
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_grade integer;
  v_family text;
  v_has_surveyor_role boolean := false;
  v_has_auditor_role boolean := false;
  v_has_ops_role boolean := false;
  v_has_release_qual boolean := false;
  v_has_countersign_qual boolean := false;
begin
  if p_role_slot not in ('lead', 'reviewer') then
    raise exception 'invalid_role_slot' using errcode = '22023';
  end if;

  if not exists (
    select 1 from iam.app_user u
     where u.id = p_user_id
       and u.kind = 'internal'
       and u.status = 'active'
  ) then
    if p_role_slot = 'lead' then
      raise exception 'invalid_lead_user' using errcode = '22023';
    else
      raise exception 'invalid_reviewer_user' using errcode = '22023';
    end if;
  end if;

  select jt.grade, sp.job_family
    into v_grade, v_family
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
   where sp.user_id = p_user_id
     and sp.valid @> now()
   order by jt.grade desc
   limit 1;

  select
    coalesce(bool_or(ra.db_role = 'int_surveyor'), false),
    coalesce(bool_or(ra.db_role = 'int_auditor'), false),
    coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false)
    into v_has_surveyor_role, v_has_auditor_role, v_has_ops_role
    from iam.role_assignment ra
   where ra.user_id = p_user_id
     and ra.valid @> now()
     and ra.revoked_at is null;

  if p_role_slot = 'lead'
     and p_job_type in ('survey', 'newbuilding', 'audit')
     and private.user_has_overdue_monitoring(p_user_id) then
    raise exception 'monitoring_overdue_or_unsatisfactory' using errcode = '42501';
  end if;

  if p_job_type in ('survey', 'newbuilding') then
    if coalesce(v_family, '') <> 'survey' and not v_has_surveyor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;

    v_has_release_qual := private.user_has_active_qualification(p_user_id, 'survey.report.release');
    v_has_countersign_qual := private.user_has_active_qualification(p_user_id, 'survey.report.countersign');

    if p_role_slot = 'lead' then
      -- Grade-1 junior surveyors may lead under a qualified Grade >= 3 countersigning reviewer;
      -- Grade >= 2 leads must hold active survey.report.release (or countersign) qualification.
      if coalesce(v_grade, 2) >= 2 and not (v_has_release_qual or v_has_countersign_qual) then
        raise exception 'unqualified_lead' using errcode = '42501';
      end if;
    else
      if p_lead_grade is not null and p_lead_grade <= 1 then
        if coalesce(v_grade, 0) < 3 then
          raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
        end if;
        if not v_has_countersign_qual then
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
      else
        if not (v_has_countersign_qual or v_has_release_qual) then
          raise exception 'unqualified_reviewer' using errcode = '42501';
        end if;
      end if;
    end if;

  elsif p_job_type = 'audit' then
    if coalesce(v_family, '') <> 'audit' and not v_has_auditor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;
    if not private.user_has_active_qualification(p_user_id, 'audit_trail.report.release') then
      if p_role_slot = 'lead' then
        raise exception 'unqualified_lead' using errcode = '42501';
      else
        raise exception 'unqualified_reviewer' using errcode = '42501';
      end if;
    end if;

  elsif p_job_type = 'mc_testing' then
    if coalesce(v_family, '') not in ('survey', 'mts', 'plan') and not v_has_surveyor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;

  elsif p_job_type = 'manual_support' then
    -- ADR-0029 §2: no technical qualification required; internal operational staff only.
    if coalesce(v_family, '') not in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan')
       and not v_has_ops_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;
  end if;
end;
$$;

revoke all on function private.assert_job_assignee_eligible(text, uuid, text, integer, uuid) from public;

create function private.user_display_name(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_user_id is null or private.active_role() = 'ext_user' then null
    else (select u.display_name from iam.app_user u where u.id = p_user_id)
  end;
$$;

revoke all on function private.user_display_name(uuid) from public;
grant execute on function private.user_display_name(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.can_read_document(p_document_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from core.document d
    where d.id = p_document_id
      and (
        case
          when d.entity_type = 'survey_request' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and (
                      (r.ship_id is not null and private.ext_can_read_ship(r.ship_id))
                      or (r.ship_id is null and r.org_id = any (private.my_org_ids()))
                    )
                )
              else
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.office_unit_id = any (private.my_handling_offices())
                )
            end
          when d.entity_type = 'survey_job' then
            case
              when private.active_role() = 'ext_user' then
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      (j.ship_id is not null and private.ext_can_read_ship(j.ship_id))
                      or (j.ship_id is null and j.org_id = any (private.my_org_ids()))
                    )
                )
              else
                exists (
                  select 1 from survey.job j
                  where j.id = d.entity_id
                    and (
                      j.office_unit_id = any (private.my_handling_offices())
                      or (j.handling_unit_id is not null and j.handling_unit_id = any (private.my_handling_offices()))
                    )
                )
            end
          when d.entity_type = 'pa_document' then
            private.pa_can_read_pa_document(d.entity_id)
          when d.entity_type = 'pa_letter' then
            private.pa_can_read_pa_letter(d.entity_id)
          else false
        end
      )
  );
$$;

revoke all on function private.can_read_document(uuid) from public;
grant execute on function private.can_read_document(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.org_unit_name(p_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select name
    from core.org_unit
   where id = p_id
     and (
       coalesce(private.active_role(), '') <> 'ext_user'
       or (unit_type in ('station', 'regional_office') and active)
     );
$$;

revoke all on function private.org_unit_name(uuid) from public;
grant execute on function private.org_unit_name(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.mts_unit_for_office(p_office_unit_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  with recursive ancestors(id, parent_id, depth) as (
    select u.id, u.parent_id, 0
      from core.org_unit u
     where u.id = p_office_unit_id
       and u.active is true
    union all
    select p.id, p.parent_id, a.depth + 1
      from core.org_unit p
      join ancestors a on p.id = a.parent_id
     where p.active is true
  )
  select m.id
    from ancestors a
    join core.org_unit_coverage c on c.covered_unit_id = a.id
    join core.org_unit m on m.id = c.unit_id
   where c.valid @> now()
     and m.unit_type = 'mts_centre'
     and m.active is true
   order by a.depth asc, m.code asc
   limit 1;
$$;

revoke all on function private.mts_unit_for_office(uuid) from public;
grant execute on function private.mts_unit_for_office(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

create function private.next_certificate_no()
returns bigint
language sql
volatile
security definer
set search_path = ''
as $$
  select nextval('fleet.certificate_no_seq');
$$;

revoke all on function private.next_certificate_no() from public;

create function private.survey_request_triage_transition(
  p_id uuid,
  p_to_status text,
  p_event_code text,
  p_reason text,
  p_notes text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req survey.survey_request;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.status <> 'submitted' then
    raise exception 'invalid_state_transition: must be submitted' using errcode = '22023';
  end if;

  perform private.assert_in_scope(v_req.office_unit_id);
  perform private.assert_authority('survey.request.triage');
  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = p_to_status,
         triage_notes = coalesce(p_notes, triage_notes),
         updated_by = private.uid()
   where id = p_id
     and status = 'submitted';
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    p_event_code, 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'status', p_to_status, 'triage_notes', p_notes)
  );
end;
$$;

revoke all on function private.survey_request_triage_transition(uuid, text, text, text, text) from public;

-- J-01: Compute competence matrix cells required by a job that a staff user lacks.
create function private.job_missing_competence_cells(
  p_job_id uuid,
  p_user_id uuid
)
returns text[]
language plpgsql
stable
security definer
set search_path = ''
as $$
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

-- J-01: Hard DB blocker enforcing competence matrix on assignment unless an active,
-- four-eyes-approved case-by-case manual bypass covers all missing cells.
create function private.assert_job_competence(
  p_job_id uuid,
  p_user_id uuid,
  p_assignment_role text
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_missing text[];
begin
  v_missing := private.job_missing_competence_cells(p_job_id, p_user_id);
  if cardinality(v_missing) = 0 then
    return;
  end if;

  if exists (
    select 1
      from survey.job_competence_bypass b
     where b.job_id = p_job_id
       and b.user_id = p_user_id
       and b.assignment_role = p_assignment_role
       and b.revoked_at is null
       and b.valid_until > now()
       and b.missing_cells @> v_missing
  ) then
    return;
  end if;

  raise exception 'competence_matrix_mismatch: user lacks required competence cells [%] (requires approved manual bypass)',
    array_to_string(v_missing, ', ')
    using errcode = '42501';
end;
$$;

revoke all on function private.job_missing_competence_cells(uuid, uuid) from public;
revoke all on function private.assert_job_competence(uuid, uuid, text) from public;

-- F-03/F-04: Canonical validation of a supporting/concurrence document against a ship/job/org.
create function private.assert_valid_ship_document(
  p_document_id uuid,
  p_ship_id uuid,
  p_org_id uuid default null,
  p_job_id uuid default null
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_doc core.document;
  v_job survey.job;
  v_req survey.survey_request;
begin
  if p_document_id is null then
    raise exception 'document_required' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = p_document_id;
  if not found then
    raise exception 'document_not_found' using errcode = 'P0002';
  end if;
  if v_doc.status <> 'active' then
    raise exception 'document_not_active' using errcode = '22023';
  end if;
  if not private.document_latest_version_clean(v_doc.id) then
    raise exception 'document_scan_not_clean' using errcode = '22023';
  end if;

  if p_job_id is not null then
    if v_doc.entity_type <> 'survey_job' or v_doc.entity_id <> p_job_id then
      raise exception 'document_job_mismatch' using errcode = '22023';
    end if;
    return;
  end if;

  if v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    if not found then
      raise exception 'document_entity_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is not null and v_job.ship_id is distinct from p_ship_id then
      raise exception 'document_ship_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is null and p_org_id is not null and v_job.org_id is distinct from p_org_id then
      raise exception 'document_org_mismatch' using errcode = '22023';
    end if;
  elsif v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'document_entity_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is not null and v_req.ship_id is distinct from p_ship_id then
      raise exception 'document_ship_mismatch' using errcode = '22023';
    end if;
    if p_ship_id is null and p_org_id is not null and v_req.org_id is distinct from p_org_id then
      raise exception 'document_org_mismatch' using errcode = '22023';
    end if;
  else
    raise exception 'document_entity_mismatch' using errcode = '22023';
  end if;
  if v_doc.entity_type like 'pa_%' then
    raise exception 'document_entity_mismatch' using errcode = '22023';
  end if;
end;
$$;
revoke all on function private.assert_valid_ship_document(uuid, uuid, uuid, uuid) from public;

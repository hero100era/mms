create view api.survey_requests
with (security_invoker = true)
as
select
  r.id,
  r.request_no,
  r.request_kind,
  r.ship_id,
  s.name as ship_name,
  s.imo_number as ship_imo_number,
  r.org_id,
  o.name as org_name,
  r.office_unit_id,
  private.org_unit_name(r.office_unit_id) as station_name,
  r.status,
  r.survey_types,
  r.port_name,
  r.port_country,
  r.port_code,
  r.estimated_arrival,
  r.estimated_departure,
  r.agent_contact,
  r.scope_description,
  r.triage_notes,
  r.created_at,
  r.created_by,
  r.updated_at,
  r.updated_by,
  r.additional_emails
from survey.survey_request r
left join fleet.ship s on s.id = r.ship_id
join party.organization o on o.id = r.org_id;

create function api.survey_request_create(
  p_ship_id uuid,
  p_org_id uuid,
  p_office_unit_id uuid,
  p_port_name text default null,
  p_port_country text default 'CN',
  p_port_code text default null,
  p_estimated_arrival timestamptz default (now() + interval '7 days'),
  p_estimated_departure timestamptz default (now() + interval '10 days'),
  p_survey_types text[] default '{}'::text[],
  p_scope_description text default null,
  p_agent_contact jsonb default '{}'::jsonb,
  p_request_kind text default null,
  p_additional_emails text[] default '{}'::text[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_request_no text;
  v_role text := private.active_role();
  v_request_kind text := coalesce(
    nullif(lower(btrim(p_request_kind)), ''),
    case when p_ship_id is null then 'doc' else 'ship' end
  );
  v_port_name text := nullif(btrim(p_port_name), '');
  v_station_type text;
  v_office_unit_id uuid := p_office_unit_id;
  v_port_code_upper text := nullif(upper(btrim(p_port_code)), '');
  v_port_name_lower text := nullif(lower(btrim(v_port_name)), '');
  v_additional_emails text[] := '{}'::text[];
begin
  if v_request_kind not in ('ship', 'doc') then
    raise exception 'invalid_request_kind' using errcode = '22023';
  end if;
  if v_request_kind = 'ship' and p_ship_id is null then
    raise exception 'ship_id_required' using errcode = '22023';
  end if;
  if v_request_kind = 'doc' and p_ship_id is not null then
    raise exception 'doc_request_cannot_target_ship' using errcode = '22023';
  end if;

  if v_port_name is null then
    if v_request_kind = 'doc' then
      v_port_name := 'Company Office (DOC)';
      v_port_name_lower := lower(v_port_name);
    else
      raise exception 'port_name_required' using errcode = '22023';
    end if;
  end if;

  if v_office_unit_id is null then
    -- Company-level DOC requests route directly to the company's responsible office when set.
    if v_request_kind = 'doc' then
      select o.responsible_office_unit_id
        into v_office_unit_id
        from party.organization o
        join core.org_unit u on u.id = o.responsible_office_unit_id
       where o.id = p_org_id
         and o.status = 'active'
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           v_role not in ('int_coordinator', 'int_manager')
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
           v_role not in ('int_coordinator', 'int_manager')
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
    if v_office_unit_id is null and v_request_kind = 'ship' then
      select u.id
        into v_office_unit_id
        from fleet.ship s
        join core.org_unit u on u.id = s.responsible_office_unit_id
       where s.id = p_ship_id
         and u.active
         and u.unit_type in ('station', 'regional_office')
         and (
           v_role not in ('int_coordinator', 'int_manager')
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
             v_role not in ('int_coordinator', 'int_manager')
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
             v_role not in ('int_coordinator', 'int_manager')
             or u.id = any (private.my_handling_offices())
           );
      end if;
    end if;

    -- 3. Final fallback when neither port nor responsible office resolves an office.
    if v_office_unit_id is null and v_role in ('int_coordinator', 'int_manager') then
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

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party
       where ship_id = p_ship_id
         and org_id = p_org_id
         and valid @> now()
    ) then
      raise exception 'unauthorized_ship_party' using errcode = '42501';
    end if;
    if v_request_kind = 'doc' and not exists (
      select 1 from party.organization where id = p_org_id and status = 'active'
    ) then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if not exists (select 1 from party.organization where id = p_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    if v_request_kind = 'ship' and not exists (select 1 from fleet.ship where id = p_ship_id) then
      raise exception 'ship_not_found' using errcode = 'P0002';
    end if;
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if p_estimated_departure < p_estimated_arrival then
    raise exception 'invalid_dates: departure must be >= arrival' using errcode = '22023';
  end if;

  if coalesce(cardinality(p_additional_emails), 0) > 20 then
    raise exception 'too_many_additional_emails' using errcode = '22023';
  end if;

  select coalesce(array_agg(email order by first_ord), '{}'::text[])
    into v_additional_emails
    from (
      select lower(btrim(e)) as email, min(ord) as first_ord
        from unnest(coalesce(p_additional_emails, '{}'::text[])) with ordinality as t(e, ord)
       where nullif(btrim(e), '') is not null
       group by lower(btrim(e))
    ) s;

  if cardinality(v_additional_emails) > 20 then
    raise exception 'too_many_additional_emails' using errcode = '22023';
  end if;
  if exists (
    select 1
      from unnest(v_additional_emails) as e
     where length(e) < 3
        or length(e) > 254
        or e !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$'
  ) then
    raise exception 'invalid_additional_email' using errcode = '22023';
  end if;

  v_request_no := 'SR-' || to_char(clock_timestamp(), 'YYYYMM') || '-' || lpad((nextval('survey.request_no_seq'))::text, 5, '0');

  insert into survey.survey_request (
    request_no, request_kind, ship_id, org_id, office_unit_id, status,
    survey_types, port_name, port_country, port_code,
    estimated_arrival, estimated_departure, agent_contact, additional_emails, scope_description,
    created_by
  ) values (
    v_request_no, v_request_kind, p_ship_id, p_org_id, v_office_unit_id, 'draft',
    p_survey_types, v_port_name, p_port_country, p_port_code,
    p_estimated_arrival, p_estimated_departure, p_agent_contact, v_additional_emails, p_scope_description,
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'survey.request.created', 'success', 'survey_request', v_id, v_office_unit_id, null,
    jsonb_build_object(
      'request_no', v_request_no,
      'request_kind', v_request_kind,
      'ship_id', p_ship_id,
      'org_id', p_org_id,
      'office_unit_id', v_office_unit_id
    )
  );

  return v_id;
end;
$$;

create function api.survey_request_submit(
  p_id uuid,
  p_reason text default 'Submitted for station triage'
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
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

  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = 'submitted',
         updated_by = private.uid()
   where id = p_id
     and status in ('draft', 'clarification_requested');
  -- R2.4: the state predicate and the row count make the transition atomic
  -- even if the row changed between the lock and the UPDATE. `id` is the PK,
  -- so anything other than exactly one row is a conflict, not a silent no-op.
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

create function api.survey_request_accept(
  p_id uuid,
  p_reason text,
  p_triage_notes text default null
)
returns void
language sql
security definer
set search_path = ''
as $$
  select private.survey_request_triage_transition(
    p_id, 'accepted', 'survey.request.accepted', p_reason, p_triage_notes
  );
$$;

create function api.survey_request_request_clarification(
  p_id uuid,
  p_reason text,
  p_notes text default null
)
returns void
language sql
security definer
set search_path = ''
as $$
  select private.survey_request_triage_transition(
    p_id, 'clarification_requested', 'survey.request.clarification_requested', p_reason, p_notes
  );
$$;

create function api.survey_request_reject(
  p_id uuid,
  p_reason text,
  p_notes text default null
)
returns void
language sql
security definer
set search_path = ''
as $$
  select private.survey_request_triage_transition(
    p_id, 'rejected', 'survey.request.rejected', p_reason, p_notes
  );
$$;

create function api.survey_request_transfer(
  p_id uuid,
  p_new_office_unit_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req survey.survey_request;
  v_target_type text;
  v_previous_office uuid;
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
    raise exception 'invalid_state_transition: only submitted requests can be transferred' using errcode = '22023';
  end if;

  perform private.assert_in_scope(v_req.office_unit_id);
  perform private.assert_authority('survey.request.triage');

  select unit_type into v_target_type from core.org_unit where id = p_new_office_unit_id and active;
  if v_target_type is null or v_target_type not in ('station', 'regional_office') then
    raise exception 'target unit must be an active station or regional office' using errcode = '23514';
  end if;

  if p_new_office_unit_id = v_req.office_unit_id then
    return;
  end if;

  v_previous_office := v_req.office_unit_id;
  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set office_unit_id = p_new_office_unit_id,
         updated_by = private.uid()
   where id = p_id
     and status = 'submitted';
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.transferred', 'success', 'survey_request', p_id, p_new_office_unit_id, p_reason,
    jsonb_build_object(
      'request_no', v_req.request_no,
      'previous_office_unit_id', v_previous_office,
      'new_office_unit_id', p_new_office_unit_id
    )
  );
end;
$$;


-- Consolidated survey-request detail read model (PERF-05, mirrors api.ship_detail).
create function api.survey_request_detail(
  p_request_id uuid,
  p_include_stations boolean default false,
  p_include_audit boolean default true
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_request jsonb;
  v_docs jsonb;
  v_versions jsonb;
  v_audit jsonb;
  v_stations jsonb;
begin
  select to_jsonb(r) into v_request
    from api.survey_requests r
   where r.id = p_request_id;

  if v_request is null then
    return null;
  end if;

  select coalesce(jsonb_agg(to_jsonb(d)), '[]'::jsonb) into v_docs
    from api.documents d
   where d.entity_type = 'survey_request'
     and d.entity_id = p_request_id;

  select coalesce(jsonb_agg(to_jsonb(v) order by v.revision_no desc), '[]'::jsonb) into v_versions
    from api.document_versions v
   where v.document_id in (
     select d.id
       from api.documents d
      where d.entity_type = 'survey_request'
        and d.entity_id = p_request_id
   );

  if p_include_audit then
    select coalesce(jsonb_agg(to_jsonb(e) order by e.occurred_at desc), '[]'::jsonb) into v_audit
      from api.audit_events e
     where e.subject_id = p_request_id;
  else
    v_audit := '[]'::jsonb;
  end if;

  if p_include_stations then
    select coalesce(jsonb_agg(to_jsonb(u) order by u.unit_type asc, u.name asc), '[]'::jsonb) into v_stations
      from api.org_units u
     where u.unit_type in ('station', 'regional_office')
       and u.active is true;
  else
    v_stations := '[]'::jsonb;
  end if;

  return jsonb_build_object(
    'request', v_request,
    'documents', v_docs,
    'versions', v_versions,
    'auditEvents', v_audit,
    'stations', v_stations
  );
end;
$$;

revoke all on function api.survey_request_detail(uuid, boolean, boolean) from public;
grant execute on function api.survey_request_detail(uuid, boolean, boolean) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

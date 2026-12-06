-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

ALTER TABLE survey_request ADD COLUMN additional_emails text[] DEFAULT '{}' NOT NULL;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) FROM ext_user;

REVOKE EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) FROM int_coordinator;

REVOKE EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) FROM int_manager;

REVOKE EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text) FROM int_sysadmin;

DROP FUNCTION IF EXISTS survey_request_create(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, text[], text, jsonb, text);

CREATE OR REPLACE FUNCTION survey_request_create(
    p_ship_id uuid,
    p_org_id uuid,
    p_office_unit_id uuid,
    p_port_name text DEFAULT NULL,
    p_port_country text DEFAULT 'CN',
    p_port_code text DEFAULT NULL,
    p_estimated_arrival timestamptz DEFAULT (now() + '7 days'::interval),
    p_estimated_departure timestamptz DEFAULT (now() + '10 days'::interval),
    p_survey_types text[] DEFAULT '{}',
    p_scope_description text DEFAULT NULL,
    p_agent_contact jsonb DEFAULT '{}',
    p_request_kind text DEFAULT NULL,
    p_additional_emails text[] DEFAULT '{}'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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
     where length(e) > 254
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

REVOKE EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text, p_additional_emails text[]) FROM PUBLIC;

CREATE OR REPLACE VIEW survey_requests WITH (security_invoker=true) AS
 SELECT r.id,
    r.request_no,
    r.request_kind,
    r.ship_id,
    s.name AS ship_name,
    s.imo_number AS ship_imo_number,
    r.org_id,
    o.name AS org_name,
    r.office_unit_id,
    private.org_unit_name(r.office_unit_id) AS station_name,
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
   FROM survey.survey_request r
     LEFT JOIN fleet.ship s ON s.id = r.ship_id
     JOIN party.organization o ON o.id = r.org_id;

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
    values (
      'survey_request_submitted_email',
      jsonb_build_object(
        'request_id', p_id,
        'request_no', v_req.request_no,
        'request_kind', v_req.request_kind,
        'additional_emails', to_jsonb(v_req.additional_emails),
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
    );
  end if;

  return p_id;
end;
$$;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text, p_additional_emails text[]) TO ext_user;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text, p_additional_emails text[]) TO int_coordinator;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text, p_additional_emails text[]) TO int_manager;

GRANT EXECUTE ON FUNCTION survey_request_create(p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_name text, p_port_country text, p_port_code text, p_estimated_arrival timestamp with time zone, p_estimated_departure timestamp with time zone, p_survey_types text[], p_scope_description text, p_agent_contact jsonb, p_request_kind text, p_additional_emails text[]) TO int_sysadmin;

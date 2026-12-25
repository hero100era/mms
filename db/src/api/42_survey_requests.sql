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
  r.additional_emails,
  r.row_version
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
  v_office_unit_id uuid;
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
    else
      raise exception 'port_name_required' using errcode = '22023';
    end if;
  end if;

  v_office_unit_id := private.resolve_survey_request_office(
    v_request_kind, p_ship_id, p_org_id, p_office_unit_id, p_port_code, v_port_name, v_role
  );

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
       where sp.ship_id = p_ship_id
         and sp.org_id = p_org_id
         and sp.valid @> now()
         and sp.party_role = any (o.portal_visible_party_roles)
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

  v_additional_emails := private.normalize_additional_emails(p_additional_emails);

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

  -- Request-driven TOCA / Change-of-Flag auto-scoping
  if p_ship_id is not null and coalesce(p_survey_types, '{}'::text[]) && array['OCC-TOCA', 'OCC-COF']::text[] then
    perform private.sync_request_class_admission(v_id, '{}'::jsonb);
  end if;

  return v_id;
end;
$$;

-- ADR-0029 §1.1: Amend a draft, clarification_requested, or submitted (logistics-only) request.
create function api.survey_request_update(
  p_id uuid,
  p_expected_row_version int,
  p_port_name text default null,
  p_port_country text default null,
  p_port_code text default null,
  p_estimated_arrival timestamptz default null,
  p_estimated_departure timestamptz default null,
  p_survey_types text[] default null,
  p_scope_description text default null,
  p_agent_contact jsonb default null,
  p_additional_emails text[] default null,
  p_office_unit_id uuid default null,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_port_name text;
  v_port_country text;
  v_port_code text;
  v_estimated_arrival timestamptz;
  v_estimated_departure timestamptz;
  v_survey_types text[];
  v_scope_description text;
  v_agent_contact jsonb;
  v_additional_emails text[];
  v_office_unit_id uuid;
  v_changed_fields text[] := '{}'::text[];
  v_changed int;
  v_ship_name text;
  v_ship_imo text;
  v_org_name text;
  v_station_name text;
begin
  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_req.status not in ('draft', 'clarification_requested', 'submitted') then
    raise exception 'invalid_state_transition: cannot update request in % status', v_req.status using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_req.request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
       where sp.ship_id = v_req.ship_id
         and sp.org_id = v_req.org_id
         and sp.valid @> now()
         and sp.party_role = any (o.portal_visible_party_roles)
    ) then
      raise exception 'unauthorized_ship_party' using errcode = '42501';
    end if;
    if p_office_unit_id is not null and p_office_unit_id <> v_req.office_unit_id then
      raise exception 'insufficient_privilege: external users cannot override office_unit_id' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if v_req.status = 'submitted' then
      raise exception 'invalid_state_transition: staff must use clarify or transfer on submitted requests' using errcode = '22023';
    end if;
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  if v_req.status in ('clarification_requested', 'submitted') and (p_reason is null or btrim(p_reason) = '') then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  v_port_name := coalesce(nullif(btrim(p_port_name), ''), v_req.port_name);
  v_port_country := coalesce(nullif(btrim(p_port_country), ''), v_req.port_country);
  v_port_code := case when p_port_code is not null then nullif(btrim(p_port_code), '') else v_req.port_code end;
  v_estimated_arrival := coalesce(p_estimated_arrival, v_req.estimated_arrival);
  v_estimated_departure := coalesce(p_estimated_departure, v_req.estimated_departure);
  v_survey_types := coalesce(p_survey_types, v_req.survey_types);
  v_scope_description := case when p_scope_description is not null then p_scope_description else v_req.scope_description end;
  v_agent_contact := coalesce(p_agent_contact, v_req.agent_contact);
  v_additional_emails := case
    when p_additional_emails is not null then private.normalize_additional_emails(p_additional_emails)
    else v_req.additional_emails
  end;

  if v_req.status = 'submitted' then
    if v_port_name is distinct from v_req.port_name
       or v_port_country is distinct from v_req.port_country
       or v_port_code is distinct from v_req.port_code
       or v_survey_types is distinct from v_req.survey_types
       or v_scope_description is distinct from v_req.scope_description
       or (p_office_unit_id is not null and p_office_unit_id is distinct from v_req.office_unit_id) then
      raise exception 'material_edit_requires_recall' using errcode = '22023';
    end if;
    v_office_unit_id := v_req.office_unit_id;
  else
    if p_office_unit_id is not null then
      v_office_unit_id := private.resolve_survey_request_office(
        v_req.request_kind, v_req.ship_id, v_req.org_id, p_office_unit_id, v_port_code, v_port_name, v_role
      );
    elsif v_port_name is distinct from v_req.port_name or v_port_code is distinct from v_req.port_code then
      v_office_unit_id := private.resolve_survey_request_office(
        v_req.request_kind, v_req.ship_id, v_req.org_id, null, v_port_code, v_port_name, v_role
      );
    else
      v_office_unit_id := v_req.office_unit_id;
    end if;
    if v_role in ('int_coordinator', 'int_manager') then
      perform private.assert_in_scope(v_office_unit_id);
    end if;
  end if;

  if v_estimated_departure < v_estimated_arrival then
    raise exception 'invalid_dates: departure must be >= arrival' using errcode = '22023';
  end if;

  if v_port_name is distinct from v_req.port_name then v_changed_fields := array_append(v_changed_fields, 'port_name'); end if;
  if v_port_country is distinct from v_req.port_country then v_changed_fields := array_append(v_changed_fields, 'port_country'); end if;
  if v_port_code is distinct from v_req.port_code then v_changed_fields := array_append(v_changed_fields, 'port_code'); end if;
  if v_estimated_arrival is distinct from v_req.estimated_arrival then v_changed_fields := array_append(v_changed_fields, 'estimated_arrival'); end if;
  if v_estimated_departure is distinct from v_req.estimated_departure then v_changed_fields := array_append(v_changed_fields, 'estimated_departure'); end if;
  if v_survey_types is distinct from v_req.survey_types then v_changed_fields := array_append(v_changed_fields, 'survey_types'); end if;
  if v_scope_description is distinct from v_req.scope_description then v_changed_fields := array_append(v_changed_fields, 'scope_description'); end if;
  if v_agent_contact is distinct from v_req.agent_contact then v_changed_fields := array_append(v_changed_fields, 'agent_contact'); end if;
  if v_additional_emails is distinct from v_req.additional_emails then v_changed_fields := array_append(v_changed_fields, 'additional_emails'); end if;
  if v_office_unit_id is distinct from v_req.office_unit_id then v_changed_fields := array_append(v_changed_fields, 'office_unit_id'); end if;

  perform private.set_change_context(coalesce(nullif(btrim(p_reason), ''), 'Survey request updated'), v_req.org_id);

  update survey.survey_request
     set port_name = v_port_name,
         port_country = v_port_country,
         port_code = v_port_code,
         estimated_arrival = v_estimated_arrival,
         estimated_departure = v_estimated_departure,
         survey_types = v_survey_types,
         scope_description = v_scope_description,
         agent_contact = v_agent_contact,
         additional_emails = v_additional_emails,
         office_unit_id = v_office_unit_id,
         updated_by = private.uid()
   where id = p_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.updated', 'success', 'survey_request', p_id, v_office_unit_id,
    coalesce(nullif(btrim(p_reason), ''), 'Survey request updated'),
    jsonb_build_object(
      'request_no', v_req.request_no,
      'status', v_req.status,
      'changed_fields', to_jsonb(v_changed_fields),
      'previous_office_unit_id', case when v_office_unit_id is distinct from v_req.office_unit_id then v_req.office_unit_id else null end,
      'new_office_unit_id', case when v_office_unit_id is distinct from v_req.office_unit_id then v_office_unit_id else null end
    )
  );

  if v_req.status = 'submitted' and coalesce(cardinality(v_additional_emails), 0) > 0 then
    if v_req.ship_id is not null then
      select s.name, s.imo_number into v_ship_name, v_ship_imo from fleet.ship s where s.id = v_req.ship_id;
    end if;
    select o.name into v_org_name from party.organization o where o.id = v_req.org_id;
    v_station_name := private.org_unit_name(v_office_unit_id);

    insert into core.outbox (kind, payload, status, enqueued_by)
    select
      'survey_request_updated_email',
      jsonb_build_object(
        'request_id', p_id,
        'request_no', v_req.request_no,
        'request_kind', v_req.request_kind,
        'recipient', rec.email,
        'ship_name', v_ship_name,
        'ship_imo_number', v_ship_imo,
        'org_name', v_org_name,
        'station_name', v_station_name,
        'port_name', v_port_name,
        'port_country', v_port_country,
        'port_code', v_port_code,
        'estimated_arrival', v_estimated_arrival,
        'estimated_departure', v_estimated_departure,
        'agent_contact', v_agent_contact,
        'changed_fields', to_jsonb(v_changed_fields),
        'reason', p_reason
      ),
      'pending',
      private.uid()
    from unnest(v_additional_emails) with ordinality as rec(email, ord)
    order by rec.ord;
  end if;

  return p_id;
end;
$$;

-- ADR-0029 §1.2: Recall a submitted request back to draft for material scope changes.
create function api.survey_request_recall(
  p_id uuid,
  p_expected_row_version int,
  p_reason text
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
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_req.status <> 'submitted' then
    raise exception 'invalid_state_transition: only submitted requests can be recalled' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
    if v_req.request_kind = 'ship' and not exists (
      select 1 from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
       where sp.ship_id = v_req.ship_id
         and sp.org_id = v_req.org_id
         and sp.valid @> now()
         and sp.party_role = any (o.portal_visible_party_roles)
    ) then
      raise exception 'unauthorized_ship_party' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
    if v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = 'draft',
         updated_by = private.uid()
   where id = p_id
     and status = 'submitted'
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.request.recalled', 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'from_status', 'submitted', 'status', 'draft')
  );

  return p_id;
end;
$$;

-- ADR-0029 §1.2 & Phase 4: Cancel a request (blocked on accepted once linked jobs move past draft).
create function api.survey_request_cancel(
  p_id uuid,
  p_expected_row_version int,
  p_reason text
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
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;

  if v_req.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_req.status in ('rejected', 'cancelled') then
    raise exception 'invalid_state_transition: request is already %', v_req.status using errcode = '22023';
  end if;

  if v_req.status = 'accepted' then
    if exists (
      select 1 from survey.job j
       where j.survey_request_id = p_id
         and j.job_status not in ('draft', 'cancelled')
    ) then
      raise exception 'invalid_state_transition: cannot cancel accepted request with active jobs' using errcode = '22023';
    end if;
    if v_role = 'ext_user' then
      raise exception 'insufficient_privilege: accepted requests cannot be cancelled by external users' using errcode = '42501';
    end if;
    perform private.assert_in_scope(v_req.office_unit_id);
    perform private.assert_authority('survey.request.triage');
  else
    if v_role = 'ext_user' then
      if not (v_req.org_id = any (private.my_writable_org_ids())) then
        raise exception 'unauthorized_org' using errcode = '42501';
      end if;
      if v_req.request_kind = 'ship' and not exists (
        select 1 from fleet.ship_party sp
        join party.organization o on o.id = sp.org_id
         where sp.ship_id = v_req.ship_id
           and sp.org_id = v_req.org_id
           and sp.valid @> now()
           and sp.party_role = any (o.portal_visible_party_roles)
      ) then
        raise exception 'unauthorized_ship_party' using errcode = '42501';
      end if;
    elsif v_role in ('int_coordinator', 'int_manager', 'int_sysadmin') then
      if v_role <> 'int_sysadmin' then
        perform private.assert_in_scope(v_req.office_unit_id);
      end if;
    else
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(p_reason, v_req.org_id);

  update survey.survey_request
     set status = 'cancelled',
         updated_by = private.uid()
   where id = p_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Cancel any still-draft linked jobs cleanly when pre-dispatch cancellation succeeds
  update survey.job
     set job_status = 'cancelled',
         updated_by = private.uid()
   where survey_request_id = p_id
     and job_status = 'draft';

  perform private.emit_event(
    'survey.request.cancelled', 'success', 'survey_request', p_id, v_req.office_unit_id, p_reason,
    jsonb_build_object('request_no', v_req.request_no, 'from_status', v_req.status, 'status', 'cancelled')
  );

  return p_id;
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

-- ADR-0029 §2.1: Accepting a survey request transitions it and spawns 1..N operational survey.job rows.
create function api.survey_request_accept(
  p_id uuid,
  p_reason text,
  p_triage_notes text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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
  v_jobs jsonb;
  v_admission jsonb := null;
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

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', j.id,
        'job_type', j.job_type,
        'job_status', j.job_status,
        'review_status', j.review_status,
        'office_unit_id', j.office_unit_id,
        'handling_unit_id', j.handling_unit_id,
        'lead_user_id', j.lead_user_id,
        'lead_user_name', private.user_display_name(j.lead_user_id),
        'reviewer_user_id', j.reviewer_user_id,
        'reviewer_user_name', private.user_display_name(j.reviewer_user_id),
        'description', j.description,
        'row_version', j.row_version,
        'created_at', j.created_at
      )
      order by j.created_at asc
    ),
    '[]'::jsonb
  ) into v_jobs
    from survey.job j
   where j.survey_request_id = p_request_id;

  if private.active_role() <> 'ext_user' then
    select jsonb_build_object(
      'assessment', to_jsonb(a),
      'requirements', coalesce((
        select jsonb_agg(to_jsonb(r) order by r.owner_department_type, r.blocks_stage, r.created_at, r.id)
          from api.class_admission_requirements r
         where r.assessment_id = a.id
      ), '[]'::jsonb)
    ) into v_admission
      from api.class_admission_assessments a
     where a.survey_request_id = p_request_id
     order by a.assessment_revision desc
     limit 1;
  end if;

  return jsonb_build_object(
    'request', v_request,
    'documents', v_docs,
    'versions', v_versions,
    'auditEvents', v_audit,
    'stations', v_stations,
    'jobs', v_jobs,
    'classAdmission', v_admission
  );
end;
$$;

revoke all on function api.survey_request_update(uuid, int, text, text, text, timestamptz, timestamptz, text[], text, jsonb, text[], uuid, text) from public;
grant execute on function api.survey_request_update(uuid, int, text, text, text, timestamptz, timestamptz, text[], text, jsonb, text[], uuid, text) to
  ext_user, int_coordinator, int_manager, int_sysadmin;

revoke all on function api.survey_request_recall(uuid, int, text) from public;
grant execute on function api.survey_request_recall(uuid, int, text) to
  ext_user, int_coordinator, int_manager, int_sysadmin;

revoke all on function api.survey_request_cancel(uuid, int, text) from public;
grant execute on function api.survey_request_cancel(uuid, int, text) to
  ext_user, int_coordinator, int_manager, int_sysadmin;

revoke all on function api.survey_request_detail(uuid, boolean, boolean) from public;
grant execute on function api.survey_request_detail(uuid, boolean, boolean) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_training, int_finance, int_sysadmin;

-- Server-side request-time window classification & advance/overdue warnings (W11).
create function api.survey_request_window_check(
  p_ship_id uuid,
  p_survey_audit_ids uuid[],
  p_requested_date date default current_date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := true;
  v_flag_amend_expiry boolean := false;
  v_req_date date := coalesce(p_requested_date, current_date);
  v_items jsonb := '[]'::jsonb;
  v_has_advance boolean := false;
  v_has_overdue boolean := false;
  v_rec record;
  v_eff_end date;
  v_classification text;
  v_warning text;
  v_days_early int;
  v_days_overdue int;
begin
  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if private.active_role() = 'ext_user' then
    if not private.ext_can_read_ship(v_ship.id) then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif private.active_role() is not null then
    perform private.assert_ship_in_scope(v_ship.responsible_office_unit_id);
  end if;

  select coalesce(f.is_hssc, false), coalesce(f.amend_expiry_on_advance, false)
    into v_flag_is_hssc, v_flag_amend_expiry
    from core.flag f
   where f.code = v_ship.flag_code;

  for v_rec in
    select sa.id, sa.description, sa.obligation_kind, sa.due_date, sa.window_from, sa.window_to,
           sa.extension_until, sa.postponement_date
      from fleet.survey_audit sa
     where sa.ship_id = p_ship_id
       and sa.id = any(coalesce(p_survey_audit_ids, array[]::uuid[]))
       and sa.is_active is true
     order by sa.due_date nulls last, sa.description
  loop
    v_eff_end := coalesce(v_rec.extension_until, v_rec.postponement_date, v_rec.window_to, v_rec.due_date);
    v_days_early := null;
    v_days_overdue := null;
    v_warning := null;

    if v_eff_end is not null and v_req_date > v_eff_end then
      v_classification := 'overdue_escalation';
      v_days_overdue := (v_req_date - v_eff_end)::integer;
      v_has_overdue := true;
      v_warning := format(
        'Overdue by %s day(s) past window end %s; statutory certificate may cease to be valid under SOLAS I/14(i).',
        v_days_overdue, v_eff_end
      );
    elsif v_rec.window_from is not null and v_req_date < v_rec.window_from then
      v_classification := 'advance_warning';
      v_days_early := (v_rec.window_from - v_req_date)::integer;
      v_has_advance := true;
      if v_rec.obligation_kind in ('renewal', 'audit_renewal') then
        v_warning := format(
          'Requested %s day(s) before renewal window (%s); completing >3 months early resets 5-year expiry to completion date under SOLAS I/14(b)(iii).',
          v_days_early, v_rec.window_from
        );
      else
        v_warning := format(
          'Requested %s day(s) before window (%s); completing in advance requires amending the anniversary date under SOLAS I/14(h)(i)-(ii)%s (expiry may remain unchanged with additional surveys per I/14(h)(iii)).',
          v_days_early, v_rec.window_from,
          case when v_flag_amend_expiry then ' (flag also amends expiry)' else '' end
        );
      end if;
    elsif coalesce(v_rec.extension_until, v_rec.postponement_date) is not null
          and v_rec.window_to is not null and v_req_date > v_rec.window_to then
      v_classification := 'extended';
    elsif v_rec.due_date is not null and v_req_date >= v_rec.due_date then
      v_classification := 'due';
    else
      v_classification := 'in_window';
    end if;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'surveyAuditId', v_rec.id,
      'description', v_rec.description,
      'obligationKind', v_rec.obligation_kind,
      'dueDate', v_rec.due_date,
      'windowFrom', v_rec.window_from,
      'windowTo', v_rec.window_to,
      'classification', v_classification,
      'daysEarly', v_days_early,
      'daysOverdue', v_days_overdue,
      'warning', v_warning
    ));
  end loop;

  return jsonb_build_object(
    'shipId', p_ship_id,
    'requestedDate', v_req_date,
    'flagIsHssc', v_flag_is_hssc,
    'flagAmendExpiryOnAdvance', v_flag_amend_expiry,
    'hasAdvanceWarnings', v_has_advance,
    'hasOverdueEscalations', v_has_overdue,
    'items', v_items
  );
end;
$$;

revoke all on function api.survey_request_window_check(uuid, uuid[], date) from public;
grant execute on function api.survey_request_window_check(uuid, uuid[], date) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_compliance, int_sysadmin;

-- ADR-0046 (WP1): Add a typed item (obligation, catalog, finding, or CSM item) to a draft/submitted survey request.
create function api.survey_request_item_add(
  p_request_id uuid,
  p_survey_audit_id uuid default null,
  p_survey_catalog_id integer default null,
  p_finding_comment_id uuid default null,
  p_ship_breakdown_survey_item_id uuid default null,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_req survey.survey_request;
  v_role text := private.active_role();
  v_id uuid;
begin
  if num_nonnulls(p_survey_audit_id, p_survey_catalog_id, p_finding_comment_id, p_ship_breakdown_survey_item_id) <> 1 then
    raise exception 'exactly_one_request_item_target_required' using errcode = '22023';
  end if;

  select * into v_req from survey.survey_request where id = p_request_id for update;
  if not found then
    raise exception 'survey_request_not_found' using errcode = 'P0002';
  end if;
  if v_req.status not in ('draft', 'clarification_requested', 'submitted') then
    raise exception 'survey_request_not_editable' using errcode = '22023';
  end if;

  if v_role = 'ext_user' then
    if not (v_req.org_id = any (private.my_writable_org_ids())) then
      raise exception 'unauthorized_org' using errcode = '42501';
    end if;
  elsif v_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor') then
    perform private.assert_in_scope(v_req.office_unit_id);
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  -- Cross-ship guard
  if p_survey_audit_id is not null and not exists (
    select 1 from fleet.survey_audit sa where sa.id = p_survey_audit_id and sa.ship_id = v_req.ship_id
  ) then
    raise exception 'survey_audit_ship_mismatch' using errcode = '22023';
  end if;
  if p_finding_comment_id is not null and not exists (
    select 1 from fleet.finding_comment fc where fc.id = p_finding_comment_id and fc.ship_id = v_req.ship_id
  ) then
    raise exception 'finding_comment_ship_mismatch' using errcode = '22023';
  end if;

  -- Idempotent deduplication by target
  select id into v_id
    from survey.survey_request_item
   where survey_request_id = p_request_id
     and (
       (p_survey_audit_id is not null and survey_audit_id = p_survey_audit_id)
       or (p_survey_catalog_id is not null and survey_catalog_id = p_survey_catalog_id)
       or (p_finding_comment_id is not null and finding_comment_id = p_finding_comment_id)
       or (p_ship_breakdown_survey_item_id is not null and ship_breakdown_survey_item_id = p_ship_breakdown_survey_item_id)
     )
   limit 1;
  if v_id is not null then
    return v_id;
  end if;

  -- Idempotently reuse an existing identical request item if already attached to this request
  select id into v_id
    from survey.survey_request_item
   where survey_request_id = p_request_id
     and survey_audit_id is not distinct from p_survey_audit_id
     and survey_catalog_id is not distinct from p_survey_catalog_id
     and finding_comment_id is not distinct from p_finding_comment_id
     and ship_breakdown_survey_item_id is not distinct from p_ship_breakdown_survey_item_id
   limit 1;

  if v_id is null then
    insert into survey.survey_request_item (
      survey_request_id, survey_audit_id, survey_catalog_id,
      finding_comment_id, ship_breakdown_survey_item_id, created_by
    ) values (
      p_request_id, p_survey_audit_id, p_survey_catalog_id,
      p_finding_comment_id, p_ship_breakdown_survey_item_id, private.uid()
    ) returning id into v_id;
  end if;

  -- Request-driven TOCA / Change-of-Flag auto-scoping when OCC-TOCA / OCC-COF is added
  if p_survey_catalog_id is not null and exists (
    select 1 from core.survey_audit_catalog c
     where c.id = p_survey_catalog_id
       and c.code in ('OCC-TOCA', 'OCC-COF')
  ) then
    perform private.sync_request_class_admission(p_request_id, '{}'::jsonb);
  end if;

  return v_id;
end;
$$;

revoke all on function api.survey_request_item_add(uuid, uuid, integer, uuid, uuid, text) from public;
grant execute on function api.survey_request_item_add(uuid, uuid, integer, uuid, uuid, text) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager;

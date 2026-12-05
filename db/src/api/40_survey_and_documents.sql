
create view api.ships
with (security_invoker = true)
as
select
  s.id,
  s.imo_number,
  s.name,
  s.type_iacs,
  s.type_mms,
  s.type_other,
  s.flag_code,
  s.gross_tonnage,
  s.build_year,
  s.status,
  s.responsible_mts_unit_id,
  s.responsible_office_unit_id,
  s.created_at,
  s.updated_at,
  s.class_number,
  s.previous_names,
  s.build_date,
  s.commissioning_date,
  s.keel_laid_date,
  s.contract_date,
  s.class_entry_date,
  s.administration_type,
  s.classed_by,
  s.port_of_registry,
  s.date_of_registry,
  s.registry_number,
  s.call_sign,
  s.official_number,
  s.signal_letter,
  s.mmsi_number,
  s.class_status,
  s.main_class,
  s.dual_class,
  s.net_tons,
  s.national_tons,
  s.deadweight,
  s.light_ship,
  s.ballast_capacity,
  s.equipment_number,
  s.length,
  s.length_oa,
  s.length_bp,
  s.moulded_depth,
  s.moulded_breadth,
  s.moulded_draft,
  s.design_draft,
  s.breakdown_template_id,
  s.is_active,
  private.org_unit_name(s.responsible_mts_unit_id) as responsible_mts_unit_name,
  private.org_unit_name(s.responsible_office_unit_id) as responsible_office_unit_name,
  f.fullname as flag_name,
  vt.name as type_iacs_name,
  vtm.name as type_mms_name,
  cs.name as class_status_name,
  ss.name as ship_status_name
from fleet.ship s
left join core.flag f on f.code = s.flag_code
left join core.vessel_type_iacs vt on vt.code = s.type_iacs
left join core.vessel_type_mms vtm on vtm.code = s.type_mms
left join core.class_status cs on cs.code = s.class_status
left join core.ship_status ss on ss.code = s.status;

create view api.ship_parties
with (security_invoker = true)
as
select
  sp.id,
  sp.ship_id,
  sp.org_id,
  o.name as org_name,
  o.org_type,
  sp.party_role,
  sp.valid,
  (sp.valid @> now()) as is_current,
  sp.created_at,
  sp.updated_at
from fleet.ship_party sp
join party.organization o on o.id = sp.org_id;

create view api.ship_class_notations
with (security_invoker = true)
as
select
  scn.id,
  scn.ship_id,
  scn.notation_id,
  cn.notation_code,
  cn.notation_symbol,
  cn.notation_name,
  scn.society_code,
  scn.group_id,
  ng.group_code,
  ng.group_name,
  scn.status,
  scn.display_order,
  scn.assigned_date,
  scn.effective_date,
  scn.expiry_date,
  scn.resolved_notation,
  scn.last_survey_date,
  scn.next_survey_due,
  scn.survey_cycle_months,
  scn.remarks,
  scn.is_current,
  scn.created_at,
  scn.updated_at
from fleet.ship_class_notation scn
join core.class_notation cn on cn.id = scn.notation_id
join core.notation_group ng on ng.id = scn.group_id;

create view api.ship_certificates
with (security_invoker = true)
as
select
  c.id,
  c.certificate_no,
  c.version,
  c.ship_id,
  c.org_id,
  c.certificate_template_code,
  c.status,
  cs.name as status_name,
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
  c.is_active,
  c.created_at,
  c.updated_at
from fleet.certificate c
left join core.certificate_status cs on cs.code = c.status;

create view api.ship_survey_audits
with (security_invoker = true)
as
select
  sa.id,
  sa.ship_id,
  sa.org_id,
  sa.certificate_type_code,
  sa.certificate_id,
  sa.survey_catalog_id,
  sac.code as survey_catalog_code,
  sac.name as survey_catalog_name,
  sac.item_kind,
  sa.description,
  sa.last_held_date,
  sa.place_held,
  sa.next_due_date,
  sa.postponement_date,
  sa.schedule_status,
  sas.name as schedule_status_name,
  sa.range_from_date,
  sa.range_to_date,
  sa.fee,
  sa.is_ordered,
  sa.is_active,
  sa.created_at,
  sa.updated_at,
  sac.is_periodical as survey_catalog_is_periodical
from fleet.survey_audit sa
left join core.survey_audit_catalog sac on sac.id = sa.survey_catalog_id
left join core.survey_audit_status sas on sas.code = sa.schedule_status;

create view api.ship_finding_comments
with (security_invoker = true)
as
select
  fc.id,
  fc.ship_id,
  fc.org_id,
  fc.finding_type,
  ft.name as finding_type_name,
  fc.is_private,
  fc.date_issued,
  fc.place_issued,
  fc.due_date,
  fc.status,
  fs.name as status_name,
  fc.postponed_due_date,
  fc.mms_reference,
  fc.subject,
  fc.body,
  fc.is_active,
  fc.created_at,
  fc.updated_at
from fleet.finding_comment fc
left join core.finding_type ft on ft.code = fc.finding_type
left join core.finding_status fs on fs.code = fc.status;

create view api.ship_breakdowns
with (security_invoker = true)
as
select
  sb.id,
  sb.ship_id,
  sb.template_id,
  sb.name,
  sb.description,
  sb.revision,
  sb.is_active,
  sb.applied_at,
  sb.applied_by,
  sb.created_at,
  sb.updated_at
from fleet.ship_breakdown sb;

create view api.ship_breakdown_nodes
with (security_invoker = true)
as
select
  sbn.id,
  sbn.ship_breakdown_id,
  sb.ship_id,
  sbn.parent_node_id,
  sbn.template_node_id,
  sbn.code,
  sbn.name,
  sbn.description,
  sbn.category,
  sbn.node_type,
  sbn.level,
  sbn.sort_order,
  sbn.is_from_template,
  sbn.is_modified,
  sbn.is_active,
  sbn.metadata,
  sbn.created_at,
  sbn.updated_at
from fleet.ship_breakdown_node sbn
join fleet.ship_breakdown sb on sb.id = sbn.ship_breakdown_id;

create view api.ship_breakdown_node_particulars
with (security_invoker = true)
as
select
  sbnp.id,
  sbnp.ship_breakdown_node_id,
  sbn.ship_breakdown_id,
  sb.ship_id,
  sbnp.template_particular_id,
  sbnp.attr_key,
  sbnp.attr_title,
  sbnp.attr_value,
  sbnp.selection_options,
  sbnp.data_type,
  sbnp.unit,
  sbnp.is_modified,
  sbnp.sort_order,
  sbnp.created_at,
  sbnp.updated_at
from fleet.ship_breakdown_node_particular sbnp
join fleet.ship_breakdown_node sbn on sbn.id = sbnp.ship_breakdown_node_id
join fleet.ship_breakdown sb on sb.id = sbn.ship_breakdown_id;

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
  r.updated_by
from survey.survey_request r
left join fleet.ship s on s.id = r.ship_id
join party.organization o on o.id = r.org_id;

create view api.documents
with (security_invoker = true)
as
select
  d.id,
  d.entity_type,
  d.entity_id,
  d.doc_type,
  d.title,
  d.status,
  d.created_at,
  d.updated_at
from core.document d;

create view api.document_versions
with (security_invoker = true)
as
select
  v.id,
  v.document_id,
  v.revision_no,
  v.file_name,
  v.mime_type,
  v.byte_size,
  encode(v.sha256, 'hex') as sha256,
  v.storage_path,
  v.scan_status,
  v.scanned_at,
  v.threat_name,
  v.scanner_engine,
  v.created_at,
  v.created_by
from core.document_version v;

grant select on api.ships to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_parties to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_class_notations to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_certificates to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_survey_audits to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_finding_comments to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_breakdowns to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_breakdown_nodes to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.ship_breakdown_node_particulars to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.survey_requests to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.documents to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

grant select on api.document_versions to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.ship_detail(p_ship_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when exists (select 1 from api.ships s where s.id = p_ship_id) then
      jsonb_build_object(
        'ship', (select to_jsonb(s) from api.ships s where s.id = p_ship_id),
        'parties', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.party_role)
          from api.ship_parties p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'notations', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.display_order)
          from api.ship_class_notations n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'certificates', coalesce((
          select jsonb_agg(to_jsonb(c) order by c.expiry_date)
          from api.ship_certificates c
          where c.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyAudits', coalesce((
          select jsonb_agg(to_jsonb(a) order by a.next_due_date)
          from api.ship_survey_audits a
          where a.ship_id = p_ship_id
        ), '[]'::jsonb),
        'findings', coalesce((
          select jsonb_agg(to_jsonb(f) order by f.date_issued desc)
          from api.ship_finding_comments f
          where f.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdowns', coalesce((
          select jsonb_agg(to_jsonb(b) order by b.revision desc)
          from api.ship_breakdowns b
          where b.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownNodes', coalesce((
          select jsonb_agg(to_jsonb(n) order by n.level, n.sort_order)
          from api.ship_breakdown_nodes n
          where n.ship_id = p_ship_id
        ), '[]'::jsonb),
        'breakdownParticulars', coalesce((
          select jsonb_agg(to_jsonb(p) order by p.sort_order)
          from api.ship_breakdown_node_particulars p
          where p.ship_id = p_ship_id
        ), '[]'::jsonb),
        'surveyRequests', coalesce((
          select jsonb_agg(to_jsonb(r) order by r.created_at desc)
          from api.survey_requests r
          where r.ship_id = p_ship_id
        ), '[]'::jsonb)
      )
    else null
  end;
$$;

grant execute on function api.ship_detail(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

revoke execute on function api.ship_detail(uuid) from public;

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
  p_request_kind text default null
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

  v_request_no := 'SR-' || to_char(clock_timestamp(), 'YYYYMM') || '-' || lpad((nextval('survey.request_no_seq'))::text, 5, '0');

  insert into survey.survey_request (
    request_no, request_kind, ship_id, org_id, office_unit_id, status,
    survey_types, port_name, port_country, port_code,
    estimated_arrival, estimated_departure, agent_contact, scope_description,
    created_by
  ) values (
    v_request_no, v_request_kind, p_ship_id, p_org_id, v_office_unit_id, 'draft',
    p_survey_types, v_port_name, p_port_country, p_port_code,
    p_estimated_arrival, p_estimated_departure, p_agent_contact, p_scope_description,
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

create function api.document_create_version(
  p_entity_type text,
  p_entity_id uuid,
  p_doc_type text,
  p_title text,
  p_file_name text,
  p_mime_type text,
  p_byte_size bigint,
  p_sha256 bytea,
  p_storage_path text,
  p_upload_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_doc_id uuid;
  v_rev int;
  v_version_id uuid;
  v_req survey.survey_request;
  v_upload core.upload;
  v_role text := private.active_role();
begin
  if p_entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = p_entity_id;
    if not found then
      raise exception 'survey_request_not_found' using errcode = 'P0002';
    end if;
    if v_role = 'ext_user' then
      if not (v_req.org_id = any (private.my_writable_org_ids())) then
        raise exception 'unauthorized' using errcode = '42501';
      end if;
    elsif v_role in ('int_viewer', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    else
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
    if v_req.status = 'rejected' then
      raise exception 'invalid_state: cannot attach document to rejected request' using errcode = '22023';
    end if;
  else
    raise exception 'unsupported_entity_type: %', p_entity_type using errcode = '22023';
  end if;

  if p_sha256 is null or octet_length(p_sha256) <> 32 then
    raise exception 'sha256_required_32_bytes' using errcode = '22023';
  end if;

  if p_storage_path is null
     or btrim(p_storage_path) = ''
     or position('..' in p_storage_path) > 0 then
    raise exception 'invalid_storage_path' using errcode = '22023';
  end if;

  -- C8: prevent cross-tenant quarantine blob hijacking by binding the storage
  -- path and metadata to a caller-owned core.upload row locked FOR UPDATE.
  if p_storage_path like 'quarantine/%' then
    select * into v_upload
      from core.upload u
     where u.quarantine_path = p_storage_path
       and (p_upload_id is null or u.id = p_upload_id)
       and u.upload_state = 'finalizing'
       and u.expires_at > clock_timestamp()
       and (u.finalize_lease_expires_at is null or u.finalize_lease_expires_at > clock_timestamp())
       and u.entity_type = p_entity_type
       and u.entity_id = p_entity_id
       and u.doc_type = p_doc_type
       and (u.created_by = private.uid() or v_role = 'int_sysadmin' or private.is_worker())
       for update;
    if not found then
      raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
    end if;
    if (v_upload.sha256 is not null and v_upload.sha256 <> p_sha256)
       or (v_upload.byte_size is not null and v_upload.byte_size <> p_byte_size)
       or (v_upload.mime_type is not null and v_upload.mime_type <> p_mime_type) then
      raise exception 'upload_metadata_mismatch' using errcode = '22023';
    end if;
  elsif not private.is_worker() then
    -- Non-worker callers must attach documents via quarantine/ and promote only
    -- through document_version_record_scan or document_version_promote.
    raise exception 'invalid_storage_path: non-quarantine path requires worker role' using errcode = '42501';
  end if;

  -- R2.1: create-or-find the logical document atomically. ON CONFLICT takes a
  -- row lock on an existing document, so two concurrent first uploads resolve
  -- to one logical document. The title belongs to the logical document, so a
  -- later revision may rename it without creating a second document.
  insert into core.document (entity_type, entity_id, doc_type, title, created_by)
  values (p_entity_type, p_entity_id, p_doc_type, p_title, private.uid())
  on conflict (entity_type, entity_id, doc_type) do update
     set title = excluded.title
  returning id into v_doc_id;

  -- R2.2: serialise revision allocation for this document. The lock is held
  -- until commit, so concurrent callers cannot both read the same max(revision_no).
  select id into v_doc_id from core.document where id = v_doc_id for update;

  select coalesce(max(revision_no), 0) + 1 into v_rev
    from core.document_version
   where document_id = v_doc_id;

  -- A duplicate revision should be impossible while the lock is held. If one
  -- still reaches unique(document_id, revision_no), return a stable domain
  -- error rather than leaking a raw 23505 to the caller.
  -- ADR-0023 §3: "clean" is not a property of a path.
  --
  -- A version starts `pending` and no upload row is attached. The only thing
  -- that can turn it `clean` is private.document_version_record_scan, called by
  -- the worker after the approved scanner returns a verdict, which also stamps
  -- scanned_at and links the core.upload row it verified. A caller that writes a
  -- non-quarantine path therefore gets an unscanned version, not a clean one.
  begin
    insert into core.document_version (
      document_id, revision_no, storage_path, file_name, mime_type, byte_size, sha256,
      scan_status, scanned_at, created_by
    ) values (
      v_doc_id, v_rev, p_storage_path, p_file_name, p_mime_type, p_byte_size, p_sha256,
      'pending', null,
      private.uid()
    ) returning id into v_version_id;
  exception
    when unique_violation then
      raise exception 'document_revision_conflict' using errcode = '40001';
  end;

  perform private.emit_event(
    'core.document.created', 'success', 'document_version', v_version_id, v_req.office_unit_id, null,
    jsonb_build_object(
      'document_id', v_doc_id,
      'revision_no', v_rev,
      'file_name', p_file_name,
      'mime_type', p_mime_type,
      'byte_size', p_byte_size,
      'sha256', encode(p_sha256, 'hex')
    )
  );

  return v_version_id;
end;
$$;

create function api.document_version_promote(
  p_version_id uuid,
  p_storage_path text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_role text := coalesce(private.active_role(), '');
  v_expected_prefix text;
  v_quarantine_upload_id text;
begin
  if v_role not in ('int_surveyor', 'int_coordinator', 'int_manager', 'int_sysadmin')
     and not private.is_worker() then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_version from core.document_version where id = p_version_id for update;
  if not found then
    raise exception 'version_not_found' using errcode = 'P0002';
  end if;

  if not (v_version.storage_path like 'quarantine/%') then
    raise exception 'already_promoted' using errcode = '22023';
  end if;

  if p_storage_path is null
     or btrim(p_storage_path) = ''
     or p_storage_path like 'quarantine/%'
     or position('..' in p_storage_path) > 0
     or p_storage_path !~ '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$' then
    raise exception 'invalid_promoted_path' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if not found then
    raise exception 'document_not_found' using errcode = 'P0002';
  end if;

  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'survey_request_not_found' using errcode = 'P0002';
    end if;
    if v_role <> 'int_sysadmin' and not private.is_worker() then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'unsupported_entity_type: %', v_doc.entity_type using errcode = '22023';
  end if;

  -- ADR-0023 §8: promotion moves a file out of quarantine for download. It must
  -- therefore require a *recorded clean verdict*, not merely "not infected".
  -- A pending version has never been scanned; allowing it through is the hole
  -- this ADR closes.
  if v_version.scan_status = 'infected' then
    raise exception 'infected_document_cannot_be_promoted' using errcode = '42501';
  end if;
  if v_version.scan_status <> 'clean' or v_version.scanned_at is null then
    raise exception 'unscanned_document_cannot_be_promoted' using errcode = '42501';
  end if;

  -- Bind the promoted path to the owning document entity (and upload UUID when present in quarantine path).
  v_expected_prefix := 'documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/';
  v_quarantine_upload_id := substring(v_version.storage_path from '^quarantine/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})/');
  if v_quarantine_upload_id is not null then
    v_expected_prefix := v_expected_prefix || v_quarantine_upload_id || '/';
  end if;
  if left(p_storage_path, length(v_expected_prefix)) <> v_expected_prefix
     or length(p_storage_path) <= length(v_expected_prefix) then
    raise exception 'invalid_promoted_path' using errcode = '22023';
  end if;

  update core.document_version
     set storage_path = p_storage_path,
         scan_status = 'clean',
         scanned_at = coalesce(scanned_at, clock_timestamp())
   where id = p_version_id;

  perform private.emit_event(
    'core.document.promoted',
    'success',
    'document_version',
    p_version_id,
    case when v_doc.entity_type = 'survey_request' then v_req.office_unit_id else null end,
    null,
    jsonb_build_object(
      'document_id', v_version.document_id,
      'storage_path', p_storage_path
    )
  );
end;
$$;

create function api.document_version_record_scan(
  p_version_id uuid,
  p_status text,
  p_scanner_engine text,
  p_threat_name text default null,
  p_promoted_path text default null,
  p_detail jsonb default '{}'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.document_version_record_scan(
    p_version_id, p_status, p_scanner_engine, p_threat_name, p_promoted_path, p_detail
  );
end;
$$;

revoke all on function api.survey_request_create(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, text[], text, jsonb, text) from public;
revoke all on function api.survey_request_submit(uuid, text) from public;
revoke all on function api.survey_request_accept(uuid, text, text) from public;
revoke all on function api.survey_request_request_clarification(uuid, text, text) from public;
revoke all on function api.survey_request_reject(uuid, text, text) from public;
revoke all on function api.survey_request_transfer(uuid, uuid, text) from public;
revoke all on function api.document_create_version(text, uuid, text, text, text, text, bigint, bytea, text, uuid) from public;
revoke all on function api.document_version_promote(uuid, text) from public;
revoke all on function api.document_version_record_scan(uuid, text, text, text, text, jsonb) from public;

grant execute on function api.survey_request_create(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, text[], text, jsonb, text) to
  ext_user, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.survey_request_submit(uuid, text) to
  ext_user, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.survey_request_accept(uuid, text, text) to
  int_coordinator, int_manager;
grant execute on function api.survey_request_request_clarification(uuid, text, text) to
  int_coordinator, int_manager;
grant execute on function api.survey_request_reject(uuid, text, text) to
  int_coordinator, int_manager;
grant execute on function api.survey_request_transfer(uuid, uuid, text) to
  int_coordinator, int_manager;
-- R1.2: int_viewer and int_compliance are always rejected by
-- document_create_version's body (insufficient_privilege before any work), so
-- they must not hold EXECUTE. ext_user is granted deliberately: it passes the
-- org-membership check for its own organisation. int_auditor, int_hr and
-- int_finance have no explicit rejection, so they keep the grant and are
-- constrained by private.assert_in_scope instead.
grant execute on function api.document_create_version(text, uuid, text, text, text, text, bigint, bytea, text, uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_hr, int_finance, int_sysadmin;
-- R1.2 / SEC-05: align SQL EXECUTE grants with the web promotion allowlist;
-- roles rejected inside the function body must not hold EXECUTE at all.
grant execute on function api.document_version_promote(uuid, text) to
  int_surveyor, int_coordinator, int_manager, int_sysadmin, worker;
create function api.upload_prepare(
  p_upload_id uuid,
  p_entity_type text,
  p_entity_id uuid,
  p_doc_type text,
  p_file_name text,
  p_quarantine_path text,
  p_expires_at timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.upload_prepare(
    p_upload_id, p_entity_type, p_entity_id, p_doc_type,
    p_file_name, p_quarantine_path, least(p_expires_at, now() + interval '1 hour'), private.uid()
  );
end;
$$;

create function api.upload_get_for_finalize(p_upload_id uuid)
returns table (
  id uuid,
  entity_type text,
  entity_id uuid,
  doc_type text,
  file_name text,
  quarantine_path text,
  upload_state text,
  created_by uuid
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  return query
  select u.id, u.entity_type, u.entity_id, u.doc_type, u.file_name,
         u.quarantine_path, u.upload_state, u.created_by
    from core.upload u
   where u.id = p_upload_id
     and (u.created_by = private.uid() or private.active_role() = 'int_sysadmin');
end;
$$;

create function api.upload_claim_for_finalize(
  p_upload_id uuid,
  p_entity_type text,
  p_entity_id uuid,
  p_doc_type text,
  p_quarantine_path text
)
returns table (
  id uuid,
  entity_type text,
  entity_id uuid,
  doc_type text,
  file_name text,
  quarantine_path text,
  upload_state text,
  created_by uuid,
  sha256 text,
  byte_size bigint
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  return query
  update core.upload u
     set upload_state = 'finalizing',
         finalize_lease_expires_at = now() + interval '15 minutes',
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where u.id = p_upload_id
     and u.upload_state = 'uploaded'
     and u.expires_at > clock_timestamp()
     and (u.created_by = private.uid() or private.active_role() = 'int_sysadmin')
     and u.entity_type = p_entity_type
     and u.entity_id = p_entity_id
     and u.doc_type = p_doc_type
     and u.quarantine_path = p_quarantine_path
   returning u.id, u.entity_type, u.entity_id, u.doc_type, u.file_name,
             u.quarantine_path, u.upload_state, u.created_by,
             encode(u.sha256, 'hex'), u.byte_size;
end;
$$;

create function api.upload_release_finalize_claim(p_upload_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'uploaded',
         finalize_lease_expires_at = null,
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where id = p_upload_id
     and upload_state = 'finalizing'
     and (created_by = private.uid() or private.active_role() = 'int_sysadmin');
end;
$$;

create function api.upload_mark_pending_scan(p_upload_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'pending_scan',
         scanner_engine = null,
         finalize_lease_expires_at = null,
         updated_at = clock_timestamp(),
         updated_by = private.uid()
   where id = p_upload_id
     and upload_state = 'finalizing'
     and (created_by = private.uid() or private.active_role() = 'int_sysadmin');

  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
  end if;
end;
$$;

create function api.upload_enqueue_scan(p_version_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_role text := coalesce(private.active_role(), '');
  v_job_id uuid;
begin
  if private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  if v_role in ('', 'int_viewer', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_version from core.document_version where id = p_version_id for update;
  if not found then
    raise exception 'version_not_found' using errcode = 'P0002';
  end if;

  if not (v_version.storage_path like 'quarantine/%') then
    raise exception 'invalid_state: document version is not in quarantine' using errcode = '22023';
  end if;
  if v_version.scan_status not in ('pending', 'error') then
    raise exception 'invalid_state: scan_status % cannot be enqueued', v_version.scan_status using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if not found then
    raise exception 'document_not_found' using errcode = 'P0002';
  end if;

  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    if not found then
      raise exception 'survey_request_not_found' using errcode = 'P0002';
    end if;
    if v_role = 'ext_user' then
      if not (v_req.org_id = any (private.my_writable_org_ids())) then
        raise exception 'unauthorized' using errcode = '42501';
      end if;
    elsif v_role <> 'int_sysadmin' then
      perform private.assert_in_scope(v_req.office_unit_id);
    end if;
  else
    raise exception 'unsupported_entity_type: %', v_doc.entity_type using errcode = '22023';
  end if;

  select o.id into v_job_id
    from core.outbox o
   where o.kind = 'malware_scan'
     and o.status in ('pending', 'processing')
     and o.payload ->> 'versionId' = p_version_id::text
   limit 1;
  if found then
    return v_job_id;
  end if;

  insert into core.outbox (kind, payload, status, enqueued_by)
  values (
    'malware_scan',
    jsonb_build_object('versionId', p_version_id),
    'pending',
    private.uid()
  ) returning id into v_job_id;

  return v_job_id;
end;
$$;

revoke all on function api.upload_prepare(uuid, text, uuid, text, text, text, timestamptz) from public;
revoke all on function api.upload_get_for_finalize(uuid) from public;
revoke all on function api.upload_claim_for_finalize(uuid, text, uuid, text, text) from public;
revoke all on function api.upload_release_finalize_claim(uuid) from public;
revoke all on function api.upload_mark_pending_scan(uuid) from public;
revoke all on function api.upload_enqueue_scan(uuid) from public;

grant execute on function api.upload_prepare(uuid, text, uuid, text, text, text, timestamptz) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_get_for_finalize(uuid) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_claim_for_finalize(uuid, text, uuid, text, text) to
  ext_user, int_surveyor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_release_finalize_claim(uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_mark_pending_scan(uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;
grant execute on function api.upload_enqueue_scan(uuid) to
  ext_user, int_surveyor, int_auditor, int_coordinator, int_manager, int_sysadmin;

grant execute on function api.document_version_record_scan(uuid, text, text, text, text, jsonb) to
  int_sysadmin, worker;

-- ---------------------------------------------------------------------------
-- Vessel Certificates & Survey/Audit Schedule Reference Lookups and Creation
-- ---------------------------------------------------------------------------

create view api.certificate_types
with (security_invoker = true)
as
select code, description
  from core.certificate_type
 order by description, code;

create view api.classification_societies
with (security_invoker = true)
as
select code, name
  from core.classification_society
 order by name, code;

create view api.certificate_statuses
with (security_invoker = true)
as
select code, name
  from core.certificate_status
 order by code;

create view api.certificate_validity_types
with (security_invoker = true)
as
select code, name
  from core.certificate_validity_type
 order by code;

create view api.certificate_categories
with (security_invoker = true)
as
select code, name
  from core.certificate_category
 order by code;

create view api.certificate_internal_categories
with (security_invoker = true)
as
select code, name, description
  from core.certificate_internal_category
 order by code;

create view api.survey_audit_catalog
with (security_invoker = true)
as
select id, code, name, item_kind, description,
       certificate_type_code, survey_audit_type_code,
       is_statutory, is_mandatory, is_periodical,
       window_before::text as window_before,
       window_after::text as window_after,
       (window_before is not null or window_after is not null) as has_window_period
  from core.survey_audit_catalog
 where is_active is true
 order by item_kind, name, code;

create view api.survey_audit_statuses
with (security_invoker = true)
as
select code, name
  from core.survey_audit_status
 order by code;

grant select on api.certificate_types to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.classification_societies to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.certificate_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.certificate_validity_types to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.certificate_categories to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.certificate_internal_categories to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.survey_audit_catalog to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.survey_audit_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.ship_certificate_create(
  p_ship_id uuid,
  p_cert_code text,
  p_issue_date date,
  p_issuing_society_code text default 'CCS',
  p_status text default 'V',
  p_validity_type text default 'F',
  p_category text default 'IC',
  p_internal_category text default 'ST',
  p_expiry_date date default null,
  p_extended_date date default null,
  p_description text default null,
  p_remarks text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_ship fleet.ship;
  v_cert_desc text;
  v_desc text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('certificate.issue');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if v_role <> 'int_sysadmin' then
    if v_ship.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_office_unit_id);
    elsif v_ship.responsible_mts_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_mts_unit_id);
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  select description into v_cert_desc
    from core.certificate_type
   where code = p_cert_code;
  if not found then
    raise exception 'certificate_type_not_found' using errcode = 'P0002';
  end if;

  if p_issue_date is null then
    raise exception 'issue_date_required' using errcode = '22023';
  end if;
  if p_expiry_date is not null and p_expiry_date < p_issue_date then
    raise exception 'invalid_dates: expiry_date must be >= issue_date' using errcode = '22023';
  end if;
  if p_extended_date is not null and p_expiry_date is not null and p_extended_date < p_expiry_date then
    raise exception 'invalid_dates: extended_date must be >= expiry_date' using errcode = '22023';
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_cert_desc), 120);

  perform private.set_change_context('Recorded vessel certificate');

  insert into fleet.certificate (
    ship_id,
    status,
    remarks,
    issuing_society_code,
    cert_code,
    validity_type,
    category,
    internal_category,
    description,
    issue_date,
    expiry_date,
    extended_date,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    coalesce(nullif(btrim(p_status), ''), 'V'),
    nullif(btrim(p_remarks), ''),
    coalesce(nullif(btrim(p_issuing_society_code), ''), 'CCS'),
    p_cert_code,
    coalesce(nullif(btrim(p_validity_type), ''), 'F'),
    coalesce(nullif(btrim(p_category), ''), 'IC'),
    coalesce(nullif(btrim(p_internal_category), ''), 'ST'),
    v_desc,
    p_issue_date,
    p_expiry_date,
    p_extended_date,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.certificate.created',
    'success',
    'certificate',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'cert_code', p_cert_code,
      'issue_date', p_issue_date,
      'expiry_date', p_expiry_date
    )
  );

  return v_id;
end;
$$;

create function api.ship_survey_audit_create(
  p_ship_id uuid,
  p_last_held_date date,
  p_place_held text,
  p_certificate_id uuid default null,
  p_survey_catalog_id integer default null,
  p_description text default null,
  p_next_due_date date default null,
  p_range_from_date date default null,
  p_range_to_date date default null,
  p_postponement_date date default null,
  p_schedule_status text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_ship fleet.ship;
  v_cert_type_code varchar(10);
  v_catalog_name text;
  v_desc text;
  v_place text := left(nullif(btrim(p_place_held), ''), 50);
  v_status text := nullif(btrim(p_schedule_status), '');
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.survey_audit.create');

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;
  if v_role <> 'int_sysadmin' then
    if v_ship.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_office_unit_id);
    elsif v_ship.responsible_mts_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_mts_unit_id);
    elsif not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if p_last_held_date is null then
    raise exception 'last_held_date_required' using errcode = '22023';
  end if;
  if v_place is null then
    raise exception 'place_held_required' using errcode = '22023';
  end if;
  if p_range_from_date is not null and p_range_to_date is not null and p_range_to_date < p_range_from_date then
    raise exception 'invalid_window_range: range_to_date must be >= range_from_date' using errcode = '22023';
  end if;

  if p_certificate_id is not null then
    select cert_code into v_cert_type_code
      from fleet.certificate
     where id = p_certificate_id and ship_id = p_ship_id;
    if not found then
      raise exception 'certificate_not_found' using errcode = 'P0002';
    end if;
  end if;

  if p_survey_catalog_id is not null then
    select name into v_catalog_name
      from core.survey_audit_catalog
     where id = p_survey_catalog_id;
    if not found then
      raise exception 'survey_catalog_not_found' using errcode = 'P0002';
    end if;
  end if;

  v_desc := left(coalesce(nullif(btrim(p_description), ''), v_catalog_name), 120);
  if v_desc is null then
    raise exception 'description_required' using errcode = '22023';
  end if;

  if v_status is null then
    if p_postponement_date is not null and current_date <= p_postponement_date and p_next_due_date is not null and current_date > p_next_due_date then
      v_status := 'PP';
    elsif coalesce(p_postponement_date, p_range_to_date, p_next_due_date) is not null
          and current_date > coalesce(p_postponement_date, p_range_to_date, p_next_due_date) then
      v_status := 'O';
    elsif (p_range_from_date is not null and current_date >= p_range_from_date)
          or (p_next_due_date is not null and current_date >= p_next_due_date) then
      v_status := 'D';
    else
      v_status := 'B';
    end if;
  end if;

  perform private.set_change_context('Recorded vessel survey or audit schedule');

  insert into fleet.survey_audit (
    ship_id,
    certificate_type_code,
    certificate_id,
    survey_catalog_id,
    description,
    last_held_date,
    place_held,
    next_due_date,
    postponement_date,
    schedule_status,
    range_from_date,
    range_to_date,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cert_type_code,
    p_certificate_id,
    p_survey_catalog_id,
    v_desc,
    p_last_held_date,
    v_place,
    p_next_due_date,
    p_postponement_date,
    v_status,
    p_range_from_date,
    p_range_to_date,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  perform private.emit_event(
    'fleet.survey_audit.created',
    'success',
    'survey_audit',
    v_id,
    v_ship.responsible_office_unit_id,
    null,
    jsonb_build_object(
      'ship_id', p_ship_id,
      'certificate_id', p_certificate_id,
      'survey_catalog_id', p_survey_catalog_id,
      'schedule_status', v_status,
      'next_due_date', p_next_due_date
    )
  );

  return v_id;
end;
$$;

revoke all on function api.ship_certificate_create(uuid, text, date, text, text, text, text, text, date, date, text, text) from public;
revoke all on function api.ship_survey_audit_create(uuid, date, text, uuid, integer, text, date, date, date, date, text) from public;

grant execute on function api.ship_certificate_create(uuid, text, date, text, text, text, text, text, date, date, text, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;
grant execute on function api.ship_survey_audit_create(uuid, date, text, uuid, integer, text, date, date, date, date, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;

-- ---------------------------------------------------------------------------
-- Vessel Registration Reference Lookups and Creation
-- ---------------------------------------------------------------------------

create view api.flags
with (security_invoker = true)
as
select code, name, fullname
  from core.flag
 where is_active is true
 order by fullname, code;

create view api.vessel_types_iacs
with (security_invoker = true)
as
select code, name
  from core.vessel_type_iacs
 order by code;

create view api.vessel_types_mms
with (security_invoker = true)
as
select code, name
  from core.vessel_type_mms
 order by code;

create view api.ship_statuses
with (security_invoker = true)
as
select code, name
  from core.ship_status
 order by code;

create view api.administration_types
with (security_invoker = true)
as
select code, name
  from core.administration_type
 order by code;

create view api.class_statuses
with (security_invoker = true)
as
select code, name
  from core.class_status
 order by code;

grant select on api.flags to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.vessel_types_iacs to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.vessel_types_mms to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.ship_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.administration_types to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;
grant select on api.class_statuses to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

create function api.ship_create(
  p_imo_number text,
  p_name text,
  p_flag_code text default 'PA',
  p_type_iacs text default 'BC',
  p_type_mms text default 'OC',
  p_status text default 'in_service',
  p_administration_type text default 'C',
  p_classed_by text default null,
  p_class_status text default null,
  p_main_class text default null,
  p_gross_tonnage numeric default null,
  p_deadweight integer default null,
  p_build_year integer default null,
  p_port_of_registry text default null,
  p_call_sign text default null,
  p_mmsi_number text default null,
  p_responsible_mts_unit_id uuid default null,
  p_parties jsonb default '[]'::jsonb,
  p_responsible_office_unit_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_role text := coalesce(private.active_role(), '');
  v_imo text := btrim(coalesce(p_imo_number, ''));
  v_name text := btrim(coalesce(p_name, ''));
  v_flag text := coalesce(nullif(upper(btrim(p_flag_code)), ''), 'PA');
  v_type_iacs text := coalesce(nullif(upper(btrim(p_type_iacs)), ''), 'BC');
  v_type_mms text := coalesce(nullif(upper(btrim(p_type_mms)), ''), 'OC');
  v_status text := coalesce(nullif(lower(btrim(p_status)), ''), 'in_service');
  v_admin_type text := coalesce(nullif(upper(btrim(p_administration_type)), ''), 'C');
  v_classed_by text := nullif(upper(btrim(p_classed_by)), '');
  v_class_status text := nullif(upper(btrim(p_class_status)), '');
  v_main_class text := left(nullif(btrim(p_main_class), ''), 30);
  v_port text := left(nullif(btrim(p_port_of_registry), ''), 50);
  v_call_sign text := left(nullif(upper(btrim(p_call_sign)), ''), 10);
  v_mmsi text := left(nullif(btrim(p_mmsi_number), ''), 10);
  v_parties jsonb := coalesce(p_parties, '[]'::jsonb);
  v_party jsonb;
  v_party_org_text text;
  v_party_org_id uuid;
  v_party_role text;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.ship.create');

  if v_name = '' then
    raise exception 'ship_name_required' using errcode = '22023';
  end if;
  if v_imo !~ '^[0-9]{7}$' then
    raise exception 'invalid_imo_number' using errcode = '22023';
  end if;
  if exists (select 1 from fleet.ship where imo_number = v_imo) then
    raise exception 'imo_number_already_exists' using errcode = '23505';
  end if;

  if not exists (select 1 from core.flag where code = v_flag and is_active is true) then
    raise exception 'flag_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_iacs where code = v_type_iacs) then
    raise exception 'vessel_type_iacs_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.vessel_type_mms where code = v_type_mms) then
    raise exception 'vessel_type_mms_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.ship_status where code = v_status) then
    raise exception 'ship_status_not_found' using errcode = 'P0002';
  end if;
  if not exists (select 1 from core.administration_type where code = v_admin_type) then
    raise exception 'administration_type_not_found' using errcode = 'P0002';
  end if;

  if v_classed_by is not null and not exists (select 1 from core.classification_society where code = v_classed_by) then
    raise exception 'classification_society_not_found' using errcode = 'P0002';
  end if;
  if v_class_status is not null and not exists (select 1 from core.class_status where code = v_class_status) then
    raise exception 'class_status_not_found' using errcode = 'P0002';
  end if;

  if p_gross_tonnage is not null and p_gross_tonnage <= 0 then
    raise exception 'invalid_gross_tonnage' using errcode = '22023';
  end if;
  if p_deadweight is not null and p_deadweight <= 0 then
    raise exception 'invalid_deadweight' using errcode = '22023';
  end if;
  if p_build_year is not null and (p_build_year < 1900 or p_build_year > 2100) then
    raise exception 'invalid_build_year' using errcode = '22023';
  end if;

  if p_responsible_mts_unit_id is not null
     and not exists (select 1 from core.org_unit where id = p_responsible_mts_unit_id and active is true) then
    raise exception 'org_unit_not_found' using errcode = 'P0002';
  end if;
  if p_responsible_office_unit_id is not null
     and not exists (
       select 1 from core.org_unit
        where id = p_responsible_office_unit_id
          and unit_type in ('station', 'regional_office')
          and active is true
     ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;
  if v_role <> 'int_sysadmin' then
    if p_responsible_office_unit_id is not null then
      if not exists (
        select 1
        from iam.role_assignment a
        where a.user_id = private.uid()
          and a.db_role = v_role
          and a.revoked_at is null
          and a.valid @> now()
          and (
            a.scope_type = 'global'
            or p_responsible_office_unit_id = a.scope_unit_id
            or p_responsible_office_unit_id in (
              select d.id
              from core.org_unit_descendants(array[a.scope_unit_id]) d
            )
            or exists (
              select 1
              from core.org_unit_coverage c
              where c.unit_id = a.scope_unit_id
                and c.valid @> now()
                and p_responsible_office_unit_id in (
                  select d.id
                  from core.org_unit_descendants(array[c.covered_unit_id]) d
                )
            )
          )
      ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    end if;
    if p_responsible_mts_unit_id is not null then
      perform private.assert_in_scope(p_responsible_mts_unit_id);
    end if;
    if p_responsible_office_unit_id is null
       and p_responsible_mts_unit_id is null
       and not exists (select 1 from private.my_scope() where is_global) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if jsonb_typeof(v_parties) <> 'array' then
    raise exception 'invalid_parties_payload' using errcode = '22023';
  end if;

  perform private.set_change_context('Registered vessel in fleet database');

  insert into fleet.ship (
    imo_number,
    name,
    flag_code,
    type_iacs,
    type_mms,
    status,
    administration_type,
    classed_by,
    class_status,
    main_class,
    gross_tonnage,
    deadweight,
    build_year,
    port_of_registry,
    call_sign,
    mmsi_number,
    responsible_mts_unit_id,
    responsible_office_unit_id,
    created_by,
    updated_by
  ) values (
    v_imo,
    v_name,
    v_flag,
    v_type_iacs,
    v_type_mms,
    v_status,
    v_admin_type,
    v_classed_by,
    v_class_status,
    v_main_class,
    p_gross_tonnage,
    p_deadweight,
    p_build_year,
    v_port,
    v_call_sign,
    v_mmsi,
    p_responsible_mts_unit_id,
    p_responsible_office_unit_id,
    private.uid(),
    private.uid()
  ) returning id into v_id;

  for v_party in select value from jsonb_array_elements(v_parties) loop
    if jsonb_typeof(v_party) <> 'object' then
      raise exception 'invalid_parties_payload' using errcode = '22023';
    end if;

    v_party_org_text := nullif(btrim(coalesce(v_party ->> 'org_id', '')), '');
    if v_party_org_text is null
       or v_party_org_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;
    v_party_org_id := v_party_org_text::uuid;

    if not exists (select 1 from party.organization where id = v_party_org_id and status = 'active') then
      raise exception 'organization_not_found' using errcode = 'P0002';
    end if;

    v_party_role := coalesce(nullif(lower(btrim(v_party ->> 'party_role')), ''), 'registered_owner');
    if v_party_role not in (
      'registered_owner',
      'bareboat_charterer',
      'doc_company',
      'ism_manager',
      'isps_operator',
      'commercial_operator',
      'builder',
      'agent',
      'mlc_owner'
    ) then
      raise exception 'invalid_party_role' using errcode = '22023';
    end if;

    if exists (
      select 1 from fleet.ship_party
       where ship_id = v_id
         and org_id = v_party_org_id
         and party_role = v_party_role
    ) then
      raise exception 'duplicate_ship_party' using errcode = '23505';
    end if;

    insert into fleet.ship_party (
      ship_id,
      org_id,
      party_role,
      created_by,
      updated_by
    ) values (
      v_id,
      v_party_org_id,
      v_party_role,
      private.uid(),
      private.uid()
    );
  end loop;

  perform private.emit_event(
    'fleet.ship.registered',
    'success',
    'ship',
    v_id,
    coalesce(p_responsible_office_unit_id, p_responsible_mts_unit_id),
    null,
    jsonb_build_object(
      'imo_number', v_imo,
      'name', v_name,
      'flag_code', v_flag,
      'type_iacs', v_type_iacs,
      'responsible_office_unit_id', p_responsible_office_unit_id,
      'party_count', jsonb_array_length(v_parties)
    )
  );

  return v_id;
end;
$$;

create function api.ship_set_responsible_office(
  p_ship_id uuid,
  p_responsible_office_unit_id uuid,
  p_reason text default 'Updated vessel responsible office'
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := coalesce(private.active_role(), '');
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Updated vessel responsible office');
  v_ship fleet.ship;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  perform private.assert_authority('fleet.ship.responsible_office.set');

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if v_role <> 'int_sysadmin' then
    if v_ship.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_office_unit_id);
    elsif v_ship.responsible_mts_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_mts_unit_id);
    end if;
  end if;

  if p_responsible_office_unit_id is not null and not exists (
    select 1 from core.org_unit u
     where u.id = p_responsible_office_unit_id
       and u.unit_type in ('station', 'regional_office')
       and u.active is true
  ) then
    raise exception 'responsible_office_must_be_station_or_regional_office' using errcode = '23514';
  end if;

  if v_role <> 'int_sysadmin' then
    if p_responsible_office_unit_id is not null then
      if not exists (
        select 1
        from iam.role_assignment a
        where a.user_id = private.uid()
          and a.db_role = v_role
          and a.revoked_at is null
          and a.valid @> now()
          and (
            a.scope_type = 'global'
            or p_responsible_office_unit_id = a.scope_unit_id
            or p_responsible_office_unit_id in (
              select d.id
              from core.org_unit_descendants(array[a.scope_unit_id]) d
            )
            or exists (
              select 1
              from core.org_unit_coverage c
              where c.unit_id = a.scope_unit_id
                and c.valid @> now()
                and p_responsible_office_unit_id in (
                  select d.id
                  from core.org_unit_descendants(array[c.covered_unit_id]) d
                )
            )
          )
      ) then
        raise exception 'out_of_scope' using errcode = '42501';
      end if;
    elsif v_ship.responsible_mts_unit_id is not null then
      perform private.assert_in_scope(v_ship.responsible_mts_unit_id);
    end if;
  end if;

  perform private.set_change_context(v_reason);

  update fleet.ship
     set responsible_office_unit_id = p_responsible_office_unit_id,
         updated_by = private.uid()
   where id = p_ship_id;

  perform private.emit_event(
    'fleet.ship.responsible_office_changed',
    'success',
    'ship',
    p_ship_id,
    coalesce(p_responsible_office_unit_id, v_ship.responsible_office_unit_id),
    v_reason,
    jsonb_build_object(
      'imo_number', v_ship.imo_number,
      'previous_office_unit_id', v_ship.responsible_office_unit_id,
      'new_office_unit_id', p_responsible_office_unit_id
    )
  );
end;
$$;

revoke all on function api.ship_create(text, text, text, text, text, text, text, text, text, text, numeric, integer, integer, text, text, text, uuid, jsonb, uuid) from public;
grant execute on function api.ship_create(text, text, text, text, text, text, text, text, text, text, numeric, integer, integer, text, text, text, uuid, jsonb, uuid) to
  int_surveyor, int_auditor, int_coordinator, int_manager;
revoke all on function api.ship_set_responsible_office(uuid, uuid, text) from public;
grant execute on function api.ship_set_responsible_office(uuid, uuid, text) to
  int_surveyor, int_auditor, int_coordinator, int_manager;


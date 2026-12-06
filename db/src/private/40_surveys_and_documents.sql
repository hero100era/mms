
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
                    and r.org_id = any (private.my_org_ids())
                )
              else
                exists (
                  select 1 from survey.survey_request r
                  where r.id = d.entity_id
                    and r.office_unit_id = any (private.my_handling_offices())
                )
            end
          else false
        end
      )
  );
$$;

revoke all on function private.can_read_document(uuid) from public;
grant execute on function private.can_read_document(uuid) to
  ext_user, int_viewer, int_surveyor, int_auditor, int_coordinator, int_manager,
  int_compliance, int_hr, int_finance, int_sysadmin;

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
  int_compliance, int_hr, int_finance, int_sysadmin;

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
  int_compliance, int_hr, int_finance, int_sysadmin;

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

  -- R6.3: Segregation of Duties (Four-Eyes Review): Creator cannot triage their own survey request
  if v_req.created_by is not null and v_req.created_by = private.uid() then
    raise exception 'creator_cannot_approve' using errcode = '42501';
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

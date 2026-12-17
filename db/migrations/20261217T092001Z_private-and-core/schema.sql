-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE TABLE IF NOT EXISTS approved_scanner_engine (
    engine text,
    description text NOT NULL,
    production boolean DEFAULT true NOT NULL,
    CONSTRAINT approved_scanner_engine_pkey PRIMARY KEY (engine),
    CONSTRAINT approved_scanner_engine_engine_ck CHECK (btrim(engine) <> ''::text)
);

ALTER TABLE approved_scanner_engine ENABLE ROW LEVEL SECURITY;

CREATE POLICY approved_scanner_engine_read ON approved_scanner_engine FOR SELECT TO int_compliance, int_sysadmin, worker USING (true);

CREATE OR REPLACE FUNCTION after_approval_checklist_issues(
    p_job_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_issues jsonb := '[]'::jsonb;
  v_cnt int := 0;
begin
  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join survey.survey_line sl on sl.id = ce.survey_line_id
    left join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.is_mandatory is true
     and ce.completion_stage = 'after_approval'
     and coalesce(sl.execution_status::text, 'completed') <> 'partial'
     and (ce.result is null or cr.outcome = 'not_examined');
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_unexamined',
      'count', v_cnt,
      'message', format('%s mandatory after-approval checklist item(s) are not yet examined.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_remark is true
     and nullif(btrim(coalesce(ce.remark, '')), '') is null
     and nullif(btrim(coalesce(ce.not_applicable_reason, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_remark_required',
      'count', v_cnt,
      'message', format('%s after-approval checklist item(s) require a remark or N/A justification.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry ce
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.requires_finding is true
     and ce.finding_line_id is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_finding_required',
      'count', v_cnt,
      'message', format('%s deficient after-approval checklist item(s) require a linked finding.', v_cnt)
    ));
  end if;

  select count(*)::int into v_cnt
    from survey.checklist_entry_particular cep
    join survey.checklist_entry ce on ce.id = cep.checklist_entry_id
    join core.checklist_result cr on cr.code = ce.result
   where ce.job_id = p_job_id
     and ce.is_applicable is true
     and ce.completion_stage = 'after_approval'
     and cr.outcome not in ('not_examined', 'not_applicable')
     and cep.is_required is true
     and nullif(btrim(coalesce(cep.attr_result, '')), '') is null;
  if v_cnt > 0 then
    v_issues := v_issues || jsonb_build_array(jsonb_build_object(
      'code', 'after_approval_checklist_particular_required',
      'count', v_cnt,
      'message', format('%s required after-approval checklist measurement/particular field(s) are empty.', v_cnt)
    ));
  end if;

  return v_issues;
end;
$$;

CREATE OR REPLACE FUNCTION anniversary_in_year(
    p_month smallint,
    p_day smallint,
    p_year integer
)
RETURNS date
LANGUAGE plpgsql
IMMUTABLE
STRICT
AS $$
declare
  v_month_end date;
  v_day integer;
begin
  if p_month < 1 or p_month > 12 or p_day < 1 or p_day > 31 then
    raise exception 'invalid_anniversary_date: month=% day=%', p_month, p_day using errcode = '22023';
  end if;
  v_month_end := (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date;
  v_day := least(p_day::integer, extract(day from v_month_end)::integer);
  return make_date(p_year, p_month, v_day);
end;
$$;

CREATE OR REPLACE FUNCTION app_user_revoke_sessions()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.status in ('suspended', 'deactivated')
     and new.status is distinct from old.status then
    update iam.session
       set revoked_at = now(),
           revoke_reason = 'user_' || new.status
     where user_id = new.id
       and revoked_at is null;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION assert_role_eligible(
    p_user_id uuid,
    p_db_role text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_db_role = 'int_sysadmin' then
    return;
  end if;
  if exists (
    select 1
      from iam.staff_position p
      join iam.job_title t on t.code = p.job_title_code
      join core.org_unit u on u.id = p.unit_id
      join iam.default_role_rule r on r.db_role = p_db_role
     where p.user_id = p_user_id
       and p.valid @> now()
       and (r.unit_type is null or r.unit_type = u.unit_type)
       and (r.unit_function is null or r.unit_function = u.function_code)
       and (r.job_family is null or r.job_family = p.job_family)
       and t.grade between r.min_grade and r.max_grade
  ) then
    return;
  end if;
  raise exception 'role_not_eligible' using
    errcode = '42501',
    detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'app_user', 'subject_id', p_user_id, 'role', p_db_role, 'reason', 'role_not_eligible')::text;
end;
$$;

CREATE OR REPLACE FUNCTION audit_no_truncate()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception '%.% cannot be truncated', tg_table_schema, tg_table_name;
end;
$$;

CREATE OR REPLACE FUNCTION audit_redact(
    p_schema text,
    p_table text,
    p_row jsonb
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when p_row is null then null
    else coalesce(
      (select jsonb_object_agg(e.key,
         case when x.mode = 'mask' then to_jsonb('***'::text) else e.value end)
       from jsonb_each(p_row) as e(key, value)
       left join audit_trail.excluded_column x
         on x.schema_name = p_schema
        and x.table_name = p_table
        and x.column_name = e.key
       where x.mode is distinct from 'omit'),
      '{}'::jsonb)
  end;
$$;

CREATE OR REPLACE FUNCTION breakdown_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
begin
  raise exception 'breakdown_log_append_only' using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_diff(
    p_ship_id uuid,
    p_new_template_id integer
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_bd record;
  v_added jsonb := '[]'::jsonb;
  v_removed jsonb := '[]'::jsonb;
  v_changed jsonb := '[]'::jsonb;
begin
  select * into v_bd from fleet.ship_breakdown where ship_id = p_ship_id;
  if not found then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from core.breakdown_template
     where id = p_new_template_id and status = 'published' and is_active is true
  ) then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  -- Template nodes present in new template but not matched by code on ship
  select coalesce(jsonb_agg(jsonb_build_object(
    'templateNodeId', tn.id,
    'code', tn.code,
    'name', tn.name,
    'nodeKind', tn.node_kind,
    'spaceType', tn.space_type,
    'equipmentType', tn.equipment_type,
    'parentCode', ptn.code,
    'isMandatory', tn.is_mandatory
  ) order by tn.level, tn.sort_order), '[]'::jsonb)
    into v_added
    from core.breakdown_template_node tn
    left join core.breakdown_template_node ptn on ptn.id = tn.parent_node_id
   where tn.template_id = p_new_template_id
     and tn.is_active is true
     and not exists (
       select 1 from fleet.ship_breakdown_node sbn
        where sbn.ship_breakdown_id = v_bd.id
          and sbn.status = 'active'
          and (sbn.code = tn.code or (sbn.template_node_id is not null and exists (
            select 1 from core.breakdown_template_node old_tn
             where old_tn.id = sbn.template_node_id and old_tn.code = tn.code
          )))
     );

  -- Active template-derived ship nodes whose template code no longer exists in new template
  select coalesce(jsonb_agg(jsonb_build_object(
    'shipNodeId', sbn.id,
    'code', sbn.code,
    'name', sbn.name
  ) order by sbn.depth, sbn.sort_order), '[]'::jsonb)
    into v_removed
    from fleet.ship_breakdown_node sbn
    join core.breakdown_template_node old_tn on old_tn.id = sbn.template_node_id
   where sbn.ship_breakdown_id = v_bd.id
     and sbn.status = 'active'
     and sbn.is_from_template is true
     and not exists (
       select 1 from core.breakdown_template_node tn
        where tn.template_id = p_new_template_id
          and tn.is_active is true
          and tn.code = old_tn.code
     );

  -- Active ship nodes whose template node name or kind changed
  select coalesce(jsonb_agg(jsonb_build_object(
    'shipNodeId', sbn.id,
    'code', sbn.code,
    'currentName', sbn.name,
    'newTemplateNodeId', tn.id,
    'newName', tn.name
  ) order by sbn.depth, sbn.sort_order), '[]'::jsonb)
    into v_changed
    from fleet.ship_breakdown_node sbn
    join core.breakdown_template_node old_tn on old_tn.id = sbn.template_node_id
    join core.breakdown_template_node tn
      on tn.template_id = p_new_template_id
     and tn.is_active is true
     and tn.code = old_tn.code
   where sbn.ship_breakdown_id = v_bd.id
     and sbn.status = 'active'
     and sbn.name <> tn.name
     and sbn.instance_no is null;

  return jsonb_build_object(
    'currentTemplateId', v_bd.template_id,
    'newTemplateId', p_new_template_id,
    'added', v_added,
    'removed', v_removed,
    'changed', v_changed
  );
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_immutable()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE' then
    if old.status <> 'draft' then
      raise exception 'published_template_immutable' using errcode = '22023';
    end if;
    return old;
  end if;

  if tg_op = 'UPDATE' and old.status = 'published' then
    if new.status = 'retired'
       and new.code = old.code
       and new.version = old.version
       and new.name = old.name
       and new.description is not distinct from old.description
       and new.parent_template_id is not distinct from old.parent_template_id then
      return new;
    end if;
    raise exception 'published_template_immutable' using errcode = '22023';
  end if;

  if tg_op = 'UPDATE' and old.status = 'retired' then
    raise exception 'retired_template_immutable' using errcode = '22023';
  end if;

  return new;
end;
$$;

CREATE OR REPLACE FUNCTION breakdown_template_node_tree_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_parent_id integer;
  v_depth integer := 0;
  v_guard integer := 0;
begin
  if new.parent_node_id is null then
    new.level := 0;
    return new;
  end if;

  v_parent_id := new.parent_node_id;
  while v_parent_id is not null loop
    if new.id is not null and v_parent_id = new.id then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    v_depth := v_depth + 1;
    v_guard := v_guard + 1;
    if v_guard > 32 then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    select btn.parent_node_id
      into v_parent_id
      from core.breakdown_template_node btn
     where btn.id = v_parent_id
       and btn.template_id = new.template_id;
  end loop;

  new.level := v_depth;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION caller_role()
RETURNS text
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_role text := nullif(current_setting('role', true), '');
  v_current text := current_user::text;
begin
  -- Inside a SECURITY DEFINER function PostgreSQL switches the execution
  -- context to the definer, so `current_user` alone only ever names mms_owner.
  -- The caller survives in two other places, and each covers a different path:
  --   * the `role` GUC is set by SET ROLE / SET LOCAL ROLE, which is how
  --     PostgREST switches from authenticator to a capability role;
  --   * `session_user` still names the original login role when the connection
  --     itself was opened with SET SESSION AUTHORIZATION (the outbox worker),
  --     because the definer switch only replaces the current user.
  -- Order matters: the GUC wins because an in-function role switch is the more
  -- specific statement of intent. `current_user` is the last resort for the owner.
  if v_role is not null and v_role <> 'none' then
    return v_role;
  end if;
  if session_user::text <> v_current then
    return session_user::text;
  end if;
  return v_current;
end;
$$;

CREATE OR REPLACE FUNCTION assert_sysadmin()
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if private.caller_role() <> 'int_sysadmin' then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;
  perform set_config('mms.authority_title', 'System Administrator', true);
  perform set_config('mms.authority_unit_id', coalesce((select id::text from core.org_unit where unit_type = 'head_office' limit 1), ''), true);
end;
$$;

CREATE OR REPLACE FUNCTION certificate_endorsement_slot_error(
    p_job_id uuid,
    p_certificate_line_id uuid,
    p_ref_certificate_id uuid,
    p_action_code text,
    p_endorsement_kind text,
    p_anniversary_index smallint
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cert fleet.certificate;
  v_profile text;
  v_kind text := nullif(lower(btrim(p_endorsement_kind)), '');
  v_alt_kind text;
  v_exclude_id uuid := coalesce(p_certificate_line_id, '00000000-0000-0000-0000-000000000000'::uuid);
  v_slot_taken boolean := false;
  v_alt_taken boolean := false;
  v_y2_is_annual boolean := false;
  v_y3_is_annual boolean := false;
begin
  if p_action_code <> 'EN' or p_ref_certificate_id is null then
    return null;
  end if;

  select c.* into v_cert from fleet.certificate c where c.id = p_ref_certificate_id;
  if not found then
    return 'certificate_not_found';
  end if;

  select coalesce(ct.endorsement_profile, 'none')
    into v_profile
    from core.certificate_type ct
   where ct.code = v_cert.cert_code;
  v_profile := coalesce(v_profile, 'none');

  if v_kind = 'bottom' then
    if v_cert.validity_type <> 'F' then
      return 'endorsement_requires_full_term';
    end if;
    return null;
  end if;

  if v_cert.validity_type <> 'F' then
    return 'endorsement_requires_full_term';
  end if;

  if v_profile = 'none' then
    return 'certificate_type_not_endorsable';
  end if;

  if v_kind is null then
    return 'endorsement_kind_required';
  end if;

  if v_profile = 'annual_3_intermediate_1' then
    if v_kind not in ('annual', 'intermediate') then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
    if v_kind = 'intermediate' and p_anniversary_index not in (2, 3) then
      return 'endorsement_intermediate_window_invalid';
    end if;
  elsif v_profile = 'annual_3_periodical_1' then
    if v_kind not in ('annual', 'periodical') then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
    if v_kind = 'periodical' and p_anniversary_index not in (2, 3) then
      return 'endorsement_periodical_window_invalid';
    end if;
  elsif v_profile = 'annual_4' then
    if v_kind <> 'annual' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
  elsif v_profile = 'periodical_4' then
    if v_kind <> 'periodical' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is null or p_anniversary_index not between 1 and 4 then
      return 'endorsement_anniversary_required';
    end if;
  elsif v_profile = 'intermediate_1' then
    if v_kind <> 'intermediate' then
      return 'endorsement_kind_invalid_for_profile';
    end if;
    if p_anniversary_index is not null then
      return 'endorsement_anniversary_not_applicable';
    end if;
  end if;

  -- Check existing ledger + other unposted active staged lines on this job
  if v_profile = 'intermediate_1' then
    select exists (
      select 1 from fleet.certificate_endorsement ce
       where ce.certificate_id = p_ref_certificate_id
         and ce.endorsement_kind = 'intermediate'
      union all
      select 1 from survey.certificate_line cl
       where cl.job_id = p_job_id
         and cl.id <> v_exclude_id
         and cl.ref_certificate_id = p_ref_certificate_id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
         and cl.action_code = 'EN'
         and cl.endorsement_kind = 'intermediate'
    ) into v_slot_taken;
    if v_slot_taken then
      return 'endorsement_slot_already_filled';
    end if;
    return null;
  end if;

  select exists (
    select 1 from fleet.certificate_endorsement ce
     where ce.certificate_id = p_ref_certificate_id
       and ce.endorsement_kind in ('annual', 'intermediate', 'periodical')
       and ce.anniversary_index = p_anniversary_index
    union all
    select 1 from survey.certificate_line cl
     where cl.job_id = p_job_id
       and cl.id <> v_exclude_id
       and cl.ref_certificate_id = p_ref_certificate_id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
       and cl.action_code = 'EN'
       and cl.endorsement_kind in ('annual', 'intermediate', 'periodical')
       and cl.anniversary_index = p_anniversary_index
  ) into v_slot_taken;

  if v_slot_taken then
    return 'endorsement_slot_already_filled';
  end if;

  if v_profile in ('annual_3_intermediate_1', 'annual_3_periodical_1') then
    v_alt_kind := case when v_profile = 'annual_3_intermediate_1' then 'intermediate' else 'periodical' end;

    select exists (
      select 1 from fleet.certificate_endorsement ce
       where ce.certificate_id = p_ref_certificate_id
         and ce.endorsement_kind = v_alt_kind
      union all
      select 1 from survey.certificate_line cl
       where cl.job_id = p_job_id
         and cl.id <> v_exclude_id
         and cl.ref_certificate_id = p_ref_certificate_id
         and cl.line_status = 'active'
         and cl.posted_report_id is null
         and cl.action_code = 'EN'
         and cl.endorsement_kind = v_alt_kind
    ) into v_alt_taken;

    if v_kind = v_alt_kind and v_alt_taken then
      return 'endorsement_intermediate_already_used';
    end if;

    if v_kind = 'annual' and p_anniversary_index = 3 then
      select exists (
        select 1 from fleet.certificate_endorsement ce
         where ce.certificate_id = p_ref_certificate_id
           and ce.endorsement_kind = 'annual'
           and ce.anniversary_index = 2
        union all
        select 1 from survey.certificate_line cl
         where cl.job_id = p_job_id
           and cl.id <> v_exclude_id
           and cl.ref_certificate_id = p_ref_certificate_id
           and cl.line_status = 'active'
           and cl.posted_report_id is null
           and cl.action_code = 'EN'
           and cl.endorsement_kind = 'annual'
           and cl.anniversary_index = 2
      ) into v_y2_is_annual;
      if v_y2_is_annual then
        return 'endorsement_y3_requires_intermediate_or_periodical';
      end if;
    elsif v_kind = 'annual' and p_anniversary_index = 2 then
      select exists (
        select 1 from fleet.certificate_endorsement ce
         where ce.certificate_id = p_ref_certificate_id
           and ce.endorsement_kind = 'annual'
           and ce.anniversary_index = 3
        union all
        select 1 from survey.certificate_line cl
         where cl.job_id = p_job_id
           and cl.id <> v_exclude_id
           and cl.ref_certificate_id = p_ref_certificate_id
           and cl.line_status = 'active'
           and cl.posted_report_id is null
           and cl.action_code = 'EN'
           and cl.endorsement_kind = 'annual'
           and cl.anniversary_index = 3
      ) into v_y3_is_annual;
      if v_y3_is_annual then
        return 'endorsement_y2_requires_intermediate_or_periodical';
      end if;
    end if;
  end if;

  return null;
end;
$$;

CREATE OR REPLACE FUNCTION change_log_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE'
     and current_setting('mms.retention_purge_allowed', true) = 'true'
     and private.caller_role() in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    if exists (
      select 1 from audit_trail.seal s
       where old.tx_id >= s.from_xid and old.tx_id < s.to_xid
    ) then
      return old;
    end if;
  end if;
  raise exception 'audit_trail.change_log is append-only';
end;
$$;

CREATE OR REPLACE FUNCTION claims()
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
$$;

CREATE OR REPLACE FUNCTION claim(
    p_claim text
)
RETURNS text
LANGUAGE sql
STABLE
AS $$
  select nullif(private.claims() ->> p_claim, '');
$$;

CREATE OR REPLACE FUNCTION active_role()
RETURNS text
LANGUAGE sql
STABLE
AS $$
  select private.claim('role');
$$;

CREATE OR REPLACE FUNCTION assert_capability(
    p_action_code text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
begin
  if v_role is null or not exists (
    select 1
      from iam.capability c
     where c.action_code = p_action_code
       and c.role = v_role
  ) then
    raise exception 'insufficient_privilege' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'capability', 'action', p_action_code, 'role', v_role)::text;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION assert_role_in(
    p_allowed text[]
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := coalesce(private.active_role(), '');
begin
  if not (v_role = any (p_allowed)) then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  return v_role;
end;
$$;

CREATE OR REPLACE FUNCTION credit_ship_breakdown_items_for_job(
    p_job_id uuid
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_credit_date date;
  v_count integer := 0;
  v_rec record;
begin
  -- Prefer latest attendance date on the job, falling back to current_date
  select coalesce(max(a.attended_to)::date, current_date)
    into v_credit_date
    from survey.attendance_record a
   where a.job_id = p_job_id;

  -- ADR-0040: Credit active items whose node has a local (non-carried) checklist entry with credits_breakdown_item = true
  for v_rec in
    select
      sbsi.id,
      sbsi.interval_months,
      coalesce(max(ce.completed_at)::date, v_credit_date) as item_credit_date
      from survey.checklist_entry ce
      join core.checklist_result cr
        on cr.code = ce.result
       and cr.credits_breakdown_item is true
      join fleet.ship_breakdown_survey_item sbsi
        on sbsi.ship_breakdown_node_id = ce.ship_breakdown_node_id
       and sbsi.status = 'active'
      left join survey.survey_line sl on sl.id = ce.survey_line_id
     where ce.job_id = p_job_id
       and ce.is_applicable is true
       and ce.ship_breakdown_node_id is not null
       and ce.carried_from_job_id is null
       and (sl.survey_catalog_id is null or sl.survey_catalog_id = sbsi.survey_catalog_id)
     group by sbsi.id, sbsi.interval_months
  loop
    update fleet.ship_breakdown_survey_item
       set last_credited_date = greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date),
           last_credited_job_id = p_job_id,
           next_due_date = case
             when v_rec.interval_months is not null
               then (greatest(coalesce(last_credited_date, v_rec.item_credit_date), v_rec.item_credit_date) + make_interval(months => v_rec.interval_months))::date
             else next_due_date
           end,
           postponed_to = null
     where id = v_rec.id
       and last_credited_job_id is distinct from p_job_id
       and (last_credited_date is null or v_rec.item_credit_date >= last_credited_date);
    if found then
      v_count := v_count + 1;
    end if;
  end loop;

  return v_count;
end;
$$;

CREATE OR REPLACE FUNCTION crypto_shred_key_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE' then
    raise exception 'audit_trail.crypto_shred_key records cannot be deleted';
  end if;
  if tg_op = 'UPDATE' then
    if old.key_status = 'shredded' then
      raise exception 'shredded keys cannot be modified or restored';
    end if;
    if new.subject_id <> old.subject_id then
      raise exception 'subject_id is immutable';
    end if;
    if old.key_status = 'active' and new.key_status not in ('active', 'shredded') then
      raise exception 'crypto_shred_key status can only transition to shredded';
    end if;
    if new.key_status = 'shredded' and new.encrypted_key not like 'SHREDDED_ZEROIZED_%' then
      raise exception 'shredded key material must be zeroized';
    end if;
    return new;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION document_latest_version_clean(
    p_document_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(
    (
      select dv.scan_status = 'clean'
        from core.document_version dv
       where dv.document_id = p_document_id
       order by dv.revision_no desc
       limit 1
    ),
    false
  );
$$;

CREATE OR REPLACE FUNCTION assert_valid_ship_document(
    p_document_id uuid,
    p_ship_id uuid,
    p_org_id uuid DEFAULT NULL,
    p_job_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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
end;
$$;

CREATE OR REPLACE FUNCTION enqueue_security_alert(
    p_alert_type text,
    p_severity text,
    p_source text,
    p_message text,
    p_details jsonb DEFAULT '{}'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job_id uuid;
begin
  insert into core.outbox (kind, payload, status)
  values (
    'security_alert',
    jsonb_build_object(
      'alert_type', p_alert_type,
      'severity', p_severity,
      'source', p_source,
      'message', p_message,
      'details', coalesce(p_details, '{}'::jsonb)
    ),
    'pending'
  )
  returning id into v_job_id;

  return v_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION evaluate_condition_clause(
    p_ship_id uuid,
    p_type_iacs text,
    p_type_mms text,
    p_gross_tonnage numeric,
    p_keel_laid_date date,
    p_eff_flag text,
    p_eff_len numeric,
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_vals text[];
  v_cond_pass boolean := false;
begin
  v_vals := array(select upper(btrim(x)) from unnest(string_to_array(p_condition_value, ',')) as x where btrim(x) <> '');

  case p_condition_type
    when 'vessel_type_iacs' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := upper(coalesce(p_type_iacs, '')) = any (v_vals);
      else
        v_cond_pass := upper(coalesce(p_type_iacs, '')) <> all (v_vals);
      end if;
    when 'vessel_type_mms' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := upper(coalesce(p_type_mms, '')) = any (v_vals);
      else
        v_cond_pass := upper(coalesce(p_type_mms, '')) <> all (v_vals);
      end if;
    when 'flag_code' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := coalesce(p_eff_flag, '') = any (v_vals);
      else
        v_cond_pass := coalesce(p_eff_flag, '') <> all (v_vals);
      end if;
    when 'gt_gte' then
      v_cond_pass := p_gross_tonnage is null or p_gross_tonnage >= p_condition_value::numeric;
    when 'gt_lt' then
      v_cond_pass := p_gross_tonnage is null or p_gross_tonnage < p_condition_value::numeric;
    when 'length_gte' then
      v_cond_pass := p_eff_len is null or p_eff_len >= p_condition_value::numeric;
    when 'length_lt' then
      v_cond_pass := p_eff_len is null or p_eff_len < p_condition_value::numeric;
    when 'keel_laid_on_or_after' then
      v_cond_pass := p_keel_laid_date is null or p_keel_laid_date >= p_condition_value::date;
    when 'keel_laid_before' then
      v_cond_pass := p_keel_laid_date is null or p_keel_laid_date < p_condition_value::date;
    when 'notation_code' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = p_ship_id
             and scn.status = 'active'
             and upper(cn.notation_code) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_class_notation scn
            join core.class_notation cn on cn.id = scn.notation_id
           where scn.ship_id = p_ship_id
             and scn.status = 'active'
             and upper(cn.notation_code) = any (v_vals)
        );
      end if;
    when 'space_type' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.space_type, '')) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.space_type, '')) = any (v_vals)
        );
      end if;
    when 'equipment_type' then
      if p_condition_operator in ('eq', 'in') then
        v_cond_pass := exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
        );
      else
        v_cond_pass := not exists (
          select 1
            from fleet.ship_breakdown_node sbn
           where sbn.ship_id = p_ship_id
             and sbn.status = 'active'
             and upper(coalesce(sbn.equipment_type, '')) = any (v_vals)
        );
      end if;
    else
      v_cond_pass := true;
  end case;

  return v_cond_pass;
end;
$$;

CREATE OR REPLACE FUNCTION evaluate_item_applicability(
    p_item_id integer,
    p_ship_id uuid,
    p_target_flag_code text DEFAULT NULL,
    p_host_section_id integer DEFAULT NULL
)
RETURNS TABLE(is_applicable boolean, reason text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_item core.checklist_item;
  v_eval_section_id integer;
  v_eff_flag text;
  v_eff_len numeric;
  v_has_sec_conditions boolean := false;
  v_sec_passed boolean := false;
  v_has_conditions boolean := false;
  v_grp integer;
  v_cond record;
  v_group_pass boolean;
  v_cond_pass boolean;
  v_fail_reasons text[] := array[]::text[];
  v_missing_warnings text[] := array[]::text[];
begin
  select * into v_item from core.checklist_item where id = p_item_id;
  if not found then
    return query select false, 'Checklist item not found';
    return;
  end if;

  if p_ship_id is null then
    return query select true, null::text;
    return;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return query select true, null::text;
    return;
  end if;

  v_eff_flag := upper(nullif(btrim(coalesce(p_target_flag_code, v_ship.flag_code, '')), ''));
  v_eff_len := coalesce(v_ship.length, v_ship.length_bp, v_ship.length_oa);

  -- 1. Evaluate section-level applicability conditions first (OR across groups, AND within group).
  -- For composed/inherited items, if the host section defines its own conditions, those govern applicability.
  if p_host_section_id is not null and exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = p_host_section_id
  ) then
    v_eval_section_id := p_host_section_id;
  else
    v_eval_section_id := v_item.section_id;
  end if;

  select exists (
    select 1 from core.checklist_section_condition sc where sc.section_id = v_eval_section_id
  ) into v_has_sec_conditions;

  if v_has_sec_conditions then
    for v_grp in
      select distinct sc.condition_group
        from core.checklist_section_condition sc
       where sc.section_id = v_eval_section_id
       order by sc.condition_group
    loop
      v_group_pass := true;
      for v_cond in
        select *
          from core.checklist_section_condition sc
         where sc.section_id = v_eval_section_id
           and sc.condition_group = v_grp
         order by sc.id
      loop
        if v_cond.condition_type in ('gt_gte', 'gt_lt') and v_ship.gross_tonnage is null then
          v_missing_warnings := array_append(v_missing_warnings, 'gross_tonnage');
        elsif v_cond.condition_type in ('length_gte', 'length_lt') and v_eff_len is null then
          v_missing_warnings := array_append(v_missing_warnings, 'length');
        elsif v_cond.condition_type in ('keel_laid_on_or_after', 'keel_laid_before') and v_ship.keel_laid_date is null then
          v_missing_warnings := array_append(v_missing_warnings, 'keel_laid_date');
        end if;
        v_cond_pass := private.evaluate_condition_clause(
          p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
          v_eff_flag, v_eff_len,
          v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value
        );
        if not v_cond_pass then
          v_group_pass := false;
          v_fail_reasons := array_append(
            v_fail_reasons,
            format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
          );
        end if;
      end loop;
      if v_group_pass then
        v_sec_passed := true;
        exit;
      end if;
    end loop;

    if not v_sec_passed then
      return query select false, 'Section not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
      return;
    end if;
  end if;

  -- 2. Legacy required_notation_id gate (if set on item)
  if v_item.required_notation_id is not null then
    if not exists (
      select 1
        from fleet.ship_class_notation scn
       where scn.ship_id = p_ship_id
         and scn.notation_id = v_item.required_notation_id
         and scn.status = 'active'
    ) then
      return query select false, 'Required class notation not active on ship';
      return;
    end if;
  end if;

  -- 3. Evaluate item-level applicability conditions (OR across groups, AND within group)
  select exists (
    select 1 from core.checklist_item_condition c where c.checklist_item_id = p_item_id
  ) into v_has_conditions;

  if not v_has_conditions then
    if array_length(v_missing_warnings, 1) > 0 then
      return query select true, 'Warning: ship particular missing (' ||
        array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
        ') — verify applicability';
    else
      return query select true, null::text;
    end if;
    return;
  end if;

  v_fail_reasons := array[]::text[];
  for v_grp in
    select distinct c.condition_group
      from core.checklist_item_condition c
     where c.checklist_item_id = p_item_id
     order by c.condition_group
  loop
    v_group_pass := true;
    for v_cond in
      select *
        from core.checklist_item_condition c
       where c.checklist_item_id = p_item_id
         and c.condition_group = v_grp
       order by c.id
    loop
      if v_cond.condition_type in ('gt_gte', 'gt_lt') and v_ship.gross_tonnage is null then
        v_missing_warnings := array_append(v_missing_warnings, 'gross_tonnage');
      elsif v_cond.condition_type in ('length_gte', 'length_lt') and v_eff_len is null then
        v_missing_warnings := array_append(v_missing_warnings, 'length');
      elsif v_cond.condition_type in ('keel_laid_on_or_after', 'keel_laid_before') and v_ship.keel_laid_date is null then
        v_missing_warnings := array_append(v_missing_warnings, 'keel_laid_date');
      end if;
      v_cond_pass := private.evaluate_condition_clause(
        p_ship_id, v_ship.type_iacs, v_ship.type_mms, v_ship.gross_tonnage, v_ship.keel_laid_date,
        v_eff_flag, v_eff_len,
        v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value
      );
      if not v_cond_pass then
        v_group_pass := false;
        v_fail_reasons := array_append(
          v_fail_reasons,
          format('%s %s %s', v_cond.condition_type, v_cond.condition_operator, v_cond.condition_value)
        );
      end if;
    end loop;

    if v_group_pass then
      if array_length(v_missing_warnings, 1) > 0 then
        return query select true, 'Warning: ship particular missing (' ||
          array_to_string(array(select distinct x from unnest(v_missing_warnings) x order by x), ', ') ||
          ') — verify applicability';
      else
        return query select true, null::text;
      end if;
      return;
    end if;
  end loop;

  return query select false, 'Not applicable (' || array_to_string(v_fail_reasons, '; ') || ')';
end;
$$;

CREATE OR REPLACE FUNCTION event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'DELETE'
     and current_setting('mms.retention_purge_allowed', true) = 'true'
     and private.caller_role() in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    if exists (
      select 1 from audit_trail.seal s
       where old.tx_id >= s.from_xid and old.tx_id < s.to_xid
    ) then
      return old;
    end if;
  end if;
  raise exception 'audit_trail.event is append-only';
end;
$$;

CREATE OR REPLACE FUNCTION flag_class_certificates_reissue(
    p_ship_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  update fleet.certificate
     set notation_reissue_required = true
   where ship_id = p_ship_id
     and cert_code = 'CL'
     and is_active is true
     and status = 'V';
end;
$$;

CREATE OR REPLACE FUNCTION forwarder_watermark_monotonic()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if (new.last_change_log_tx_id, new.last_change_log_id) < (old.last_change_log_tx_id, old.last_change_log_id)
     or (new.last_event_tx_id, new.last_event_id) < (old.last_event_tx_id, old.last_event_id)
     or (old.last_tx_id is not null and (new.last_tx_id is null or new.last_tx_id < old.last_tx_id))
     or new.forwarded_batch_count < old.forwarded_batch_count
     or new.forwarded_record_count < old.forwarded_record_count then
    raise exception 'forwarder_watermark_cannot_regress' using errcode = '22023';
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION infer_cycle_kind(
    p_cert_code text,
    p_catalog_code text,
    p_item_kind text,
    p_flag_is_hssc boolean
)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  select case
    when p_cert_code in ('CL', 'CLASS') or p_catalog_code like 'CL-%' then 'class'
    when p_item_kind = 'audit' or p_cert_code in ('SMC', 'DOC', 'ISSC', 'MLC')
         or p_catalog_code like 'ISM-%' or p_catalog_code like 'ISPS-%' or p_catalog_code like 'MLC-%' then 'certificate'
    when coalesce(p_flag_is_hssc, false) is true then 'hssc'
    else 'certificate'
  end;
$$;

CREATE OR REPLACE FUNCTION infer_obligation_kind(
    p_catalog_code text,
    p_type_code text,
    p_item_kind text
)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  select case
    when p_catalog_code = 'CL-TS' or p_type_code in ('T', 'T1', 'T2', 'T3', 'T4', 'T5', 'T6') then 'tailshaft'
    when p_catalog_code = 'CL-BO' or p_type_code in ('Bo', 'Bo1', 'Bo2', 'Bo3', 'Bo4', 'Bo5', 'Bo6') then 'boiler'
    when p_catalog_code in ('CL-DS', 'CL-UWILD') or p_type_code in ('B', 'W', 'BOT') then 'bottom'
    when p_item_kind = 'audit' and p_type_code = 'I' then 'audit_initial'
    when p_item_kind = 'audit' and p_type_code in ('In', 'P') then 'audit_intermediate'
    when p_item_kind = 'audit' and p_type_code = 'R' then 'audit_renewal'
    when p_type_code = 'A' then 'annual'
    when p_type_code = 'In' then 'intermediate'
    when p_type_code = 'P' then 'periodical'
    when p_type_code = 'R' then 'renewal'
    else 'other'
  end;
$$;

CREATE OR REPLACE FUNCTION is_approved_scanner(
    p_engine text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from private.approved_scanner_engine e
     where e.engine = p_engine
       and e.production = true
  );
$$;

CREATE OR REPLACE FUNCTION enforce_upload_approved_scanner()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.upload_state in ('clean', 'infected')
     and (tg_op = 'INSERT'
          or old.upload_state is distinct from new.upload_state
          or old.scanner_engine is distinct from new.scanner_engine) then
    if new.scanner_engine is null or not private.is_approved_scanner(new.scanner_engine) then
      raise exception 'unapproved_scanner_engine: %', coalesce(new.scanner_engine, '<null>')
        using errcode = '22023';
    end if;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION is_emergency()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  select private.caller_role() = 'mms_emergency';
$$;

CREATE OR REPLACE FUNCTION is_internal_caller()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  select coalesce(private.active_role(), '') in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_training', 'int_finance', 'int_sysadmin'
  );
$$;

CREATE OR REPLACE FUNCTION is_sysadmin()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select private.caller_role() = 'int_sysadmin';
$$;

CREATE OR REPLACE FUNCTION is_valid_imo_number(
    p_imo text
)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  select p_imo ~ '^[0-9]{7}$'
     and (
       (
         substring(p_imo, 1, 1)::int * 7
         + substring(p_imo, 2, 1)::int * 6
         + substring(p_imo, 3, 1)::int * 5
         + substring(p_imo, 4, 1)::int * 4
         + substring(p_imo, 5, 1)::int * 3
         + substring(p_imo, 6, 1)::int * 2
       ) % 10
     ) = substring(p_imo, 7, 1)::int;
$$;

CREATE OR REPLACE FUNCTION is_worker()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  select private.caller_role() = 'worker';
$$;

CREATE OR REPLACE FUNCTION is_worker_or_admin()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if private.is_worker() then
    return true;
  end if;
  return private.caller_role() = 'int_sysadmin';
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_apply_metadata(
    p_user_id uuid,
    p_display_name text DEFAULT NULL,
    p_email text DEFAULT NULL,
    p_entra_manager_oid uuid DEFAULT NULL,
    p_auto_sync_intra_unit_manager boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_manager_id uuid;
  v_profile_updated boolean := false;
  v_manager_updated boolean := false;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := nullif(btrim(coalesce(p_display_name, '')), '');
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select * into v_user
    from iam.app_user
   where id = p_user_id
     and kind = 'internal'
     and status in ('active', 'invited');

  if not found then
    return jsonb_build_object('profile_updated', false, 'manager_updated', false);
  end if;

  if (v_name is not null and v_name is distinct from v_user.display_name)
     or (v_email is not null and v_email is distinct from v_user.email) then
    update iam.app_user
       set display_name = coalesce(v_name, display_name),
           email = coalesce(v_email, email)
     where id = p_user_id;
    v_profile_updated := true;
  end if;

  if coalesce(p_auto_sync_intra_unit_manager, false)
     and p_entra_manager_oid is not null
     and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status in ('active', 'invited')
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> p_user_id
     limit 1;

    if v_manager_id is not null then
      update iam.staff_position
         set line_manager_id = v_manager_id
       where user_id = p_user_id
         and valid @> now()
         and line_manager_id is distinct from v_manager_id;
      if found then
        v_manager_updated := true;
        perform private.audit_event(
          'org.unit.changed', 'success', 'staff_position', p_user_id, null,
          'Entra delta sync: updated intra-unit reporting manager',
          jsonb_build_object('line_manager_id', v_manager_id, 'entra_manager_oid', p_entra_manager_oid)
        );
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'profile_updated', v_profile_updated,
    'manager_updated', v_manager_updated
  );
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_cursor_get(
    p_tenant_id uuid,
    p_sync_kind text DEFAULT 'users_delta'
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_link text;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select delta_link into v_link
    from audit_trail.entra_sync_cursor
   where tenant_id = p_tenant_id
     and sync_kind = coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta');
  return v_link;
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_cursor_set(
    p_tenant_id uuid,
    p_sync_kind text,
    p_delta_link text,
    p_run_id bigint DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.entra_sync_cursor (tenant_id, sync_kind, delta_link, updated_at, last_run_id)
  values (
    p_tenant_id,
    coalesce(nullif(btrim(p_sync_kind), ''), 'users_delta'),
    p_delta_link,
    clock_timestamp(),
    p_run_id
  )
  on conflict (tenant_id, sync_kind)
  do update set delta_link = excluded.delta_link,
                updated_at = excluded.updated_at,
                last_run_id = coalesce(excluded.last_run_id, audit_trail.entra_sync_cursor.last_run_id);
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_list_staff()
RETURNS TABLE(user_id uuid, entra_tenant_id uuid, entra_object_id uuid, display_name text, email text, status text, has_position boolean, current_job_title_code text, current_unit_code text, current_line_manager_entra_oid uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  return query
  select u.id,
         u.entra_tenant_id,
         u.entra_object_id,
         u.display_name,
         u.email,
         u.status,
         (sp.id is not null) as has_position,
         sp.job_title_code as current_job_title_code,
         ou.code as current_unit_code,
         lm.entra_object_id as current_line_manager_entra_oid
    from iam.app_user u
    left join lateral (
      select p.id, p.job_title_code, p.unit_id, p.line_manager_id
        from iam.staff_position p
       where p.user_id = u.id
         and not isempty(p.valid)
         and upper_inf(p.valid)
       order by lower(p.valid) desc
       limit 1
    ) sp on true
    left join core.org_unit ou on ou.id = sp.unit_id
    left join iam.app_user lm on lm.id = sp.line_manager_id
   where u.kind = 'internal'
     and u.status in ('active', 'suspended')
     and u.entra_tenant_id is not null
     and u.entra_object_id is not null
   order by u.id;
end;
$$;

CREATE OR REPLACE FUNCTION entra_sync_seed_staff(
    p_tenant_id uuid,
    p_object_id uuid,
    p_email text,
    p_display_name text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user_id uuid;
  v_email text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_name text := coalesce(nullif(btrim(coalesce(p_display_name, '')), ''), v_email, p_object_id::text);
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select id into v_user_id
    from iam.app_user
   where kind = 'internal'
     and entra_tenant_id = p_tenant_id
     and entra_object_id = p_object_id
   limit 1;

  if v_user_id is null then
    insert into iam.app_user (
      kind, status, entra_tenant_id, entra_object_id, email, display_name
    )
    values (
      'internal', 'active', p_tenant_id, p_object_id, v_email, v_name
    )
    returning id into v_user_id;
  else
    update iam.app_user
       set display_name = coalesce(nullif(btrim(p_display_name), ''), display_name),
           email = coalesce(v_email, email)
     where id = v_user_id
       and status in ('active', 'invited')
       and (
         display_name is distinct from coalesce(nullif(btrim(p_display_name), ''), display_name)
         or email is distinct from coalesce(v_email, email)
       );
  end if;

  return v_user_id;
end;
$$;

CREATE OR REPLACE FUNCTION get_quarantine_scan_target(
    p_version_id uuid
)
RETURNS TABLE(version_id uuid, document_id uuid, entity_type text, entity_id uuid, file_name text, mime_type text, byte_size bigint, sha256 text, storage_path text, scan_status text, threat_name text, created_at timestamptz, scan_lease_expires_at timestamptz, scan_attempts integer)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  return query
  select
    v.id as version_id,
    v.document_id,
    d.entity_type,
    d.entity_id,
    v.file_name,
    v.mime_type,
    v.byte_size,
    encode(v.sha256, 'hex') as sha256,
    v.storage_path,
    v.scan_status,
    v.threat_name,
    v.created_at,
    v.scan_lease_expires_at,
    v.scan_attempts
  from core.document_version v
  join core.document d on d.id = v.document_id
  where v.id = p_version_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_begin(
    p_job_id uuid,
    p_lease_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job core.outbox;
  v_worker_id uuid;
  v_worker_name text;
  v_worker_tag text;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  select id, display_name into v_worker_id, v_worker_name
    from iam.app_user
   where kind = 'service' and service_name = 'worker' and status = 'active';

  if v_worker_id is null then
    insert into iam.app_user (id, kind, display_name, service_name, status)
    values ('00000000-0000-0000-0000-000000000001', 'service', 'Outbox Worker', 'worker', 'active')
    on conflict (service_name) do update set status = 'active'
    returning id, display_name into v_worker_id, v_worker_name;
  end if;

  select * into v_job
    from core.outbox
   where id = p_job_id
     for update;

  if not found then
    raise exception 'job_not_found';
  end if;

  if v_job.status <> 'pending'
     and not (v_job.status = 'processing' and v_job.lease_expires_at < now() and v_job.attempts < v_job.max_attempts) then
    raise exception 'job_not_pending' using errcode = '55P03';
  end if;

  v_worker_tag := coalesce(p_worker_id, v_worker_id::text);

  perform set_config('request.jwt.claims',
    jsonb_build_object(
      'sub', v_worker_id::text,
      'name', coalesce(v_worker_name, 'worker'),
      'role', 'worker',
      'src', 'job'
    )::text, true);

  if v_job.enqueued_by is not null then
    perform set_config('mms.initiated_by', v_job.enqueued_by::text, true);
  else
    perform set_config('mms.initiated_by', '', true);
  end if;

  update core.outbox
     set status = 'processing',
         attempts = attempts + 1,
         lease_expires_at = now() + (greatest(coalesce(p_lease_seconds, 60), 1) || ' seconds')::interval,
         leased_by = v_worker_tag
   where id = p_job_id
  returning * into v_job;

  return jsonb_build_object(
    'id', v_job.id,
    'kind', v_job.kind,
    'payload', v_job.payload,
    'status', v_job.status,
    'attempts', v_job.attempts,
    'max_attempts', v_job.max_attempts,
    'lease_expires_at', v_job.lease_expires_at,
    'leased_by', v_job.leased_by,
    'enqueued_by', v_job.enqueued_by,
    'created_at', v_job.created_at
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_claim(
    p_limit integer DEFAULT 10,
    p_lease_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS TABLE(id uuid, kind text, payload jsonb, attempts integer, max_attempts integer, lease_expires_at timestamptz, leased_by text, enqueued_by uuid)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_worker_id uuid;
  v_worker_name text;
  v_worker_tag text;
  v_lease interval := (greatest(coalesce(p_lease_seconds, 60), 1) || ' seconds')::interval;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  select u.id, u.display_name into v_worker_id, v_worker_name
    from iam.app_user u
   where u.kind = 'service' and u.service_name = 'worker' and u.status = 'active';

  if v_worker_id is null then
    insert into iam.app_user (id, kind, display_name, service_name, status)
    values ('00000000-0000-0000-0000-000000000001', 'service', 'Outbox Worker', 'worker', 'active')
    on conflict (service_name) do update set status = 'active'
    returning iam.app_user.id, iam.app_user.display_name into v_worker_id, v_worker_name;
  end if;

  v_worker_tag := coalesce(nullif(btrim(p_worker_id), ''), v_worker_id::text);

  perform set_config('request.jwt.claims',
    jsonb_build_object(
      'sub', v_worker_id::text,
      'name', coalesce(v_worker_name, 'worker'),
      'role', 'worker',
      'src', 'job'
    )::text, true);
  perform set_config('mms.initiated_by', '', true);

  -- Sweep expired processing jobs whose attempt budget is exhausted into dead_letter
  update core.outbox o
     set status = 'dead_letter',
         lease_expires_at = null,
         leased_by = null,
         last_error_class = coalesce(o.last_error_class, 'max_attempts_exceeded'),
         payload = o.payload - 'token'
   where o.status = 'processing'
     and o.lease_expires_at is not null
     and o.lease_expires_at < now()
     and o.attempts >= o.max_attempts;

  return query
  with candidate as (
    select o.id
      from core.outbox o
     where ((o.status = 'pending' and o.next_at <= now())
            or (o.status = 'processing' and o.lease_expires_at is not null and o.lease_expires_at < now() and o.attempts < o.max_attempts))
     order by o.next_at, o.created_at
     limit least(greatest(coalesce(p_limit, 10), 1), 100)
       for update skip locked
  ),
  claimed as (
    update core.outbox o
       set status = 'processing',
           attempts = o.attempts + 1,
           lease_expires_at = now() + v_lease,
           leased_by = v_worker_tag
      from candidate c
     where o.id = c.id
     returning o.id, o.kind, o.payload, o.attempts, o.max_attempts,
               o.lease_expires_at, o.leased_by, o.enqueued_by
  )
  select * from claimed;
end;
$$;

CREATE OR REPLACE FUNCTION job_complete(
    p_job_id uuid,
    p_status text DEFAULT 'done',
    p_error text DEFAULT NULL,
    p_error_class text DEFAULT NULL,
    p_retry_delay_seconds integer DEFAULT NULL,
    p_worker_id text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job core.outbox;
  v_worker_id uuid;
  v_worker_name text;
  v_retry_delay int;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  if p_status not in ('done', 'failed', 'dead_letter', 'retry') then
    raise exception 'invalid_job_status' using errcode = '22023';
  end if;

  if p_worker_id is null or btrim(p_worker_id) = '' then
    raise exception 'worker_id_required' using errcode = '22023';
  end if;

  select * into v_job
    from core.outbox
   where id = p_job_id
     and status = 'processing'
     and leased_by = p_worker_id
     and lease_expires_at >= now()
     for update;

  if not found then
    raise exception 'job_not_processing';
  end if;

  select id, display_name into v_worker_id, v_worker_name
    from iam.app_user
   where kind = 'service' and service_name = 'worker' and status = 'active';

  if v_worker_id is not null then
    perform set_config('request.jwt.claims',
      jsonb_build_object(
        'sub', v_worker_id::text,
        'name', coalesce(v_worker_name, 'worker'),
        'role', 'worker',
        'src', 'job'
      )::text, true);
  end if;

  if v_job.enqueued_by is not null then
    perform set_config('mms.initiated_by', v_job.enqueued_by::text, true);
  end if;

  if p_status = 'done' then
    update core.outbox
       set status = 'done',
           lease_expires_at = null,
           leased_by = null,
           payload = payload - 'token'
     where id = p_job_id;
  elsif p_status = 'dead_letter' then
    update core.outbox
       set status = 'dead_letter',
           lease_expires_at = null,
           leased_by = null,
           last_error_class = coalesce(p_error_class, 'terminal'),
           payload = (case
             when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
             else payload
           end) - 'token'
     where id = p_job_id;
  elsif p_status = 'retry' then
    if v_job.attempts >= v_job.max_attempts or coalesce(p_error_class, '') = 'fatal' then
      update core.outbox
         set status = 'dead_letter',
             lease_expires_at = null,
             leased_by = null,
             last_error_class = coalesce(p_error_class, 'max_attempts_exceeded'),
             payload = (case
               when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
               else payload
             end) - 'token'
       where id = p_job_id;
    else
      v_retry_delay := coalesce(p_retry_delay_seconds, least(300, (5 * power(2, least(greatest(v_job.attempts - 1, 0), 10)))::int));
      update core.outbox
         set status = 'pending',
             next_at = now() + (v_retry_delay || ' seconds')::interval,
             lease_expires_at = null,
             leased_by = null,
             last_error_class = coalesce(p_error_class, 'transient'),
             payload = case
               when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
               else payload
             end
       where id = p_job_id;
    end if;
  elsif p_status = 'failed' then
    update core.outbox
       set status = 'failed',
           lease_expires_at = null,
           leased_by = null,
           last_error_class = coalesce(p_error_class, 'unhandled'),
           payload = (case
             when p_error is not null then jsonb_set(payload, '{error}', to_jsonb(p_error))
             else payload
           end) - 'token'
     where id = p_job_id;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION job_heartbeat(
    p_job_id uuid,
    p_extend_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  if p_worker_id is null or btrim(p_worker_id) = '' then
    raise exception 'worker_id_required' using errcode = '22023';
  end if;

  update core.outbox
     set lease_expires_at = now() + (greatest(coalesce(p_extend_seconds, 60), 1) || ' seconds')::interval
   where id = p_job_id
     and status = 'processing'
     and leased_by = p_worker_id
     and lease_expires_at >= now();

  if not found then
    raise exception 'job_not_processing';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION job_heartbeat_batch(
    p_job_ids uuid[],
    p_extend_seconds integer DEFAULT 60,
    p_worker_id text DEFAULT NULL
)
RETURNS TABLE(job_id uuid)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  if p_worker_id is null or btrim(p_worker_id) = '' then
    raise exception 'worker_id_required' using errcode = '22023';
  end if;

  if p_job_ids is null or cardinality(p_job_ids) = 0 then
    return;
  end if;

  return query
    update core.outbox
       set lease_expires_at = now() + (greatest(coalesce(p_extend_seconds, 60), 1) || ' seconds')::interval
     where id = any(p_job_ids)
       and status = 'processing'
       and leased_by = p_worker_id
       and lease_expires_at >= now()
    returning id;
end;
$$;

CREATE OR REPLACE FUNCTION job_missing_competence_cells(
    p_job_id uuid,
    p_user_id uuid
)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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
    select s.type_iacs, s.type_mms
      from fleet.ship s
     where s.id = v_job.ship_id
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
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL' and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class' and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    select distinct r.code as row_code, c.code as col_code, (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding' and r.section = 'class' and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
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

CREATE OR REPLACE FUNCTION assert_job_competence(
    p_job_id uuid,
    p_user_id uuid,
    p_assignment_role text
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_participant_sod_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION job_poll(
    p_limit integer DEFAULT 10
)
RETURNS TABLE(id uuid, kind text, payload jsonb, attempts integer, enqueued_by uuid)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  -- A job that another instance has already claimed (`processing`) or finished
  -- (`done`) must never be handed out twice: `job_begin` has already bumped
  -- `attempts` and set the worker context, so re-processing would re-send the
  -- invite mail and double the audit attribution. Only terminal states are
  -- retried, and `failed` is terminal here (a human re-queues it).
  --
  -- R7.2: durable outbox leasing with `FOR UPDATE SKIP LOCKED`.
  -- Reclaims orphaned jobs whose lease has expired.
  return query
  select o.id, o.kind, o.payload, o.attempts, o.enqueued_by
    from core.outbox o
   where ((o.status = 'pending' and o.next_at <= now())
          or (o.status = 'processing' and o.lease_expires_at is not null and o.lease_expires_at < now()))
     and o.attempts < o.max_attempts
   order by o.next_at, o.created_at
   limit coalesce(p_limit, 10)
     for update skip locked;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'job_report_event_append_only' using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION job_review_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'job_review_append_only' using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION job_reviewer_sod_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION list_pending_quarantine_scans(
    p_limit integer DEFAULT 50
)
RETURNS TABLE(version_id uuid, document_id uuid, entity_type text, entity_id uuid, file_name text, mime_type text, byte_size bigint, sha256 text, storage_path text, created_at timestamptz)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  return query
  select
    v.id as version_id,
    v.document_id,
    d.entity_type,
    d.entity_id,
    v.file_name,
    v.mime_type,
    v.byte_size,
    encode(v.sha256, 'hex') as sha256,
    v.storage_path,
    v.created_at
  from core.document_version v
  join core.document d on d.id = v.document_id
  where v.storage_path like 'quarantine/%'
    and (
      v.scan_status = 'pending'
      or (v.scan_status = 'scanning' and v.scan_lease_expires_at < clock_timestamp() and v.scan_attempts < 5)
      or (v.scan_status = 'error' and v.scan_attempts < 5)
    )
  order by v.created_at asc
  limit coalesce(p_limit, 50);
end;
$$;

CREATE OR REPLACE FUNCTION mts_unit_for_office(
    p_office_unit_id uuid
)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION next_certificate_no()
RETURNS bigint
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
  select nextval('fleet.certificate_no_seq');
$$;

CREATE OR REPLACE FUNCTION normalize_additional_emails(
    p_emails text[]
)
RETURNS text[]
LANGUAGE plpgsql
IMMUTABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION notation_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'immutable_ledger_row' using errcode = '55000';
end;
$$;

CREATE OR REPLACE FUNCTION org_chart_direct_reports_count(
    p_user_id uuid
)
RETURNS bigint
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.is_internal_caller() then (
      select count(*)
        from iam.staff_position p
        join iam.app_user u on u.id = p.user_id
       where p.line_manager_id = p_user_id
         and p.valid @> now()
         and u.kind = 'internal'
         and u.status in ('active', 'invited')
    )
    else 0::bigint
  end;
$$;

CREATE OR REPLACE FUNCTION org_unit_name(
    p_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select name
    from core.org_unit
   where id = p_id
     and (
       coalesce(private.active_role(), '') <> 'ext_user'
       or (unit_type in ('station', 'regional_office') and active)
     );
$$;

CREATE OR REPLACE FUNCTION org_unit_path_cascade()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if old.path::text is distinct from new.path::text or old.level is distinct from new.level then
    update core.org_unit
       set parent_id = parent_id
     where parent_id = new.id;
  end if;
  return null;
end;
$$;

CREATE OR REPLACE FUNCTION org_unit_tree_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_parent_type text;
  v_parent_level int;
  v_parent_path extensions.ltree;
  v_parent_code text;
  v_label text;
  v_cycle boolean;
begin
  v_label := coalesce(
    nullif(regexp_replace(new.code, '[^A-Za-z0-9_]', '_', 'g'), ''),
    replace(new.id::text, '-', '_')
  );

  if new.parent_id is null then
    if new.unit_type <> 'head_office' then
      raise exception 'org_unit_parent_required';
    end if;
    new.level := 0;
    new.path := v_label::extensions.ltree;
  else
    if new.unit_type = 'head_office' then
      raise exception 'org_unit_head_office_has_no_parent';
    end if;

    select unit_type, level, path, code
      into v_parent_type, v_parent_level, v_parent_path, v_parent_code
      from core.org_unit
     where id = new.parent_id;

    if v_parent_type is null then
      raise exception 'org_unit_parent_not_found';
    end if;

    if not (
      (v_parent_type = 'head_office' and new.unit_type in
        ('ho_department', 'regional_office', 'plan_approval_centre', 'mts_centre'))
      or (v_parent_type = 'regional_office' and new.unit_type = 'station')
    ) then
      raise exception 'org_unit_invalid_parent_type: % under %', new.unit_type, v_parent_type;
    end if;

    with recursive ancestors(id) as (
      select new.parent_id
      union
      select u.parent_id
        from core.org_unit u
        join ancestors a on u.id = a.id
       where u.parent_id is not null
    )
    select exists (select 1 from ancestors where id = new.id) into v_cycle;

    if v_cycle then
      raise exception 'org_unit_cycle';
    end if;

    new.level := coalesce(v_parent_level, 0) + 1;
    if v_parent_path is null then
      v_parent_path := coalesce(
        nullif(regexp_replace(v_parent_code, '[^A-Za-z0-9_]', '_', 'g'), ''),
        replace(new.parent_id::text, '-', '_')
      )::extensions.ltree;
    end if;
    new.path := v_parent_path operator(extensions.||) v_label::extensions.ltree;
  end if;

  if new.unit_type in ('regional_office', 'station', 'mts_centre') and new.region_code is null then
    raise exception 'org_unit_region_required';
  end if;

  return new;
end;
$$;

CREATE OR REPLACE FUNCTION pre_request()
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  c jsonb := private.claims();
  r text := c ->> 'role';
  k text;
  v_bg_raw text := nullif(c ->> 'bg', '');
  v_sub_raw text := c ->> 'sub';
  v_sid_raw text := c ->> 'sid';
  v_bg bigint;
  v_sub uuid;
  v_sid uuid;
begin
  select kind into k from iam.db_role where role_name = r;
  if k is null then
    raise exception using errcode = 'PT403', message = 'role_not_allowed';
  end if;
  if private.caller_role() not in ('mms_owner', 'migrator', 'postgres')
     and private.caller_role() <> r then
    raise exception using errcode = 'PT403', message = 'role_not_allowed';
  end if;
  if k = 'anon' then
    if c ? 'sub' then
      raise exception using errcode = 'PT401', message = 'anon_with_subject';
    end if;
    return;
  end if;
  -- Only the capability roles the plan exposes through PostgREST may pass this
  -- gate. The owner, migrator, sealer, worker and other login roles can hold a
  -- valid session too, but they must never reach the PostgREST execution path.
  if k not in ('internal', 'external') then
    raise exception using errcode = 'PT403', message = 'role_not_allowed';
  end if;
  if v_sub_raw is null or v_sub_raw !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     or v_sid_raw is null or v_sid_raw !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception using errcode = 'PT401', message = 'session_invalid';
  end if;
  v_sub := v_sub_raw::uuid;
  v_sid := v_sid_raw::uuid;
  if v_bg_raw is not null then
    if v_bg_raw !~ '^[0-9]+$' then
      raise exception using errcode = 'PT401', message = 'break_glass_expired';
    end if;
    v_bg := v_bg_raw::bigint;
  end if;
  -- H-10 / R8.5: Synchronous denial. A break-glass session must satisfy at request time:
  -- session active AND break-glass activation active AND current timestamp < activation expiry.
  -- Even if physical session revocation has not yet run asynchronously, this gate immediately
  -- denies the request the exact moment the activation window closes.
  if v_bg is not null and v_bg <= extract(epoch from now())::bigint then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
  if (coalesce(c ->> 'src', '') = 'break_glass'
      or exists (select 1 from iam.break_glass_account b where b.user_id = v_sub))
     and v_bg is null then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
  if exists (
    select 1 from iam.break_glass_account b
     where b.user_id = v_sub
       and (
         not b.enabled
         or b.valid_until is null
         or now() >= b.valid_until
       )
  ) then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
  if not exists (
    select 1
      from iam.session s
      join iam.app_user u on u.id = s.user_id
     where s.id = v_sid
       and s.user_id = v_sub
       and s.active_role = r
       and s.revoked_at is null
       and now() < s.idle_expires_at
       and now() < s.expires_at
       and u.status = 'active'
       and ((k = 'external' and u.kind = 'external')
         or (k = 'internal' and u.kind = 'internal' and exists (
               select 1 from iam.role_assignment a
                where a.user_id = u.id
                  and a.db_role = r
                  and a.revoked_at is null
                  and a.valid @> now())))
  ) then
    raise exception using errcode = 'PT401', message = 'session_invalid';
  end if;
  if exists (
    select 1 from iam.break_glass_account b
     where b.user_id = v_sub
       and coalesce(c ->> 'src', '') <> 'break_glass'
  ) then
    raise exception using errcode = 'PT401', message = 'break_glass_expired';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION quarantine_sweep_restore(
    p_upload_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;
  update core.upload
     -- A retryable state: restore prepared (sha256 IS NULL) uploads back to 'prepared'
     -- (expires_at is already in the past) and uploaded/finalized rows to 'error' so
     -- the next sweep retries blob deletion once the storage error clears.
     set upload_state = case when sha256 is null then 'prepared' else 'error' end,
         updated_at = clock_timestamp()
   where id = p_upload_id
     and upload_state = 'abandoned';
end;
$$;

CREATE OR REPLACE FUNCTION recompute_breakdown_subtree_depth(
    p_root_node_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  with recursive tree as (
    select id, parent_node_id, depth
      from fleet.ship_breakdown_node
     where id = p_root_node_id
    union all
    select c.id, c.parent_node_id, t.depth + 1 as depth
      from fleet.ship_breakdown_node c
      join tree t on c.parent_node_id = t.id
  )
  update fleet.ship_breakdown_node n
     set depth = tree.depth
    from tree
   where n.id = tree.id
     and n.depth <> tree.depth;
end;
$$;

CREATE OR REPLACE FUNCTION reconciliation_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'audit reconciliation records are append-only';
end;
$$;

CREATE OR REPLACE FUNCTION record_entra_sync_run(
    p_status text,
    p_users_checked integer,
    p_users_deprovisioned integer,
    p_deprovisioned_user_ids uuid[],
    p_error_message text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}'
)
RETURNS bigint
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_run_id bigint;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.entra_sync_run (
    status, users_checked, users_deprovisioned, deprovisioned_user_ids, error_message, detail
  )
  values (
    p_status, p_users_checked, p_users_deprovisioned, coalesce(p_deprovisioned_user_ids, '{}'), p_error_message, p_detail
  )
  returning id into v_run_id;

  return v_run_id;
end;
$$;

CREATE OR REPLACE FUNCTION record_malware_scan_run(
    p_file_name text,
    p_sha256 bytea,
    p_byte_size bigint,
    p_scanner_engine text,
    p_status text,
    p_threat_name text DEFAULT NULL,
    p_quarantine_path text DEFAULT '',
    p_promoted_path text DEFAULT NULL,
    p_scanned_by text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}',
    p_version_id uuid DEFAULT NULL,
    p_document_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  -- R1.1/R1.2: a scan-run ledger row may only be written by the worker that
  -- performed the scan (or an explicitly authorised sysadmin). The EXECUTE
  -- grant is a first gate, not the only one: every sibling definer function in
  -- this schema checks the same caller class (ADR-0017).
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  insert into audit_trail.malware_scan_run (
    version_id, document_id, file_name, sha256, byte_size,
    scanner_engine, status, threat_name, quarantine_path, promoted_path,
    scanned_by, detail
  ) values (
    p_version_id, p_document_id, p_file_name, p_sha256, p_byte_size,
    p_scanner_engine, p_status, p_threat_name, p_quarantine_path, p_promoted_path,
    coalesce(p_scanned_by, private.caller_role()), p_detail
  );
end;
$$;

CREATE OR REPLACE FUNCTION render_notation_token(
    p_notation_code text,
    p_notation_symbol text,
    p_is_parameterized boolean,
    p_parameter_template text,
    p_parameter_values jsonb
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_result text;
  v_rec record;
begin
  if coalesce(p_is_parameterized, false)
     and nullif(btrim(coalesce(p_parameter_template, '')), '') is not null then
    v_result := p_parameter_template;
    if p_parameter_values is not null and jsonb_typeof(p_parameter_values) = 'object' then
      for v_rec in
        select key, value
          from jsonb_each_text(p_parameter_values)
      loop
        v_result := replace(v_result, '{' || v_rec.key || '}', coalesce(v_rec.value, ''));
      end loop;
    end if;
    return btrim(v_result);
  end if;

  return coalesce(nullif(btrim(coalesce(p_notation_symbol, '')), ''), p_notation_code);
end;
$$;

CREATE OR REPLACE FUNCTION compose_ship_class_string(
    p_ship_id uuid
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_out text := '';
  v_grp record;
  v_first boolean := true;
  v_chunk text;
begin
  for v_grp in
    select
      ng.id as group_id,
      coalesce(ngr.display_order, ng.display_order) as grp_order,
      coalesce(ngr.separator_before, ng.separator_before, ' ') as sep_before,
      coalesce(ngr.separator_within, ng.separator_within, ', ') as sep_within,
      coalesce(ngr.prefix, '') as grp_prefix,
      coalesce(ngr.suffix, '') as grp_suffix,
      string_agg(
        private.render_notation_token(
          cn.notation_code,
          cn.notation_symbol,
          cn.is_parameterized,
          cn.parameter_template,
          scn.parameter_values
        ),
        coalesce(ngr.separator_within, ng.separator_within, ', ')
        order by scn.display_order, cn.display_order, cn.notation_code
      ) as tokens
    from fleet.ship_class_notation scn
    join core.class_notation cn on cn.id = scn.notation_id
    join core.notation_group ng on ng.id = cn.group_id
    left join core.notation_group_rendering ngr
      on ngr.group_id = ng.id
     and ngr.is_active is true
    where scn.ship_id = p_ship_id
      and scn.status = 'active'
    group by
      ng.id,
      ng.display_order,
      ng.separator_before,
      ng.separator_within,
      ngr.display_order,
      ngr.separator_before,
      ngr.separator_within,
      ngr.prefix,
      ngr.suffix
    order by coalesce(ngr.display_order, ng.display_order), ng.id
  loop
    v_chunk := v_grp.grp_prefix || v_grp.tokens || v_grp.grp_suffix;
    if v_first then
      v_out := v_chunk;
      v_first := false;
    else
      v_out := v_out || v_grp.sep_before || v_chunk;
    end if;
  end loop;

  return nullif(btrim(v_out), '');
end;
$$;

CREATE OR REPLACE FUNCTION renewal_new_expiry(
    p_done_date date,
    p_cycle_expiry_date date,
    p_dispensation_i_14_g boolean DEFAULT false,
    p_obligation_kind text DEFAULT 'renewal',
    p_certificate_type_code text DEFAULT NULL
)
RETURNS TABLE(new_expiry date, legal_basis text)
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_code text := upper(coalesce(p_certificate_type_code, ''));
  v_is_ism boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('SMC', 'DOC') or v_code like 'ISM%');
  v_is_isps boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('ISSC') or v_code like 'ISPS%');
  v_is_mlc boolean := p_obligation_kind = 'audit_renewal' and (v_code in ('MLC', 'DMLC') or v_code like 'MLC%');
  v_case text;
begin
  if p_done_date < (p_cycle_expiry_date - interval '3 months')::date then
    new_expiry := (p_done_date + interval '5 years')::date;
    v_case := 'early';
  elsif p_done_date <= p_cycle_expiry_date then
    new_expiry := (p_cycle_expiry_date + interval '5 years')::date;
    v_case := 'within_window';
  elsif coalesce(p_dispensation_i_14_g, false) is true then
    new_expiry := (p_done_date + interval '5 years')::date;
    v_case := 'dispensation';
  else
    new_expiry := (p_cycle_expiry_date + interval '5 years')::date;
    v_case := 'after_expiry';
  end if;

  if v_is_ism then
    legal_basis := case v_case
      when 'early' then 'ISM Code Part B 13.11 (early renewal)'
      when 'within_window' then 'ISM Code Part B 13.10'
      when 'dispensation' then 'ISM Code Part B 13.13 (dispensation)'
      else 'ISM Code Part B 13.11'
    end;
  elsif v_is_isps then
    legal_basis := case v_case
      when 'early' then 'ISPS Code Part A/19.3.2.2'
      when 'within_window' then 'ISPS Code Part A/19.3.2.1'
      when 'dispensation' then 'ISPS Code Part A/19.3.6 (dispensation)'
      else 'ISPS Code Part A/19.3.2.2'
    end;
  elsif v_is_mlc then
    legal_basis := case v_case
      when 'early' then 'MLC, 2006 Standard A5.1.3(3)(b)'
      when 'within_window' then 'MLC, 2006 Standard A5.1.3(3)(a)'
      when 'dispensation' then 'MLC, 2006 Standard A5.1.3(4) (dispensation)'
      else 'MLC, 2006 Standard A5.1.3(3)(b)'
    end;
  else
    legal_basis := case v_case
      when 'early' then 'SOLAS I/14(b)(iii)'
      when 'within_window' then 'SOLAS I/14(b)(i)'
      when 'dispensation' then 'SOLAS I/14(g)'
      else 'SOLAS I/14(b)(ii)'
    end;
  end if;

  return next;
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
        'onboardLockedAt', sl.onboard_locked_at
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
        'postedReportId', fl.posted_report_id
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
        'postedReportId', fl.posted_report_id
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
        'supersededReason', cl.superseded_reason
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

  return v_issues;
end;
$$;

CREATE OR REPLACE FUNCTION assert_report_complete(
    p_job_report_id uuid
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_issues jsonb;
begin
  v_issues := private.report_completeness_issues(p_job_report_id);
  if jsonb_array_length(v_issues) > 0 then
    raise exception 'report_incomplete'
      using errcode = '22023',
            detail = v_issues::text;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION report_content_hash(
    p_job_id uuid
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_canonical jsonb;
begin
  v_canonical := jsonb_build_object(
    'survey_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', sl.id,
        'survey_audit_id', sl.survey_audit_id,
        'survey_catalog_id', sl.survey_catalog_id,
        'description', sl.description,
        'execution_status', sl.execution_status,
        'due_date', sl.due_date,
        'postponement_date', sl.postponement_date,
        'window_from', sl.window_from,
        'window_to', sl.window_to,
        'completed_date', sl.completed_date,
        'advance_mode', sl.advance_mode,
        'credit_periodical', sl.credit_periodical,
        'is_advance_survey', sl.is_advance_survey,
        'amended_anniversary_date', sl.amended_anniversary_date,
        'advance_reason', sl.advance_reason,
        'dispensation_i_14_g', sl.dispensation_i_14_g
      ) order by sl.id)
      from survey.survey_line sl
      where sl.job_id = p_job_id
    ), '[]'::jsonb),
    'checklist_entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', ce.id,
        'survey_line_id', ce.survey_line_id,
        'job_checklist_id', ce.job_checklist_id,
        'item_id', ce.item_id,
        'is_ad_hoc', ce.is_ad_hoc,
        'section_code', ce.section_code,
        'item_code', ce.item_code,
        'item_content', ce.item_content,
        'reg_reference', ce.reg_reference,
        'is_mandatory', ce.is_mandatory,
        'completion_stage', ce.completion_stage,
        'is_applicable', ce.is_applicable,
        'applicable_reason', ce.applicable_reason,
        'ship_breakdown_node_id', ce.ship_breakdown_node_id,
        'result', ce.result,
        'result_outcome', ce.result_outcome,
        'remark', ce.remark,
        'not_applicable_reason', ce.not_applicable_reason,
        'finding_line_id', ce.finding_line_id,
        'metadata', ce.metadata,
        'particulars', coalesce((
          select jsonb_agg(jsonb_build_object(
            'attr_key', cep.attr_key,
            'attr_title', cep.attr_title,
            'unit', cep.unit,
            'attr_result', cep.attr_result,
            'ship_breakdown_node_id', cep.ship_breakdown_node_id
          ) order by cep.sort_order, cep.id)
          from survey.checklist_entry_particular cep
          where cep.checklist_entry_id = ce.id
        ), '[]'::jsonb),
        'evidence_doc_ids', coalesce((
          select jsonb_agg(ev.document_id order by ev.sort_order, ev.id)
          from survey.checklist_entry_evidence ev
          where ev.checklist_entry_id = ce.id
        ), '[]'::jsonb)
      ) order by ce.id)
      from survey.checklist_entry ce
      where ce.job_id = p_job_id
        and ce.completion_stage = 'before_approval'
    ), '[]'::jsonb),
    'finding_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', fl.id,
        'finding_comment_id', fl.finding_comment_id,
        'finding_type', fl.finding_type,
        'is_private', fl.is_private,
        'due_date', fl.due_date,
        'status', fl.status,
        'postponed_due_date', fl.postponed_due_date,
        'subject', fl.subject,
        'body', fl.body,
        'regulatory_reference', fl.regulatory_reference,
        'severity', fl.severity,
        'ship_breakdown_node_id', fl.ship_breakdown_node_id,
        'issued_onboard_at', fl.issued_onboard_at
      ) order by fl.id)
      from survey.finding_line fl
      where fl.job_id = p_job_id
    ), '[]'::jsonb),
    'certificate_lines', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cl.id,
        'certificate_no', cl.certificate_no,
        'ref_certificate_id', cl.ref_certificate_id,
        'action_code', cl.action_code,
        'cert_code', cl.cert_code,
        'validity_type', cl.validity_type,
        'category', cl.category,
        'internal_category', cl.internal_category,
        'description', cl.description,
        'expiry_date', cl.expiry_date,
        'extended_date', cl.extended_date,
        'issued_onboard_at', cl.issued_onboard_at,
        'line_status', cl.line_status,
        'supersedes_line_id', cl.supersedes_line_id
      ) order by cl.id)
      from survey.certificate_line cl
      where cl.job_id = p_job_id
    ), '[]'::jsonb)
  );

  return encode(sha256(convert_to(v_canonical::text, 'UTF8')), 'hex');
end;
$$;

CREATE OR REPLACE FUNCTION resolve_checklist_version_items(
    p_template_version_id uuid
)
RETURNS TABLE(item_id integer, host_section_id integer, sec_code varchar, sec_number varchar, sec_title text, sec_sort integer, item_code varchar, item_number integer, item_content varchar, reg_reference text, target_space_type varchar, target_equipment_type varchar, is_mandatory boolean, completion_stage varchar, item_sort integer, source_template_code varchar, source_version_number integer, scope_origin varchar, effective_sort_order integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive expanded_sections as (
    select
      cs.id as root_sec_id,
      cs.code as root_sec_code,
      cs.section_number as root_sec_number,
      cs.title as root_sec_title,
      cs.sort_order as root_sec_sort,
      cs.id as cur_sec_id,
      tv.checklist_template_code as cur_tpl_code,
      tv.version_number as cur_ver_no,
      0 as depth,
      array[tv.checklist_template_code::text || ':' || cs.code::text] as visited_keys,
      '{}'::text[] as excluded_codes,
      array[cs.sort_order, 1000000] as sort_path
    from core.checklist_section cs
    join core.checklist_template_version tv on tv.id = cs.template_version_id
    where cs.template_version_id = p_template_version_id
      and cs.is_active is true

    union all

    select
      es.root_sec_id,
      es.root_sec_code,
      es.root_sec_number,
      es.root_sec_title,
      es.root_sec_sort,
      cs2.id as cur_sec_id,
      tv2.checklist_template_code as cur_tpl_code,
      tv2.version_number as cur_ver_no,
      es.depth + 1 as depth,
      es.visited_keys || (tv2.checklist_template_code::text || ':' || cs2.code::text) as visited_keys,
      es.excluded_codes || coalesce(csi.exclude_item_codes, '{}'::text[]) as excluded_codes,
      -- Place included items at csi.sort_order within the host section (before higher-sort_order delta items)
      case
        when es.depth = 0 then array[es.root_sec_sort, csi.sort_order, cs2.sort_order]
        else es.sort_path || array[csi.sort_order, cs2.sort_order]
      end as sort_path
    from expanded_sections es
    join core.checklist_section_include csi
      on csi.section_id = es.cur_sec_id
     and csi.is_active is true
    join lateral (
      select tv_cand.id, tv_cand.checklist_template_code, tv_cand.version_number
      from core.checklist_template_version tv_cand
      where tv_cand.checklist_template_code = csi.include_template_code
        and (
          (tv_cand.status = 'published' and (tv_cand.effective_from is null or tv_cand.effective_from <= current_date))
          or tv_cand.status = 'draft'
        )
      order by
        case when tv_cand.status = 'published' then 0 else 1 end,
        tv_cand.effective_from desc nulls last,
        tv_cand.version_number desc
      limit 1
    ) tv2 on true
    join core.checklist_section cs2
      on cs2.template_version_id = tv2.id
     and cs2.code = csi.include_section_code
     and cs2.is_active is true
    where es.depth < 5
      and not ((tv2.checklist_template_code::text || ':' || cs2.code::text) = any(es.visited_keys))
  ),
  raw_items as (
    select
      ci.id as item_id,
      es.root_sec_id as host_section_id,
      es.root_sec_code as sec_code,
      es.root_sec_number as sec_number,
      es.root_sec_title as sec_title,
      es.root_sec_sort as sec_sort,
      ci.code as item_code,
      ci.item_number,
      ci.content as item_content,
      ci.reg_reference,
      ci.target_space_type,
      ci.target_equipment_type,
      ci.is_mandatory,
      ci.completion_stage,
      ci.sort_order as item_sort,
      es.cur_tpl_code as source_template_code,
      es.cur_ver_no as source_version_number,
      case when es.depth = 0 then 'primary'::varchar(20) else 'inherited'::varchar(20) end as scope_origin,
      es.depth,
      case
        when es.depth = 0 then array[es.root_sec_sort, ci.sort_order, ci.item_number, ci.id]
        else es.sort_path || array[ci.sort_order, ci.item_number, ci.id]
      end as full_sort_path
    from expanded_sections es
    join core.checklist_item ci
      on ci.section_id = es.cur_sec_id
     and ci.is_active is true
    where ci.code is null
       or not (ci.code = any(es.excluded_codes))
  ),
  deduped as (
    select distinct on (ri.host_section_id, coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text))
      ri.*
    from raw_items ri
    order by
      ri.host_section_id,
      coalesce(upper(btrim(ri.item_code)), 'ID:' || ri.item_id::text),
      ri.depth asc,
      ri.full_sort_path asc
  )
  select
    d.item_id,
    d.host_section_id,
    d.sec_code,
    d.sec_number,
    d.sec_title,
    d.sec_sort,
    d.item_code,
    d.item_number,
    d.item_content,
    d.reg_reference,
    d.target_space_type,
    d.target_equipment_type,
    d.is_mandatory,
    d.completion_stage,
    d.item_sort,
    d.source_template_code,
    d.source_version_number,
    d.scope_origin,
    (row_number() over (order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id))::integer * 10 as effective_sort_order
  from deduped d
  order by d.sec_sort, d.sec_number, d.full_sort_path, d.item_id;
$$;

CREATE OR REPLACE FUNCTION resolve_job_handling_unit(
    p_job_type text,
    p_office_unit_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_unit_id uuid;
begin
  if p_job_type = 'pac' then
    select rr.handling_unit_id
      into v_unit_id
      from core.routing_rule rr
      join core.org_unit u on u.id = rr.handling_unit_id
     where rr.work_type in ('pac.job', 'plan.submission')
       and rr.valid @> now()
       and u.active is true
     order by u.code asc
     limit 1;

    if v_unit_id is null then
      select u.id
        into v_unit_id
        from core.org_unit u
       where u.unit_type = 'plan_approval_centre'
         and u.active is true
       order by u.code asc
       limit 1;
    end if;
    return v_unit_id;
  elsif p_job_type = 'manual_support' then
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

CREATE OR REPLACE FUNCTION resolve_report_workflow_type(
    p_job_id uuid
)
RETURNS varchar
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_has_statutory boolean := false;
  v_has_periodical boolean := false;
  v_line_count integer := 0;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.report_workflow_type_code is not null then
    return v_job.report_workflow_type_code;
  end if;

  if v_job.job_type = 'audit' then
    return 'audit';
  elsif v_job.job_type = 'newbuilding' then
    return 'newbuilding_progress';
  elsif v_job.job_type = 'mc_testing' then
    return 'mc_testing';
  elsif v_job.job_type = 'pac' then
    return 'pac';
  elsif v_job.job_type = 'manual_support' then
    return null;
  end if;

  select
    count(*)::int,
    coalesce(bool_or(coalesce(sac.is_statutory, false)), false),
    coalesce(bool_or(coalesce(sac.is_periodical, false)), false)
  into v_line_count, v_has_statutory, v_has_periodical
  from survey.survey_line sl
  left join core.survey_audit_catalog sac on sac.id = sl.survey_catalog_id
  where sl.job_id = p_job_id;

  if v_has_statutory then
    return 'statutory';
  elsif v_has_periodical or v_line_count > 0 then
    return 'class_periodical';
  else
    return 'occasional_damage';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION retention_purge_run_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'audit_trail.retention_purge_run is append-only';
end;
$$;

CREATE OR REPLACE FUNCTION role_assignment_sod()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if new.revoked_at is null then
    perform 1 from iam.app_user where id = new.user_id for update;
    if new.db_role = 'int_sysadmin' then
      if exists (
        select 1 from iam.role_assignment a
         where a.user_id = new.user_id
           and a.id is distinct from new.id
           and a.revoked_at is null
           and a.db_role <> 'int_sysadmin'
      ) then
        raise exception 'int_sysadmin_cannot_combine_with_business_role' using errcode = '23514';
      end if;
    elsif exists (
      select 1 from iam.role_assignment a
       where a.user_id = new.user_id
         and a.id is distinct from new.id
         and a.revoked_at is null
         and a.db_role = 'int_sysadmin'
    ) then
      raise exception 'int_sysadmin_cannot_combine_with_business_role' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION scan_claim_lease()
RETURNS interval
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
  select interval '10 minutes'
$$;

CREATE OR REPLACE FUNCTION claim_quarantine_scan(
    p_version_id uuid
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_attempts integer;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  -- A claim whose lease expired with the attempt budget spent is parked in
  -- 'error' for attention instead of being retried forever by the scheduler.
  update core.document_version
     set scan_status = 'error',
         scan_lease_expires_at = null
   where id = p_version_id
     and scan_status = 'scanning'
     and scan_lease_expires_at < clock_timestamp()
     and scan_attempts >= 5;

  update core.document_version v
     set scan_status = 'scanning',
         scan_lease_expires_at = clock_timestamp() + private.scan_claim_lease(),
         scan_attempts = scan_attempts + 1
   where v.id = p_version_id
     and v.storage_path like 'quarantine/%'
     and (
       (v.scan_status = 'pending')
       or (v.scan_status = 'scanning' and v.scan_lease_expires_at < clock_timestamp() and v.scan_attempts < 5)
       or (v.scan_status = 'error' and v.scan_attempts < 5)
     )
   returning v.scan_attempts into v_attempts;

  return v_attempts;
end;
$$;

CREATE OR REPLACE FUNCTION renew_quarantine_scan_lease(
    p_version_id uuid,
    p_expected_attempts integer
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rows integer;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  update core.document_version
     set scan_lease_expires_at = clock_timestamp() + private.scan_claim_lease()
   where id = p_version_id
     and scan_status = 'scanning'
     and scan_attempts = p_expected_attempts
     and scan_lease_expires_at >= clock_timestamp();

  get diagnostics v_rows = row_count;
  return v_rows = 1;
end;
$$;

CREATE OR REPLACE FUNCTION seal_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  raise exception 'audit_trail.seal is append-only';
end;
$$;

CREATE OR REPLACE FUNCTION seal_chain_guard()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_last_hash text;
  v_last_to_xid xid8;
begin
  perform pg_advisory_xact_lock(hashtext('audit_trail.seal'));

  if new.from_xid >= new.to_xid then
    raise exception 'seal_from_xid_after_to_xid' using errcode = '23514';
  end if;

  select s.seal_hash, s.to_xid
    into v_last_hash, v_last_to_xid
    from audit_trail.seal s
   order by s.id desc
   limit 1;

  if not found then
    if new.prev_seal_hash <> repeat('0', 64) then
      raise exception 'seal_genesis_required' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.prev_seal_hash = repeat('0', 64) then
    raise exception 'seal_genesis_must_be_first' using errcode = '23514';
  end if;

  if new.prev_seal_hash <> v_last_hash or new.from_xid <> v_last_to_xid then
    raise exception 'seal_prev_hash_unknown_or_horizon_not_contiguous' using errcode = '23514';
  end if;

  return new;
end;
$$;

CREATE OR REPLACE FUNCTION seed_node_survey_items(
    p_ship_id uuid,
    p_node_id uuid,
    p_template_node_id integer,
    p_base_date date DEFAULT CURRENT_DATE
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rec record;
  v_base date := coalesce(p_base_date, current_date);
begin
  if p_template_node_id is null then
    return;
  end if;

  for v_rec in
    select survey_catalog_id, scheme, interval_months
      from core.breakdown_template_node_survey_item
     where template_node_id = p_template_node_id
  loop
    insert into fleet.ship_breakdown_survey_item (
      ship_id,
      ship_breakdown_node_id,
      survey_catalog_id,
      scheme,
      interval_months,
      next_due_date,
      status
    ) values (
      p_ship_id,
      p_node_id,
      v_rec.survey_catalog_id,
      v_rec.scheme,
      v_rec.interval_months,
      case when v_rec.interval_months is not null then (v_base + make_interval(months => v_rec.interval_months))::date else null end,
      'active'
    )
    on conflict (ship_breakdown_node_id, survey_catalog_id, scheme) do nothing;
  end loop;
end;
$$;

CREATE OR REPLACE FUNCTION set_change_context(
    p_reason text,
    p_on_behalf_of uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required';
  end if;
  if p_on_behalf_of is not null and not exists (
    select 1 from party.organization where id = p_on_behalf_of
  ) then
    raise exception 'invalid_on_behalf_of' using errcode = '22023';
  end if;
  perform set_config('mms.reason', p_reason, true);
  perform set_config('mms.on_behalf_of', coalesce(p_on_behalf_of::text, ''), true);
end;
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_node_tree_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_bd_ship_id uuid;
  v_parent record;
  v_parent_id uuid;
  v_depth integer := 0;
  v_guard integer := 0;
begin
  select sb.ship_id into v_bd_ship_id
    from fleet.ship_breakdown sb
   where sb.id = new.ship_breakdown_id;

  if v_bd_ship_id is null then
    raise exception 'ship_breakdown_not_found' using errcode = 'P0002';
  end if;
  if new.ship_id <> v_bd_ship_id then
    raise exception 'breakdown_node_ship_mismatch' using errcode = '22023';
  end if;

  if new.parent_node_id is null then
    new.depth := 0;
    return new;
  end if;

  select id, ship_breakdown_id, status, parent_node_id
    into v_parent
    from fleet.ship_breakdown_node
   where id = new.parent_node_id;

  if not found or v_parent.ship_breakdown_id <> new.ship_breakdown_id then
    raise exception 'breakdown_parent_not_found' using errcode = '22023';
  end if;

  if new.status = 'active' and v_parent.status <> 'active' then
    raise exception 'breakdown_parent_not_active' using errcode = '22023';
  end if;

  v_parent_id := new.parent_node_id;
  while v_parent_id is not null loop
    if v_parent_id = new.id then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    v_depth := v_depth + 1;
    v_guard := v_guard + 1;
    if v_guard > 32 then
      raise exception 'breakdown_tree_cycle' using errcode = '22023';
    end if;
    select sbn.parent_node_id
      into v_parent_id
      from fleet.ship_breakdown_node sbn
     where sbn.id = v_parent_id;
  end loop;

  new.depth := v_depth;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION ship_notation_advisories(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_advisories jsonb := '[]'::jsonb;
  v_rec record;
begin
  -- Only check mandatory groups if the catalog has active notations in that group
  for v_rec in
    select ng.group_code, ng.group_name, ng.min_notations,
           (
             select count(*)
               from fleet.ship_class_notation scn
               join core.class_notation cn on cn.id = scn.notation_id
              where scn.ship_id = p_ship_id
                and scn.status = 'active'
                and cn.group_id = ng.id
           ) as active_count
      from core.notation_group ng
     where ng.is_active is true
       and ng.min_notations >= 1
       and exists (
         select 1 from core.class_notation cn2
          where cn2.group_id = ng.id
            and cn2.is_active is true
       )
     order by ng.display_order
  loop
    if v_rec.active_count < v_rec.min_notations then
      v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
        'kind', 'missing_mandatory_group',
        'groupCode', v_rec.group_code,
        'groupName', v_rec.group_name,
        'message', format('Missing required %s notation (minimum %s).', v_rec.group_name, v_rec.min_notations)
      ));
    end if;
  end loop;

  -- Recommended companion notations not yet present
  for v_rec in
    select distinct
      cn_src.notation_code as source_code,
      cn_rec.notation_code as recommended_code,
      cn_rec.notation_name as recommended_name,
      nc.description
      from fleet.ship_class_notation scn
      join core.class_notation cn_src on cn_src.id = scn.notation_id
      join core.notation_compatibility nc
        on nc.notation_id = scn.notation_id
       and nc.compatibility_type = 'recommended'
       and nc.is_active is true
      join core.class_notation cn_rec on cn_rec.id = nc.related_notation_id
     where scn.ship_id = p_ship_id
       and scn.status = 'active'
       and not exists (
         select 1
           from fleet.ship_class_notation scn2
          where scn2.ship_id = p_ship_id
            and scn2.notation_id = nc.related_notation_id
            and scn2.is_current is true
       )
  loop
    v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
      'kind', 'recommended_notation',
      'sourceCode', v_rec.source_code,
      'recommendedCode', v_rec.recommended_code,
      'message', coalesce(
        v_rec.description,
        format('%s is recommended alongside %s.', v_rec.recommended_code, v_rec.source_code)
      )
    ));
  end loop;

  return v_advisories;
end;
$$;

CREATE OR REPLACE FUNCTION staff_display_name(
    p_user_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when p_user_id is null or not private.is_internal_caller() then null
    else (select u.display_name from iam.app_user u where u.id = p_user_id)
  end;
$$;

CREATE OR REPLACE FUNCTION survey_request_office_check()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION survey_schedule_event_append_only()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
AS $$
begin
  raise exception 'survey_schedule_event_append_only: fleet.survey_schedule_event is append-only'
    using errcode = '42501';
end;
$$;

CREATE OR REPLACE FUNCTION survey_window(
    p_cycle_id uuid,
    p_obligation_kind text,
    p_anniversary_index smallint DEFAULT NULL,
    p_last_completed_date date DEFAULT NULL,
    p_catalog_id integer DEFAULT NULL
)
RETURNS TABLE(due_date date, window_from date, window_to date, earliest_commencement date)
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
declare
  v_cycle fleet.survey_cycle;
  v_cat core.survey_audit_catalog;
  v_kind text := nullif(btrim(p_obligation_kind), '');
  v_rule text;
  v_exp_year integer;
  v_anniv5 date;
  v_anniv_n date;
  v_anniv2 date;
  v_anniv3 date;
  v_anniv4 date;
  v_idx integer;
  v_due date;
  v_from date;
  v_to date;
  v_earliest date := null;
  v_max_36m date;
begin
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
    if found then
      if v_kind is null then
        v_kind := coalesce(
          v_cat.obligation_kind,
          private.infer_obligation_kind(v_cat.code, v_cat.survey_audit_type_code, v_cat.item_kind)
        );
      end if;
      v_rule := v_cat.window_rule;
    end if;
  end if;

  if v_rule is null then
    v_rule := case
      when v_kind = 'annual' then 'each_anniversary'
      when v_kind in ('intermediate', 'periodical') then 'second_or_third_anniversary'
      when v_kind in ('renewal', 'audit_renewal') then 'renewal_3m'
      when v_kind = 'bottom' then 'bottom_36m'
      when v_kind = 'audit_intermediate' then 'audit_2nd_3rd'
      else 'interval_from_last'
    end;
  end if;

  if p_cycle_id is not null then
    select * into v_cycle from fleet.survey_cycle where id = p_cycle_id;
  end if;

  if v_cycle.id is not null and v_rule <> 'interval_from_last' then
    v_exp_year := extract(year from v_cycle.cycle_expiry_date)::integer;
    v_anniv5 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year);
    if v_anniv5 > v_cycle.cycle_expiry_date then
      v_exp_year := v_exp_year - 1;
    end if;

    if v_rule = 'each_anniversary' then
      v_idx := least(greatest(coalesce(p_anniversary_index::integer, 1), 1), 4);
      v_anniv_n := private.anniversary_in_year(
        v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - (5 - v_idx)
      );
      v_due := v_anniv_n;
      v_from := (v_anniv_n - interval '3 months')::date;
      v_to := (v_anniv_n + interval '3 months')::date;
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'second_or_third_anniversary' then
      -- HSSC Res. A.1207(34): 2nd anniversary - 3 months through 3rd anniversary + 3 months (18 months)
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := case when p_anniversary_index = 2 then v_anniv2 else v_anniv3 end;
      v_from := (v_anniv2 - interval '3 months')::date;
      v_to := (v_anniv3 + interval '3 months')::date;
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'renewal_3m' then
      -- SOLAS I/14(b): within 3 months before expiry.
      -- D-2: Early commencement from 4th annual window (IACS UR Z7) applies to class renewals only;
      -- statutory and audit renewals have no separate early-commencement window (early completion re-dates under I/14(b)(iii)).
      v_anniv4 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 1);
      v_due := v_cycle.cycle_expiry_date;
      v_from := (v_cycle.cycle_expiry_date - interval '3 months')::date;
      v_to := v_cycle.cycle_expiry_date;
      if v_kind = 'audit_renewal' or (v_cat.id is not null and (coalesce(v_cat.is_statutory, false) or v_cat.item_kind = 'audit')) then
        v_earliest := v_from;
      else
        v_earliest := (v_anniv4 - interval '3 months')::date;
      end if;
      return query select v_due, v_from, v_to, v_earliest;
      return;

    elsif v_rule in ('bottom_36m', 'bottom_esp') then
      -- D-1: SOLAS I/10(a)(v) / IACS UR Z3 & Z7: 2 examinations in 5 years, max 36 months interval.
      -- No 3-month lower bound: an intermediate docking may be performed any time after previous bottom (or cycle start) up to due date.
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '36 months')::date
        else v_anniv3
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_to := v_due;
      v_from := least(
        v_to,
        case
          when p_last_completed_date is not null then (p_last_completed_date + interval '1 day')::date
          else coalesce(v_cycle.cycle_start_date, (v_cycle.cycle_expiry_date - interval '5 years')::date)
        end
      );
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'bottom_pax_annual' then
      -- D-1: Passenger ship annual bottom examination (SOLAS I/7 / IACS UR Z3): max 12 months between inspections.
      v_anniv_n := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 4);
      v_max_36m := case
        when p_last_completed_date is not null then (p_last_completed_date + interval '12 months')::date
        else v_anniv_n
      end;
      v_due := least(v_cycle.cycle_expiry_date, v_max_36m);
      v_to := v_due;
      v_from := least(
        v_to,
        case
          when p_last_completed_date is not null then (p_last_completed_date + interval '1 day')::date
          else coalesce(v_cycle.cycle_start_date, (v_cycle.cycle_expiry_date - interval '5 years')::date)
        end
      );
      return query select v_due, v_from, v_to, v_from;
      return;

    elsif v_rule = 'audit_2nd_3rd' then
      -- ISM / ISPS / MLC: between 2nd and 3rd anniversary
      v_anniv2 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 3);
      v_anniv3 := private.anniversary_in_year(v_cycle.anniversary_month, v_cycle.anniversary_day, v_exp_year - 2);
      v_due := v_anniv3;
      v_from := v_anniv2;
      v_to := v_anniv3;
      return query select v_due, v_from, v_to, v_from;
      return;
    end if;
  end if;

  -- Fallback for non-cycle items (tailshaft, boiler, continuous items, custom catalog entries).
  -- V16: if no baseline completion date exists, return nulls instead of a moving current_date + period.
  if v_cat.id is not null and v_cat.period is not null and p_last_completed_date is not null then
    v_due := (p_last_completed_date + v_cat.period)::date;
    v_from := case
      when v_cat.window_before is not null then (v_due - v_cat.window_before)::date
      else null
    end;
    v_to := case
      when v_cat.window_after is not null then (v_due + v_cat.window_after)::date
      else v_due
    end;
    return query select v_due, v_from, v_to, v_from;
    return;
  end if;

  return query select null::date, null::date, null::date, null::date;
end;
$$;

CREATE OR REPLACE FUNCTION uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  select nullif(private.claim('sub'), '')::uuid;
$$;

CREATE OR REPLACE FUNCTION assert_release_sod(
    p_job_id uuid,
    p_lead_user_id uuid,
    p_reviewer_user_id uuid,
    p_prepared_by uuid,
    p_countersigned_by uuid
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
begin
  if v_uid is null then
    raise exception 'unauthenticated_caller' using errcode = '42501';
  end if;
  if v_uid = p_lead_user_id or v_uid = p_prepared_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if p_countersigned_by is not null and v_uid = p_countersigned_by then
    raise exception 'four_eyes_violation' using errcode = '42501';
  end if;
  if exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id and jp.user_id = v_uid
  ) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if p_reviewer_user_id is null or v_uid <> p_reviewer_user_id then
    raise exception 'only_designated_reviewer_may_release' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION assert_template_version_draft()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ver_ids uuid[] := '{}'::uuid[];
  v_ver_id uuid;
  v_status text;
begin
  if tg_table_name = 'checklist_section' then
    if tg_op in ('INSERT', 'UPDATE') and new.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, new.template_version_id);
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.template_version_id is not null then
      v_ver_ids := array_append(v_ver_ids, old.template_version_id);
    end if;
  elsif tg_table_name in ('checklist_item', 'checklist_section_condition', 'checklist_section_include') then
    if tg_op in ('INSERT', 'UPDATE') and new.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = new.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.section_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_section cs
       where cs.id = old.section_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  elsif tg_table_name in ('checklist_item_particular', 'checklist_item_condition') then
    if tg_op in ('INSERT', 'UPDATE') and new.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = new.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
    if tg_op in ('UPDATE', 'DELETE') and old.checklist_item_id is not null then
      select cs.template_version_id into v_ver_id
        from core.checklist_item ci
        join core.checklist_section cs on cs.id = ci.section_id
       where ci.id = old.checklist_item_id;
      if v_ver_id is not null then
        v_ver_ids := array_append(v_ver_ids, v_ver_id);
      end if;
    end if;
  end if;

  foreach v_ver_id in array v_ver_ids loop
    select status into v_status
      from core.checklist_template_version
     where id = v_ver_id;
    if v_status is not null and v_status <> 'draft' then
      raise exception 'checklist_template_version_immutable: cannot modify % on % version', tg_table_name, v_status
        using errcode = '42501';
    end if;
    if v_status = 'draft' and private.uid() is not null then
      update core.checklist_template_version
         set updated_by = private.uid(),
             updated_at = now()
       where id = v_ver_id;
    end if;
  end loop;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION audit_source()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  -- H-10 / C3: `src` names who acted. Any user registered in iam.break_glass_account
  -- is always attributed as `break_glass` (fail-closed regardless of JWT claims).
  -- Otherwise a break-glass claim only counts while its own window is open, so a
  -- captured token degrades to its unprivileged default (`web`, or `dba` for a
  -- request that carries no claims at all).
  select case
    when exists (
      select 1 from iam.break_glass_account b
       where b.user_id = private.uid()
    ) then 'break_glass'
    when private.claims() ->> 'src' = 'break_glass' then
      case
        when (private.claims() ->> 'bg') ~ '^[0-9]+$'
         and (private.claims() ->> 'bg')::bigint > extract(epoch from now())::bigint
        then 'break_glass'
        else 'web'
      end
    else coalesce(
      nullif(private.claims() ->> 'src', ''),
      case when private.claims() = '{}'::jsonb then 'dba' else 'web' end
    )
  end;
$$;

CREATE OR REPLACE FUNCTION assert_not_break_glass(
    p_action_code text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if (private.audit_source() = 'break_glass'
      or exists (select 1 from iam.break_glass_account b where b.user_id = private.uid()))
     and exists (
       select 1 from iam.break_glass_forbidden_action f
        where f.action_code = p_action_code
     ) then
    raise exception 'break_glass_forbidden_operation' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.break_glass_forbidden', 'subject_kind', 'authority_rule', 'action', p_action_code, 'role', private.active_role())::text;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION audit_capture()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  c     jsonb := private.claims();
  h     jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  raw_o jsonb := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  raw_n jsonb := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  v_raw_key text := coalesce(raw_n ->> 'id', raw_o ->> 'id', raw_n ->> 'code', raw_o ->> 'code', raw_n ->> 'user_id', raw_o ->> 'user_id');
  v_row_id  uuid := case
    when v_raw_key ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then v_raw_key::uuid
    else null
  end;
  cols  text[];
begin
  if tg_op = 'UPDATE' then
    select array_agg(k.key order by k.key) into cols
      from jsonb_object_keys(raw_n) as k(key)
     where raw_n -> k.key is distinct from raw_o -> k.key
       and k.key not in ('updated_at', 'row_version');
    if cols is null then
      return null;
    end if;
  end if;

  insert into audit_trail.change_log (
    schema_name, table_name, op, row_id, row_key, old_row, new_row, changed_cols,
    actor_id, actor_label, db_role, session_id, auth_method, on_behalf_of, initiated_by,
    request_id, trace_id, source, client_ip, reason
  ) values (
    tg_table_schema, tg_table_name, left(tg_op, 1),
    v_row_id,
    v_raw_key,
    private.audit_redact(tg_table_schema, tg_table_name, raw_o),
    private.audit_redact(tg_table_schema, tg_table_name, raw_n),
    cols,
    nullif(c ->> 'sub', '')::uuid,
    c ->> 'name',
    coalesce(nullif(c ->> 'role', ''), private.caller_role()),
    nullif(c ->> 'sid', '')::uuid,
    c -> 'amr' ->> 0,
    nullif(current_setting('mms.on_behalf_of', true), '')::uuid,
    nullif(current_setting('mms.initiated_by', true), '')::uuid,
    h ->> 'x-request-id',
    split_part(h ->> 'traceparent', '-', 2),
    private.audit_source(),
    nullif(h ->> 'x-client-ip', '')::inet,
    nullif(current_setting('mms.reason', true), '')
  );
  return null;
end;
$$;

CREATE OR REPLACE FUNCTION checklist_insert_entry_with_particulars(
    p_job_id uuid,
    p_survey_line_id uuid,
    p_job_checklist_id uuid,
    p_survey_audit_id uuid,
    p_item_id integer,
    p_ship_breakdown_node_id uuid,
    p_sec_code text,
    p_sec_number text,
    p_sec_title text,
    p_item_code text,
    p_item_content text,
    p_reg_reference text,
    p_is_mandatory boolean,
    p_completion_stage text,
    p_sort_order integer,
    p_is_applicable boolean,
    p_applicable_reason text,
    p_last_cycle_close_at timestamptz DEFAULT NULL,
    p_allow_carry_forward boolean DEFAULT false,
    p_source_template_code text DEFAULT NULL,
    p_scope_origin text DEFAULT 'primary'
)
RETURNS TABLE(entry_id bigint, particulars_created integer)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_prior record;
  v_has_prior boolean := false;
  v_prior_entry_id bigint;
  v_prior_remark text;
  v_prior_na_reason text;
  v_prior_completed_by uuid;
  v_prior_completed_at timestamptz;
  v_prior_carried_from_job_id uuid;
  v_entry_id bigint;
  v_part_count integer := 0;
  v_result text;
  v_outcome text;
begin
  if p_allow_carry_forward is true and p_survey_audit_id is not null then
    -- F1 + F25: Carry over ONLY from same-cycle released PARTIAL attendance, matching item_code (or item_id fallback)
    select
      pce.id as prior_entry_id,
      pce.result,
      pcr.outcome as result_outcome,
      pce.remark,
      pce.not_applicable_reason,
      coalesce(pce.completed_by, pce.recorded_by) as completed_by,
      coalesce(pce.completed_at, pce.recorded_at) as completed_at,
      coalesce(pce.carried_from_job_id, pce.job_id) as carried_from_job_id
    into v_prior
    from survey.checklist_entry pce
    join survey.survey_line psl on psl.id = pce.survey_line_id
    join survey.job_report pjr on pjr.job_id = pce.job_id and pjr.status = 'released'
    join core.checklist_result pcr on pcr.code = pce.result
    where psl.survey_audit_id = p_survey_audit_id
      and pce.job_id <> p_job_id
      and psl.execution_status = 'partial'
      and pjr.released_at > coalesce(p_last_cycle_close_at, '-infinity'::timestamptz)
      and (
        (p_item_code is not null and pce.item_code = p_item_code)
        or pce.item_id = p_item_id
      )
      and pce.ship_breakdown_node_id is not distinct from p_ship_breakdown_node_id
      and pcr.outcome in ('satisfactory', 'not_applicable')
    order by pjr.released_at desc nulls last, pce.id desc
    limit 1;
    v_has_prior := found;
  end if;

  if v_has_prior then
    v_result := v_prior.result;
    v_outcome := v_prior.result_outcome;
    v_prior_entry_id := v_prior.prior_entry_id;
    v_prior_remark := v_prior.remark;
    v_prior_na_reason := v_prior.not_applicable_reason;
    v_prior_completed_by := v_prior.completed_by;
    v_prior_completed_at := v_prior.completed_at;
    v_prior_carried_from_job_id := v_prior.carried_from_job_id;
  elsif coalesce(p_is_applicable, true) then
    v_result := 'N';
    v_outcome := 'not_examined';
  else
    v_result := 'NA';
    v_outcome := 'not_applicable';
  end if;

  insert into survey.checklist_entry (
    job_id, survey_line_id, job_checklist_id, survey_audit_id, item_id, ship_breakdown_node_id,
    is_ad_hoc, section_code, section_number, section_title, item_code, item_content,
    reg_reference, is_mandatory, completion_stage, sort_order, is_applicable, applicable_reason,
    result, result_outcome, remark, not_applicable_reason, completed_by, completed_at, carried_from_job_id,
    source_template_code, scope_origin,
    recorded_by, updated_by
  ) values (
    p_job_id, p_survey_line_id, p_job_checklist_id, p_survey_audit_id, p_item_id, p_ship_breakdown_node_id,
    false, p_sec_code, p_sec_number, p_sec_title, p_item_code, p_item_content,
    p_reg_reference, p_is_mandatory, coalesce(p_completion_stage, 'before_approval'), p_sort_order,
    coalesce(p_is_applicable, true), p_applicable_reason,
    v_result, v_outcome,
    v_prior_remark,
    v_prior_na_reason,
    v_prior_completed_by,
    v_prior_completed_at,
    v_prior_carried_from_job_id,
    p_source_template_code, coalesce(nullif(btrim(p_scope_origin), ''), 'primary'),
    private.uid(), private.uid()
  )
  on conflict do nothing
  returning id into v_entry_id;

  if v_entry_id is not null then
    insert into survey.checklist_entry_particular (
      checklist_entry_id, source_particular_id, ship_breakdown_node_id,
      attr_key, attr_title, data_type, unit, selection_options,
      min_value, max_value, is_required, sort_order, attr_result, updated_by
    )
    select
      v_entry_id, p.id, p_ship_breakdown_node_id,
      p.attr_key, p.attr_title, p.data_type, p.unit, p.selection_options,
      p.min_value, p.max_value, p.is_required, p.sort_order,
      case
        when v_prior_entry_id is not null then (
          select pp.attr_result from survey.checklist_entry_particular pp
           where pp.checklist_entry_id = v_prior_entry_id
             and pp.attr_key = p.attr_key
           limit 1
        )
        when p.is_required is true then null
        else p.default_value
      end,
      private.uid()
    from core.checklist_item_particular p
    where p.checklist_item_id = p_item_id
    order by p.sort_order, p.id;
    get diagnostics v_part_count = row_count;
  end if;

  return query select v_entry_id, v_part_count;
end;
$$;

CREATE OR REPLACE FUNCTION clone_ship_breakdown(
    p_target_ship_id uuid,
    p_source_ship_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_src_bd record;
  v_target_ship record;
  v_new_bd_id uuid;
  v_uid uuid := private.uid();
  v_node record;
  v_new_node_id uuid;
  v_map jsonb := '{}'::jsonb;
  v_part record;
  v_base_date date;
begin
  if p_target_ship_id = p_source_ship_id then
    raise exception 'cannot_clone_same_ship' using errcode = '22023';
  end if;

  select * into v_target_ship from fleet.ship where id = p_target_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_breakdown where ship_id = p_target_ship_id) then
    raise exception 'ship_breakdown_already_exists' using errcode = '23505';
  end if;

  select * into v_src_bd from fleet.ship_breakdown where ship_id = p_source_ship_id;
  if not found then
    raise exception 'source_ship_breakdown_not_found' using errcode = 'P0002';
  end if;

  v_base_date := coalesce(v_target_ship.build_date, current_date);

  insert into fleet.ship_breakdown (ship_id, template_id, instantiated_at, instantiated_by)
  values (p_target_ship_id, v_src_bd.template_id, now(), v_uid)
  returning id into v_new_bd_id;

  for v_node in
    select *
      from fleet.ship_breakdown_node
     where ship_breakdown_id = v_src_bd.id
       and status = 'active'
     order by depth asc, sort_order asc, id asc
  loop
    insert into fleet.ship_breakdown_node (
      ship_breakdown_id, ship_id, parent_node_id, template_node_id,
      node_kind, space_type, equipment_type, code, instance_no, name, description,
      sort_order, status, installed_date, is_from_template
    ) values (
      v_new_bd_id, p_target_ship_id,
      case when v_node.parent_node_id is null then null else (v_map ->> v_node.parent_node_id::text)::uuid end,
      v_node.template_node_id,
      v_node.node_kind, v_node.space_type, v_node.equipment_type, v_node.code, v_node.instance_no,
      v_node.name, v_node.description, v_node.sort_order, 'active',
      v_base_date, v_node.is_from_template
    )
    returning id into v_new_node_id;

    v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_new_node_id::text));

    -- Copy particulars, blanking vessel-unique unit-specific numbers
    for v_part in
      select * from fleet.ship_breakdown_node_particular
       where ship_breakdown_node_id = v_node.id
       order by sort_order, id
    loop
      insert into fleet.ship_breakdown_node_particular (
        ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
        attr_value, data_type, unit, selection_options, is_internal, sort_order
      ) values (
        v_new_node_id, v_part.template_particular_id, v_part.attr_key, v_part.attr_title,
        case when position('ser' || 'ial' in lower(v_part.attr_key)) > 0 then null else v_part.attr_value end,
        v_part.data_type, v_part.unit, v_part.selection_options, v_part.is_internal, v_part.sort_order
      );
    end loop;

    perform private.seed_node_survey_items(p_target_ship_id, v_new_node_id, v_node.template_node_id, v_base_date);
  end loop;

  return v_new_bd_id;
end;
$$;

CREATE OR REPLACE FUNCTION emit_event(
    p_event_type text,
    p_outcome text,
    p_subject_type text,
    p_subject_id uuid,
    p_scope_unit_id uuid,
    p_reason text,
    p_detail jsonb DEFAULT '{}'
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  c jsonb := private.claims();
  h jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_reason_required boolean;
  v_reason text := coalesce(p_reason, nullif(current_setting('mms.reason', true), ''));
  v_on_behalf_of uuid := nullif(current_setting('mms.on_behalf_of', true), '')::uuid;
  v_authority_rule_id uuid := coalesce((p_detail ->> 'authority_rule_id')::uuid, nullif(current_setting('mms.authority_rule_id', true), '')::uuid);
  v_actor_title text := coalesce(nullif(current_setting('mms.authority_title', true), ''), c ->> 'title');
  v_actor_grade int := coalesce(nullif(current_setting('mms.authority_grade', true), '')::int, nullif(c ->> 'grade', '')::int);
  v_actor_unit_id uuid := coalesce(nullif(current_setting('mms.authority_unit_id', true), '')::uuid, nullif(c ->> 'org_unit_id', '')::uuid);
  v_pos record;
begin
  select reason_required into v_reason_required
    from audit_trail.event_type
   where code = p_event_type;
  if not found then
    raise exception 'invalid_event_type: %', p_event_type using errcode = '22023';
  end if;

  if v_reason_required and (v_reason is null or btrim(v_reason) = '') then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if v_on_behalf_of is not null and not exists (
    select 1 from party.organization where id = v_on_behalf_of
  ) then
    raise exception 'invalid_on_behalf_of' using errcode = '22023';
  end if;

  if v_actor_title is null or v_actor_grade is null or v_actor_unit_id is null then
    select p.job_title_code, t.grade, p.unit_id
      into v_pos
      from iam.staff_position p
      join iam.job_title t on t.code = p.job_title_code
     where p.user_id = nullif(c ->> 'sub', '')::uuid
       and p.valid @> now()
     limit 1;
    if found then
      v_actor_title := coalesce(v_actor_title, v_pos.job_title_code);
      v_actor_grade := coalesce(v_actor_grade, v_pos.grade);
      v_actor_unit_id := coalesce(v_actor_unit_id, v_pos.unit_id);
    end if;
  end if;

  if private.caller_role() = 'int_sysadmin' then
    v_actor_title := coalesce(v_actor_title, 'System Administrator');
    if v_actor_unit_id is null then
      select id into v_actor_unit_id from core.org_unit where unit_type = 'head_office' limit 1;
    end if;
  end if;

  insert into audit_trail.event (
    event_type, outcome, actor_id, session_id, db_role, auth_method,
    on_behalf_of, initiated_by, actor_title, actor_grade, actor_unit_id,
    authority_rule_id, subject_type, subject_id, scope_unit_id,
    request_id, trace_id, source, client_ip, user_agent, reason, detail
  ) values (
    p_event_type,
    p_outcome,
    nullif(c ->> 'sub', '')::uuid,
    nullif(c ->> 'sid', '')::uuid,
    coalesce(nullif(c ->> 'role', ''), private.caller_role()),
    c -> 'amr' ->> 0,
    v_on_behalf_of,
    nullif(current_setting('mms.initiated_by', true), '')::uuid,
    v_actor_title,
    v_actor_grade,
    v_actor_unit_id,
    v_authority_rule_id,
    p_subject_type,
    p_subject_id,
    p_scope_unit_id,
    h ->> 'x-request-id',
    split_part(h ->> 'traceparent', '-', 2),
    private.audit_source(),
    nullif(h ->> 'x-client-ip', '')::inet,
    nullif(h ->> 'user-agent', ''),
    v_reason,
    p_detail
  );

  -- E-07: Clear single-event authority snapshot GUCs so they never leak across calls,
  -- while preserving mms.reason / mms.on_behalf_of for subsequent change_log triggers in the same tx.
  perform set_config('mms.authority_rule_id', '', true);
  perform set_config('mms.authority_title', '', true);
  perform set_config('mms.authority_grade', '', true);
  perform set_config('mms.authority_unit_id', '', true);
end;
$$;

CREATE OR REPLACE FUNCTION deprovision_staff_user(
    p_user_id uuid,
    p_reason text,
    p_details jsonb DEFAULT '{}'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_worker_id uuid;
  v_worker_name text;
  v_revoked_sessions int := 0;
  v_revoked_assignments int := 0;
  v_closed_positions int := 0;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_user
    from iam.app_user
   where id = p_user_id and kind = 'internal'
     for update;

  if not found then
    raise exception 'staff_user_not_found' using errcode = 'P0002';
  end if;

  if v_user.status = 'deactivated' then
    return jsonb_build_object(
      'user_id', p_user_id,
      'status', 'already_deactivated',
      'deactivated', false
    );
  end if;

  -- Setup actor identity for worker if session or role is worker
  if private.is_worker() then
    select id, display_name into v_worker_id, v_worker_name
      from iam.app_user
     where kind = 'service' and service_name = 'worker' and status = 'active';

    if v_worker_id is null then
      insert into iam.app_user (id, kind, display_name, service_name, status)
      values ('00000000-0000-0000-0000-000000000001', 'service', 'Outbox Worker', 'worker', 'active')
      on conflict (service_name) do update set status = 'active'
      returning id, display_name into v_worker_id, v_worker_name;
    end if;

    perform set_config('request.jwt.claims',
      jsonb_build_object(
        'sub', v_worker_id::text,
        'name', coalesce(v_worker_name, 'worker'),
        'role', 'worker',
        'src', 'job'
      )::text, true);
  else
    v_worker_id := private.uid();
  end if;

  perform set_config('mms.reason', p_reason, true);

  -- 1. Close active and future positions
  update iam.staff_position
     set valid = case
                   when lower(valid) < now() then tstzrange(lower(valid), now())
                   else 'empty'::tstzrange
                 end,
         reason = p_reason
   where user_id = p_user_id
     and not isempty(valid)
     and (upper_inf(valid) or upper(valid) > now());
  get diagnostics v_closed_positions = row_count;

  -- 2. Revoke active role assignments
  update iam.role_assignment
     set revoked_at = now(),
         revoked_by = v_worker_id,
         revoke_reason = p_reason
   where user_id = p_user_id
     and revoked_at is null;
  get diagnostics v_revoked_assignments = row_count;

  -- Count active sessions that will be revoked by user deactivation
  select count(*) into v_revoked_sessions
    from iam.session
   where user_id = p_user_id
     and revoked_at is null;

  -- 3. Transition user status to deactivated
  -- Trigger private.app_user_revoke_sessions automatically revokes all active sessions in iam.session
  update iam.app_user
     set status = 'deactivated'
   where id = p_user_id;

  -- 4. Emit regulated audit event
  perform private.emit_event(
    'auth.user.deactivated',
    'success',
    'app_user',
    p_user_id,
    null,
    p_reason,
    jsonb_build_object(
      'user_id', p_user_id,
      'email', v_user.email,
      'display_name', v_user.display_name,
      'entra_tenant_id', v_user.entra_tenant_id,
      'entra_object_id', v_user.entra_object_id,
      'closed_positions', v_closed_positions,
      'revoked_assignments', v_revoked_assignments,
      'details', p_details
    )
  );

  return jsonb_build_object(
    'user_id', p_user_id,
    'status', 'deactivated',
    'deactivated', true,
    'closed_positions', v_closed_positions,
    'revoked_assignments', v_revoked_assignments,
    'revoked_sessions', v_revoked_sessions
  );
end;
$$;

CREATE OR REPLACE FUNCTION document_version_record_scan(
    p_version_id uuid,
    p_status text,
    p_scanner_engine text,
    p_threat_name text DEFAULT NULL,
    p_promoted_path text DEFAULT NULL,
    p_detail jsonb DEFAULT '{}',
    p_expected_attempts integer DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_version core.document_version;
  v_doc core.document;
  v_req survey.survey_request;
  v_job survey.job;
  v_unit_id uuid;
begin
  if not private.is_worker() then
    raise exception 'worker_role_required' using errcode = '42501';
  end if;

  if p_status not in ('clean', 'infected', 'error') then
    raise exception 'invalid_scan_status: %', p_status using errcode = '22023';
  end if;

  if p_status in ('clean', 'infected') and not private.is_approved_scanner(p_scanner_engine) then
    raise exception 'unapproved_scanner_engine' using errcode = '42501';
  end if;

  select * into v_version from core.document_version where id = p_version_id for update;
  if not found then
    raise exception 'version_not_found' using errcode = 'P0002';
  end if;

  -- One verdict per version. Two concurrent scan requests (a double click, two
  -- workers) both reach this point; the second one blocks on the row lock above
  -- and then sees the verdict the first one committed. Recording it again would
  -- duplicate the audit row and could move a clean version back to error or
  -- overwrite its promoted path.
  if v_version.scan_status = p_status then
    return;
  end if;
  if v_version.scan_status = 'clean' then
    raise exception 'scan_already_recorded' using errcode = '22023';
  end if;
  -- Lease check: a late verdict from a worker whose claim expired (crash,
  -- network stall, then a retry by another worker) must not overwrite the
  -- state the current claimant is working from. The fencing token
  -- (p_expected_attempts) catches the case where another worker already
  -- reclaimed the row and extended the lease deadline.
  if private.is_worker()
     and v_version.scan_status <> 'scanning'
     and not (
       p_status = 'error'
       and v_version.scan_status = 'pending'
       and not (v_version.storage_path like 'quarantine/%')
     ) then
    raise exception 'scan_claim_required' using errcode = '22023';
  end if;
  if p_expected_attempts is not null and v_version.scan_attempts <> p_expected_attempts then
    raise exception 'scan_claim_expired' using errcode = '22023';
  end if;
  if v_version.scan_status = 'scanning' and v_version.scan_lease_expires_at < clock_timestamp() then
    raise exception 'scan_claim_expired' using errcode = '22023';
  end if;

  select * into v_doc from core.document where id = v_version.document_id;
  if v_doc.entity_type = 'survey_request' then
    select * into v_req from survey.survey_request where id = v_doc.entity_id;
    v_unit_id := v_req.office_unit_id;
  elsif v_doc.entity_type = 'survey_job' then
    select * into v_job from survey.job where id = v_doc.entity_id;
    v_unit_id := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  end if;

  if p_status = 'clean' then
    if v_version.scan_status = 'infected' then
      raise exception 'cannot_mark_infected_document_as_clean' using errcode = '42501';
    end if;
    if p_promoted_path is not null and (
      btrim(p_promoted_path) = ''
      or p_promoted_path like 'quarantine/%'
      or position('..' in p_promoted_path) > 0
      or p_promoted_path !~ '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$'
      or left(p_promoted_path, length('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/'))
         <> ('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/')
      or length(p_promoted_path) <= length('documents/' || v_doc.entity_type || '/' || v_doc.entity_id::text || '/')
    ) then
      raise exception 'invalid_promoted_path' using errcode = '22023';
    end if;

    update core.document_version
       set scan_status = 'clean',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           threat_name = null,
           scanner_engine = p_scanner_engine,
           storage_path = coalesce(p_promoted_path, storage_path)
     where id = p_version_id;

    perform private.emit_event(
      'core.document.scan_passed', 'success', 'document_version', p_version_id, v_unit_id, null,
      jsonb_build_object(
        'scanner_engine', p_scanner_engine,
        'sha256', encode(v_version.sha256, 'hex'),
        'byte_size', v_version.byte_size,
        'promoted_path', p_promoted_path
      )
    );
  elsif p_status = 'infected' then
    update core.document_version
       set scan_status = 'infected',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           threat_name = p_threat_name,
           scanner_engine = p_scanner_engine
     where id = p_version_id;

    perform private.emit_event(
      'core.document.malware_detected', 'failure', 'document_version', p_version_id, v_unit_id, null,
      jsonb_build_object(
        'scanner_engine', p_scanner_engine,
        'threat_name', p_threat_name,
        'sha256', encode(v_version.sha256, 'hex'),
        'byte_size', v_version.byte_size,
        'quarantine_path', v_version.storage_path
      )
    );
  else
    -- Transient scan error must not overwrite an already definitive clean or infected verdict!
    if v_version.scan_status in ('clean', 'infected') then
      return;
    end if;

    update core.document_version
       set scan_status = 'error',
           scan_lease_expires_at = null,
           scanned_at = clock_timestamp(),
           scanner_engine = p_scanner_engine
     where id = p_version_id;
  end if;

  insert into audit_trail.malware_scan_run (
    version_id, document_id, file_name, sha256, byte_size,
    scanner_engine, status, threat_name, quarantine_path, promoted_path,
    scanned_by, detail
  ) values (
    p_version_id, v_version.document_id, v_version.file_name, v_version.sha256, v_version.byte_size,
    p_scanner_engine, p_status, p_threat_name, v_version.storage_path, p_promoted_path,
    private.caller_role(),
    p_detail
  );
end;
$$;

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

  perform private.emit_event(
    'fleet.finding.closed', 'success', 'finding_comment', p_finding_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('closing_job_id', p_closing_job_id, 'evidence_doc_id', p_evidence_doc_id)
  );
  return p_finding_id;
end;
$$;

CREATE OR REPLACE FUNCTION instantiate_breakdown(
    p_ship_id uuid,
    p_template_id integer,
    p_quantities jsonb DEFAULT '{}',
    p_excluded_template_node_ids integer[] DEFAULT '{}'::integer[]
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_tpl record;
  v_ship record;
  v_bd_id uuid;
  v_uid uuid := private.uid();
  v_excluded integer[] := coalesce(p_excluded_template_node_ids, '{}'::integer[]);
  v_qtys jsonb := coalesce(p_quantities, '{}'::jsonb);
  v_node record;
  v_parent_ship_ids uuid[];
  v_parent_ship_id uuid;
  v_qty integer;
  v_i integer;
  v_code text;
  v_name text;
  v_new_node_id uuid;
  v_map jsonb := '{}'::jsonb; -- template_node_id::text -> jsonb array of created ship_node_ids
  v_created_for_tpl uuid[];
  v_part record;
  v_base_date date;
begin
  select * into v_tpl from core.breakdown_template where id = p_template_id;
  if not found then
    raise exception 'breakdown_template_not_found' using errcode = 'P0002';
  end if;
  if v_tpl.status <> 'published' or not v_tpl.is_active then
    raise exception 'breakdown_template_not_published' using errcode = '22023';
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id for update;
  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  if exists (select 1 from fleet.ship_breakdown where ship_id = p_ship_id) then
    raise exception 'ship_breakdown_already_exists' using errcode = '23505';
  end if;

  -- Check vessel type applicability if the template restricts ship types
  if exists (select 1 from core.breakdown_template_ship_type where template_id = p_template_id) then
    if v_ship.type_mms is null or not exists (
      select 1 from core.breakdown_template_ship_type
       where template_id = p_template_id and vessel_type_mms = v_ship.type_mms
    ) then
      raise exception 'breakdown_template_ship_type_mismatch' using errcode = '22023';
    end if;
  end if;

  -- Refuse excluding mandatory nodes
  if exists (
    select 1 from core.breakdown_template_node
     where template_id = p_template_id
       and id = any(v_excluded)
       and is_mandatory is true
  ) then
    raise exception 'cannot_exclude_mandatory_node' using errcode = '22023';
  end if;

  v_base_date := coalesce(v_ship.build_date, current_date);

  insert into fleet.ship_breakdown (ship_id, template_id, instantiated_at, instantiated_by)
  values (p_ship_id, p_template_id, now(), v_uid)
  returning id into v_bd_id;

  -- Traverse template nodes top-down (ordered by level, sort_order, id)
  for v_node in
    select *
      from core.breakdown_template_node
     where template_id = p_template_id
       and is_active is true
     order by level asc, sort_order asc, id asc
  loop
    if v_node.id = any(v_excluded) then
      continue;
    end if;

    if v_node.parent_node_id is null then
      v_parent_ship_ids := array[null::uuid];
    else
      if not (v_map ? v_node.parent_node_id::text) then
        -- Parent was excluded; skip descendants
        continue;
      end if;
      select array_agg(elem::uuid)
        into v_parent_ship_ids
        from jsonb_array_elements_text(v_map -> v_node.parent_node_id::text) as elem;
    end if;

    v_qty := v_node.default_quantity;
    if v_node.is_instantiable and (v_qtys ? v_node.id::text) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.id::text)::integer));
    elsif v_node.is_instantiable and (v_qtys ? v_node.code) then
      v_qty := greatest(1, least(50, (v_qtys ->> v_node.code)::integer));
    elsif not v_node.is_instantiable then
      v_qty := 1;
    end if;

    v_created_for_tpl := '{}'::uuid[];

    foreach v_parent_ship_id in array v_parent_ship_ids loop
      for v_i in 1..v_qty loop
        if v_qty = 1 and coalesce(array_length(v_parent_ship_ids, 1), 1) = 1 then
          v_code := v_node.code;
          v_name := v_node.name;
        else
          if v_node.instance_code_pattern is not null and position('{n}' in v_node.instance_code_pattern) > 0 then
            v_code := replace(v_node.instance_code_pattern, '{n}', lpad(v_i::text, 2, '0'));
          else
            v_code := v_node.code || '-' || lpad(v_i::text, 2, '0');
          end if;
          if coalesce(array_length(v_parent_ship_ids, 1), 1) > 1 then
            v_code := v_code || '-' || substr(replace(v_parent_ship_id::text, '-', ''), 29, 4);
          end if;
          v_name := format('%s #%s', v_node.name, v_i);
        end if;

        insert into fleet.ship_breakdown_node (
          ship_breakdown_id, ship_id, parent_node_id, template_node_id,
          node_kind, space_type, equipment_type, code, instance_no, name, description,
          sort_order, status, installed_date, is_from_template
        ) values (
          v_bd_id, p_ship_id, v_parent_ship_id, v_node.id,
          v_node.node_kind, v_node.space_type, v_node.equipment_type, left(v_code, 50),
          case when v_qty > 1 then v_i else null end,
          left(v_name, 200), v_node.description,
          v_node.sort_order * 100 + v_i, 'active', v_base_date, true
        )
        returning id into v_new_node_id;

        v_created_for_tpl := array_append(v_created_for_tpl, v_new_node_id);

        -- Copy template particulars
        for v_part in
          select * from core.breakdown_template_node_particular
           where template_node_id = v_node.id
           order by sort_order, id
        loop
          insert into fleet.ship_breakdown_node_particular (
            ship_breakdown_node_id, template_particular_id, attr_key, attr_title,
            attr_value, data_type, unit, selection_options, is_internal, sort_order
          ) values (
            v_new_node_id, v_part.id, v_part.attr_key, v_part.attr_title,
            v_part.default_value, v_part.data_type, v_part.unit,
            v_part.selection_options, v_part.is_internal, v_part.sort_order
          );
        end loop;

        -- Seed CMS/CHS/periodic survey items
        perform private.seed_node_survey_items(p_ship_id, v_new_node_id, v_node.id, v_base_date);
      end loop;
    end loop;

    v_map := jsonb_set(v_map, array[v_node.id::text], to_jsonb(v_created_for_tpl));
  end loop;

  return v_bd_id;
end;
$$;

CREATE OR REPLACE FUNCTION my_admin_org_ids()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(m.org_id), '{}')
    from iam.org_membership m
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and m.member_role = 'org_admin';
$$;

CREATE OR REPLACE FUNCTION my_org_ids()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(m.org_id), '{}')
  from iam.org_membership m
  where m.user_id = private.uid()
    and m.revoked_at is null
    and m.valid @> now();
$$;

CREATE OR REPLACE FUNCTION ext_can_read_ship(
    p_ship_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from fleet.ship_party sp
      join party.organization o on o.id = sp.org_id
     where sp.ship_id = p_ship_id
       and sp.org_id = any (private.my_org_ids())
       and sp.valid @> now()
       and sp.party_role = any (o.portal_visible_party_roles)
  );
$$;

CREATE OR REPLACE FUNCTION my_position()
RETURNS TABLE(job_title_code text, job_family text, grade integer, unit_id uuid, unit_type text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select p.job_title_code, p.job_family, t.grade, p.unit_id, u.unit_type
  from iam.staff_position p
  join iam.job_title t on t.code = p.job_title_code
  join core.org_unit u on u.id = p.unit_id
  where p.user_id = private.uid()
    and p.valid @> now();
$$;

CREATE OR REPLACE FUNCTION assert_authority(
    p_action_code text,
    p_amount numeric DEFAULT NULL
)
RETURNS TABLE(rule_id uuid, title text, grade integer, unit_id uuid, unit_type text)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_position record;
  v_rule record;
begin
  -- Enforce the explicit break-glass prohibition before any position lookup.
  perform private.assert_not_break_glass(p_action_code);

  select * into v_position from private.my_position();
  if not found then
    raise exception 'insufficient_authority' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'action', p_action_code, 'role', private.active_role(), 'reason', 'no_position')::text;
  end if;

  select r.id, r.min_grade, r.max_amount, r.requires_qualification
    into v_rule
    from iam.authority_rule r
   where r.action_code = p_action_code
     and r.db_role = private.active_role()
     and (r.job_family is null or r.job_family = v_position.job_family)
     and (r.unit_type is null or r.unit_type = v_position.unit_type)
     and v_position.grade >= r.min_grade
     and r.valid @> now()
     and (r.max_amount is null or (p_amount is not null and p_amount <= r.max_amount))
   order by r.min_grade desc, r.max_amount nulls first
   limit 1;

  if not found then
    raise exception 'insufficient_authority' using
      errcode = '42501',
      detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'org_unit_id', v_position.unit_id, 'action', p_action_code, 'role', private.active_role(), 'title', v_position.job_title_code, 'grade', v_position.grade, 'unit_type', v_position.unit_type, 'amount', p_amount)::text;
  end if;

  if v_rule.requires_qualification then
    if not exists (
      select 1
        from qual.staff_qualification sq
        left join qual.qualification_action qa on qa.qualification_code = sq.qualification_code
       where sq.user_id = private.uid()
         and sq.valid @> now()
         and sq.revoked_at is null
         and sq.status = 'active'
         and (
           sq.qualification_code = p_action_code
           or qa.action_code = p_action_code
         )
    ) then
      raise exception 'insufficient_authority' using
        errcode = '42501',
        detail = jsonb_build_object('event', 'authz.denied.insufficient_authority', 'subject_kind', 'authority_rule', 'subject_id', v_rule.id, 'org_unit_id', v_position.unit_id, 'action', p_action_code, 'role', private.active_role(), 'reason', 'qualification_required')::text;
    end if;
  end if;

  perform set_config('mms.authority_rule_id', v_rule.id::text, true);
  perform set_config('mms.authority_title', v_position.job_title_code, true);
  perform set_config('mms.authority_grade', v_position.grade::text, true);
  perform set_config('mms.authority_unit_id', v_position.unit_id::text, true);

  return query select v_rule.id, v_position.job_title_code, v_position.grade,
                      v_position.unit_id, v_position.unit_type;
end;
$$;

CREATE OR REPLACE FUNCTION my_reports()
RETURNS SETOF uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive r(user_id) as (
    select p.user_id
      from iam.staff_position p
     where p.line_manager_id = private.uid()
       and p.valid @> now()
    union
    select p.user_id
      from iam.staff_position p
      join r on p.line_manager_id = r.user_id
     where p.valid @> now()
  )
  select user_id from r;
$$;

CREATE OR REPLACE FUNCTION my_scope()
RETURNS TABLE(is_global boolean, unit_ids uuid[])
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(bool_or(a.scope_type = 'global'), false),
         coalesce(array_agg(a.scope_unit_id) filter (where a.scope_type = 'unit'), '{}')
  from iam.role_assignment a
  where a.user_id = private.uid()
    and a.db_role = private.active_role()
    and a.revoked_at is null
    and a.valid @> now();
$$;

CREATE OR REPLACE FUNCTION my_units()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with s as (select * from private.my_scope()),
  roots as (
    select unnest(s.unit_ids) as id from s
    union
    select c.covered_unit_id
      from s
      join core.org_unit_coverage c on c.unit_id = any (s.unit_ids)
     where c.valid @> now()
  )
  select case when (select is_global from s) then
           (select coalesce(array_agg(u.id), '{}') from core.org_unit u where u.active)
         else
           (select coalesce(array_agg(distinct d.id), '{}')
              from core.org_unit_descendants(array(select id from roots)) d
              join core.org_unit u on u.id = d.id
             where u.active)
         end;
$$;

CREATE OR REPLACE FUNCTION my_handling_offices()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(u.id), '{}')
    from core.org_unit u
   where u.id = any (private.my_units())
     and u.unit_type in ('station', 'regional_office')
     and u.active;
$$;

CREATE OR REPLACE FUNCTION can_read_document(
    p_document_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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
          else false
        end
      )
  );
$$;

CREATE OR REPLACE FUNCTION can_read_job(
    p_job_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_office uuid;
  v_handling uuid;
  v_offices uuid[];
begin
  select j.office_unit_id, j.handling_unit_id
    into v_office, v_handling
    from survey.job j
   where j.id = p_job_id;

  if not found then
    return false;
  end if;

  v_offices := private.my_handling_offices();
  return v_office = any (v_offices)
      or (v_handling is not null and v_handling = any (v_offices));
end;
$$;

CREATE OR REPLACE FUNCTION assert_checklist_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
  end if;

  if v_report.status <> 'draft' then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant then
    raise exception 'insufficient_privilege: only attending lead or non-monitor participant may record checklist results'
      using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION assert_job_scope_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_has_any_report boolean := false;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  if v_job.job_status in ('approved', 'completed', 'cancelled') then
    raise exception 'job_scope_locked: job is in % status', v_job.job_status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_report where job_id = p_job_id
  ) into v_has_any_report;

  if v_has_any_report then
    select * into v_report
      from survey.job_report
     where job_id = p_job_id
       and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
     limit 1;

    if not found then
      raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
    end if;

    if v_report.status <> 'draft' then
      raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
    end if;
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager', 'int_coordinator') then
    raise exception 'insufficient_privilege: only lead, participant, coordinator, or manager may edit job survey scope' using errcode = '42501';
  end if;

  return v_job.org_id;
end;
$$;

CREATE OR REPLACE FUNCTION assert_report_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open draft report revision' using errcode = '22023';
  end if;

  if v_report.status <> 'draft' then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit draft report' using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION assert_report_reporting_editable(
    p_job_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_report survey.job_report;
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_is_participant boolean := false;
begin
  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.job_type = 'manual_support' then
    raise exception 'report_not_applicable_for_manual_support' using errcode = '22023';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = p_job_id
     and status in ('draft', 'onboard_approved', 'countersign_pending', 'under_review', 'approved')
   limit 1;

  if not found then
    raise exception 'report_not_editable: no open report revision' using errcode = '22023';
  end if;

  if v_report.status not in ('draft', 'onboard_approved') then
    raise exception 'report_not_editable: report is frozen in status %', v_report.status using errcode = '22023';
  end if;

  select exists (
    select 1 from survey.job_participant jp
     where jp.job_id = p_job_id
       and jp.user_id = v_uid
       and jp.is_monitor is false
  ) into v_is_participant;

  if v_uid is null then
    raise exception 'insufficient_privilege: authenticated user required' using errcode = '42501';
  end if;
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_uid is distinct from v_job.lead_user_id
     and not v_is_participant
     and v_role not in ('int_manager') then
    raise exception 'insufficient_privilege: only lead, participant, or manager may edit report' using errcode = '42501';
  end if;

  return v_report.id;
end;
$$;

CREATE OR REPLACE FUNCTION my_offices()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(u.id), '{}')
    from core.org_unit u
   where u.id = any (private.my_units())
     and u.unit_type = 'station'
     and u.active;
$$;

CREATE OR REPLACE FUNCTION assert_in_scope(
    p_unit_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if p_unit_id is null then
    raise exception 'unit_required' using errcode = '22023';
  end if;
  if p_unit_id = any (private.my_units())
     or p_unit_id = any (private.my_offices()) then
    return;
  end if;
  raise exception 'out_of_scope' using
    errcode = '42501',
    detail = jsonb_build_object('event', 'authz.denied.out_of_scope', 'subject_kind', 'org_unit', 'subject_id', p_unit_id, 'org_unit_id', p_unit_id, 'role', private.active_role())::text;
end;
$$;

CREATE OR REPLACE FUNCTION assert_ship_in_scope(
    p_responsible_office_unit_id uuid
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if coalesce(private.active_role(), '') = 'int_sysadmin' then
    return;
  end if;
  if p_responsible_office_unit_id is not null then
    perform private.assert_in_scope(p_responsible_office_unit_id);
  elsif not exists (select 1 from private.my_scope() where is_global) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION explain_authority(
    p_action_code text,
    p_amount numeric DEFAULT NULL,
    p_unit_id uuid DEFAULT NULL,
    p_record_id uuid DEFAULT NULL
)
RETURNS TABLE(allowed boolean, reason_code text, action_code text, rule_id uuid, details jsonb)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_position record;
  v_rule record;
  v_role text := private.active_role();
  v_src text := private.audit_source();
  v_uid uuid := private.uid();
  v_req_creator uuid;
  v_proposal record;
  v_qual_user uuid;
begin
  -- 1. Break-glass prohibition check
  if v_src = 'break_glass' and exists (
    select 1 from iam.break_glass_forbidden_action bg where bg.action_code = p_action_code
  ) then
    return query select false, 'break_glass_forbidden'::text, p_action_code, null::uuid,
      jsonb_build_object('source', 'break_glass');
    return;
  end if;

  -- 2. Sysadmin cannot approve regulated business records
  if v_role = 'int_sysadmin' and p_action_code in (
    'survey.request.triage', 'survey.job.assign', 'survey.report.release',
    'survey.report.countersign', 'audit_trail.report.release', 'billing.credit_note.approve',
    'hr.position.set', 'qual.grant', 'qual.revoke', 'cert.issue', 'cert.cancel',
    'cert.revoke', 'compliance.record.hold'
  ) then
    return query select false, 'sysadmin_cannot_approve'::text, p_action_code, null::uuid,
      jsonb_build_object('role', v_role);
    return;
  end if;

  -- 3. Position check
  select * into v_position from private.my_position();
  if not found then
    return query select false, 'no_position'::text, p_action_code, null::uuid,
      jsonb_build_object('role', v_role);
    return;
  end if;

  -- 4. Scope check (if p_unit_id supplied)
  if p_unit_id is not null then
    if not (p_unit_id = any (private.my_units()) or p_unit_id = any (private.my_offices())) then
      return query select false, 'out_of_scope'::text, p_action_code, null::uuid,
        jsonb_build_object('unit_id', p_unit_id);
      return;
    end if;
  end if;

  -- 5. Segregation of duties checks (if p_record_id supplied)
  if p_record_id is not null then
    if p_action_code = 'survey.request.triage' then
      select created_by into v_req_creator from survey.survey_request where id = p_record_id;
      if found and v_req_creator is not null and v_req_creator = v_uid then
        return query select false, 'creator_cannot_approve'::text, p_action_code, null::uuid,
          jsonb_build_object('record_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'hr.position.set' then
      if p_record_id = v_uid then
        return query select false, 'cannot_approve_own'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
      select proposed_by, user_id into v_proposal from iam.position_proposal where id = p_record_id;
      if found and (v_proposal.proposed_by = v_uid or v_proposal.user_id = v_uid) then
        return query select false, 'cannot_confirm_own_proposal'::text, p_action_code, null::uuid,
          jsonb_build_object('proposal_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'qual.grant' then
      if p_record_id = v_uid then
        return query select false, 'cannot_grant_self'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
    elsif p_action_code = 'qual.revoke' then
      if p_record_id = v_uid then
        return query select false, 'cannot_revoke_self'::text, p_action_code, null::uuid,
          jsonb_build_object('user_id', p_record_id);
        return;
      end if;
      select user_id into v_qual_user from qual.staff_qualification where id = p_record_id;
      if found and v_qual_user = v_uid then
        return query select false, 'cannot_revoke_self'::text, p_action_code, null::uuid,
          jsonb_build_object('qualification_id', p_record_id, 'user_id', v_qual_user);
        return;
      end if;
    end if;
  end if;

  -- 6. Authority rule matching
  select r.id, r.min_grade, r.max_amount, r.requires_qualification
    into v_rule
    from iam.authority_rule r
   where r.action_code = p_action_code
     and r.db_role = v_role
     and (r.job_family is null or r.job_family = v_position.job_family)
     and (r.unit_type is null or r.unit_type = v_position.unit_type)
     and v_position.grade >= r.min_grade
     and r.valid @> now()
     and (r.max_amount is null or (p_amount is not null and p_amount <= r.max_amount))
   order by r.min_grade desc, r.max_amount nulls first
   limit 1;

  if not found then
    if not exists (select 1 from iam.authority_rule ar where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()) then
      return query select false, 'rule_not_found'::text, p_action_code, null::uuid,
        jsonb_build_object('action', p_action_code, 'role', v_role);
    elsif p_amount is not null and exists (
      select 1 from iam.authority_rule ar
       where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()
         and (ar.job_family is null or ar.job_family = v_position.job_family)
         and (ar.unit_type is null or ar.unit_type = v_position.unit_type)
         and v_position.grade >= ar.min_grade
         and ar.max_amount is not null and p_amount > ar.max_amount
    ) then
      return query select false, 'amount_exceeded'::text, p_action_code, null::uuid,
        jsonb_build_object('amount', p_amount);
    elsif not exists (
      select 1 from iam.authority_rule ar
       where ar.action_code = p_action_code and ar.db_role = v_role and ar.valid @> now()
         and (ar.job_family is null or ar.job_family = v_position.job_family)
         and (ar.unit_type is null or ar.unit_type = v_position.unit_type)
         and v_position.grade >= ar.min_grade
    ) then
      return query select false, 'min_grade_insufficient'::text, p_action_code, null::uuid,
        jsonb_build_object('grade', v_position.grade);
    else
      return query select false, 'position_ineligible'::text, p_action_code, null::uuid,
        jsonb_build_object('job_family', v_position.job_family, 'unit_type', v_position.unit_type);
    end if;
    return;
  end if;

  -- 7. Qualification check
  if v_rule.requires_qualification then
    if not exists (
      select 1
        from qual.staff_qualification sq
        left join qual.qualification_action qa on qa.qualification_code = sq.qualification_code
       where sq.user_id = v_uid
         and sq.valid @> now()
         and sq.revoked_at is null
         and sq.status = 'active'
         and (
           sq.qualification_code = p_action_code
           or qa.action_code = p_action_code
         )
    ) then
      return query select false, 'qualification_required'::text, p_action_code, v_rule.id,
        jsonb_build_object('action', p_action_code);
      return;
    end if;
  end if;

  -- 8. Allowed
  return query select true, 'ok'::text, p_action_code, v_rule.id,
    jsonb_build_object('title', v_position.job_title_code, 'grade', v_position.grade);
end;
$$;

CREATE OR REPLACE FUNCTION my_writable_org_ids()
RETURNS uuid[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select coalesce(array_agg(m.org_id), '{}')
    from iam.org_membership m
   where m.user_id = private.uid()
     and m.revoked_at is null
     and m.valid @> now()
     and m.member_role in ('org_admin', 'requester');
$$;

CREATE OR REPLACE FUNCTION org_active_member_count(
    p_org_id uuid
)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::integer
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::integer
    else (
      select count(*)::integer
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
    )
  end;
$$;

CREATE OR REPLACE FUNCTION org_admin_email(
    p_org_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::text
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::text
    else (
      select coalesce(m.work_email, u.email)
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

CREATE OR REPLACE FUNCTION org_admin_name(
    p_org_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::text
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::text
    else (
      select u.display_name
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

CREATE OR REPLACE FUNCTION org_admin_user_id(
    p_org_id uuid
)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.caller_role() = 'web_anon' then null::uuid
    when private.caller_role() = 'ext_user'
     and not (p_org_id = any (private.my_org_ids())) then null::uuid
    else (
      select m.user_id
        from iam.org_membership m
        join iam.app_user u on u.id = m.user_id
       where m.org_id = p_org_id
         and m.member_role = 'org_admin'
         and m.revoked_at is null
         and m.valid @> now()
         and u.status <> 'deactivated'
       limit 1
    )
  end;
$$;

CREATE OR REPLACE FUNCTION position_proposal_record(
    p_user_id uuid,
    p_entra_job_title text,
    p_entra_department text,
    p_entra_office text,
    p_payload jsonb DEFAULT '{}',
    p_proposed_by uuid DEFAULT NULL,
    p_entra_manager_oid uuid DEFAULT NULL,
    p_proposal_kind text DEFAULT 'initial'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_user iam.app_user;
  v_title text;
  v_unit uuid;
  v_manager_id uuid;
  v_id uuid;
  v_proposer uuid;
  v_kind text := coalesce(nullif(btrim(p_proposal_kind), ''), 'initial');
begin
  if not (private.is_worker_or_admin() or private.caller_role() = 'int_hr') then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if v_kind not in ('initial', 'transfer_drift') then
    raise exception 'invalid_proposal_kind' using errcode = '22023';
  end if;

  select * into v_user from iam.app_user
   where id = p_user_id and kind = 'internal' and status = 'active';
  if not found then
    raise exception 'internal_user_not_found';
  end if;

  select t.code into v_title from iam.job_title t
   where t.active and lower(t.code) = lower(btrim(coalesce(p_entra_job_title, '')));
  -- Resolve org unit deterministically: explicit alias mappings first, then exact unit code
  select coalesce(
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_extension'
        and lower(a.external_key) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_office'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select a.unit_id from core.org_unit_alias a join core.org_unit u on u.id = a.unit_id and u.active
      where a.active and a.source = 'entra_department'
        and lower(a.external_key) = lower(btrim(coalesce(p_entra_department, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_payload->>'orgUnitCode', ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_office, ''))) limit 1),
    (select u.id from core.org_unit u
      where u.active and lower(u.code) = lower(btrim(coalesce(p_entra_department, ''))) limit 1)
  ) into v_unit;

  if p_entra_manager_oid is not null and v_user.entra_tenant_id is not null then
    select m.id into v_manager_id
      from iam.app_user m
     where m.kind = 'internal'
       and m.status = 'active'
       and m.entra_tenant_id = v_user.entra_tenant_id
       and m.entra_object_id = p_entra_manager_oid
       and m.id <> v_user.id
     limit 1;
  end if;

  v_proposer := case
    when private.is_worker() then coalesce(p_proposed_by, nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid))
    else nullif(private.uid(), '00000000-0000-0000-0000-000000000001'::uuid)
  end;

  insert into iam.position_proposal (
    user_id, job_title_code, unit_id, line_manager_id,
    entra_job_title, entra_department, entra_office, entra_manager_oid,
    proposal_kind, source, source_payload, proposed_by
  )
  values (
    v_user.id, v_title, v_unit, v_manager_id,
    nullif(btrim(p_entra_job_title), ''),
    nullif(btrim(p_entra_department), ''),
    nullif(btrim(p_entra_office), ''),
    p_entra_manager_oid,
    v_kind,
    case when private.is_worker() then 'entra' else 'hr' end,
    coalesce(p_payload, '{}'::jsonb),
    v_proposer
  )
  on conflict (user_id) where status = 'pending'
  do update set job_title_code = excluded.job_title_code,
                unit_id = excluded.unit_id,
                line_manager_id = excluded.line_manager_id,
                entra_job_title = excluded.entra_job_title,
                entra_department = excluded.entra_department,
                entra_office = excluded.entra_office,
                entra_manager_oid = excluded.entra_manager_oid,
                proposal_kind = excluded.proposal_kind,
                source_payload = excluded.source_payload,
                proposed_by = coalesce(excluded.proposed_by, iam.position_proposal.proposed_by),
                proposed_at = now()
  returning id into v_id;

  perform private.emit_event(
    'iam.position.proposed', 'success', 'staff_user', v_user.id, v_unit,
    case when v_kind = 'transfer_drift' then 'position drift proposed from directory attributes' else 'position proposed from directory attributes' end,
    jsonb_build_object(
      'proposal_id', v_id,
      'proposal_kind', v_kind,
      'job_title_guess', v_title,
      'unit_guess', v_unit,
      'line_manager_guess', v_manager_id
    )
  );
  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION purge_sealed_audit_records(
    p_retention_class text,
    p_older_than timestamptz,
    p_max_rows integer DEFAULT 1000,
    p_reason text DEFAULT 'Lifecycle retention purge of sealed audit records'
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_max_sealed_xid xid8;
  v_purged_change_logs int := 0;
  v_purged_events int := 0;
  v_active_years int;
  v_disposition text;
  v_max_rows int := least(greatest(coalesce(p_max_rows, 1000), 1), 10000);
  v_purge_run_id bigint;
  v_reason text := coalesce(nullif(btrim(p_reason), ''), 'Lifecycle retention purge of sealed audit records');
begin
  if private.caller_role() not in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    raise exception 'retention_purge_role_required' using errcode = '42501';
  end if;
  select active_db_retention_years, disposition_policy
    into v_active_years, v_disposition
    from audit_trail.retention_class
   where class_code = p_retention_class;
  if not found then
    raise exception 'invalid_retention_class: %', p_retention_class using errcode = '22023';
  end if;
  if v_disposition = 'perpetual' or v_active_years is null then
    raise exception 'perpetual_retention_class_cannot_be_purged: %', p_retention_class using errcode = '42501';
  end if;
  if p_older_than is null or p_older_than > now() - make_interval(years => v_active_years) then
    raise exception 'retention_cutoff_within_active_window: class % requires % years', p_retention_class, v_active_years
      using errcode = '22023';
  end if;

  select max(to_xid) into v_max_sealed_xid from audit_trail.seal;
  if v_max_sealed_xid is null then
    raise exception 'cannot_purge_unsealed_audit: no audit seals exist' using errcode = '55000';
  end if;

  -- The live rows may be the only copy if the WORM artifact has never been verified
  -- or failed its most recent verification. Refuse to destroy them unless every seal
  -- in the horizon has a latest verification status of PASS.
  if exists (
    select 1
      from audit_trail.seal s
      left join lateral (
        select v.status
          from audit_trail.seal_verification v
         where v.seal_id = s.id
         order by v.verified_at desc
         limit 1
      ) lv on true
     where s.to_xid <= v_max_sealed_xid
       and coalesce(lv.status, '') <> 'PASS'
  ) then
    raise exception 'cannot_purge_unverified_seal' using errcode = '55000';
  end if;

  -- Enable retention purge for this transaction only
  perform set_config('mms.retention_purge_allowed', 'true', true);

  -- Purge change logs for tables matching this retention class (or unclassified change logs under RC-5)
  with eligible_changes as (
    select c.id
    from audit_trail.change_log c
    left join audit_trail.table_retention_policy p
      on p.schema_name = c.schema_name
     and p.table_name = c.table_name
    where (
      (p_retention_class = 'RC-5' and (p.retention_class = 'RC-5' or p.retention_class is null))
      or p.retention_class = p_retention_class
    )
      and c.occurred_at < p_older_than
      and exists (
        select 1
          from audit_trail.seal s
         where c.tx_id >= s.from_xid
           and c.tx_id < s.to_xid
           and s.to_xid <= v_max_sealed_xid
      )
      and not exists (
        select 1
          from audit_trail.reconciliation_discrepancy rd
         where rd.change_log_id = c.id
      )
    order by c.id
    limit v_max_rows
    for update of c skip locked
  ),
  deleted_changes as (
    delete from audit_trail.change_log c
    using eligible_changes ec
    where c.id = ec.id
    returning c.id
  )
  select count(*) into v_purged_change_logs from deleted_changes;

  -- Purge events matching this retention class
  with eligible_events as (
    select e.id
    from audit_trail.event e
    join audit_trail.event_type t on t.code = e.event_type
    where t.retention_class = p_retention_class
      and e.occurred_at < p_older_than
      and exists (
        select 1
          from audit_trail.seal s
         where e.tx_id >= s.from_xid
           and e.tx_id < s.to_xid
           and s.to_xid <= v_max_sealed_xid
      )
    order by e.id
    limit v_max_rows
    for update of e skip locked
  ),
  deleted_events as (
    delete from audit_trail.event e
    using eligible_events ee
    where e.id = ee.id
    returning e.id
  )
  select count(*) into v_purged_events from deleted_events;

  -- Reset retention purge flag
  perform set_config('mms.retention_purge_allowed', 'false', true);

  -- Record retention purge run
  insert into audit_trail.retention_purge_run (
    retention_class, cutoff_time, max_sealed_xid,
    change_log_purged_count, event_purged_count,
    executed_by, reason, status
  ) values (
    p_retention_class, p_older_than, v_max_sealed_xid,
    v_purged_change_logs, v_purged_events,
    coalesce(nullif(private.active_role(), ''), private.caller_role()),
    v_reason,
    'completed'
  ) returning id into v_purge_run_id;

  -- Emit regulated operational audit event (audit_trail.retention.purged)
  perform private.emit_event(
    'audit_trail.retention.purged',
    'success',
    'retention_class',
    null,
    null,
    v_reason,
    jsonb_build_object(
      'run_id', v_purge_run_id,
      'retention_class', p_retention_class,
      'cutoff_time', p_older_than,
      'max_sealed_xid', v_max_sealed_xid::text,
      'change_logs_purged', v_purged_change_logs,
      'events_purged', v_purged_events
    )
  );

  return jsonb_build_object(
    'run_id', v_purge_run_id,
    'retention_class', p_retention_class,
    'cutoff_time', p_older_than,
    'max_sealed_xid', v_max_sealed_xid::text,
    'change_logs_purged', v_purged_change_logs,
    'events_purged', v_purged_events
  );
end;
$$;

CREATE OR REPLACE FUNCTION quarantine_sweep_expired(
    p_retention_interval interval DEFAULT '24:00:00'::interval
)
RETURNS TABLE(upload_id uuid, quarantine_path text, sha256 text, byte_size bigint, upload_state text)
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  return query
  with expired as (
    select u.id, u.quarantine_path, encode(u.sha256, 'hex') as sha256, u.byte_size, u.upload_state, u.created_by
      from core.upload u
     where (u.upload_state = 'prepared' and u.expires_at < clock_timestamp())
        or (
          u.upload_state in ('uploaded', 'error')
          and u.created_at < clock_timestamp() - p_retention_interval
        )
        or (
          u.upload_state = 'finalizing'
          and u.finalize_lease_expires_at is not null
          and u.finalize_lease_expires_at < clock_timestamp()
        )
        -- Active 'finalizing' (within lease) and 'pending_scan' rows are in flight:
        -- a slow request or scanner outage must not have its bytes deleted underneath it.
     for update skip locked
  ),
  updated as (
    update core.upload u
       set upload_state = 'abandoned',
           finalize_lease_expires_at = null,
           updated_at = clock_timestamp(),
           updated_by = coalesce(private.uid(), (select created_by from expired where id = u.id))
      from expired e
     where u.id = e.id
     returning u.id, u.quarantine_path, encode(u.sha256, 'hex') as sha256, u.byte_size, u.upload_state
  )
  select * from updated;
end;
$$;

CREATE OR REPLACE FUNCTION record_survey_schedule_event(
    p_ship_id uuid,
    p_event_type text,
    p_survey_cycle_id uuid DEFAULT NULL,
    p_survey_audit_id uuid DEFAULT NULL,
    p_legal_basis text DEFAULT NULL,
    p_before_values jsonb DEFAULT NULL,
    p_after_values jsonb DEFAULT NULL,
    p_job_id uuid DEFAULT NULL,
    p_job_report_id uuid DEFAULT NULL,
    p_authorisation_document_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
begin
  if p_ship_id is null then
    raise exception 'schedule_event_ship_required' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_event_type, '')), '') is null then
    raise exception 'schedule_event_type_required' using errcode = '22023';
  end if;

  insert into fleet.survey_schedule_event (
    ship_id,
    survey_cycle_id,
    survey_audit_id,
    event_type,
    legal_basis,
    before_values,
    after_values,
    job_id,
    job_report_id,
    authorisation_document_id,
    actor_id
  ) values (
    p_ship_id,
    p_survey_cycle_id,
    p_survey_audit_id,
    p_event_type,
    p_legal_basis,
    p_before_values,
    p_after_values,
    p_job_id,
    p_job_report_id,
    p_authorisation_document_id,
    private.uid()
  ) returning id into v_id;

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION ensure_ship_survey_cycle(
    p_ship_id uuid,
    p_certificate_id uuid DEFAULT NULL,
    p_catalog_id integer DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_last_held_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship fleet.ship;
  v_flag_is_hssc boolean := false;
  v_cert fleet.certificate;
  v_cat core.survey_audit_catalog;
  v_cycle_kind text;
  v_cycle_id uuid;
  v_hssc_cycle fleet.survey_cycle;
  v_expiry date;
  v_start date;
  v_anniv_month smallint;
  v_anniv_day smallint;
  v_cert_scope_id uuid := null;
  v_provisional boolean := false;
  v_hssc_ref text;
begin
  if p_ship_id is null then
    return null;
  end if;

  select * into v_ship from fleet.ship where id = p_ship_id;
  if not found then
    return null;
  end if;

  select coalesce(f.is_hssc, false)
    into v_flag_is_hssc
    from core.flag f
   where f.code = v_ship.flag_code;

  if p_certificate_id is not null then
    select * into v_cert from fleet.certificate where id = p_certificate_id;
  end if;
  if p_catalog_id is not null then
    select * into v_cat from core.survey_audit_catalog where id = p_catalog_id;
  end if;

  v_hssc_ref := format('HSSC Res. %s', coalesce(v_cat.hssc_resolution, 'A.1207(34)'));
  v_cycle_kind := private.infer_cycle_kind(
    coalesce(v_cert.cert_code, v_cat.certificate_type_code),
    v_cat.code,
    v_cat.item_kind,
    v_flag_is_hssc
  );

  v_expiry := coalesce(p_expiry_date, v_cert.expiry_date);

  -- V1: For statutory HSSC items with a linked certificate, join the shared 'hssc' cycle ONLY if
  -- an active 'hssc' cycle already exists with the exact same expiry_date; otherwise track per-certificate
  -- until harmonisation is confirmed.
  if v_cycle_kind = 'hssc' and p_certificate_id is not null then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;

    if v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date = v_expiry then
      return v_hssc_cycle.id;
    elsif v_hssc_cycle.id is not null and v_expiry is not null and v_hssc_cycle.cycle_expiry_date <> v_expiry then
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    elsif v_hssc_cycle.id is null and v_expiry is not null then
      -- First certificate on an HSSC-flag vessel: create per-certificate cycle until harmonised
      v_cycle_kind := 'certificate';
      v_cert_scope_id := p_certificate_id;
    end if;
  elsif v_cycle_kind = 'certificate' then
    if p_certificate_id is not null then
      v_cert_scope_id := p_certificate_id;
    else
      -- No certificate linked yet: use provisional ship-level kind based on item
      v_cycle_kind := case
        when v_cat.code like 'ISM-%' then 'ism'
        when v_cat.code like 'ISPS-%' then 'isps'
        when v_cat.code like 'MLC-%' then 'mlc'
        else 'hssc'
      end;
    end if;
  end if;

  if v_cert_scope_id is not null then
    select id into v_cycle_id
      from fleet.survey_cycle
     where certificate_id = v_cert_scope_id
       and status = 'active'
     limit 1;
  else
    select id into v_cycle_id
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = v_cycle_kind
       and certificate_id is null
       and status = 'active'
     limit 1;
  end if;

  if v_cycle_id is not null then
    return v_cycle_id;
  end if;

  -- If creating a class cycle on an HSSC-flag vessel and an active HSSC cycle exists with matching/no expiry, link it.
  if v_cycle_kind = 'class' and v_flag_is_hssc is true then
    select * into v_hssc_cycle
      from fleet.survey_cycle
     where ship_id = p_ship_id
       and cycle_kind = 'hssc'
       and certificate_id is null
       and status = 'active'
     limit 1;
    if v_hssc_cycle.id is not null and (v_expiry is null or v_expiry = v_hssc_cycle.cycle_expiry_date) then
      v_expiry := v_hssc_cycle.cycle_expiry_date;
      v_start := v_hssc_cycle.cycle_start_date;
      v_anniv_month := v_hssc_cycle.anniversary_month;
      v_anniv_day := v_hssc_cycle.anniversary_day;
    else
      v_hssc_cycle := null;
    end if;
  end if;

  if v_expiry is null then
    v_provisional := true;
    v_expiry := (coalesce(p_last_held_date, current_date) + interval '5 years')::date;
  end if;

  if v_start is null then
    v_start := coalesce(v_cert.issue_date, (v_expiry - interval '5 years')::date);
    if v_start >= v_expiry then
      v_start := (v_expiry - interval '5 years')::date;
    end if;
    v_anniv_month := extract(month from v_expiry)::smallint;
    v_anniv_day := extract(day from v_expiry)::smallint;
  end if;

  insert into fleet.survey_cycle (
    ship_id,
    cycle_kind,
    certificate_id,
    anniversary_month,
    anniversary_day,
    cycle_start_date,
    cycle_expiry_date,
    harmonised_with_id,
    status,
    is_provisional,
    basis_note,
    created_by,
    updated_by
  ) values (
    p_ship_id,
    v_cycle_kind,
    v_cert_scope_id,
    v_anniv_month,
    v_anniv_day,
    v_start,
    v_expiry,
    v_hssc_cycle.id,
    'active',
    v_provisional,
    case
      when v_hssc_cycle.id is not null then 'Initialised harmonised with active HSSC cycle'
      when v_provisional then 'Provisional cycle inferred without certificate expiry'
      when v_cert_scope_id is not null then 'Initialised per-certificate cycle'
      else 'Initialised from vessel/certificate schedule'
    end,
    private.uid(),
    private.uid()
  ) returning id into v_cycle_id;

  perform private.record_survey_schedule_event(
    p_ship_id,
    'cycle_created',
    v_cycle_id,
    null,
    case when v_flag_is_hssc then v_hssc_ref else 'Flag non-HSSC' end,
    null,
    jsonb_build_object(
      'cycle_kind', v_cycle_kind,
      'certificate_id', v_cert_scope_id,
      'is_provisional', v_provisional,
      'anniversary_month', v_anniv_month,
      'anniversary_day', v_anniv_day,
      'cycle_start_date', v_start,
      'cycle_expiry_date', v_expiry,
      'harmonised_with_id', v_hssc_cycle.id
    )
  );

  return v_cycle_id;
end;
$$;

CREATE OR REPLACE FUNCTION recompute_cycle_survey_windows(
    p_cycle_id uuid,
    p_include_harmonised boolean DEFAULT true
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_cycle fleet.survey_cycle;
  v_flag_is_hssc boolean := false;
  v_sa record;
  v_win record;
  v_linked record;
  v_updated integer := 0;
begin
  select * into v_cycle from fleet.survey_cycle where id = p_cycle_id for update;
  if not found then
    return 0;
  end if;

  for v_sa in
    select sa.id, sa.ship_id, sa.obligation_kind, sa.cycle_anniversary_index, sa.last_held_date,
           sa.survey_catalog_id, sa.due_date, sa.window_from, sa.window_to
      from fleet.survey_audit sa
     where sa.survey_cycle_id = p_cycle_id
       and sa.is_active is true
     order by sa.id
       for update
  loop
    select w.due_date, w.window_from, w.window_to
      into v_win
      from private.survey_window(
        p_cycle_id,
        v_sa.obligation_kind,
        v_sa.cycle_anniversary_index,
        v_sa.last_held_date,
        v_sa.survey_catalog_id
      ) w;

    if v_win.due_date is distinct from v_sa.due_date
       or v_win.window_from is distinct from v_sa.window_from
       or v_win.window_to is distinct from v_sa.window_to then
      update fleet.survey_audit
         set due_date = v_win.due_date,
             window_from = v_win.window_from,
             window_to = v_win.window_to,
             updated_by = private.uid()
       where id = v_sa.id;

      perform private.record_survey_schedule_event(
        v_sa.ship_id,
        'window_recomputed',
        p_cycle_id,
        v_sa.id,
        'Cycle recomputation',
        jsonb_build_object('due_date', v_sa.due_date, 'window_from', v_sa.window_from, 'window_to', v_sa.window_to),
        jsonb_build_object('due_date', v_win.due_date, 'window_from', v_win.window_from, 'window_to', v_win.window_to)
      );
      v_updated := v_updated + 1;
    end if;
  end loop;

  -- V3: One-way propagation ONLY (from HSSC master to dependent harmonised cycles)
  if p_include_harmonised is true and v_cycle.cycle_kind = 'hssc' then
    select coalesce(f.is_hssc, false)
      into v_flag_is_hssc
      from fleet.ship s
      join core.flag f on f.code = s.flag_code
     where s.id = v_cycle.ship_id;

    if v_flag_is_hssc is true then
      for v_linked in
        select id
          from fleet.survey_cycle
         where status = 'active'
           and harmonised_with_id = p_cycle_id
         order by id
           for update
      loop
        update fleet.survey_cycle
           set anniversary_month = v_cycle.anniversary_month,
               anniversary_day = v_cycle.anniversary_day,
               cycle_start_date = v_cycle.cycle_start_date,
               cycle_expiry_date = v_cycle.cycle_expiry_date,
               updated_by = private.uid()
         where id = v_linked.id;

        v_updated := v_updated + private.recompute_cycle_survey_windows(v_linked.id, false);
      end loop;
    end if;
  end if;

  return v_updated;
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

  -- 3. Certificate lines -> fleet.certificate
  for v_cl in
    select cl.*
      from survey.certificate_line cl
     where cl.job_id = v_job.id
       and cl.line_status = 'active'
       and cl.posted_report_id is null
     order by cl.created_at, cl.id
  loop
    if v_cl.action_code in ('I', 'RI') and v_cl.ref_certificate_id is null then
      insert into fleet.certificate (
        certificate_no, version, ship_id, org_id, certificate_template_code,
        status, issuing_society_code, cert_code, validity_type, category,
        internal_category, description, issue_date, expiry_date, extended_date,
        mlc_declaration_date, mlc_declaration_place, doc_administration,
        cert_document_id, draft_document_id, is_active, created_by, updated_by
      ) values (
        v_cl.certificate_no, v_cl.version, v_job.ship_id, v_job.org_id, v_cl.certificate_template_code,
        'V', 'MMS', v_cl.cert_code, v_cl.validity_type, v_cl.category,
        v_cl.internal_category, v_cl.description, coalesce(v_cl.issued_onboard_at::date, v_done_date),
        v_cl.expiry_date, v_cl.extended_date, v_cl.mlc_declaration_date,
        v_cl.mlc_declaration_place, v_cl.doc_administration,
        v_cl.cert_document_id, v_cl.draft_document_id, true, private.uid(), private.uid()
      ) returning id into v_new_cert_id;

      update survey.certificate_line
         set ref_certificate_id = v_new_cert_id,
             posted_report_id = p_job_report_id,
             updated_by = private.uid()
       where id = v_cl.id;

      v_posted_certs := v_posted_certs + 1;
      perform private.emit_event(
        'fleet.certificate.issued', 'success', 'certificate', v_new_cert_id, v_unit_id,
        format('Issued by released report rev %s', v_report.revision_no),
        jsonb_build_object('job_id', v_job.id, 'job_report_id', p_job_report_id, 'certificate_line_id', v_cl.id)
      );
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
         set posted_report_id = p_job_report_id,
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
  v_credited_breakdown := private.credit_ship_breakdown_items_for_job(v_job.id);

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

CREATE OR REPLACE FUNCTION release_quarantine_scan_claim(
    p_version_id uuid,
    p_reason text,
    p_expected_attempts integer
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  if p_expected_attempts is null then
    raise exception 'expected_attempts_required' using errcode = '22023';
  end if;

  update core.document_version
     set scan_status = case when scan_attempts >= 5 then 'error' else 'pending' end,
         scan_lease_expires_at = null
   where id = p_version_id
     and scan_status = 'scanning'
     and scan_attempts = p_expected_attempts;

  if found and p_reason is not null and btrim(p_reason) <> '' then
    perform private.emit_event(
      'core.document.scan_claim_released', 'failure', 'document_version', p_version_id, null, null,
      jsonb_build_object('reason', p_reason, 'scan_attempts', p_expected_attempts)
    );
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION resolve_survey_request_office(
    p_request_kind text,
    p_ship_id uuid,
    p_org_id uuid,
    p_office_unit_id uuid,
    p_port_code text,
    p_port_name text,
    p_role text
)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION shares_active_org(
    p_user_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from iam.org_membership m
     where m.user_id = p_user_id
       and m.revoked_at is null
       and m.valid @> now()
       and m.org_id = any (private.my_org_ids())
  );
$$;

CREATE OR REPLACE FUNCTION ship_breakdown_path(
    p_node_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  with recursive seed as (
    select n.id, n.parent_node_id, n.name, n.ship_id
      from fleet.ship_breakdown_node n
     where n.id = p_node_id
       and (
         (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
         or exists (
           select 1
             from fleet.ship_party sp
            where sp.ship_id = n.ship_id
              and sp.org_id = any (private.my_org_ids())
              and sp.valid @> now()
         )
       )
  ),
  ancestors as (
    select id, parent_node_id, name, 0 as step
      from seed
    union all
    select p.id, p.parent_node_id, p.name, a.step + 1
      from fleet.ship_breakdown_node p
      join ancestors a on p.id = a.parent_node_id
     where a.step < 32
  )
  select string_agg(name, ' › ' order by step desc)
    from ancestors;
$$;

CREATE OR REPLACE FUNCTION ship_esp_advisories(
    p_ship_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_advisories jsonb := '[]'::jsonb;
  v_rec record;
begin
  if not (
    (private.caller_role() like 'int_%' or private.caller_role() in ('postgres', 'mms_owner', 'worker'))
    or exists (
      select 1
        from fleet.ship_party sp
       where sp.ship_id = p_ship_id
         and sp.org_id = any (private.my_org_ids())
         and sp.valid @> now()
    )
  ) then
    return '[]'::jsonb;
  end if;

  for v_rec in
    with latest as (
      select distinct on (c.ship_breakdown_node_id)
        c.ship_breakdown_node_id,
        c.assessed_date,
        c.coating_condition,
        c.coating_type,
        c.corrosion_level
      from fleet.ship_breakdown_condition c
      where c.ship_id = p_ship_id
      order by c.ship_breakdown_node_id, c.assessed_date desc, c.created_at desc
    )
    select
      n.id as node_id,
      n.code,
      n.name,
      st.is_ballast,
      st.esp_relevant,
      l.assessed_date,
      l.coating_condition,
      l.coating_type,
      l.corrosion_level
    from fleet.ship_breakdown_node n
    join core.space_type st on st.code = n.space_type
    join latest l on l.ship_breakdown_node_id = n.id
    where n.ship_id = p_ship_id
      and n.status = 'active'
      and st.esp_relevant is true
      and (
        (st.is_ballast is true and (
          l.coating_condition in ('poor', 'not_coated')
          or l.coating_type in ('soft', 'semi_hard', 'none')
        ))
        or l.corrosion_level in ('substantial', 'excessive')
      )
    order by n.code
  loop
    v_advisories := v_advisories || jsonb_build_array(jsonb_build_object(
      'kind', 'esp_annual_examination_candidate',
      'nodeId', v_rec.node_id,
      'code', v_rec.code,
      'name', v_rec.name,
      'assessedDate', v_rec.assessed_date,
      'coatingCondition', v_rec.coating_condition,
      'corrosionLevel', v_rec.corrosion_level,
      'message', format(
        'ESP Advisory: %s (%s) has coating=%s, corrosion=%s (assessed %s) — consider annual internal examination.',
        v_rec.name,
        v_rec.code,
        coalesce(v_rec.coating_condition, 'n/a'),
        coalesce(v_rec.corrosion_level, 'n/a'),
        v_rec.assessed_date
      )
    ));
  end loop;

  return v_advisories;
end;
$$;

CREATE OR REPLACE FUNCTION shred_subject_key(
    p_subject_id uuid,
    p_reason text
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_status text;
  v_actor_id uuid := private.uid();
begin
  if private.caller_role() not in ('audit_sealer', 'worker', 'int_sysadmin', 'mms_owner', 'migrator', 'postgres') then
    raise exception 'shred_role_required' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'shred_reason_required' using errcode = '22023';
  end if;

  select key_status into v_status
  from audit_trail.crypto_shred_key
  where subject_id = p_subject_id
  for update;

  if not found then
    insert into audit_trail.crypto_shred_key (
      subject_id, key_status, algorithm, encrypted_key, key_fingerprint,
      created_at, shredded_at, shredded_by, shred_reason
    ) values (
      p_subject_id, 'shredded', 'AES-256-GCM',
      'SHREDDED_ZEROIZED_' || repeat('0', 64),
      'SHREDDED',
      clock_timestamp(),
      clock_timestamp(),
      v_actor_id,
      p_reason
    )
    on conflict (subject_id) do nothing;

    if found then
      perform private.emit_event(
        'privacy.crypto_shred.executed',
        'success',
        'data_subject',
        p_subject_id,
        null,
        p_reason,
        jsonb_build_object('subject_id', p_subject_id, 'reason', p_reason)
      );

      return true;
    end if;

    select key_status into v_status
    from audit_trail.crypto_shred_key
    where subject_id = p_subject_id
    for update;
  end if;

  if v_status = 'shredded' then
    return false;
  end if;

  update audit_trail.crypto_shred_key
  set key_status = 'shredded',
      encrypted_key = 'SHREDDED_ZEROIZED_' || repeat('0', 64),
      shredded_at = clock_timestamp(),
      shredded_by = v_actor_id,
      shred_reason = p_reason
  where subject_id = p_subject_id;

  perform private.emit_event(
    'privacy.crypto_shred.executed',
    'success',
    'data_subject',
    p_subject_id,
    null,
    p_reason,
    jsonb_build_object('subject_id', p_subject_id, 'reason', p_reason)
  );

  return true;
end;
$$;

CREATE OR REPLACE FUNCTION stamp()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
begin
  if tg_op = 'INSERT' then
    new.created_at := coalesce(new.created_at, now());
    if private.caller_role() like 'int_%' or private.caller_role() = 'ext_user' then
      new.created_by := coalesce(private.uid(), new.created_by);
    else
      new.created_by := coalesce(new.created_by, private.uid());
    end if;
    new.updated_at := now();
    new.updated_by := coalesce(private.uid(), new.updated_by);
    new.row_version := 1;
  elsif tg_op = 'UPDATE' then
    new.created_at := old.created_at;
    new.created_by := old.created_by;
    new.updated_at := now();
    new.updated_by := coalesce(private.uid(), old.updated_by);
    new.row_version := old.row_version + 1;
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION survey_request_triage_transition(
    p_id uuid,
    p_to_status text,
    p_event_code text,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION sync_notation_survey_schedules(
    p_ship_class_notation_id uuid,
    p_ship_id uuid,
    p_notation_id integer,
    p_effective_date date
)
RETURNS integer
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req record;
  v_due date;
  v_created integer := 0;
begin
  for v_req in
    select
      r.survey_catalog_id,
      r.period_months,
      sac.name as catalog_name,
      sac.certificate_type_code,
      sac.period,
      sac.window_before,
      sac.window_after,
      sac.is_periodical
    from core.class_notation_survey_requirement r
    join core.survey_audit_catalog sac on sac.id = r.survey_catalog_id
    where r.notation_id = p_notation_id
      and r.is_active is true
      and (r.period_months is not null or sac.is_periodical is true)
  loop
    if exists (
      select 1
        from fleet.survey_audit sa
       where sa.ship_id = p_ship_id
         and sa.ship_class_notation_id = p_ship_class_notation_id
         and sa.survey_catalog_id = v_req.survey_catalog_id
         and sa.is_active is true
    ) then
      continue;
    end if;

    if v_req.period_months is not null then
      v_due := (p_effective_date + make_interval(months => v_req.period_months))::date;
    elsif v_req.period is not null then
      v_due := (p_effective_date + v_req.period)::date;
    else
      v_due := (p_effective_date + interval '1 year')::date;
    end if;

    insert into fleet.survey_audit (
      ship_id,
      certificate_type_code,
      survey_catalog_id,
      ship_class_notation_id,
      survey_cycle_id,
      description,
      last_held_date,
      place_held,
      due_date,
      schedule_status,
      window_from,
      window_to,
      is_active
    ) values (
      p_ship_id,
      coalesce(v_req.certificate_type_code, 'CL'),
      v_req.survey_catalog_id,
      p_ship_class_notation_id,
      private.ensure_ship_survey_cycle(p_ship_id, null, v_req.survey_catalog_id, null, p_effective_date),
      left(v_req.catalog_name, 120),
      p_effective_date,
      'Notation Assignment',
      v_due,
      'B',
      case when v_req.window_before is not null then (v_due - v_req.window_before)::date else null end,
      case when v_req.window_after is not null then (v_due + v_req.window_after)::date else null end,
      true
    );

    v_created := v_created + 1;
  end loop;

  return v_created;
end;
$$;

CREATE OR REPLACE FUNCTION upload_mark_uploaded(
    p_upload_id uuid,
    p_sha256 bytea,
    p_byte_size bigint,
    p_mime_type text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_rows integer;
begin
  if not private.is_worker() and private.uid() is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;

  update core.upload
     set upload_state = 'uploaded',
         sha256 = p_sha256,
         byte_size = p_byte_size,
         mime_type = p_mime_type,
         updated_at = clock_timestamp(),
         updated_by = coalesce(private.uid(), updated_by)
   where id = p_upload_id
     and upload_state = 'prepared'
     and expires_at > clock_timestamp()
     and (private.is_worker() or created_by = private.uid());

  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'upload_not_found_or_invalid_state' using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION upload_mark_verdict(
    p_upload_id uuid,
    p_state text,
    p_engine text,
    p_threat text DEFAULT NULL,
    p_doc_version_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_current_state text;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;
  if p_state not in ('pending_scan', 'clean', 'infected', 'error', 'abandoned') then
    raise exception 'invalid_upload_verdict_state' using errcode = '22023';
  end if;

  select upload_state into v_current_state
    from core.upload
   where id = p_upload_id
     for update;

  if not found then
    raise exception 'upload_not_found' using errcode = '42501';
  end if;
  if v_current_state in ('clean', 'infected', 'abandoned') then
    raise exception 'upload_state_terminal: %', v_current_state using errcode = '22023';
  end if;
  if p_state in ('clean', 'infected') and not private.is_approved_scanner(p_engine) then
    raise exception 'unapproved_scanner_engine: %', coalesce(p_engine, '<null>') using errcode = '22023';
  end if;
  if v_current_state not in ('uploaded', 'finalizing', 'pending_scan', 'error') then
    raise exception 'upload_state_transition_invalid: % -> %', v_current_state, p_state using errcode = '22023';
  end if;

  update core.upload
     set upload_state = p_state,
         scanner_engine = p_engine,
         threat_name = p_threat,
         scanned_at = clock_timestamp(),
         finalize_lease_expires_at = null,
         document_version_id = case when p_state = 'clean' then p_doc_version_id else null end,
         updated_at = clock_timestamp(),
         updated_by = coalesce(private.uid(), updated_by)
   where id = p_upload_id;
end;
$$;

CREATE OR REPLACE FUNCTION upload_mark_verdict_by_path(
    p_quarantine_path text,
    p_state text,
    p_engine text,
    p_threat text DEFAULT NULL,
    p_doc_version_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_upload_id uuid;
begin
  if not private.is_worker_or_admin() then
    raise exception 'worker_or_admin_role_required' using errcode = '42501';
  end if;

  select id into v_upload_id
    from core.upload
   where quarantine_path = p_quarantine_path
     and upload_state in ('uploaded', 'finalizing', 'pending_scan', 'error');

  if v_upload_id is null then
    return;
  end if;

  perform private.upload_mark_verdict(
    v_upload_id, p_state, p_engine, p_threat, p_doc_version_id
  );
end;
$$;

CREATE OR REPLACE FUNCTION upload_prepare(
    p_upload_id uuid,
    p_entity_type text,
    p_entity_id uuid,
    p_doc_type text,
    p_file_name text,
    p_quarantine_path text,
    p_expires_at timestamptz,
    p_created_by uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_actor uuid;
  v_role text;
  v_req survey.survey_request;
  v_job survey.job;
begin
  if p_quarantine_path is null
     or p_quarantine_path !~ '^quarantine/[A-Za-z0-9._/-]+$'
     or position('..' in p_quarantine_path) > 0 then
    raise exception 'invalid_quarantine_path' using errcode = '22023';
  end if;

  if not private.is_worker() then
    v_actor := private.uid();
    if v_actor is null then
      raise exception 'authentication_required' using errcode = '42501';
    end if;
    v_role := private.active_role();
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
      if v_req.status in ('rejected', 'cancelled') then
        raise exception 'invalid_state: cannot attach document to % request', v_req.status using errcode = '22023';
      end if;
    elsif p_entity_type = 'survey_job' then
      select * into v_job from survey.job where id = p_entity_id;
      if not found then
        raise exception 'job_not_found' using errcode = 'P0002';
      end if;
      if v_role in ('ext_user', 'int_viewer', 'int_compliance') then
        raise exception 'insufficient_privilege' using errcode = '42501';
      elsif v_role <> 'int_sysadmin' then
        if not (
          v_job.office_unit_id = any (private.my_handling_offices())
          or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
        ) then
          perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
        end if;
      end if;
      if v_job.job_status in ('completed', 'cancelled', 'rejected') then
        raise exception 'invalid_state: cannot attach document to % job', v_job.job_status using errcode = '22023';
      end if;
    else
      raise exception 'unsupported_entity_type: %', p_entity_type using errcode = '22023';
    end if;
    -- SEC-06 / F-03: serialize per-user quota reservations and count all
    -- nonterminal uploads that can occupy quarantine storage.
    perform pg_advisory_xact_lock(hashtextextended('upload_prepare:' || v_actor::text, 0));
    if (
      select count(*)
        from core.upload u
       where u.created_by = v_actor
         and (
           (u.upload_state = 'prepared' and u.expires_at > now())
           or u.upload_state in ('uploaded', 'finalizing', 'pending_scan', 'error')
         )
    ) >= 20 then
      raise exception 'too_many_pending_uploads' using errcode = '54000';
    end if;
  else
    v_actor := coalesce(p_created_by, private.uid());
  end if;

  insert into core.upload (
    id, entity_type, entity_id, doc_type, file_name, quarantine_path,
    upload_state, expires_at, created_by
  ) values (
    p_upload_id, p_entity_type, p_entity_id, p_doc_type, p_file_name, p_quarantine_path,
    'prepared', least(p_expires_at, now() + interval '1 hour'), v_actor
  );
end;
$$;

CREATE OR REPLACE FUNCTION user_active_grade(
    p_user_id uuid
)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
   where sp.user_id = p_user_id
     and sp.valid @> now()
   order by jt.grade desc
   limit 1;
$$;

CREATE OR REPLACE FUNCTION user_directory_grade(
    p_user_id uuid
)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.active_role() = 'int_hr' then t.grade
    when p_user_id = private.uid() then t.grade
    when p_user_id in (select private.my_reports()) then t.grade
    else null
  end
  from iam.staff_position p
  join iam.job_title t on t.code = p.job_title_code
  where p.user_id = p_user_id
    and p.valid @> now()
  order by upper(p.valid) nulls last
  limit 1;
$$;

CREATE OR REPLACE FUNCTION user_directory_line_manager(
    p_user_id uuid
)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when private.is_internal_caller() then p.line_manager_id
    else null
  end
  from iam.staff_position p
  where p.user_id = p_user_id
    and p.valid @> now()
  order by upper(p.valid) nulls last
  limit 1;
$$;

CREATE OR REPLACE FUNCTION user_display_name(
    p_user_id uuid
)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select case
    when p_user_id is null or private.active_role() = 'ext_user' then null
    else (select u.display_name from iam.app_user u where u.id = p_user_id)
  end;
$$;

CREATE OR REPLACE FUNCTION user_has_active_qualification(
    p_user_id uuid,
    p_action_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.staff_qualification sq
      join qual.qualification_action qa on qa.qualification_code = sq.qualification_code
     where sq.user_id = p_user_id
       and qa.action_code = p_action_code
       and sq.revoked_at is null
       and sq.status = 'active'
       and sq.valid @> now()
  );
$$;

CREATE OR REPLACE FUNCTION assert_notation_qualification(
    p_user_id uuid,
    p_notation_id integer
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_req_qual text;
begin
  select cn.required_qualification_code
    into v_req_qual
    from core.class_notation cn
   where cn.id = p_notation_id;

  if v_req_qual is null or btrim(v_req_qual) = '' then
    return;
  end if;

  -- Check active staff_qualification matching the qualification code directly
  -- or via qual.qualification_action.
  if not exists (
    select 1
      from qual.staff_qualification sq
     where sq.user_id = p_user_id
       and sq.qualification_code = v_req_qual
       and sq.revoked_at is null
       and sq.status = 'active'
       and sq.valid @> now()
  ) and not private.user_has_active_qualification(p_user_id, v_req_qual) then
    raise exception 'missing_notation_qualification:%', v_req_qual using errcode = '42501';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION report_requires_countersign(
    p_job_report_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_wf core.report_workflow_type;
  v_has_release boolean := false;
begin
  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;

  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;

  if v_wf.countersign_policy = 'never' then
    return false;
  elsif v_wf.countersign_policy = 'always' then
    return true;
  else
    -- 'if_lead_lacks_release'
    v_has_release := private.user_has_active_qualification(v_report.prepared_by, v_wf.release_action_code);
    return not v_has_release;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION user_has_flag_authorization(
    p_user_id uuid,
    p_flag_code text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select exists (
    select 1
      from qual.flag_authorization fa
     where fa.user_id = p_user_id
       and fa.flag_code = upper(trim(p_flag_code))
       and fa.status = 'active'
       and fa.revoked_at is null
       and fa.valid @> now()
  ) or exists (
    select 1
      from qual.staff_qualification sq
     where sq.user_id = p_user_id
       and sq.status = 'active'
       and sq.revoked_at is null
       and sq.valid @> now()
       and upper(trim(p_flag_code)) = any (sq.flag_codes)
  );
$$;

CREATE OR REPLACE FUNCTION user_has_overdue_monitoring(
    p_user_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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

CREATE OR REPLACE FUNCTION assert_job_assignee_eligible(
    p_job_type text,
    p_user_id uuid,
    p_role_slot text,
    p_lead_grade integer DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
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
     and p_job_type in ('survey', 'newbuilding', 'audit', 'pac')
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

  elsif p_job_type = 'pac' then
    if coalesce(v_family, '') not in ('plan', 'mts', 'survey') and not v_has_surveyor_role then
      raise exception 'ineligible_job_family' using errcode = '42501';
    end if;
    if (p_role_slot = 'reviewer' or coalesce(v_grade, 2) >= 2)
       and not private.user_has_active_qualification(p_user_id, 'plan.drawing.approve') then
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

CREATE OR REPLACE FUNCTION validate_condition_definition(
    p_condition_type text,
    p_condition_operator text,
    p_condition_value text
)
RETURNS void
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_type text := btrim(coalesce(p_condition_type, ''));
  v_op text := coalesce(nullif(btrim(p_condition_operator), ''), 'eq');
  v_val text := btrim(coalesce(p_condition_value, ''));
  v_num numeric;
  v_dt date;
begin
  if v_type not in (
    'vessel_type_iacs', 'vessel_type_mms', 'gt_gte', 'gt_lt',
    'length_gte', 'length_lt', 'keel_laid_on_or_after', 'keel_laid_before',
    'flag_code', 'notation_code', 'space_type', 'equipment_type'
  ) then
    raise exception 'invalid_condition_type: %', v_type using errcode = '22023';
  end if;

  if v_op not in ('eq', 'neq', 'in', 'not_in') then
    raise exception 'invalid_condition_operator: %', v_op using errcode = '22023';
  end if;

  if v_val = '' then
    raise exception 'condition_value_required' using errcode = '22023';
  end if;

  if v_type in ('gt_gte', 'gt_lt', 'length_gte', 'length_lt') then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_condition_numeric_value: % requires a numeric threshold', v_type using errcode = '22023';
    end;
    if v_num < 0 then
      raise exception 'invalid_condition_numeric_value: threshold must be non-negative' using errcode = '22023';
    end if;
  elsif v_type in ('keel_laid_on_or_after', 'keel_laid_before') then
    begin
      v_dt := v_val::date;
    exception when others then
      raise exception 'invalid_condition_date_value: % requires a YYYY-MM-DD date', v_type using errcode = '22023';
    end;
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION validate_notation_parameters(
    p_notation_id integer,
    p_parameter_values jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_is_param boolean;
  v_input jsonb := coalesce(p_parameter_values, '{}'::jsonb);
  v_norm jsonb := '{}'::jsonb;
  v_param record;
  v_raw text;
  v_num numeric;
  v_key text;
begin
  select cn.is_parameterized
    into v_is_param
    from core.class_notation cn
   where cn.id = p_notation_id;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if jsonb_typeof(v_input) <> 'object' then
    raise exception 'invalid_parameter_values' using errcode = '22023';
  end if;

  if not v_is_param then
    if v_input <> '{}'::jsonb then
      raise exception 'notation_not_parameterized' using errcode = '22023';
    end if;
    return null;
  end if;

  -- Reject unknown parameter keys
  for v_key in select jsonb_object_keys(v_input)
  loop
    if not exists (
      select 1
        from core.class_notation_parameter p
       where p.notation_id = p_notation_id
         and p.param_key = v_key
    ) then
      raise exception 'unknown_notation_parameter:%', v_key using errcode = '22023';
    end if;
  end loop;

  for v_param in
    select *
      from core.class_notation_parameter p
     where p.notation_id = p_notation_id
     order by p.display_order, p.id
  loop
    if v_input ? v_param.param_key and jsonb_typeof(v_input -> v_param.param_key) <> 'null' then
      v_raw := btrim(v_input ->> v_param.param_key);
    else
      v_raw := v_param.default_value;
    end if;

    if v_raw is null or v_raw = '' then
      if v_param.is_required then
        raise exception 'missing_required_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      continue;
    end if;

    if v_param.data_type = 'integer' then
      if v_raw !~ '^-?[0-9]+$' then
        raise exception 'invalid_integer_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_num := v_raw::numeric;
      if v_param.min_value is not null and v_num < v_param.min_value then
        raise exception 'parameter_below_min:%', v_param.param_key using errcode = '22023';
      end if;
      if v_param.max_value is not null and v_num > v_param.max_value then
        raise exception 'parameter_above_max:%', v_param.param_key using errcode = '22023';
      end if;
    elsif v_param.data_type = 'decimal' then
      if v_raw !~ '^-?[0-9]+(\.[0-9]+)?$' then
        raise exception 'invalid_decimal_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_num := v_raw::numeric;
      if v_param.min_value is not null and v_num < v_param.min_value then
        raise exception 'parameter_below_min:%', v_param.param_key using errcode = '22023';
      end if;
      if v_param.max_value is not null and v_num > v_param.max_value then
        raise exception 'parameter_above_max:%', v_param.param_key using errcode = '22023';
      end if;
    elsif v_param.data_type = 'boolean' then
      if lower(v_raw) not in ('true', 'false') then
        raise exception 'invalid_boolean_parameter:%', v_param.param_key using errcode = '22023';
      end if;
      v_raw := lower(v_raw);
    elsif v_param.data_type = 'date' then
      begin
        perform v_raw::date;
      exception when others then
        raise exception 'invalid_date_parameter:%', v_param.param_key using errcode = '22023';
      end;
    elsif v_param.data_type = 'selection' then
      if v_param.allowed_values is not null and not (v_raw = any(v_param.allowed_values)) then
        raise exception 'invalid_selection_parameter:%', v_param.param_key using errcode = '22023';
      end if;
    end if;

    if v_param.regex_pattern is not null and v_raw !~ v_param.regex_pattern then
      raise exception 'parameter_pattern_mismatch:%', v_param.param_key using errcode = '22023';
    end if;

    v_norm := v_norm || jsonb_build_object(v_param.param_key, v_raw);
  end loop;

  return v_norm;
end;
$$;

CREATE OR REPLACE FUNCTION validate_particular_value(
    p_data_type text,
    p_selection_options jsonb,
    p_value text
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_trimmed text;
  v_num numeric;
  v_dt date;
  v_ts timestamptz;
  v_allowed boolean;
begin
  if p_value is null then
    return null;
  end if;
  v_trimmed := btrim(p_value);
  if v_trimmed = '' then
    return null;
  end if;

  if p_data_type = 'integer' then
    if v_trimmed !~ '^-?[0-9]+$' then
      raise exception 'invalid_particular_integer: expected integer value' using errcode = '22023';
    end if;
  elsif p_data_type = 'decimal' then
    begin
      v_num := v_trimmed::numeric;
    exception when others then
      raise exception 'invalid_particular_decimal: expected numeric value' using errcode = '22023';
    end;
  elsif p_data_type = 'boolean' then
    if lower(v_trimmed) in ('true', 'yes', '1') then
      v_trimmed := 'true';
    elsif lower(v_trimmed) in ('false', 'no', '0') then
      v_trimmed := 'false';
    else
      raise exception 'invalid_particular_boolean: expected true/false' using errcode = '22023';
    end if;
  elsif p_data_type = 'date' then
    begin
      v_dt := v_trimmed::date;
    exception when others then
      raise exception 'invalid_particular_date: expected YYYY-MM-DD' using errcode = '22023';
    end;
  elsif p_data_type = 'datetime' then
    begin
      v_ts := v_trimmed::timestamptz;
    exception when others then
      raise exception 'invalid_particular_datetime: expected ISO timestamp' using errcode = '22023';
    end;
  elsif p_data_type = 'selection' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    select exists (
      select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = v_trimmed
    ) into v_allowed;
    if not v_allowed then
      raise exception 'invalid_particular_option: value not in selection_options' using errcode = '22023';
    end if;
  elsif p_data_type = 'multi_select' and p_selection_options is not null and jsonb_typeof(p_selection_options) = 'array' then
    if exists (
      select 1
        from unnest(string_to_array(v_trimmed, ',')) as tok
       where btrim(tok) <> ''
         and not exists (
           select 1 from jsonb_array_elements_text(p_selection_options) opt where opt = btrim(tok)
         )
    ) then
      raise exception 'invalid_particular_option: one or more values not in selection_options' using errcode = '22023';
    end if;
  end if;

  return v_trimmed;
end;
$$;

CREATE OR REPLACE FUNCTION validate_particular_value(
    p_attr_key text,
    p_data_type text,
    p_options jsonb,
    p_value text
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
declare
  v_val text := nullif(btrim(coalesce(p_value, '')), '');
  v_num numeric;
  v_date date;
  v_item text;
  v_allowed text[];
begin
  if v_val is null then
    return null;
  end if;

  if p_data_type = 'integer' then
    if v_val !~ '^-?[0-9]+$' then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected integer for %s', p_attr_key);
    end if;
  elsif p_data_type = 'decimal' then
    begin
      v_num := v_val::numeric;
    exception when others then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected decimal number for %s', p_attr_key);
    end;
  elsif p_data_type = 'boolean' then
    if lower(v_val) not in ('true', 'false', 'yes', 'no', '1', '0') then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected boolean for %s', p_attr_key);
    end if;
    v_val := case when lower(v_val) in ('true', 'yes', '1') then 'true' else 'false' end;
  elsif p_data_type = 'date' then
    begin
      v_date := v_val::date;
      v_val := to_char(v_date, 'YYYY-MM-DD');
    exception when others then
      raise exception 'invalid_particular_value:%', p_attr_key
        using errcode = '22023', detail = format('Expected YYYY-MM-DD date for %s', p_attr_key);
    end;
  elsif p_data_type = 'selection' then
    if p_options is not null and jsonb_typeof(p_options) = 'array' and jsonb_array_length(p_options) > 0 then
      select array_agg(elem)
        into v_allowed
        from jsonb_array_elements_text(p_options) as elem;
      if not (v_val = any(v_allowed)) then
        raise exception 'invalid_particular_value:%', p_attr_key
          using errcode = '22023', detail = format('Value "%s" is not in allowed options for %s', v_val, p_attr_key);
      end if;
    end if;
  elsif p_data_type = 'multi_select' then
    if p_options is not null and jsonb_typeof(p_options) = 'array' and jsonb_array_length(p_options) > 0 then
      select array_agg(elem)
        into v_allowed
        from jsonb_array_elements_text(p_options) as elem;
      foreach v_item in array string_to_array(v_val, ',') loop
        v_item := btrim(v_item);
        if v_item <> '' and not (v_item = any(v_allowed)) then
          raise exception 'invalid_particular_value:%', p_attr_key
            using errcode = '22023', detail = format('Value "%s" is not in allowed options for %s', v_item, p_attr_key);
        end if;
      end loop;
    end if;
  end if;

  return v_val;
end;
$$;

CREATE OR REPLACE FUNCTION validate_ship_notation_addition(
    p_ship_id uuid,
    p_notation_id integer,
    p_exclude_ship_notation_id uuid DEFAULT NULL,
    p_check_requires boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_ship record;
  v_not record;
  v_grp record;
  v_current_count integer;
  v_conflict_code text;
  v_missing_req text;
begin
  select s.id, s.classed_by, s.dual_class, s.type_mms
    into v_ship
    from fleet.ship s
   where s.id = p_ship_id;

  if not found then
    raise exception 'ship_not_found' using errcode = 'P0002';
  end if;

  select cn.id, cn.group_id, cn.notation_code, cn.is_active, cn.superseded_by
    into v_not
    from core.class_notation cn
   where cn.id = p_notation_id;

  if not found then
    raise exception 'notation_not_found' using errcode = 'P0002';
  end if;

  if not v_not.is_active then
    raise exception 'notation_inactive' using errcode = '22023';
  end if;

  if v_not.superseded_by is not null then
    raise exception 'notation_superseded' using errcode = '22023';
  end if;

  -- Ship type applicability: if rows exist in core.class_notation_ship_type,
  -- the ship's type_mms must be in that set.
  if exists (
    select 1 from core.class_notation_ship_type st where st.notation_id = p_notation_id
  ) then
    if not exists (
      select 1
        from core.class_notation_ship_type st
       where st.notation_id = p_notation_id
         and st.vessel_type_code = v_ship.type_mms
    ) then
      raise exception 'notation_ship_type_not_applicable' using errcode = '22023';
    end if;
  end if;

  -- Group max_notations cardinality check
  select ng.id, ng.group_code, ng.max_notations
    into v_grp
    from core.notation_group ng
   where ng.id = v_not.group_id;

  if v_grp.max_notations is not null then
    select count(*)
      into v_current_count
      from fleet.ship_class_notation scn
      join core.class_notation cn on cn.id = scn.notation_id
     where scn.ship_id = p_ship_id
       and scn.is_current is true
       and cn.group_id = v_not.group_id
       and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id);

    if v_current_count >= v_grp.max_notations then
      raise exception 'notation_group_max_exceeded:%', v_grp.group_code using errcode = '22023';
    end if;
  end if;

  -- Incompatibility check (symmetric: either direction in core.notation_compatibility)
  select cn_other.notation_code
    into v_conflict_code
    from fleet.ship_class_notation scn
    join core.class_notation cn_other on cn_other.id = scn.notation_id
    join core.notation_compatibility nc
      on nc.is_active is true
     and nc.compatibility_type = 'incompatible'
     and (
       (nc.notation_id = p_notation_id and nc.related_notation_id = scn.notation_id)
       or (nc.related_notation_id = p_notation_id and nc.notation_id = scn.notation_id)
     )
   where scn.ship_id = p_ship_id
     and scn.is_current is true
     and (p_exclude_ship_notation_id is null or scn.id <> p_exclude_ship_notation_id)
   limit 1;

  if v_conflict_code is not null then
    raise exception 'notation_incompatible_with:%', v_conflict_code using errcode = '22023';
  end if;

  -- Prerequisite ('requires') check on activation
  if p_check_requires then
    select cn_req.notation_code
      into v_missing_req
      from core.notation_compatibility nc
      join core.class_notation cn_req on cn_req.id = nc.related_notation_id
     where nc.notation_id = p_notation_id
       and nc.compatibility_type = 'requires'
       and nc.is_active is true
       and not exists (
         select 1
           from fleet.ship_class_notation scn
          where scn.ship_id = p_ship_id
            and scn.notation_id = nc.related_notation_id
            and scn.status = 'active'
       )
     limit 1;

    if v_missing_req is not null then
      raise exception 'notation_missing_prerequisite:%', v_missing_req using errcode = '22023';
    end if;
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION active_role() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION after_approval_checklist_issues(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION anniversary_in_year(p_month smallint, p_day smallint, p_year integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION app_user_revoke_sessions() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_authority(p_action_code text, p_amount numeric) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_capability(p_action_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_checklist_editable(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_in_scope(p_unit_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_job_assignee_eligible(p_job_type text, p_user_id uuid, p_role_slot text, p_lead_grade integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_job_competence(p_job_id uuid, p_user_id uuid, p_assignment_role text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_job_scope_editable(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_not_break_glass(p_action_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_notation_qualification(p_user_id uuid, p_notation_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_release_sod(p_job_id uuid, p_lead_user_id uuid, p_reviewer_user_id uuid, p_prepared_by uuid, p_countersigned_by uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_report_complete(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_report_editable(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_report_reporting_editable(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_role_eligible(p_user_id uuid, p_db_role text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_role_in(p_allowed text[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_ship_in_scope(p_responsible_office_unit_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_sysadmin() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_template_version_draft() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION assert_valid_ship_document(p_document_id uuid, p_ship_id uuid, p_org_id uuid, p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_capture() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_no_truncate() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_redact(p_schema text, p_table text, p_row jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION audit_source() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_diff(p_ship_id uuid, p_new_template_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_immutable() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION breakdown_template_node_tree_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION caller_role() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION can_read_document(p_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION can_read_job(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION certificate_endorsement_slot_error(p_job_id uuid, p_certificate_line_id uuid, p_ref_certificate_id uuid, p_action_code text, p_endorsement_kind text, p_anniversary_index smallint) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION change_log_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION checklist_insert_entry_with_particulars(p_job_id uuid, p_survey_line_id uuid, p_job_checklist_id uuid, p_survey_audit_id uuid, p_item_id integer, p_ship_breakdown_node_id uuid, p_sec_code text, p_sec_number text, p_sec_title text, p_item_code text, p_item_content text, p_reg_reference text, p_is_mandatory boolean, p_completion_stage text, p_sort_order integer, p_is_applicable boolean, p_applicable_reason text, p_last_cycle_close_at timestamp with time zone, p_allow_carry_forward boolean, p_source_template_code text, p_scope_origin text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION claim(p_claim text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION claim_quarantine_scan(p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION claims() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION clone_ship_breakdown(p_target_ship_id uuid, p_source_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION credit_ship_breakdown_items_for_job(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION crypto_shred_key_guard() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION deprovision_staff_user(p_user_id uuid, p_reason text, p_details jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION document_latest_version_clean(p_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb, p_expected_attempts integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION emit_event(p_event_type text, p_outcome text, p_subject_type text, p_subject_id uuid, p_scope_unit_id uuid, p_reason text, p_detail jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION enforce_upload_approved_scanner() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ensure_ship_survey_cycle(p_ship_id uuid, p_certificate_id uuid, p_catalog_id integer, p_expiry_date date, p_last_held_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_apply_metadata(p_user_id uuid, p_display_name text, p_email text, p_entra_manager_oid uuid, p_auto_sync_intra_unit_manager boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_cursor_get(p_tenant_id uuid, p_sync_kind text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_cursor_set(p_tenant_id uuid, p_sync_kind text, p_delta_link text, p_run_id bigint) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_list_staff() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION entra_sync_seed_staff(p_tenant_id uuid, p_object_id uuid, p_email text, p_display_name text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION evaluate_condition_clause(p_ship_id uuid, p_type_iacs text, p_type_mms text, p_gross_tonnage numeric, p_keel_laid_date date, p_eff_flag text, p_eff_len numeric, p_condition_type text, p_condition_operator text, p_condition_value text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION evaluate_item_applicability(p_item_id integer, p_ship_id uuid, p_target_flag_code text, p_host_section_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ext_can_read_ship(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION finding_comment_apply_close(p_finding_id uuid, p_closing_job_id uuid, p_reason text, p_evidence_doc_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_class_certificates_reissue(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION forwarder_watermark_monotonic() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION get_quarantine_scan_target(p_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION infer_cycle_kind(p_cert_code text, p_catalog_code text, p_item_kind text, p_flag_is_hssc boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION infer_obligation_kind(p_catalog_code text, p_type_code text, p_item_kind text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION instantiate_breakdown(p_ship_id uuid, p_template_id integer, p_quantities jsonb, p_excluded_template_node_ids integer[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_approved_scanner(p_engine text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_emergency() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_internal_caller() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_sysadmin() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_worker() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION is_worker_or_admin() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_begin(p_job_id uuid, p_lease_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_claim(p_limit integer, p_lease_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_complete(p_job_id uuid, p_status text, p_error text, p_error_class text, p_retry_delay_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_heartbeat(p_job_id uuid, p_extend_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_heartbeat_batch(p_job_ids uuid[], p_extend_seconds integer, p_worker_id text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_missing_competence_cells(p_job_id uuid, p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_participant_sod_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_poll(p_limit integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_review_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_reviewer_sod_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION list_pending_quarantine_scans(p_limit integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_admin_org_ids() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_handling_offices() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_offices() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_org_ids() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_position() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_reports() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_scope() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_units() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION my_writable_org_ids() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION next_certificate_no() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION normalize_additional_emails(p_emails text[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION notation_event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_name(p_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_path_cascade() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION org_unit_tree_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION post_released_report(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION pre_request() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION quarantine_sweep_expired(p_retention_interval interval) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION recompute_breakdown_subtree_depth(p_root_node_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION recompute_cycle_survey_windows(p_cycle_id uuid, p_include_harmonised boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION reconciliation_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION record_entra_sync_run(p_status text, p_users_checked integer, p_users_deprovisioned integer, p_deprovisioned_user_ids uuid[], p_error_message text, p_detail jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION record_malware_scan_run(p_file_name text, p_sha256 bytea, p_byte_size bigint, p_scanner_engine text, p_status text, p_threat_name text, p_quarantine_path text, p_promoted_path text, p_scanned_by text, p_detail jsonb, p_version_id uuid, p_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION record_survey_schedule_event(p_ship_id uuid, p_event_type text, p_survey_cycle_id uuid, p_survey_audit_id uuid, p_legal_basis text, p_before_values jsonb, p_after_values jsonb, p_job_id uuid, p_job_report_id uuid, p_authorisation_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION renew_quarantine_scan_lease(p_version_id uuid, p_expected_attempts integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION renewal_new_expiry(p_done_date date, p_cycle_expiry_date date, p_dispensation_i_14_g boolean, p_obligation_kind text, p_certificate_type_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_build_snapshot(p_job_id uuid, p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_completeness_issues(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_content_hash(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION report_requires_countersign(p_job_report_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_checklist_version_items(p_template_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_job_handling_unit(p_job_type text, p_office_unit_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_report_workflow_type(p_job_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION resolve_survey_request_office(p_request_kind text, p_ship_id uuid, p_org_id uuid, p_office_unit_id uuid, p_port_code text, p_port_name text, p_role text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION retention_purge_run_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION role_assignment_sod() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION scan_claim_lease() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION seal_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION seal_chain_guard() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION seed_node_survey_items(p_ship_id uuid, p_node_id uuid, p_template_node_id integer, p_base_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION set_change_context(p_reason text, p_on_behalf_of uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_node_tree_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION stamp() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_office_check() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_request_triage_transition(p_id uuid, p_to_status text, p_event_code text, p_reason text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_schedule_event_append_only() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION survey_window(p_cycle_id uuid, p_obligation_kind text, p_anniversary_index smallint, p_last_completed_date date, p_catalog_id integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION sync_notation_survey_schedules(p_ship_class_notation_id uuid, p_ship_id uuid, p_notation_id integer, p_effective_date date) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION uid() FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_verdict(p_upload_id uuid, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_active_grade(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_display_name(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_has_active_qualification(p_user_id uuid, p_action_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_has_flag_authorization(p_user_id uuid, p_flag_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_has_overdue_monitoring(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_condition_definition(p_condition_type text, p_condition_operator text, p_condition_value text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_notation_parameters(p_notation_id integer, p_parameter_values jsonb) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_particular_value(p_attr_key text, p_data_type text, p_options jsonb, p_value text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_particular_value(p_data_type text, p_selection_options jsonb, p_value text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION validate_ship_notation_addition(p_ship_id uuid, p_notation_id integer, p_exclude_ship_notation_id uuid, p_check_requires boolean) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION active_role() TO ext_user;

GRANT EXECUTE ON FUNCTION active_role() TO int_auditor;

GRANT EXECUTE ON FUNCTION active_role() TO int_compliance;

GRANT EXECUTE ON FUNCTION active_role() TO int_coordinator;

GRANT EXECUTE ON FUNCTION active_role() TO int_finance;

GRANT EXECUTE ON FUNCTION active_role() TO int_hr;

GRANT EXECUTE ON FUNCTION active_role() TO int_manager;

GRANT EXECUTE ON FUNCTION active_role() TO int_surveyor;

GRANT EXECUTE ON FUNCTION active_role() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION active_role() TO int_training;

GRANT EXECUTE ON FUNCTION active_role() TO int_viewer;

GRANT EXECUTE ON FUNCTION active_role() TO web_anon;

GRANT EXECUTE ON FUNCTION active_role() TO worker;

GRANT EXECUTE ON FUNCTION caller_role() TO ext_user;

GRANT EXECUTE ON FUNCTION caller_role() TO int_auditor;

GRANT EXECUTE ON FUNCTION caller_role() TO int_compliance;

GRANT EXECUTE ON FUNCTION caller_role() TO int_coordinator;

GRANT EXECUTE ON FUNCTION caller_role() TO int_finance;

GRANT EXECUTE ON FUNCTION caller_role() TO int_hr;

GRANT EXECUTE ON FUNCTION caller_role() TO int_manager;

GRANT EXECUTE ON FUNCTION caller_role() TO int_surveyor;

GRANT EXECUTE ON FUNCTION caller_role() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION caller_role() TO int_training;

GRANT EXECUTE ON FUNCTION caller_role() TO int_viewer;

GRANT EXECUTE ON FUNCTION caller_role() TO web_anon;

GRANT EXECUTE ON FUNCTION caller_role() TO worker;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION can_read_document(p_document_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION can_read_job(p_job_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO ext_user;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_auditor;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_compliance;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_finance;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_hr;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_manager;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_training;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO int_viewer;

GRANT EXECUTE ON FUNCTION claim(p_claim text) TO web_anon;

GRANT EXECUTE ON FUNCTION claim_quarantine_scan(p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION claim_quarantine_scan(p_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION claims() TO ext_user;

GRANT EXECUTE ON FUNCTION claims() TO int_auditor;

GRANT EXECUTE ON FUNCTION claims() TO int_compliance;

GRANT EXECUTE ON FUNCTION claims() TO int_coordinator;

GRANT EXECUTE ON FUNCTION claims() TO int_finance;

GRANT EXECUTE ON FUNCTION claims() TO int_hr;

GRANT EXECUTE ON FUNCTION claims() TO int_manager;

GRANT EXECUTE ON FUNCTION claims() TO int_surveyor;

GRANT EXECUTE ON FUNCTION claims() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION claims() TO int_training;

GRANT EXECUTE ON FUNCTION claims() TO int_viewer;

GRANT EXECUTE ON FUNCTION claims() TO web_anon;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION compose_ship_class_string(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION deprovision_staff_user(p_user_id uuid, p_reason text, p_details jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION deprovision_staff_user(p_user_id uuid, p_reason text, p_details jsonb) TO worker;

GRANT EXECUTE ON FUNCTION document_version_record_scan(p_version_id uuid, p_status text, p_scanner_engine text, p_threat_name text, p_promoted_path text, p_detail jsonb, p_expected_attempts integer) TO worker;

GRANT EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) TO audit_sealer;

GRANT EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) TO auth_gateway;

GRANT EXECUTE ON FUNCTION enqueue_security_alert(p_alert_type text, p_severity text, p_source text, p_message text, p_details jsonb) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_apply_metadata(p_user_id uuid, p_display_name text, p_email text, p_entra_manager_oid uuid, p_auto_sync_intra_unit_manager boolean) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_apply_metadata(p_user_id uuid, p_display_name text, p_email text, p_entra_manager_oid uuid, p_auto_sync_intra_unit_manager boolean) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_get(p_tenant_id uuid, p_sync_kind text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_get(p_tenant_id uuid, p_sync_kind text) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_set(p_tenant_id uuid, p_sync_kind text, p_delta_link text, p_run_id bigint) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_cursor_set(p_tenant_id uuid, p_sync_kind text, p_delta_link text, p_run_id bigint) TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_list_staff() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_list_staff() TO worker;

GRANT EXECUTE ON FUNCTION entra_sync_seed_staff(p_tenant_id uuid, p_object_id uuid, p_email text, p_display_name text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION entra_sync_seed_staff(p_tenant_id uuid, p_object_id uuid, p_email text, p_display_name text) TO worker;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION explain_authority(p_action_code text, p_amount numeric, p_unit_id uuid, p_record_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ext_can_read_ship(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION get_quarantine_scan_target(p_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION get_quarantine_scan_target(p_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION is_approved_scanner(p_engine text) TO worker;

GRANT EXECUTE ON FUNCTION is_emergency() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_emergency() TO mms_emergency;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_auditor;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_compliance;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_finance;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_hr;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_manager;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_training;

GRANT EXECUTE ON FUNCTION is_internal_caller() TO int_viewer;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_auditor;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_compliance;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_finance;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_hr;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_manager;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_training;

GRANT EXECUTE ON FUNCTION is_sysadmin() TO int_viewer;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO ext_user;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_auditor;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_compliance;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_finance;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_hr;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_manager;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_training;

GRANT EXECUTE ON FUNCTION is_valid_imo_number(p_imo text) TO int_viewer;

GRANT EXECUTE ON FUNCTION is_worker() TO ext_user;

GRANT EXECUTE ON FUNCTION is_worker() TO int_auditor;

GRANT EXECUTE ON FUNCTION is_worker() TO int_compliance;

GRANT EXECUTE ON FUNCTION is_worker() TO int_coordinator;

GRANT EXECUTE ON FUNCTION is_worker() TO int_finance;

GRANT EXECUTE ON FUNCTION is_worker() TO int_hr;

GRANT EXECUTE ON FUNCTION is_worker() TO int_manager;

GRANT EXECUTE ON FUNCTION is_worker() TO int_surveyor;

GRANT EXECUTE ON FUNCTION is_worker() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_worker() TO int_training;

GRANT EXECUTE ON FUNCTION is_worker() TO int_viewer;

GRANT EXECUTE ON FUNCTION is_worker() TO web_anon;

GRANT EXECUTE ON FUNCTION is_worker() TO worker;

GRANT EXECUTE ON FUNCTION is_worker_or_admin() TO int_hr;

GRANT EXECUTE ON FUNCTION is_worker_or_admin() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION is_worker_or_admin() TO worker;

GRANT EXECUTE ON FUNCTION job_begin(p_job_id uuid, p_lease_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_claim(p_limit integer, p_lease_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_complete(p_job_id uuid, p_status text, p_error text, p_error_class text, p_retry_delay_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_heartbeat(p_job_id uuid, p_extend_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_heartbeat_batch(p_job_ids uuid[], p_extend_seconds integer, p_worker_id text) TO worker;

GRANT EXECUTE ON FUNCTION job_poll(p_limit integer) TO worker;

GRANT EXECUTE ON FUNCTION list_pending_quarantine_scans(p_limit integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION list_pending_quarantine_scans(p_limit integer) TO worker;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION mts_unit_for_office(p_office_unit_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO ext_user;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_finance;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_hr;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_manager;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_training;

GRANT EXECUTE ON FUNCTION my_admin_org_ids() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO ext_user;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_finance;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_hr;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_manager;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_training;

GRANT EXECUTE ON FUNCTION my_handling_offices() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_offices() TO ext_user;

GRANT EXECUTE ON FUNCTION my_offices() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_offices() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_offices() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_offices() TO int_finance;

GRANT EXECUTE ON FUNCTION my_offices() TO int_hr;

GRANT EXECUTE ON FUNCTION my_offices() TO int_manager;

GRANT EXECUTE ON FUNCTION my_offices() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_offices() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_offices() TO int_training;

GRANT EXECUTE ON FUNCTION my_offices() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_org_ids() TO ext_user;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_finance;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_hr;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_manager;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_training;

GRANT EXECUTE ON FUNCTION my_org_ids() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_position() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_position() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_position() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_position() TO int_finance;

GRANT EXECUTE ON FUNCTION my_position() TO int_hr;

GRANT EXECUTE ON FUNCTION my_position() TO int_manager;

GRANT EXECUTE ON FUNCTION my_position() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_position() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_position() TO int_training;

GRANT EXECUTE ON FUNCTION my_position() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_reports() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_reports() TO int_hr;

GRANT EXECUTE ON FUNCTION my_reports() TO int_manager;

GRANT EXECUTE ON FUNCTION my_reports() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_scope() TO ext_user;

GRANT EXECUTE ON FUNCTION my_scope() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_scope() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_scope() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_scope() TO int_finance;

GRANT EXECUTE ON FUNCTION my_scope() TO int_hr;

GRANT EXECUTE ON FUNCTION my_scope() TO int_manager;

GRANT EXECUTE ON FUNCTION my_scope() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_scope() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_scope() TO int_training;

GRANT EXECUTE ON FUNCTION my_scope() TO int_viewer;

GRANT EXECUTE ON FUNCTION my_units() TO ext_user;

GRANT EXECUTE ON FUNCTION my_units() TO int_auditor;

GRANT EXECUTE ON FUNCTION my_units() TO int_compliance;

GRANT EXECUTE ON FUNCTION my_units() TO int_coordinator;

GRANT EXECUTE ON FUNCTION my_units() TO int_finance;

GRANT EXECUTE ON FUNCTION my_units() TO int_hr;

GRANT EXECUTE ON FUNCTION my_units() TO int_manager;

GRANT EXECUTE ON FUNCTION my_units() TO int_surveyor;

GRANT EXECUTE ON FUNCTION my_units() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION my_units() TO int_training;

GRANT EXECUTE ON FUNCTION my_units() TO int_viewer;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_active_member_count(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_admin_email(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_admin_name(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_admin_user_id(p_org_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_chart_direct_reports_count(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION org_unit_name(p_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) TO int_hr;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION position_proposal_record(p_user_id uuid, p_entra_job_title text, p_entra_department text, p_entra_office text, p_payload jsonb, p_proposed_by uuid, p_entra_manager_oid uuid, p_proposal_kind text) TO worker;

GRANT EXECUTE ON FUNCTION pre_request() TO ext_user;

GRANT EXECUTE ON FUNCTION pre_request() TO int_auditor;

GRANT EXECUTE ON FUNCTION pre_request() TO int_compliance;

GRANT EXECUTE ON FUNCTION pre_request() TO int_coordinator;

GRANT EXECUTE ON FUNCTION pre_request() TO int_finance;

GRANT EXECUTE ON FUNCTION pre_request() TO int_hr;

GRANT EXECUTE ON FUNCTION pre_request() TO int_manager;

GRANT EXECUTE ON FUNCTION pre_request() TO int_surveyor;

GRANT EXECUTE ON FUNCTION pre_request() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION pre_request() TO int_training;

GRANT EXECUTE ON FUNCTION pre_request() TO int_viewer;

GRANT EXECUTE ON FUNCTION pre_request() TO web_anon;

GRANT EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) TO audit_sealer;

GRANT EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION purge_sealed_audit_records(p_retention_class text, p_older_than timestamp with time zone, p_max_rows integer, p_reason text) TO worker;

GRANT EXECUTE ON FUNCTION quarantine_sweep_expired(p_retention_interval interval) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION quarantine_sweep_expired(p_retention_interval interval) TO worker;

GRANT EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION quarantine_sweep_restore(p_upload_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION record_entra_sync_run(p_status text, p_users_checked integer, p_users_deprovisioned integer, p_deprovisioned_user_ids uuid[], p_error_message text, p_detail jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION record_entra_sync_run(p_status text, p_users_checked integer, p_users_deprovisioned integer, p_deprovisioned_user_ids uuid[], p_error_message text, p_detail jsonb) TO worker;

GRANT EXECUTE ON FUNCTION record_malware_scan_run(p_file_name text, p_sha256 bytea, p_byte_size bigint, p_scanner_engine text, p_status text, p_threat_name text, p_quarantine_path text, p_promoted_path text, p_scanned_by text, p_detail jsonb, p_version_id uuid, p_document_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION record_malware_scan_run(p_file_name text, p_sha256 bytea, p_byte_size bigint, p_scanner_engine text, p_status text, p_threat_name text, p_quarantine_path text, p_promoted_path text, p_scanned_by text, p_detail jsonb, p_version_id uuid, p_document_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION release_quarantine_scan_claim(p_version_id uuid, p_reason text, p_expected_attempts integer) TO worker;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO ext_user;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_auditor;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_compliance;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_coordinator;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_finance;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_hr;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_manager;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_surveyor;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_training;

GRANT EXECUTE ON FUNCTION render_notation_token(p_notation_code text, p_notation_symbol text, p_is_parameterized boolean, p_parameter_template text, p_parameter_values jsonb) TO int_viewer;

GRANT EXECUTE ON FUNCTION renew_quarantine_scan_lease(p_version_id uuid, p_expected_attempts integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION renew_quarantine_scan_lease(p_version_id uuid, p_expected_attempts integer) TO worker;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION shares_active_org(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_breakdown_path(p_node_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_esp_advisories(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION ship_notation_advisories(p_ship_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) TO audit_sealer;

GRANT EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION shred_subject_key(p_subject_id uuid, p_reason text) TO worker;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_display_name(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION uid() TO ext_user;

GRANT EXECUTE ON FUNCTION uid() TO int_auditor;

GRANT EXECUTE ON FUNCTION uid() TO int_compliance;

GRANT EXECUTE ON FUNCTION uid() TO int_coordinator;

GRANT EXECUTE ON FUNCTION uid() TO int_finance;

GRANT EXECUTE ON FUNCTION uid() TO int_hr;

GRANT EXECUTE ON FUNCTION uid() TO int_manager;

GRANT EXECUTE ON FUNCTION uid() TO int_surveyor;

GRANT EXECUTE ON FUNCTION uid() TO int_sysadmin;

GRANT EXECUTE ON FUNCTION uid() TO int_training;

GRANT EXECUTE ON FUNCTION uid() TO int_viewer;

GRANT EXECUTE ON FUNCTION uid() TO web_anon;

GRANT EXECUTE ON FUNCTION upload_mark_uploaded(p_upload_id uuid, p_sha256 bytea, p_byte_size bigint, p_mime_type text) TO worker;

GRANT EXECUTE ON FUNCTION upload_mark_verdict(p_upload_id uuid, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_mark_verdict(p_upload_id uuid, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_mark_verdict_by_path(p_quarantine_path text, p_state text, p_engine text, p_threat text, p_doc_version_id uuid) TO worker;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION upload_prepare(p_upload_id uuid, p_entity_type text, p_entity_id uuid, p_doc_type text, p_file_name text, p_quarantine_path text, p_expires_at timestamp with time zone, p_created_by uuid) TO worker;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION user_directory_grade(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION user_directory_line_manager(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO ext_user;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_training;

GRANT EXECUTE ON FUNCTION user_display_name(p_user_id uuid) TO int_viewer;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

CREATE TYPE certificate_applicability_enum AS ENUM (
    'Vessel',
    'Company'
);

CREATE TYPE compatibility_type_enum AS ENUM (
    'requires',
    'incompatible',
    'recommended'
);

CREATE TYPE data_type_enum AS ENUM (
    'text',
    'integer',
    'decimal',
    'boolean',
    'date',
    'datetime',
    'selection',
    'multi_select'
);

CREATE TYPE survey_execution_status_enum AS ENUM (
    'partial',
    'scheduled',
    'executing',
    'completed',
    'postponed'
);

CREATE TYPE task_status_enum AS ENUM (
    'draft',
    'submitted',
    'accepted',
    'assigned',
    'scheduled',
    'planning',
    'executing',
    'pending_review',
    'approved',
    'completed',
    'cancelled',
    'rejected'
);

CREATE TABLE IF NOT EXISTS administration_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT administration_type_pkey PRIMARY KEY (code)
);

ALTER TABLE administration_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY administration_type_read ON administration_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_change_reason (
    code varchar(40),
    label varchar(120) NOT NULL,
    description text,
    requires_reference boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT breakdown_change_reason_pkey PRIMARY KEY (code)
);

ALTER TABLE breakdown_change_reason ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_change_reason_read ON breakdown_change_reason FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_node_kind (
    code varchar(30),
    label varchar(100) NOT NULL,
    description text,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT breakdown_node_kind_pkey PRIMARY KEY (code)
);

ALTER TABLE breakdown_node_kind ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_node_kind_read ON breakdown_node_kind FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template (
    id integer GENERATED ALWAYS AS IDENTITY,
    code varchar(50) NOT NULL,
    name varchar(200) NOT NULL,
    description text,
    version varchar(20) DEFAULT '1.0' NOT NULL,
    status varchar(20) DEFAULT 'draft' NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    parent_template_id integer,
    published_at timestamptz,
    published_by uuid,
    created_by uuid,
    updated_by uuid,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT breakdown_template_pkey PRIMARY KEY (id),
    CONSTRAINT uq_template_code_version UNIQUE (code, version),
    CONSTRAINT breakdown_template_parent_template_id_fkey FOREIGN KEY (parent_template_id) REFERENCES breakdown_template (id) ON DELETE SET NULL,
    CONSTRAINT breakdown_template_status_ck CHECK (status::text IN ('draft'::character varying, 'published'::character varying, 'retired'::character varying))
);

CREATE INDEX IF NOT EXISTS breakdown_template_parent_ix ON breakdown_template (parent_template_id);

ALTER TABLE breakdown_template ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_read ON breakdown_template FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_action (
    code varchar(3),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_action_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_action ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_action_read ON certificate_action FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_category (
    code varchar(3),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_category_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_category ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_category_read ON certificate_category FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_internal_category (
    code varchar(3),
    name varchar(100) NOT NULL,
    description text,
    CONSTRAINT certificate_internal_category_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_internal_category ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_internal_category_read ON certificate_internal_category FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_status (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_status_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_status_read ON certificate_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_type (
    code varchar(10),
    description varchar(100) NOT NULL,
    endorsement_profile text DEFAULT 'none' NOT NULL,
    CONSTRAINT certificate_type_pkey PRIMARY KEY (code),
    CONSTRAINT certificate_type_endorsement_profile_ck CHECK (endorsement_profile IN ('annual_3_intermediate_1'::text, 'annual_3_periodical_1'::text, 'annual_4'::text, 'periodical_4'::text, 'intermediate_1'::text, 'none'::text))
);

ALTER TABLE certificate_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_type_read ON certificate_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_validity_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT certificate_validity_type_pkey PRIMARY KEY (code)
);

ALTER TABLE certificate_validity_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_validity_type_read ON certificate_validity_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS certificate_template (
    code varchar(10),
    name varchar(100) NOT NULL,
    version varchar(20) NOT NULL,
    cert_code varchar(10),
    validity_type varchar(2),
    category varchar(3),
    internal_category varchar(3),
    file_path_xml varchar(255),
    file_path_html varchar(255),
    file_path_pdf varchar(255),
    description text,
    applicability certificate_applicability_enum,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT certificate_template_pkey PRIMARY KEY (code),
    CONSTRAINT certificate_template_category_fkey FOREIGN KEY (category) REFERENCES certificate_category (code),
    CONSTRAINT certificate_template_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES certificate_type (code),
    CONSTRAINT certificate_template_internal_category_fkey FOREIGN KEY (internal_category) REFERENCES certificate_internal_category (code),
    CONSTRAINT certificate_template_validity_type_fkey FOREIGN KEY (validity_type) REFERENCES certificate_validity_type (code)
);

CREATE INDEX IF NOT EXISTS certificate_template_category_ix ON certificate_template (category);

CREATE INDEX IF NOT EXISTS certificate_template_cert_code_ix ON certificate_template (cert_code);

CREATE INDEX IF NOT EXISTS certificate_template_internal_cat_ix ON certificate_template (internal_category);

CREATE INDEX IF NOT EXISTS certificate_template_validity_type_ix ON certificate_template (validity_type);

ALTER TABLE certificate_template ENABLE ROW LEVEL SECURITY;

CREATE POLICY certificate_template_read ON certificate_template FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_result (
    code varchar(2),
    description varchar(200) NOT NULL,
    outcome varchar(20) DEFAULT 'not_examined' NOT NULL,
    requires_remark boolean DEFAULT false NOT NULL,
    requires_finding boolean DEFAULT false NOT NULL,
    credits_breakdown_item boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    CONSTRAINT checklist_result_pkey PRIMARY KEY (code),
    CONSTRAINT checklist_result_outcome_ck CHECK (outcome::text IN ('satisfactory'::character varying, 'deficient'::character varying, 'not_applicable'::character varying, 'not_examined'::character varying))
);

ALTER TABLE checklist_result ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_result_read ON checklist_result FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_status (
    code varchar(2),
    name varchar(100) NOT NULL,
    suspends_notations boolean DEFAULT false NOT NULL,
    CONSTRAINT class_status_pkey PRIMARY KEY (code)
);

ALTER TABLE class_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_status_read ON class_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS classification_society (
    code varchar(20),
    name varchar(100) NOT NULL,
    CONSTRAINT classification_society_pkey PRIMARY KEY (code)
);

ALTER TABLE classification_society ENABLE ROW LEVEL SECURITY;

CREATE POLICY classification_society_read ON classification_society FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS document (
    id uuid DEFAULT uuidv7(),
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    doc_type text NOT NULL,
    title text NOT NULL,
    status text DEFAULT 'active' NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT document_pk PRIMARY KEY (id),
    CONSTRAINT document_logical_uk UNIQUE (entity_type, entity_id, doc_type),
    CONSTRAINT document_status_ck CHECK (status IN ('active'::text, 'archived'::text, 'superseded'::text))
);

CREATE INDEX IF NOT EXISTS document_entity_ix ON document (entity_type, entity_id);

ALTER TABLE document ENABLE ROW LEVEL SECURITY;

CREATE POLICY document_ext_read ON document FOR SELECT TO ext_user USING (private.can_read_document(id));

CREATE POLICY document_staff_read ON document FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_document(id));

CREATE TABLE IF NOT EXISTS document_version (
    id uuid DEFAULT uuidv7(),
    document_id uuid NOT NULL,
    revision_no integer DEFAULT 1 NOT NULL,
    storage_path text NOT NULL,
    file_name text NOT NULL,
    mime_type text NOT NULL,
    byte_size bigint NOT NULL,
    sha256 bytea NOT NULL,
    scan_status text DEFAULT 'pending' NOT NULL,
    scan_lease_expires_at timestamptz,
    scan_attempts integer DEFAULT 0 NOT NULL,
    scanned_at timestamptz,
    threat_name text,
    scanner_engine text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    CONSTRAINT document_version_pk PRIMARY KEY (id),
    CONSTRAINT document_version_revision_uk UNIQUE (document_id, revision_no),
    CONSTRAINT document_version_document_fk FOREIGN KEY (document_id) REFERENCES document (id),
    CONSTRAINT document_version_byte_size_ck CHECK (byte_size >= 0),
    CONSTRAINT document_version_revision_ck CHECK (revision_no >= 1),
    CONSTRAINT document_version_scan_status_ck CHECK (scan_status IN ('pending'::text, 'scanning'::text, 'clean'::text, 'infected'::text, 'error'::text)),
    CONSTRAINT document_version_sha256_ck CHECK (octet_length(sha256) = 32)
);

CREATE INDEX IF NOT EXISTS document_version_document_ix ON document_version (document_id);

ALTER TABLE document_version ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS equipment_type (
    code varchar(30),
    label varchar(100) NOT NULL,
    category varchar(30) DEFAULT 'machinery' NOT NULL,
    cms_eligible boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT equipment_type_pkey PRIMARY KEY (code)
);

ALTER TABLE equipment_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY equipment_type_read ON equipment_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS finding_status (
    code varchar(1),
    name varchar(30) NOT NULL,
    CONSTRAINT finding_status_pkey PRIMARY KEY (code)
);

ALTER TABLE finding_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_status_read ON finding_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS finding_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT finding_type_pkey PRIMARY KEY (code)
);

ALTER TABLE finding_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY finding_type_read ON finding_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag (
    code varchar(3),
    name varchar(20) NOT NULL,
    fullname varchar(100) NOT NULL,
    is_hssc boolean DEFAULT false NOT NULL,
    amend_expiry_on_advance boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true,
    CONSTRAINT flag_pkey PRIMARY KEY (code)
);

ALTER TABLE flag ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_read ON flag FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_cert_authorization (
    id integer GENERATED ALWAYS AS IDENTITY,
    flag_code varchar(3) NOT NULL,
    cert_code varchar(10) NOT NULL,
    validity_type varchar(2),
    category varchar(3),
    internal_category varchar(3),
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT flag_cert_authorization_pkey PRIMARY KEY (id),
    CONSTRAINT flag_cert_authorization_category_fkey FOREIGN KEY (category) REFERENCES certificate_category (code),
    CONSTRAINT flag_cert_authorization_cert_code_fkey FOREIGN KEY (cert_code) REFERENCES certificate_type (code) ON DELETE CASCADE,
    CONSTRAINT flag_cert_authorization_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE CASCADE,
    CONSTRAINT flag_cert_authorization_internal_category_fkey FOREIGN KEY (internal_category) REFERENCES certificate_internal_category (code),
    CONSTRAINT flag_cert_authorization_validity_type_fkey FOREIGN KEY (validity_type) REFERENCES certificate_validity_type (code)
);

CREATE INDEX IF NOT EXISTS flag_cert_auth_cert_code_ix ON flag_cert_authorization (cert_code);

CREATE INDEX IF NOT EXISTS flag_cert_auth_flag_code_ix ON flag_cert_authorization (flag_code);

ALTER TABLE flag_cert_authorization ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_cert_authorization_read ON flag_cert_authorization FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_ro_agreement (
    id integer GENERATED ALWAYS AS IDENTITY,
    flag_code varchar(3) NOT NULL,
    email varchar(50),
    tel varchar(30),
    fax varchar(30),
    contact varchar(100),
    contract_file varchar(128),
    contract_start date,
    contract_end date,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT flag_ro_agreement_pkey PRIMARY KEY (id),
    CONSTRAINT flag_ro_agreement_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS flag_ro_agreement_flag_code_ix ON flag_ro_agreement (flag_code);

ALTER TABLE flag_ro_agreement ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_ro_agreement_read ON flag_ro_agreement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_group (
    id integer GENERATED ALWAYS AS IDENTITY,
    group_code varchar(50) NOT NULL,
    group_name varchar(200) NOT NULL,
    description text,
    display_order integer DEFAULT 1 NOT NULL,
    separator_before varchar(3) DEFAULT '.',
    separator_within varchar(3) DEFAULT ',',
    min_notations integer DEFAULT 0 NOT NULL,
    max_notations integer,
    is_mandatory boolean GENERATED ALWAYS AS ((min_notations >= 1)) STORED,
    allows_multiple boolean GENERATED ALWAYS AS (((max_notations IS NULL) OR (max_notations > 1))) STORED,
    is_prefix boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT notation_group_pkey PRIMARY KEY (id),
    CONSTRAINT notation_group_group_code_key UNIQUE (group_code)
);

ALTER TABLE notation_group ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_group_read ON notation_group FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_notation (
    id integer GENERATED ALWAYS AS IDENTITY,
    group_id integer NOT NULL,
    notation_code varchar(100) NOT NULL,
    notation_symbol varchar(200),
    notation_name varchar(300) NOT NULL,
    description text,
    is_parameterized boolean DEFAULT false NOT NULL,
    parameter_template varchar(200),
    applicable_rules varchar(500),
    rule_reference varchar(200),
    rule_edition date,
    requires_design_review boolean DEFAULT false NOT NULL,
    requires_assignment_survey boolean DEFAULT true NOT NULL,
    required_qualification_code varchar(60),
    effective_from date,
    superseded_date date,
    superseded_by integer,
    is_active boolean DEFAULT true NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT class_notation_pkey PRIMARY KEY (id),
    CONSTRAINT uq_class_notation_code UNIQUE (notation_code),
    CONSTRAINT class_notation_group_id_fkey FOREIGN KEY (group_id) REFERENCES notation_group (id),
    CONSTRAINT class_notation_superseded_by_fkey FOREIGN KEY (superseded_by) REFERENCES class_notation (id)
);

CREATE INDEX IF NOT EXISTS class_notation_group_ix ON class_notation (group_id);

CREATE INDEX IF NOT EXISTS class_notation_superseded_ix ON class_notation (superseded_by);

ALTER TABLE class_notation ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_read ON class_notation FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_notation_parameter (
    id integer GENERATED ALWAYS AS IDENTITY,
    notation_id integer NOT NULL,
    param_key varchar(60) NOT NULL,
    label varchar(120) NOT NULL,
    data_type data_type_enum DEFAULT 'text'::data_type_enum NOT NULL,
    unit varchar(30),
    allowed_values text[],
    min_value numeric,
    max_value numeric,
    regex_pattern varchar(200),
    is_required boolean DEFAULT true NOT NULL,
    default_value text,
    display_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT class_notation_parameter_pkey PRIMARY KEY (id),
    CONSTRAINT uq_class_notation_param UNIQUE (notation_id, param_key),
    CONSTRAINT class_notation_parameter_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id) ON DELETE CASCADE,
    CONSTRAINT chk_class_notation_param_range CHECK (min_value IS NULL OR max_value IS NULL OR max_value >= min_value)
);

CREATE INDEX IF NOT EXISTS class_notation_param_notation_ix ON class_notation_parameter (notation_id);

ALTER TABLE class_notation_parameter ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_parameter_read ON class_notation_parameter FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_compatibility (
    id integer GENERATED ALWAYS AS IDENTITY,
    notation_id integer NOT NULL,
    related_notation_id integer NOT NULL,
    compatibility_type compatibility_type_enum NOT NULL,
    description text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT notation_compatibility_pkey PRIMARY KEY (id),
    CONSTRAINT uq_notation_compat UNIQUE (notation_id, related_notation_id, compatibility_type),
    CONSTRAINT notation_compatibility_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id),
    CONSTRAINT notation_compatibility_related_notation_id_fkey FOREIGN KEY (related_notation_id) REFERENCES class_notation (id),
    CONSTRAINT chk_no_self_prereq CHECK (notation_id <> related_notation_id)
);

CREATE INDEX IF NOT EXISTS notation_compat_notation_ix ON notation_compatibility (notation_id);

CREATE INDEX IF NOT EXISTS notation_compat_related_ix ON notation_compatibility (related_notation_id);

ALTER TABLE notation_compatibility ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_compatibility_read ON notation_compatibility FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_group_rendering (
    id integer GENERATED ALWAYS AS IDENTITY,
    group_id integer NOT NULL,
    separator_before varchar(20),
    separator_within varchar(10),
    prefix varchar(20),
    suffix varchar(20),
    display_order integer NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT notation_group_rendering_pkey PRIMARY KEY (id),
    CONSTRAINT uq_notation_group_render UNIQUE (group_id),
    CONSTRAINT notation_group_rendering_group_id_fkey FOREIGN KEY (group_id) REFERENCES notation_group (id)
);

CREATE INDEX IF NOT EXISTS notation_group_rendering_group_ix ON notation_group_rendering (group_id);

ALTER TABLE notation_group_rendering ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_group_rendering_read ON notation_group_rendering FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS notation_status_reason (
    code varchar(40),
    applies_to text NOT NULL,
    label varchar(160) NOT NULL,
    description text,
    is_active boolean DEFAULT true NOT NULL,
    display_order integer DEFAULT 0 NOT NULL,
    CONSTRAINT notation_status_reason_pkey PRIMARY KEY (code),
    CONSTRAINT chk_notation_status_reason_applies CHECK (applies_to IN ('suspend'::text, 'withdraw'::text, 'reinstate'::text, 'cancel'::text, 'amend'::text, 'supersede'::text))
);

ALTER TABLE notation_status_reason ENABLE ROW LEVEL SECURITY;

CREATE POLICY notation_status_reason_read ON notation_status_reason FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS org_unit_type (
    code text,
    scoping text NOT NULL,
    default_family text,
    CONSTRAINT org_unit_type_pk PRIMARY KEY (code),
    CONSTRAINT org_unit_type_scoping_ck CHECK (scoping IN ('location'::text, 'routed'::text, 'global'::text))
);

ALTER TABLE org_unit_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_type_read ON org_unit_type FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS outbox (
    id uuid DEFAULT uuidv7(),
    kind text NOT NULL,
    payload jsonb DEFAULT '{}' NOT NULL,
    status text DEFAULT 'pending' NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    max_attempts integer DEFAULT 5 NOT NULL,
    next_at timestamptz DEFAULT now() NOT NULL,
    lease_expires_at timestamptz,
    leased_by text,
    last_error_class text,
    enqueued_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT outbox_pkey PRIMARY KEY (id),
    CONSTRAINT outbox_attempts_ck CHECK (attempts >= 0),
    CONSTRAINT outbox_max_attempts_ck CHECK (max_attempts >= 1),
    CONSTRAINT outbox_status_ck CHECK (status IN ('pending'::text, 'processing'::text, 'done'::text, 'failed'::text, 'dead_letter'::text))
);

CREATE INDEX IF NOT EXISTS outbox_lease_expired_ix ON outbox (lease_expires_at) WHERE (status = 'processing'::text);

CREATE INDEX IF NOT EXISTS outbox_pending_ix ON outbox (next_at) WHERE (status = 'pending'::text);

ALTER TABLE outbox ENABLE ROW LEVEL SECURITY;

CREATE POLICY outbox_worker_admin_all ON outbox TO int_sysadmin, worker USING (true) WITH CHECK (true);

CREATE TABLE IF NOT EXISTS region (
    code text,
    name text NOT NULL,
    CONSTRAINT region_pk PRIMARY KEY (code)
);

ALTER TABLE region ENABLE ROW LEVEL SECURITY;

CREATE POLICY region_read ON region FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS org_unit (
    id uuid DEFAULT uuidv7(),
    code text NOT NULL,
    name text NOT NULL,
    unit_type text NOT NULL,
    parent_id uuid,
    region_code text,
    function_code text,
    level integer DEFAULT 0 NOT NULL,
    path extensions.ltree,
    active boolean DEFAULT true NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT org_unit_pk PRIMARY KEY (id),
    CONSTRAINT org_unit_code_uk UNIQUE (code),
    CONSTRAINT org_unit_parent_fk FOREIGN KEY (parent_id) REFERENCES org_unit (id),
    CONSTRAINT org_unit_region_fk FOREIGN KEY (region_code) REFERENCES region (code),
    CONSTRAINT org_unit_type_fk FOREIGN KEY (unit_type) REFERENCES org_unit_type (code),
    CONSTRAINT org_unit_function_ck CHECK ((unit_type = 'ho_department'::text) = (function_code IS NOT NULL)),
    CONSTRAINT org_unit_level_ck CHECK (level >= 0),
    CONSTRAINT org_unit_parent_ck CHECK (parent_id IS DISTINCT FROM id),
    CONSTRAINT org_unit_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid))
);

CREATE INDEX IF NOT EXISTS org_unit_active_parent_ix ON org_unit (parent_id, unit_type, name) WHERE (active);

CREATE INDEX IF NOT EXISTS org_unit_parent_ix ON org_unit (parent_id);

CREATE INDEX IF NOT EXISTS org_unit_path_ix ON org_unit USING gist (path);

CREATE INDEX IF NOT EXISTS org_unit_region_ix ON org_unit (region_code);

CREATE INDEX IF NOT EXISTS org_unit_search_tsv_ix ON org_unit USING gin (to_tsvector('simple'::regconfig, (((COALESCE(code, ''::text) || ' '::text) || COALESCE(name, ''::text)) || ' '::text) || COALESCE(region_code, ''::text))) WHERE (active);

ALTER TABLE org_unit ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_read ON org_unit FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS org_unit_alias (
    id uuid DEFAULT uuidv7(),
    unit_id uuid NOT NULL,
    source text NOT NULL,
    external_key text NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT org_unit_alias_pk PRIMARY KEY (id),
    CONSTRAINT org_unit_alias_unit_fk FOREIGN KEY (unit_id) REFERENCES org_unit (id) ON DELETE CASCADE,
    CONSTRAINT org_unit_alias_key_ck CHECK (btrim(external_key) <> ''::text),
    CONSTRAINT org_unit_alias_source_ck CHECK (source IN ('entra_office'::text, 'entra_department'::text, 'entra_extension'::text, 'hris_code'::text))
);

CREATE UNIQUE INDEX IF NOT EXISTS org_unit_alias_source_key_uk ON org_unit_alias (source, lower(external_key)) WHERE (active);

CREATE INDEX IF NOT EXISTS org_unit_alias_unit_ix ON org_unit_alias (unit_id);

ALTER TABLE org_unit_alias ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_alias_read ON org_unit_alias FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer, worker USING (true);

CREATE TABLE IF NOT EXISTS org_unit_coverage (
    id uuid DEFAULT uuidv7(),
    unit_id uuid NOT NULL,
    covered_unit_id uuid NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    set_by uuid NOT NULL,
    reason text NOT NULL,
    CONSTRAINT org_unit_coverage_pk PRIMARY KEY (id),
    CONSTRAINT org_unit_coverage_covered_fk FOREIGN KEY (covered_unit_id) REFERENCES org_unit (id),
    CONSTRAINT org_unit_coverage_unit_fk FOREIGN KEY (unit_id) REFERENCES org_unit (id),
    CONSTRAINT org_unit_coverage_self_ck CHECK (unit_id <> covered_unit_id),
    CONSTRAINT org_unit_coverage_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT org_unit_coverage_ex EXCLUDE USING gist (unit_id WITH =, covered_unit_id WITH =, valid WITH &&)
);

CREATE INDEX IF NOT EXISTS org_unit_coverage_covered_ix ON org_unit_coverage (covered_unit_id);

ALTER TABLE org_unit_coverage ENABLE ROW LEVEL SECURITY;

CREATE POLICY org_unit_coverage_read ON org_unit_coverage FOR SELECT TO int_compliance, int_coordinator, int_manager, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS report_amendment_reason (
    code varchar(30),
    name varchar(200) NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT report_amendment_reason_pkey PRIMARY KEY (code)
);

ALTER TABLE report_amendment_reason ENABLE ROW LEVEL SECURITY;

CREATE POLICY report_amendment_reason_read ON report_amendment_reason FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS report_workflow_type (
    code varchar(30),
    name varchar(200) NOT NULL,
    job_type text NOT NULL,
    countersign_policy text NOT NULL,
    review_policy text NOT NULL,
    release_action_code text NOT NULL,
    countersign_action_code text,
    submit_deadline_days integer,
    requires_attendance boolean DEFAULT true NOT NULL,
    requires_onboard_approval boolean DEFAULT false NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT report_workflow_type_pkey PRIMARY KEY (code),
    CONSTRAINT report_workflow_type_countersign_ck CHECK (countersign_policy IN ('never'::text, 'if_lead_lacks_release'::text, 'always'::text)),
    CONSTRAINT report_workflow_type_countersign_code_ck CHECK (countersign_policy = 'never'::text OR countersign_action_code IS NOT NULL),
    CONSTRAINT report_workflow_type_deadline_ck CHECK (submit_deadline_days IS NULL OR submit_deadline_days > 0),
    CONSTRAINT report_workflow_type_job_type_ck CHECK (job_type IN ('survey'::text, 'audit'::text, 'mc_testing'::text, 'newbuilding'::text, 'pac'::text)),
    CONSTRAINT report_workflow_type_review_ck CHECK (review_policy IN ('mandatory'::text, 'optional'::text))
);

ALTER TABLE report_workflow_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY report_workflow_type_read ON report_workflow_type FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS routing_rule (
    id uuid DEFAULT uuidv7(),
    work_type text NOT NULL,
    region_code text,
    handling_unit_id uuid NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    CONSTRAINT routing_rule_pk PRIMARY KEY (id),
    CONSTRAINT routing_rule_handling_fk FOREIGN KEY (handling_unit_id) REFERENCES org_unit (id),
    CONSTRAINT routing_rule_region_fk FOREIGN KEY (region_code) REFERENCES region (code),
    CONSTRAINT routing_rule_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT routing_rule_ex EXCLUDE USING gist (work_type WITH =, COALESCE(region_code, '*'::text) WITH =, valid WITH &&)
);

CREATE INDEX IF NOT EXISTS routing_rule_handling_ix ON routing_rule (handling_unit_id);

ALTER TABLE routing_rule ENABLE ROW LEVEL SECURITY;

CREATE POLICY routing_rule_read ON routing_rule FOR SELECT TO int_compliance, int_coordinator, int_manager, int_sysadmin USING (true);

CREATE TABLE IF NOT EXISTS ship_status (
    code varchar(20),
    name varchar(100) NOT NULL,
    CONSTRAINT ship_status_pkey PRIMARY KEY (code)
);

ALTER TABLE ship_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY ship_status_read ON ship_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS space_type (
    code varchar(30),
    label varchar(100) NOT NULL,
    is_ballast boolean DEFAULT false NOT NULL,
    esp_relevant boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT space_type_pkey PRIMARY KEY (code)
);

ALTER TABLE space_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY space_type_read ON space_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_node (
    id integer GENERATED ALWAYS AS IDENTITY,
    template_id integer NOT NULL,
    parent_node_id integer,
    code varchar(50) NOT NULL,
    name varchar(200) NOT NULL,
    description text,
    category varchar(100),
    node_kind varchar(30) DEFAULT 'system' NOT NULL,
    space_type varchar(30),
    equipment_type varchar(30),
    instance_code_pattern varchar(50),
    class_notation_id integer,
    level integer DEFAULT 0 NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_instantiable boolean DEFAULT false NOT NULL,
    default_quantity integer DEFAULT 1 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    metadata jsonb DEFAULT '{}',
    is_mandatory boolean DEFAULT true NOT NULL,
    is_leaf boolean DEFAULT false NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT breakdown_template_node_pkey PRIMARY KEY (id),
    CONSTRAINT uq_template_node_code UNIQUE (template_id, code),
    CONSTRAINT uq_template_node_template_id_id UNIQUE (template_id, id),
    CONSTRAINT breakdown_template_node_equipment_type_fkey FOREIGN KEY (equipment_type) REFERENCES equipment_type (code),
    CONSTRAINT breakdown_template_node_node_kind_fkey FOREIGN KEY (node_kind) REFERENCES breakdown_node_kind (code),
    CONSTRAINT breakdown_template_node_notation_fk FOREIGN KEY (class_notation_id) REFERENCES class_notation (id) ON DELETE SET NULL,
    CONSTRAINT breakdown_template_node_space_type_fkey FOREIGN KEY (space_type) REFERENCES space_type (code),
    CONSTRAINT breakdown_template_node_template_id_fkey FOREIGN KEY (template_id) REFERENCES breakdown_template (id) ON DELETE CASCADE,
    CONSTRAINT chk_no_self_parent CHECK (id <> parent_node_id),
    CONSTRAINT chk_template_node_default_qty CHECK (default_quantity >= 1 AND default_quantity <= 50)
);

CREATE INDEX IF NOT EXISTS breakdown_template_node_notation_ix ON breakdown_template_node (class_notation_id);

CREATE INDEX IF NOT EXISTS breakdown_template_node_parent_ix ON breakdown_template_node (template_id, parent_node_id);

CREATE INDEX IF NOT EXISTS breakdown_template_node_template_ix ON breakdown_template_node (template_id);

ALTER TABLE breakdown_template_node ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_node_read ON breakdown_template_node FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_node_particular (
    id integer GENERATED ALWAYS AS IDENTITY,
    template_node_id integer NOT NULL,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(200) NOT NULL,
    data_type data_type_enum NOT NULL,
    default_value text,
    selection_options jsonb,
    unit varchar(20),
    is_required boolean DEFAULT false NOT NULL,
    is_internal boolean DEFAULT false NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT breakdown_template_node_particular_pkey PRIMARY KEY (id),
    CONSTRAINT uq_tnode_attr UNIQUE (template_node_id, attr_key),
    CONSTRAINT breakdown_template_node_particular_template_node_id_fkey FOREIGN KEY (template_node_id) REFERENCES breakdown_template_node (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS breakdown_template_node_part_node_ix ON breakdown_template_node_particular (template_node_id);

ALTER TABLE breakdown_template_node_particular ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_node_particular_read ON breakdown_template_node_particular FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit_status (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT survey_audit_status_pkey PRIMARY KEY (code)
);

ALTER TABLE survey_audit_status ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_status_read ON survey_audit_status FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit_type (
    code varchar(2),
    name varchar(100) NOT NULL,
    is_scheduled boolean NOT NULL,
    CONSTRAINT survey_audit_type_pkey PRIMARY KEY (code)
);

ALTER TABLE survey_audit_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_type_read ON survey_audit_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_audit_catalog (
    id integer GENERATED ALWAYS AS IDENTITY,
    code varchar(20) NOT NULL,
    name varchar(120) NOT NULL,
    description text,
    item_kind text DEFAULT 'survey' NOT NULL,
    certificate_type_code varchar(10),
    survey_audit_type_code varchar(2),
    fee numeric(9,2),
    period interval,
    window_before interval,
    window_after interval,
    is_statutory boolean DEFAULT false NOT NULL,
    is_mandatory boolean DEFAULT false NOT NULL,
    is_periodical boolean DEFAULT true NOT NULL,
    hssc_resolution varchar(30),
    obligation_kind text,
    window_rule text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT survey_audit_catalog_pkey PRIMARY KEY (id),
    CONSTRAINT survey_audit_catalog_cert_type_kind_uk UNIQUE (certificate_type_code, survey_audit_type_code),
    CONSTRAINT survey_audit_catalog_code_key UNIQUE (code),
    CONSTRAINT survey_audit_catalog_certificate_type_code_fkey FOREIGN KEY (certificate_type_code) REFERENCES certificate_type (code) ON DELETE SET NULL,
    CONSTRAINT survey_audit_catalog_survey_audit_type_code_fkey FOREIGN KEY (survey_audit_type_code) REFERENCES survey_audit_type (code),
    CONSTRAINT survey_audit_catalog_item_kind_check CHECK (item_kind IN ('survey'::text, 'audit'::text, 'doc'::text)),
    CONSTRAINT survey_audit_catalog_obligation_kind_check CHECK (obligation_kind IS NULL OR (obligation_kind IN ('annual'::text, 'intermediate'::text, 'periodical'::text, 'renewal'::text, 'bottom'::text, 'continuous_item'::text, 'audit_initial'::text, 'audit_intermediate'::text, 'audit_renewal'::text, 'tailshaft'::text, 'boiler'::text, 'other'::text))),
    CONSTRAINT survey_audit_catalog_window_rule_check CHECK (window_rule IS NULL OR (window_rule IN ('each_anniversary'::text, 'second_or_third_anniversary'::text, 'renewal_3m'::text, 'bottom_36m'::text, 'bottom_pax_annual'::text, 'bottom_esp'::text, 'audit_2nd_3rd'::text, 'interval_from_last'::text)))
);

CREATE INDEX IF NOT EXISTS survey_audit_catalog_cert_type_ix ON survey_audit_catalog (certificate_type_code);

CREATE INDEX IF NOT EXISTS survey_audit_catalog_type_ix ON survey_audit_catalog (survey_audit_type_code);

ALTER TABLE survey_audit_catalog ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_audit_catalog_read ON survey_audit_catalog FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_node_survey_item (
    id integer GENERATED ALWAYS AS IDENTITY,
    template_node_id integer NOT NULL,
    survey_catalog_id integer NOT NULL,
    scheme varchar(20) DEFAULT 'CMS' NOT NULL,
    interval_months integer DEFAULT 60 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT breakdown_template_node_survey_item_pkey PRIMARY KEY (id),
    CONSTRAINT uq_tnode_survey_item UNIQUE (template_node_id, survey_catalog_id, scheme),
    CONSTRAINT breakdown_template_node_survey_item_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE RESTRICT,
    CONSTRAINT breakdown_template_node_survey_item_template_node_id_fkey FOREIGN KEY (template_node_id) REFERENCES breakdown_template_node (id) ON DELETE CASCADE,
    CONSTRAINT chk_tnode_survey_interval CHECK (interval_months >= 1 AND interval_months <= 120),
    CONSTRAINT chk_tnode_survey_scheme CHECK (scheme::text IN ('CMS'::character varying, 'CHS'::character varying, 'PERIODIC'::character varying))
);

CREATE INDEX IF NOT EXISTS breakdown_template_node_si_cat_ix ON breakdown_template_node_survey_item (survey_catalog_id);

CREATE INDEX IF NOT EXISTS breakdown_template_node_si_node_ix ON breakdown_template_node_survey_item (template_node_id);

ALTER TABLE breakdown_template_node_survey_item ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_node_survey_item_read ON breakdown_template_node_survey_item FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_template (
    code varchar(10),
    survey_catalog_id integer NOT NULL,
    workflow_type_code varchar(30),
    name varchar(100) NOT NULL,
    version varchar(20) NOT NULL,
    status varchar(20) DEFAULT 'published' NOT NULL,
    description text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT checklist_template_pkey PRIMARY KEY (code),
    CONSTRAINT checklist_template_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE,
    CONSTRAINT checklist_template_workflow_type_code_fkey FOREIGN KEY (workflow_type_code) REFERENCES report_workflow_type (code) ON DELETE RESTRICT,
    CONSTRAINT checklist_template_status_ck CHECK (status::text IN ('draft'::character varying, 'published'::character varying, 'retired'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_template_catalog_id_ix ON checklist_template (survey_catalog_id);

CREATE INDEX IF NOT EXISTS checklist_template_workflow_type_ix ON checklist_template (workflow_type_code);

ALTER TABLE checklist_template ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_template_read ON checklist_template FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_template_version (
    id uuid DEFAULT uuidv7(),
    checklist_template_code varchar(10) NOT NULL,
    version_number integer NOT NULL,
    status varchar(20) DEFAULT 'draft' NOT NULL,
    effective_from date,
    change_summary text,
    created_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    published_by uuid,
    published_at timestamptz,
    retired_by uuid,
    retired_at timestamptz,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT checklist_template_version_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_template_version_tpl_no_uk UNIQUE (checklist_template_code, version_number),
    CONSTRAINT checklist_template_version_checklist_template_code_fkey FOREIGN KEY (checklist_template_code) REFERENCES checklist_template (code) ON DELETE CASCADE,
    CONSTRAINT checklist_template_version_no_ck CHECK (version_number >= 1),
    CONSTRAINT checklist_template_version_status_ck CHECK (status::text IN ('draft'::character varying, 'published'::character varying, 'retired'::character varying))
);

CREATE UNIQUE INDEX IF NOT EXISTS checklist_template_version_one_draft_uk ON checklist_template_version (checklist_template_code) WHERE ((status)::text = 'draft'::text);

CREATE UNIQUE INDEX IF NOT EXISTS checklist_template_version_published_eff_uk ON checklist_template_version (checklist_template_code, effective_from) NULLS NOT DISTINCT WHERE ((status)::text = 'published'::text);

CREATE INDEX IF NOT EXISTS checklist_template_version_tpl_ix ON checklist_template_version (checklist_template_code, version_number DESC);

ALTER TABLE checklist_template_version ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_template_version_read ON checklist_template_version FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_section (
    id integer GENERATED ALWAYS AS IDENTITY,
    template_version_id uuid NOT NULL,
    code varchar(50) NOT NULL,
    section_number varchar(20) NOT NULL,
    title text NOT NULL,
    description text,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT checklist_section_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_section_ver_code_uk UNIQUE (template_version_id, code),
    CONSTRAINT checklist_section_ver_num_uk UNIQUE (template_version_id, section_number),
    CONSTRAINT checklist_section_template_version_id_fkey FOREIGN KEY (template_version_id) REFERENCES checklist_template_version (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_section_ver_ix ON checklist_section (template_version_id);

ALTER TABLE checklist_section ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_section_read ON checklist_section FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_item (
    id integer GENERATED ALWAYS AS IDENTITY,
    code varchar(100),
    item_number integer NOT NULL,
    section_id integer NOT NULL,
    content varchar(1000) NOT NULL,
    description text,
    target_space_type varchar(30),
    target_equipment_type varchar(30),
    required_notation_id integer,
    reg_reference text,
    referenced_item_id integer,
    is_mandatory boolean DEFAULT true NOT NULL,
    completion_stage varchar(20) DEFAULT 'before_approval' NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT checklist_item_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_item_notation_fk FOREIGN KEY (required_notation_id) REFERENCES class_notation (id) ON DELETE SET NULL,
    CONSTRAINT checklist_item_referenced_item_id_fkey FOREIGN KEY (referenced_item_id) REFERENCES checklist_item (id) ON DELETE SET NULL,
    CONSTRAINT checklist_item_section_id_fkey FOREIGN KEY (section_id) REFERENCES checklist_section (id) ON DELETE CASCADE,
    CONSTRAINT checklist_item_target_equipment_type_fkey FOREIGN KEY (target_equipment_type) REFERENCES equipment_type (code) ON DELETE SET NULL,
    CONSTRAINT checklist_item_target_space_type_fkey FOREIGN KEY (target_space_type) REFERENCES space_type (code) ON DELETE SET NULL,
    CONSTRAINT checklist_item_completion_stage_ck CHECK (completion_stage::text IN ('before_approval'::character varying, 'after_approval'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_item_equipment_type_ix ON checklist_item (target_equipment_type) WHERE (target_equipment_type IS NOT NULL);

CREATE INDEX IF NOT EXISTS checklist_item_notation_ix ON checklist_item (required_notation_id);

CREATE INDEX IF NOT EXISTS checklist_item_ref_item_id_ix ON checklist_item (referenced_item_id);

CREATE UNIQUE INDEX IF NOT EXISTS checklist_item_section_code_uk ON checklist_item (section_id, code) WHERE (code IS NOT NULL);

CREATE INDEX IF NOT EXISTS checklist_item_section_id_ix ON checklist_item (section_id);

CREATE INDEX IF NOT EXISTS checklist_item_space_type_ix ON checklist_item (target_space_type) WHERE (target_space_type IS NOT NULL);

ALTER TABLE checklist_item ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_item_read ON checklist_item FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_item_condition (
    id integer GENERATED ALWAYS AS IDENTITY,
    checklist_item_id integer NOT NULL,
    condition_type varchar(40) NOT NULL,
    condition_operator varchar(10) DEFAULT 'eq' NOT NULL,
    condition_value text NOT NULL,
    condition_group integer DEFAULT 1 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_item_condition_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_item_condition_checklist_item_id_fkey FOREIGN KEY (checklist_item_id) REFERENCES checklist_item (id) ON DELETE CASCADE,
    CONSTRAINT checklist_item_condition_group_ck CHECK (condition_group >= 1),
    CONSTRAINT checklist_item_condition_op_ck CHECK (condition_operator::text IN ('eq'::character varying, 'neq'::character varying, 'in'::character varying, 'not_in'::character varying)),
    CONSTRAINT checklist_item_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_item_condition_item_ix ON checklist_item_condition (checklist_item_id);

ALTER TABLE checklist_item_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_item_condition_read ON checklist_item_condition FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_item_particular (
    id integer GENERATED ALWAYS AS IDENTITY,
    checklist_item_id integer NOT NULL,
    attr_key varchar(100) NOT NULL,
    attr_title varchar(300) NOT NULL,
    data_type data_type_enum DEFAULT 'text'::data_type_enum NOT NULL,
    unit varchar(50),
    default_value text,
    selection_options jsonb,
    min_value numeric,
    max_value numeric,
    is_required boolean DEFAULT true NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    description text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_item_particular_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_item_particular_checklist_item_id_attr_key_key UNIQUE (checklist_item_id, attr_key),
    CONSTRAINT checklist_item_particular_checklist_item_id_fkey FOREIGN KEY (checklist_item_id) REFERENCES checklist_item (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_item_part_item_id_ix ON checklist_item_particular (checklist_item_id);

ALTER TABLE checklist_item_particular ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_item_particular_read ON checklist_item_particular FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_section_condition (
    id integer GENERATED ALWAYS AS IDENTITY,
    section_id integer NOT NULL,
    condition_type varchar(40) NOT NULL,
    condition_operator varchar(10) DEFAULT 'eq' NOT NULL,
    condition_value text NOT NULL,
    condition_group integer DEFAULT 1 NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_section_condition_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_section_condition_section_id_fkey FOREIGN KEY (section_id) REFERENCES checklist_section (id) ON DELETE CASCADE,
    CONSTRAINT checklist_section_condition_group_ck CHECK (condition_group >= 1),
    CONSTRAINT checklist_section_condition_op_ck CHECK (condition_operator::text IN ('eq'::character varying, 'neq'::character varying, 'in'::character varying, 'not_in'::character varying)),
    CONSTRAINT checklist_section_condition_type_ck CHECK (condition_type::text IN ('vessel_type_iacs'::character varying, 'vessel_type_mms'::character varying, 'gt_gte'::character varying, 'gt_lt'::character varying, 'length_gte'::character varying, 'length_lt'::character varying, 'keel_laid_on_or_after'::character varying, 'keel_laid_before'::character varying, 'flag_code'::character varying, 'notation_code'::character varying, 'space_type'::character varying, 'equipment_type'::character varying))
);

CREATE INDEX IF NOT EXISTS checklist_section_condition_sec_ix ON checklist_section_condition (section_id);

ALTER TABLE checklist_section_condition ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_section_condition_read ON checklist_section_condition FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS checklist_section_include (
    id integer GENERATED ALWAYS AS IDENTITY,
    section_id integer NOT NULL,
    include_template_code varchar(10) NOT NULL,
    include_section_code varchar(50) NOT NULL,
    exclude_item_codes text[] DEFAULT '{}' NOT NULL,
    sort_order integer DEFAULT 0 NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT checklist_section_include_pkey PRIMARY KEY (id),
    CONSTRAINT checklist_section_include_uk UNIQUE (section_id, include_template_code, include_section_code),
    CONSTRAINT checklist_section_include_include_template_code_fkey FOREIGN KEY (include_template_code) REFERENCES checklist_template (code) ON DELETE RESTRICT,
    CONSTRAINT checklist_section_include_section_id_fkey FOREIGN KEY (section_id) REFERENCES checklist_section (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS checklist_section_include_sec_ix ON checklist_section_include (section_id);

CREATE INDEX IF NOT EXISTS checklist_section_include_tpl_ix ON checklist_section_include (include_template_code);

ALTER TABLE checklist_section_include ENABLE ROW LEVEL SECURITY;

CREATE POLICY checklist_section_include_read ON checklist_section_include FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_notation_survey_requirement (
    id integer GENERATED ALWAYS AS IDENTITY,
    notation_id integer NOT NULL,
    survey_catalog_id integer NOT NULL,
    is_prerequisite_for_assignment boolean DEFAULT false NOT NULL,
    period_months integer,
    remarks text,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    CONSTRAINT class_notation_survey_requirement_pkey PRIMARY KEY (id),
    CONSTRAINT uq_class_notation_survey_req UNIQUE (notation_id, survey_catalog_id),
    CONSTRAINT class_notation_survey_requirement_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id) ON DELETE CASCADE,
    CONSTRAINT class_notation_survey_requirement_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id),
    CONSTRAINT chk_class_notation_survey_period CHECK (period_months IS NULL OR period_months > 0)
);

CREATE INDEX IF NOT EXISTS class_notation_survey_req_catalog_ix ON class_notation_survey_requirement (survey_catalog_id);

CREATE INDEX IF NOT EXISTS class_notation_survey_req_notation_ix ON class_notation_survey_requirement (notation_id);

ALTER TABLE class_notation_survey_requirement ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_survey_requirement_read ON class_notation_survey_requirement FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS flag_survey_authorization (
    id integer GENERATED ALWAYS AS IDENTITY,
    flag_code varchar(3) NOT NULL,
    survey_catalog_id integer NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT flag_survey_authorization_pkey PRIMARY KEY (id),
    CONSTRAINT flag_survey_authorization_flag_catalog_uk UNIQUE (flag_code, survey_catalog_id),
    CONSTRAINT flag_survey_authorization_flag_code_fkey FOREIGN KEY (flag_code) REFERENCES flag (code) ON DELETE CASCADE,
    CONSTRAINT flag_survey_authorization_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS flag_survey_auth_catalog_id_ix ON flag_survey_authorization (survey_catalog_id);

CREATE INDEX IF NOT EXISTS flag_survey_auth_flag_code_ix ON flag_survey_authorization (flag_code);

ALTER TABLE flag_survey_authorization ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_survey_authorization_read ON flag_survey_authorization FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_documentation (
    id integer GENERATED ALWAYS AS IDENTITY,
    survey_catalog_id integer NOT NULL,
    code varchar(100),
    description text,
    guidance text,
    remarks text,
    file_path varchar(255),
    is_mandatory boolean DEFAULT true,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT survey_documentation_pkey PRIMARY KEY (id),
    CONSTRAINT survey_documentation_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS survey_doc_catalog_id_ix ON survey_documentation (survey_catalog_id);

ALTER TABLE survey_documentation ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_documentation_read ON survey_documentation FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_preparation_section (
    id integer GENERATED ALWAYS AS IDENTITY,
    survey_catalog_id integer NOT NULL,
    code varchar(100),
    category varchar(20),
    content varchar(1000),
    description text,
    guidance text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT survey_preparation_section_pkey PRIMARY KEY (id),
    CONSTRAINT survey_preparation_section_survey_catalog_id_fkey FOREIGN KEY (survey_catalog_id) REFERENCES survey_audit_catalog (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS survey_prep_section_catalog_id_ix ON survey_preparation_section (survey_catalog_id);

ALTER TABLE survey_preparation_section ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_preparation_section_read ON survey_preparation_section FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS survey_preparation (
    id integer GENERATED ALWAYS AS IDENTITY,
    section_id integer NOT NULL,
    code varchar(100),
    category varchar(2),
    description text,
    guidance text,
    remarks text,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true,
    CONSTRAINT survey_preparation_pkey PRIMARY KEY (id),
    CONSTRAINT survey_preparation_section_id_fkey FOREIGN KEY (section_id) REFERENCES survey_preparation_section (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS survey_prep_section_id_ix ON survey_preparation (section_id);

ALTER TABLE survey_preparation ENABLE ROW LEVEL SECURITY;

CREATE POLICY survey_preparation_read ON survey_preparation FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS upload (
    id uuid DEFAULT uuidv7(),
    entity_type text NOT NULL,
    entity_id uuid NOT NULL,
    doc_type text NOT NULL,
    file_name text NOT NULL,
    mime_type text,
    byte_size bigint,
    sha256 bytea,
    quarantine_path text NOT NULL,
    upload_state text DEFAULT 'prepared' NOT NULL,
    scanner_engine text,
    threat_name text,
    scanned_at timestamptz,
    document_version_id uuid,
    expires_at timestamptz NOT NULL,
    finalize_lease_expires_at timestamptz,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT upload_pk PRIMARY KEY (id),
    CONSTRAINT upload_document_version_fk FOREIGN KEY (document_version_id) REFERENCES document_version (id),
    CONSTRAINT upload_byte_size_ck CHECK (byte_size IS NULL OR byte_size >= 0),
    CONSTRAINT upload_clean_version_ck CHECK (upload_state = 'clean'::text AND document_version_id IS NOT NULL OR upload_state <> 'clean'::text AND document_version_id IS NULL),
    CONSTRAINT upload_entity_type_ck CHECK (entity_type IN ('survey_request'::text, 'survey_job'::text)),
    CONSTRAINT upload_expiry_ck CHECK (expires_at > created_at),
    CONSTRAINT upload_sha256_ck CHECK (sha256 IS NULL OR octet_length(sha256) = 32),
    CONSTRAINT upload_state_ck CHECK (upload_state IN ('prepared'::text, 'uploaded'::text, 'finalizing'::text, 'pending_scan'::text, 'clean'::text, 'infected'::text, 'error'::text, 'abandoned'::text)),
    CONSTRAINT upload_verdict_ck CHECK ((upload_state <> ALL (ARRAY['clean'::text, 'infected'::text])) OR scanner_engine IS NOT NULL AND scanned_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS upload_created_by_state_ix ON upload (created_by, upload_state);

CREATE INDEX IF NOT EXISTS upload_entity_ix ON upload (entity_type, entity_id);

CREATE UNIQUE INDEX IF NOT EXISTS upload_path_uk ON upload (quarantine_path);

CREATE INDEX IF NOT EXISTS upload_state_ix ON upload (upload_state, expires_at);

ALTER TABLE upload ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS vessel_type_iacs (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT vessel_type_iacs_pkey PRIMARY KEY (code)
);

ALTER TABLE vessel_type_iacs ENABLE ROW LEVEL SECURITY;

CREATE POLICY vessel_type_iacs_read ON vessel_type_iacs FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS vessel_type_mms (
    code varchar(2),
    name varchar(100) NOT NULL,
    CONSTRAINT vessel_type_mms_pkey PRIMARY KEY (code)
);

ALTER TABLE vessel_type_mms ENABLE ROW LEVEL SECURITY;

CREATE POLICY vessel_type_mms_read ON vessel_type_mms FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS breakdown_template_ship_type (
    template_id integer,
    vessel_type_mms varchar(2),
    CONSTRAINT breakdown_template_ship_type_pk PRIMARY KEY (template_id, vessel_type_mms),
    CONSTRAINT breakdown_template_ship_type_template_id_fkey FOREIGN KEY (template_id) REFERENCES breakdown_template (id) ON DELETE CASCADE,
    CONSTRAINT breakdown_template_ship_type_vessel_type_mms_fkey FOREIGN KEY (vessel_type_mms) REFERENCES vessel_type_mms (code)
);

CREATE INDEX IF NOT EXISTS breakdown_template_ship_type_vt_ix ON breakdown_template_ship_type (vessel_type_mms);

ALTER TABLE breakdown_template_ship_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY breakdown_template_ship_type_read ON breakdown_template_ship_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS class_notation_ship_type (
    notation_id integer,
    vessel_type_code varchar(2),
    CONSTRAINT class_notation_ship_type_pk PRIMARY KEY (notation_id, vessel_type_code),
    CONSTRAINT class_notation_ship_type_notation_id_fkey FOREIGN KEY (notation_id) REFERENCES class_notation (id) ON DELETE CASCADE,
    CONSTRAINT class_notation_ship_type_vessel_type_code_fkey FOREIGN KEY (vessel_type_code) REFERENCES vessel_type_mms (code)
);

CREATE INDEX IF NOT EXISTS class_notation_ship_type_vt_ix ON class_notation_ship_type (vessel_type_code);

ALTER TABLE class_notation_ship_type ENABLE ROW LEVEL SECURITY;

CREATE POLICY class_notation_ship_type_read ON class_notation_ship_type FOR SELECT TO ext_user, int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS report_document_requirement (
    id integer GENERATED ALWAYS AS IDENTITY,
    workflow_type_code varchar(30) NOT NULL,
    doc_type text NOT NULL,
    vessel_type_mms varchar(2),
    survey_audit_type_code varchar(2),
    description text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    updated_at timestamptz DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT report_document_requirement_pkey PRIMARY KEY (id),
    CONSTRAINT report_document_requirement_survey_audit_type_code_fkey FOREIGN KEY (survey_audit_type_code) REFERENCES survey_audit_type (code),
    CONSTRAINT report_document_requirement_vessel_type_mms_fkey FOREIGN KEY (vessel_type_mms) REFERENCES vessel_type_mms (code),
    CONSTRAINT report_document_requirement_workflow_type_code_fkey FOREIGN KEY (workflow_type_code) REFERENCES report_workflow_type (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS report_doc_req_survey_type_ix ON report_document_requirement (survey_audit_type_code);

CREATE INDEX IF NOT EXISTS report_doc_req_vessel_type_ix ON report_document_requirement (vessel_type_mms);

CREATE INDEX IF NOT EXISTS report_doc_req_workflow_ix ON report_document_requirement (workflow_type_code);

ALTER TABLE report_document_requirement ENABLE ROW LEVEL SECURITY;

CREATE POLICY report_document_requirement_read ON report_document_requirement FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (true);

CREATE OR REPLACE FUNCTION org_unit_descendants(
    p_roots uuid[]
)
RETURNS TABLE(id uuid)
LANGUAGE sql
STABLE
AS $$
  with recursive d(id) as (
    select unnest(p_roots)
    union
    select u.id
      from core.org_unit u
      join d on u.parent_id = d.id
  )
  select id from d;
$$;

ALTER TABLE breakdown_template_node
ADD CONSTRAINT fk_template_node_parent_same_template FOREIGN KEY (template_id, parent_node_id) REFERENCES breakdown_template_node (template_id, id) ON DELETE CASCADE;

ALTER TABLE upload
ADD CONSTRAINT upload_scanner_fk FOREIGN KEY (scanner_engine) REFERENCES private.approved_scanner_engine (engine);

CREATE POLICY document_version_ext_read ON document_version FOR SELECT TO ext_user USING (private.can_read_document(document_id));

CREATE POLICY document_version_staff_read ON document_version FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_document(document_id));

CREATE POLICY org_unit_ext_read ON org_unit FOR SELECT TO ext_user USING ((unit_type = ANY (ARRAY['station', 'regional_office'])) AND active);

CREATE OR REPLACE TRIGGER breakdown_template_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER breakdown_template_immutable
    BEFORE UPDATE OR DELETE ON breakdown_template
    FOR EACH ROW
    EXECUTE FUNCTION private.breakdown_template_immutable();

CREATE OR REPLACE TRIGGER breakdown_template_node_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_node
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER breakdown_template_node_part_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_node_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER breakdown_template_node_si_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_node_survey_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER breakdown_template_node_tree_check
    BEFORE INSERT OR UPDATE ON breakdown_template_node
    FOR EACH ROW
    EXECUTE FUNCTION private.breakdown_template_node_tree_check();

CREATE OR REPLACE TRIGGER breakdown_template_ship_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON breakdown_template_ship_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER breakdown_template_stamp
    BEFORE INSERT OR UPDATE ON breakdown_template
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER checklist_item_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_item
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_item_condition_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_item_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_item_condition_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_item_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

CREATE OR REPLACE TRIGGER checklist_item_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_item
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

CREATE OR REPLACE TRIGGER checklist_item_particular_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_item_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_item_particular_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_item_particular
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

CREATE OR REPLACE TRIGGER checklist_result_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_result
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_section_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_section
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_section_condition_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_section_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_section_condition_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_section_condition
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

CREATE OR REPLACE TRIGGER checklist_section_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_section
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

CREATE OR REPLACE TRIGGER checklist_section_include_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_section_include
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_section_include_immutable_tr
    BEFORE INSERT OR UPDATE OR DELETE ON checklist_section_include
    FOR EACH ROW
    EXECUTE FUNCTION private.assert_template_version_draft();

CREATE OR REPLACE TRIGGER checklist_template_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_template
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER checklist_template_version_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON checklist_template_version
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_notation_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_notation_param_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation_parameter
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_notation_ship_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation_ship_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER class_notation_stamp
    BEFORE INSERT OR UPDATE ON class_notation
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER class_notation_survey_req_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON class_notation_survey_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER document_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON document
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER document_stamp
    BEFORE INSERT OR UPDATE ON document
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER document_version_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON document_version
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_cert_authorization_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_cert_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_ro_agreement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_ro_agreement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_survey_authorization_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_survey_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER notation_compat_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_compatibility
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER notation_group_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_group
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER notation_group_rendering_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_group_rendering
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER notation_status_reason_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON notation_status_reason
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER org_unit_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON org_unit
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER org_unit_coverage_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON org_unit_coverage
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER org_unit_path_cascade
    AFTER UPDATE OF code, parent_id ON org_unit
    FOR EACH ROW
    EXECUTE FUNCTION private.org_unit_path_cascade();

CREATE OR REPLACE TRIGGER org_unit_tree_check
    BEFORE INSERT OR UPDATE ON org_unit
    FOR EACH ROW
    EXECUTE FUNCTION private.org_unit_tree_check();

CREATE OR REPLACE TRIGGER outbox_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON outbox
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER report_amendment_reason_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON report_amendment_reason
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER report_document_requirement_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON report_document_requirement
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER report_workflow_type_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON report_workflow_type
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER routing_rule_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON routing_rule
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER survey_audit_catalog_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON survey_audit_catalog
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER upload_approved_scanner_tr
    BEFORE INSERT OR UPDATE ON upload
    FOR EACH ROW
    EXECUTE FUNCTION private.enforce_upload_approved_scanner();

CREATE OR REPLACE TRIGGER upload_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON upload
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER upload_stamp
    BEFORE INSERT OR UPDATE ON upload
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

REVOKE EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_auditor;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_coordinator;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_finance;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_hr;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_manager;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_surveyor;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_training;

GRANT EXECUTE ON FUNCTION org_unit_descendants(p_roots uuid[]) TO int_viewer;

GRANT SELECT ON TABLE administration_type TO ext_user;

GRANT SELECT ON TABLE administration_type TO int_auditor;

GRANT SELECT ON TABLE administration_type TO int_compliance;

GRANT SELECT ON TABLE administration_type TO int_coordinator;

GRANT SELECT ON TABLE administration_type TO int_finance;

GRANT SELECT ON TABLE administration_type TO int_hr;

GRANT SELECT ON TABLE administration_type TO int_manager;

GRANT SELECT ON TABLE administration_type TO int_surveyor;

GRANT SELECT ON TABLE administration_type TO int_sysadmin;

GRANT SELECT ON TABLE administration_type TO int_training;

GRANT SELECT ON TABLE administration_type TO int_viewer;

GRANT SELECT ON TABLE breakdown_change_reason TO ext_user;

GRANT SELECT ON TABLE breakdown_change_reason TO int_auditor;

GRANT SELECT ON TABLE breakdown_change_reason TO int_compliance;

GRANT SELECT ON TABLE breakdown_change_reason TO int_coordinator;

GRANT SELECT ON TABLE breakdown_change_reason TO int_finance;

GRANT SELECT ON TABLE breakdown_change_reason TO int_hr;

GRANT SELECT ON TABLE breakdown_change_reason TO int_manager;

GRANT SELECT ON TABLE breakdown_change_reason TO int_surveyor;

GRANT SELECT ON TABLE breakdown_change_reason TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_change_reason TO int_training;

GRANT SELECT ON TABLE breakdown_change_reason TO int_viewer;

GRANT SELECT ON TABLE breakdown_node_kind TO ext_user;

GRANT SELECT ON TABLE breakdown_node_kind TO int_auditor;

GRANT SELECT ON TABLE breakdown_node_kind TO int_compliance;

GRANT SELECT ON TABLE breakdown_node_kind TO int_coordinator;

GRANT SELECT ON TABLE breakdown_node_kind TO int_finance;

GRANT SELECT ON TABLE breakdown_node_kind TO int_hr;

GRANT SELECT ON TABLE breakdown_node_kind TO int_manager;

GRANT SELECT ON TABLE breakdown_node_kind TO int_surveyor;

GRANT SELECT ON TABLE breakdown_node_kind TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_node_kind TO int_training;

GRANT SELECT ON TABLE breakdown_node_kind TO int_viewer;

GRANT SELECT ON TABLE breakdown_template TO ext_user;

GRANT SELECT ON TABLE breakdown_template TO int_auditor;

GRANT SELECT ON TABLE breakdown_template TO int_compliance;

GRANT SELECT ON TABLE breakdown_template TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template TO int_finance;

GRANT SELECT ON TABLE breakdown_template TO int_hr;

GRANT SELECT ON TABLE breakdown_template TO int_manager;

GRANT SELECT ON TABLE breakdown_template TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template TO int_training;

GRANT SELECT ON TABLE breakdown_template TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node TO int_training;

GRANT SELECT ON TABLE breakdown_template_node TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node_particular TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_training;

GRANT SELECT ON TABLE breakdown_template_node_particular TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO ext_user;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_finance;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_hr;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_manager;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_training;

GRANT SELECT ON TABLE breakdown_template_node_survey_item TO int_viewer;

GRANT SELECT ON TABLE breakdown_template_ship_type TO ext_user;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_auditor;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_compliance;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_coordinator;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_finance;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_hr;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_manager;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_surveyor;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_sysadmin;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_training;

GRANT SELECT ON TABLE breakdown_template_ship_type TO int_viewer;

GRANT SELECT ON TABLE certificate_action TO ext_user;

GRANT SELECT ON TABLE certificate_action TO int_auditor;

GRANT SELECT ON TABLE certificate_action TO int_compliance;

GRANT SELECT ON TABLE certificate_action TO int_coordinator;

GRANT SELECT ON TABLE certificate_action TO int_finance;

GRANT SELECT ON TABLE certificate_action TO int_hr;

GRANT SELECT ON TABLE certificate_action TO int_manager;

GRANT SELECT ON TABLE certificate_action TO int_surveyor;

GRANT SELECT ON TABLE certificate_action TO int_sysadmin;

GRANT SELECT ON TABLE certificate_action TO int_training;

GRANT SELECT ON TABLE certificate_action TO int_viewer;

GRANT SELECT ON TABLE certificate_category TO ext_user;

GRANT SELECT ON TABLE certificate_category TO int_auditor;

GRANT SELECT ON TABLE certificate_category TO int_compliance;

GRANT SELECT ON TABLE certificate_category TO int_coordinator;

GRANT SELECT ON TABLE certificate_category TO int_finance;

GRANT SELECT ON TABLE certificate_category TO int_hr;

GRANT SELECT ON TABLE certificate_category TO int_manager;

GRANT SELECT ON TABLE certificate_category TO int_surveyor;

GRANT SELECT ON TABLE certificate_category TO int_sysadmin;

GRANT SELECT ON TABLE certificate_category TO int_training;

GRANT SELECT ON TABLE certificate_category TO int_viewer;

GRANT SELECT ON TABLE certificate_internal_category TO ext_user;

GRANT SELECT ON TABLE certificate_internal_category TO int_auditor;

GRANT SELECT ON TABLE certificate_internal_category TO int_compliance;

GRANT SELECT ON TABLE certificate_internal_category TO int_coordinator;

GRANT SELECT ON TABLE certificate_internal_category TO int_finance;

GRANT SELECT ON TABLE certificate_internal_category TO int_hr;

GRANT SELECT ON TABLE certificate_internal_category TO int_manager;

GRANT SELECT ON TABLE certificate_internal_category TO int_surveyor;

GRANT SELECT ON TABLE certificate_internal_category TO int_sysadmin;

GRANT SELECT ON TABLE certificate_internal_category TO int_training;

GRANT SELECT ON TABLE certificate_internal_category TO int_viewer;

GRANT SELECT ON TABLE certificate_status TO ext_user;

GRANT SELECT ON TABLE certificate_status TO int_auditor;

GRANT SELECT ON TABLE certificate_status TO int_compliance;

GRANT SELECT ON TABLE certificate_status TO int_coordinator;

GRANT SELECT ON TABLE certificate_status TO int_finance;

GRANT SELECT ON TABLE certificate_status TO int_hr;

GRANT SELECT ON TABLE certificate_status TO int_manager;

GRANT SELECT ON TABLE certificate_status TO int_surveyor;

GRANT SELECT ON TABLE certificate_status TO int_sysadmin;

GRANT SELECT ON TABLE certificate_status TO int_training;

GRANT SELECT ON TABLE certificate_status TO int_viewer;

GRANT SELECT ON TABLE certificate_template TO ext_user;

GRANT SELECT ON TABLE certificate_template TO int_auditor;

GRANT SELECT ON TABLE certificate_template TO int_compliance;

GRANT SELECT ON TABLE certificate_template TO int_coordinator;

GRANT SELECT ON TABLE certificate_template TO int_finance;

GRANT SELECT ON TABLE certificate_template TO int_hr;

GRANT SELECT ON TABLE certificate_template TO int_manager;

GRANT SELECT ON TABLE certificate_template TO int_surveyor;

GRANT SELECT ON TABLE certificate_template TO int_sysadmin;

GRANT SELECT ON TABLE certificate_template TO int_training;

GRANT SELECT ON TABLE certificate_template TO int_viewer;

GRANT SELECT ON TABLE certificate_type TO ext_user;

GRANT SELECT ON TABLE certificate_type TO int_auditor;

GRANT SELECT ON TABLE certificate_type TO int_compliance;

GRANT SELECT ON TABLE certificate_type TO int_coordinator;

GRANT SELECT ON TABLE certificate_type TO int_finance;

GRANT SELECT ON TABLE certificate_type TO int_hr;

GRANT SELECT ON TABLE certificate_type TO int_manager;

GRANT SELECT ON TABLE certificate_type TO int_surveyor;

GRANT SELECT ON TABLE certificate_type TO int_sysadmin;

GRANT SELECT ON TABLE certificate_type TO int_training;

GRANT SELECT ON TABLE certificate_type TO int_viewer;

GRANT SELECT ON TABLE certificate_validity_type TO ext_user;

GRANT SELECT ON TABLE certificate_validity_type TO int_auditor;

GRANT SELECT ON TABLE certificate_validity_type TO int_compliance;

GRANT SELECT ON TABLE certificate_validity_type TO int_coordinator;

GRANT SELECT ON TABLE certificate_validity_type TO int_finance;

GRANT SELECT ON TABLE certificate_validity_type TO int_hr;

GRANT SELECT ON TABLE certificate_validity_type TO int_manager;

GRANT SELECT ON TABLE certificate_validity_type TO int_surveyor;

GRANT SELECT ON TABLE certificate_validity_type TO int_sysadmin;

GRANT SELECT ON TABLE certificate_validity_type TO int_training;

GRANT SELECT ON TABLE certificate_validity_type TO int_viewer;

GRANT SELECT ON TABLE checklist_item TO ext_user;

GRANT SELECT ON TABLE checklist_item TO int_auditor;

GRANT SELECT ON TABLE checklist_item TO int_compliance;

GRANT SELECT ON TABLE checklist_item TO int_coordinator;

GRANT SELECT ON TABLE checklist_item TO int_finance;

GRANT SELECT ON TABLE checklist_item TO int_hr;

GRANT SELECT ON TABLE checklist_item TO int_manager;

GRANT SELECT ON TABLE checklist_item TO int_surveyor;

GRANT SELECT ON TABLE checklist_item TO int_sysadmin;

GRANT SELECT ON TABLE checklist_item TO int_training;

GRANT SELECT ON TABLE checklist_item TO int_viewer;

GRANT SELECT ON TABLE checklist_item_condition TO ext_user;

GRANT SELECT ON TABLE checklist_item_condition TO int_auditor;

GRANT SELECT ON TABLE checklist_item_condition TO int_compliance;

GRANT SELECT ON TABLE checklist_item_condition TO int_coordinator;

GRANT SELECT ON TABLE checklist_item_condition TO int_finance;

GRANT SELECT ON TABLE checklist_item_condition TO int_hr;

GRANT SELECT ON TABLE checklist_item_condition TO int_manager;

GRANT SELECT ON TABLE checklist_item_condition TO int_surveyor;

GRANT SELECT ON TABLE checklist_item_condition TO int_sysadmin;

GRANT SELECT ON TABLE checklist_item_condition TO int_training;

GRANT SELECT ON TABLE checklist_item_condition TO int_viewer;

GRANT SELECT ON TABLE checklist_item_particular TO ext_user;

GRANT SELECT ON TABLE checklist_item_particular TO int_auditor;

GRANT SELECT ON TABLE checklist_item_particular TO int_compliance;

GRANT SELECT ON TABLE checklist_item_particular TO int_coordinator;

GRANT SELECT ON TABLE checklist_item_particular TO int_finance;

GRANT SELECT ON TABLE checklist_item_particular TO int_hr;

GRANT SELECT ON TABLE checklist_item_particular TO int_manager;

GRANT SELECT ON TABLE checklist_item_particular TO int_surveyor;

GRANT SELECT ON TABLE checklist_item_particular TO int_sysadmin;

GRANT SELECT ON TABLE checklist_item_particular TO int_training;

GRANT SELECT ON TABLE checklist_item_particular TO int_viewer;

GRANT SELECT ON TABLE checklist_result TO ext_user;

GRANT SELECT ON TABLE checklist_result TO int_auditor;

GRANT SELECT ON TABLE checklist_result TO int_compliance;

GRANT SELECT ON TABLE checklist_result TO int_coordinator;

GRANT SELECT ON TABLE checklist_result TO int_finance;

GRANT SELECT ON TABLE checklist_result TO int_hr;

GRANT SELECT ON TABLE checklist_result TO int_manager;

GRANT SELECT ON TABLE checklist_result TO int_surveyor;

GRANT SELECT ON TABLE checklist_result TO int_sysadmin;

GRANT SELECT ON TABLE checklist_result TO int_training;

GRANT SELECT ON TABLE checklist_result TO int_viewer;

GRANT SELECT ON TABLE checklist_section TO ext_user;

GRANT SELECT ON TABLE checklist_section TO int_auditor;

GRANT SELECT ON TABLE checklist_section TO int_compliance;

GRANT SELECT ON TABLE checklist_section TO int_coordinator;

GRANT SELECT ON TABLE checklist_section TO int_finance;

GRANT SELECT ON TABLE checklist_section TO int_hr;

GRANT SELECT ON TABLE checklist_section TO int_manager;

GRANT SELECT ON TABLE checklist_section TO int_surveyor;

GRANT SELECT ON TABLE checklist_section TO int_sysadmin;

GRANT SELECT ON TABLE checklist_section TO int_training;

GRANT SELECT ON TABLE checklist_section TO int_viewer;

GRANT SELECT ON TABLE checklist_section_condition TO ext_user;

GRANT SELECT ON TABLE checklist_section_condition TO int_auditor;

GRANT SELECT ON TABLE checklist_section_condition TO int_compliance;

GRANT SELECT ON TABLE checklist_section_condition TO int_coordinator;

GRANT SELECT ON TABLE checklist_section_condition TO int_finance;

GRANT SELECT ON TABLE checklist_section_condition TO int_hr;

GRANT SELECT ON TABLE checklist_section_condition TO int_manager;

GRANT SELECT ON TABLE checklist_section_condition TO int_surveyor;

GRANT SELECT ON TABLE checklist_section_condition TO int_sysadmin;

GRANT SELECT ON TABLE checklist_section_condition TO int_training;

GRANT SELECT ON TABLE checklist_section_condition TO int_viewer;

GRANT SELECT ON TABLE checklist_section_include TO ext_user;

GRANT SELECT ON TABLE checklist_section_include TO int_auditor;

GRANT SELECT ON TABLE checklist_section_include TO int_compliance;

GRANT SELECT ON TABLE checklist_section_include TO int_coordinator;

GRANT SELECT ON TABLE checklist_section_include TO int_finance;

GRANT SELECT ON TABLE checklist_section_include TO int_hr;

GRANT SELECT ON TABLE checklist_section_include TO int_manager;

GRANT SELECT ON TABLE checklist_section_include TO int_surveyor;

GRANT SELECT ON TABLE checklist_section_include TO int_sysadmin;

GRANT SELECT ON TABLE checklist_section_include TO int_training;

GRANT SELECT ON TABLE checklist_section_include TO int_viewer;

GRANT SELECT ON TABLE checklist_template TO ext_user;

GRANT SELECT ON TABLE checklist_template TO int_auditor;

GRANT SELECT ON TABLE checklist_template TO int_compliance;

GRANT SELECT ON TABLE checklist_template TO int_coordinator;

GRANT SELECT ON TABLE checklist_template TO int_finance;

GRANT SELECT ON TABLE checklist_template TO int_hr;

GRANT SELECT ON TABLE checklist_template TO int_manager;

GRANT SELECT ON TABLE checklist_template TO int_surveyor;

GRANT SELECT ON TABLE checklist_template TO int_sysadmin;

GRANT SELECT ON TABLE checklist_template TO int_training;

GRANT SELECT ON TABLE checklist_template TO int_viewer;

GRANT SELECT ON TABLE checklist_template_version TO ext_user;

GRANT SELECT ON TABLE checklist_template_version TO int_auditor;

GRANT SELECT ON TABLE checklist_template_version TO int_compliance;

GRANT SELECT ON TABLE checklist_template_version TO int_coordinator;

GRANT SELECT ON TABLE checklist_template_version TO int_finance;

GRANT SELECT ON TABLE checklist_template_version TO int_hr;

GRANT SELECT ON TABLE checklist_template_version TO int_manager;

GRANT SELECT ON TABLE checklist_template_version TO int_surveyor;

GRANT SELECT ON TABLE checklist_template_version TO int_sysadmin;

GRANT SELECT ON TABLE checklist_template_version TO int_training;

GRANT SELECT ON TABLE checklist_template_version TO int_viewer;

GRANT SELECT ON TABLE class_notation TO ext_user;

GRANT SELECT ON TABLE class_notation TO int_auditor;

GRANT SELECT ON TABLE class_notation TO int_compliance;

GRANT SELECT ON TABLE class_notation TO int_coordinator;

GRANT SELECT ON TABLE class_notation TO int_finance;

GRANT SELECT ON TABLE class_notation TO int_hr;

GRANT SELECT ON TABLE class_notation TO int_manager;

GRANT SELECT ON TABLE class_notation TO int_surveyor;

GRANT SELECT ON TABLE class_notation TO int_sysadmin;

GRANT SELECT ON TABLE class_notation TO int_training;

GRANT SELECT ON TABLE class_notation TO int_viewer;

GRANT SELECT ON TABLE class_notation_parameter TO ext_user;

GRANT SELECT ON TABLE class_notation_parameter TO int_auditor;

GRANT SELECT ON TABLE class_notation_parameter TO int_compliance;

GRANT SELECT ON TABLE class_notation_parameter TO int_coordinator;

GRANT SELECT ON TABLE class_notation_parameter TO int_finance;

GRANT SELECT ON TABLE class_notation_parameter TO int_hr;

GRANT SELECT ON TABLE class_notation_parameter TO int_manager;

GRANT SELECT ON TABLE class_notation_parameter TO int_surveyor;

GRANT SELECT ON TABLE class_notation_parameter TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_parameter TO int_training;

GRANT SELECT ON TABLE class_notation_parameter TO int_viewer;

GRANT SELECT ON TABLE class_notation_ship_type TO ext_user;

GRANT SELECT ON TABLE class_notation_ship_type TO int_auditor;

GRANT SELECT ON TABLE class_notation_ship_type TO int_compliance;

GRANT SELECT ON TABLE class_notation_ship_type TO int_coordinator;

GRANT SELECT ON TABLE class_notation_ship_type TO int_finance;

GRANT SELECT ON TABLE class_notation_ship_type TO int_hr;

GRANT SELECT ON TABLE class_notation_ship_type TO int_manager;

GRANT SELECT ON TABLE class_notation_ship_type TO int_surveyor;

GRANT SELECT ON TABLE class_notation_ship_type TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_ship_type TO int_training;

GRANT SELECT ON TABLE class_notation_ship_type TO int_viewer;

GRANT SELECT ON TABLE class_notation_survey_requirement TO ext_user;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_auditor;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_compliance;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_coordinator;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_finance;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_hr;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_manager;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_surveyor;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_sysadmin;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_training;

GRANT SELECT ON TABLE class_notation_survey_requirement TO int_viewer;

GRANT SELECT ON TABLE class_status TO ext_user;

GRANT SELECT ON TABLE class_status TO int_auditor;

GRANT SELECT ON TABLE class_status TO int_compliance;

GRANT SELECT ON TABLE class_status TO int_coordinator;

GRANT SELECT ON TABLE class_status TO int_finance;

GRANT SELECT ON TABLE class_status TO int_hr;

GRANT SELECT ON TABLE class_status TO int_manager;

GRANT SELECT ON TABLE class_status TO int_surveyor;

GRANT SELECT ON TABLE class_status TO int_sysadmin;

GRANT SELECT ON TABLE class_status TO int_training;

GRANT SELECT ON TABLE class_status TO int_viewer;

GRANT SELECT ON TABLE classification_society TO ext_user;

GRANT SELECT ON TABLE classification_society TO int_auditor;

GRANT SELECT ON TABLE classification_society TO int_compliance;

GRANT SELECT ON TABLE classification_society TO int_coordinator;

GRANT SELECT ON TABLE classification_society TO int_finance;

GRANT SELECT ON TABLE classification_society TO int_hr;

GRANT SELECT ON TABLE classification_society TO int_manager;

GRANT SELECT ON TABLE classification_society TO int_surveyor;

GRANT SELECT ON TABLE classification_society TO int_sysadmin;

GRANT SELECT ON TABLE classification_society TO int_training;

GRANT SELECT ON TABLE classification_society TO int_viewer;

GRANT SELECT ON TABLE document TO ext_user;

GRANT SELECT ON TABLE document TO int_auditor;

GRANT SELECT ON TABLE document TO int_compliance;

GRANT SELECT ON TABLE document TO int_coordinator;

GRANT SELECT ON TABLE document TO int_finance;

GRANT SELECT ON TABLE document TO int_hr;

GRANT SELECT ON TABLE document TO int_manager;

GRANT SELECT ON TABLE document TO int_surveyor;

GRANT SELECT ON TABLE document TO int_sysadmin;

GRANT SELECT ON TABLE document TO int_training;

GRANT SELECT ON TABLE document TO int_viewer;

GRANT SELECT ON TABLE document_version TO ext_user;

GRANT SELECT ON TABLE document_version TO int_auditor;

GRANT SELECT ON TABLE document_version TO int_compliance;

GRANT SELECT ON TABLE document_version TO int_coordinator;

GRANT SELECT ON TABLE document_version TO int_finance;

GRANT SELECT ON TABLE document_version TO int_hr;

GRANT SELECT ON TABLE document_version TO int_manager;

GRANT SELECT ON TABLE document_version TO int_surveyor;

GRANT SELECT ON TABLE document_version TO int_sysadmin;

GRANT SELECT ON TABLE document_version TO int_training;

GRANT SELECT ON TABLE document_version TO int_viewer;

GRANT SELECT ON TABLE equipment_type TO ext_user;

GRANT SELECT ON TABLE equipment_type TO int_auditor;

GRANT SELECT ON TABLE equipment_type TO int_compliance;

GRANT SELECT ON TABLE equipment_type TO int_coordinator;

GRANT SELECT ON TABLE equipment_type TO int_finance;

GRANT SELECT ON TABLE equipment_type TO int_hr;

GRANT SELECT ON TABLE equipment_type TO int_manager;

GRANT SELECT ON TABLE equipment_type TO int_surveyor;

GRANT SELECT ON TABLE equipment_type TO int_sysadmin;

GRANT SELECT ON TABLE equipment_type TO int_training;

GRANT SELECT ON TABLE equipment_type TO int_viewer;

GRANT SELECT ON TABLE finding_status TO ext_user;

GRANT SELECT ON TABLE finding_status TO int_auditor;

GRANT SELECT ON TABLE finding_status TO int_compliance;

GRANT SELECT ON TABLE finding_status TO int_coordinator;

GRANT SELECT ON TABLE finding_status TO int_finance;

GRANT SELECT ON TABLE finding_status TO int_hr;

GRANT SELECT ON TABLE finding_status TO int_manager;

GRANT SELECT ON TABLE finding_status TO int_surveyor;

GRANT SELECT ON TABLE finding_status TO int_sysadmin;

GRANT SELECT ON TABLE finding_status TO int_training;

GRANT SELECT ON TABLE finding_status TO int_viewer;

GRANT SELECT ON TABLE finding_type TO ext_user;

GRANT SELECT ON TABLE finding_type TO int_auditor;

GRANT SELECT ON TABLE finding_type TO int_compliance;

GRANT SELECT ON TABLE finding_type TO int_coordinator;

GRANT SELECT ON TABLE finding_type TO int_finance;

GRANT SELECT ON TABLE finding_type TO int_hr;

GRANT SELECT ON TABLE finding_type TO int_manager;

GRANT SELECT ON TABLE finding_type TO int_surveyor;

GRANT SELECT ON TABLE finding_type TO int_sysadmin;

GRANT SELECT ON TABLE finding_type TO int_training;

GRANT SELECT ON TABLE finding_type TO int_viewer;

GRANT SELECT ON TABLE flag TO ext_user;

GRANT SELECT ON TABLE flag TO int_auditor;

GRANT SELECT ON TABLE flag TO int_compliance;

GRANT SELECT ON TABLE flag TO int_coordinator;

GRANT SELECT ON TABLE flag TO int_finance;

GRANT SELECT ON TABLE flag TO int_hr;

GRANT SELECT ON TABLE flag TO int_manager;

GRANT SELECT ON TABLE flag TO int_surveyor;

GRANT SELECT ON TABLE flag TO int_sysadmin;

GRANT SELECT ON TABLE flag TO int_training;

GRANT SELECT ON TABLE flag TO int_viewer;

GRANT SELECT ON TABLE flag_cert_authorization TO ext_user;

GRANT SELECT ON TABLE flag_cert_authorization TO int_auditor;

GRANT SELECT ON TABLE flag_cert_authorization TO int_compliance;

GRANT SELECT ON TABLE flag_cert_authorization TO int_coordinator;

GRANT SELECT ON TABLE flag_cert_authorization TO int_finance;

GRANT SELECT ON TABLE flag_cert_authorization TO int_hr;

GRANT SELECT ON TABLE flag_cert_authorization TO int_manager;

GRANT SELECT ON TABLE flag_cert_authorization TO int_surveyor;

GRANT SELECT ON TABLE flag_cert_authorization TO int_sysadmin;

GRANT SELECT ON TABLE flag_cert_authorization TO int_training;

GRANT SELECT ON TABLE flag_cert_authorization TO int_viewer;

GRANT SELECT ON TABLE flag_ro_agreement TO int_auditor;

GRANT SELECT ON TABLE flag_ro_agreement TO int_compliance;

GRANT SELECT ON TABLE flag_ro_agreement TO int_coordinator;

GRANT SELECT ON TABLE flag_ro_agreement TO int_finance;

GRANT SELECT ON TABLE flag_ro_agreement TO int_hr;

GRANT SELECT ON TABLE flag_ro_agreement TO int_manager;

GRANT SELECT ON TABLE flag_ro_agreement TO int_surveyor;

GRANT SELECT ON TABLE flag_ro_agreement TO int_sysadmin;

GRANT SELECT ON TABLE flag_ro_agreement TO int_training;

GRANT SELECT ON TABLE flag_ro_agreement TO int_viewer;

GRANT SELECT ON TABLE flag_survey_authorization TO ext_user;

GRANT SELECT ON TABLE flag_survey_authorization TO int_auditor;

GRANT SELECT ON TABLE flag_survey_authorization TO int_compliance;

GRANT SELECT ON TABLE flag_survey_authorization TO int_coordinator;

GRANT SELECT ON TABLE flag_survey_authorization TO int_finance;

GRANT SELECT ON TABLE flag_survey_authorization TO int_hr;

GRANT SELECT ON TABLE flag_survey_authorization TO int_manager;

GRANT SELECT ON TABLE flag_survey_authorization TO int_surveyor;

GRANT SELECT ON TABLE flag_survey_authorization TO int_sysadmin;

GRANT SELECT ON TABLE flag_survey_authorization TO int_training;

GRANT SELECT ON TABLE flag_survey_authorization TO int_viewer;

GRANT SELECT ON TABLE notation_compatibility TO ext_user;

GRANT SELECT ON TABLE notation_compatibility TO int_auditor;

GRANT SELECT ON TABLE notation_compatibility TO int_compliance;

GRANT SELECT ON TABLE notation_compatibility TO int_coordinator;

GRANT SELECT ON TABLE notation_compatibility TO int_finance;

GRANT SELECT ON TABLE notation_compatibility TO int_hr;

GRANT SELECT ON TABLE notation_compatibility TO int_manager;

GRANT SELECT ON TABLE notation_compatibility TO int_surveyor;

GRANT SELECT ON TABLE notation_compatibility TO int_sysadmin;

GRANT SELECT ON TABLE notation_compatibility TO int_training;

GRANT SELECT ON TABLE notation_compatibility TO int_viewer;

GRANT SELECT ON TABLE notation_group TO ext_user;

GRANT SELECT ON TABLE notation_group TO int_auditor;

GRANT SELECT ON TABLE notation_group TO int_compliance;

GRANT SELECT ON TABLE notation_group TO int_coordinator;

GRANT SELECT ON TABLE notation_group TO int_finance;

GRANT SELECT ON TABLE notation_group TO int_hr;

GRANT SELECT ON TABLE notation_group TO int_manager;

GRANT SELECT ON TABLE notation_group TO int_surveyor;

GRANT SELECT ON TABLE notation_group TO int_sysadmin;

GRANT SELECT ON TABLE notation_group TO int_training;

GRANT SELECT ON TABLE notation_group TO int_viewer;

GRANT SELECT ON TABLE notation_group_rendering TO ext_user;

GRANT SELECT ON TABLE notation_group_rendering TO int_auditor;

GRANT SELECT ON TABLE notation_group_rendering TO int_compliance;

GRANT SELECT ON TABLE notation_group_rendering TO int_coordinator;

GRANT SELECT ON TABLE notation_group_rendering TO int_finance;

GRANT SELECT ON TABLE notation_group_rendering TO int_hr;

GRANT SELECT ON TABLE notation_group_rendering TO int_manager;

GRANT SELECT ON TABLE notation_group_rendering TO int_surveyor;

GRANT SELECT ON TABLE notation_group_rendering TO int_sysadmin;

GRANT SELECT ON TABLE notation_group_rendering TO int_training;

GRANT SELECT ON TABLE notation_group_rendering TO int_viewer;

GRANT SELECT ON TABLE notation_status_reason TO ext_user;

GRANT SELECT ON TABLE notation_status_reason TO int_auditor;

GRANT SELECT ON TABLE notation_status_reason TO int_compliance;

GRANT SELECT ON TABLE notation_status_reason TO int_coordinator;

GRANT SELECT ON TABLE notation_status_reason TO int_finance;

GRANT SELECT ON TABLE notation_status_reason TO int_hr;

GRANT SELECT ON TABLE notation_status_reason TO int_manager;

GRANT SELECT ON TABLE notation_status_reason TO int_surveyor;

GRANT SELECT ON TABLE notation_status_reason TO int_sysadmin;

GRANT SELECT ON TABLE notation_status_reason TO int_training;

GRANT SELECT ON TABLE notation_status_reason TO int_viewer;

GRANT SELECT ON TABLE org_unit TO ext_user;

GRANT SELECT ON TABLE org_unit TO int_auditor;

GRANT SELECT ON TABLE org_unit TO int_compliance;

GRANT SELECT ON TABLE org_unit TO int_coordinator;

GRANT SELECT ON TABLE org_unit TO int_finance;

GRANT SELECT ON TABLE org_unit TO int_hr;

GRANT SELECT ON TABLE org_unit TO int_manager;

GRANT SELECT ON TABLE org_unit TO int_surveyor;

GRANT SELECT ON TABLE org_unit TO int_sysadmin;

GRANT SELECT ON TABLE org_unit TO int_training;

GRANT SELECT ON TABLE org_unit TO int_viewer;

GRANT SELECT ON TABLE org_unit_alias TO int_auditor;

GRANT SELECT ON TABLE org_unit_alias TO int_compliance;

GRANT SELECT ON TABLE org_unit_alias TO int_coordinator;

GRANT SELECT ON TABLE org_unit_alias TO int_finance;

GRANT SELECT ON TABLE org_unit_alias TO int_hr;

GRANT SELECT ON TABLE org_unit_alias TO int_manager;

GRANT SELECT ON TABLE org_unit_alias TO int_surveyor;

GRANT SELECT ON TABLE org_unit_alias TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_alias TO int_training;

GRANT SELECT ON TABLE org_unit_alias TO int_viewer;

GRANT SELECT ON TABLE org_unit_alias TO worker;

GRANT SELECT ON TABLE org_unit_coverage TO int_auditor;

GRANT SELECT ON TABLE org_unit_coverage TO int_compliance;

GRANT SELECT ON TABLE org_unit_coverage TO int_coordinator;

GRANT SELECT ON TABLE org_unit_coverage TO int_finance;

GRANT SELECT ON TABLE org_unit_coverage TO int_hr;

GRANT SELECT ON TABLE org_unit_coverage TO int_manager;

GRANT SELECT ON TABLE org_unit_coverage TO int_surveyor;

GRANT SELECT ON TABLE org_unit_coverage TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_coverage TO int_training;

GRANT SELECT ON TABLE org_unit_coverage TO int_viewer;

GRANT SELECT ON TABLE org_unit_type TO int_auditor;

GRANT SELECT ON TABLE org_unit_type TO int_compliance;

GRANT SELECT ON TABLE org_unit_type TO int_coordinator;

GRANT SELECT ON TABLE org_unit_type TO int_finance;

GRANT SELECT ON TABLE org_unit_type TO int_hr;

GRANT SELECT ON TABLE org_unit_type TO int_manager;

GRANT SELECT ON TABLE org_unit_type TO int_surveyor;

GRANT SELECT ON TABLE org_unit_type TO int_sysadmin;

GRANT SELECT ON TABLE org_unit_type TO int_training;

GRANT SELECT ON TABLE org_unit_type TO int_viewer;

GRANT SELECT ON TABLE region TO int_auditor;

GRANT SELECT ON TABLE region TO int_compliance;

GRANT SELECT ON TABLE region TO int_coordinator;

GRANT SELECT ON TABLE region TO int_finance;

GRANT SELECT ON TABLE region TO int_hr;

GRANT SELECT ON TABLE region TO int_manager;

GRANT SELECT ON TABLE region TO int_surveyor;

GRANT SELECT ON TABLE region TO int_sysadmin;

GRANT SELECT ON TABLE region TO int_training;

GRANT SELECT ON TABLE region TO int_viewer;

GRANT SELECT ON TABLE report_amendment_reason TO int_auditor;

GRANT SELECT ON TABLE report_amendment_reason TO int_compliance;

GRANT SELECT ON TABLE report_amendment_reason TO int_coordinator;

GRANT SELECT ON TABLE report_amendment_reason TO int_finance;

GRANT SELECT ON TABLE report_amendment_reason TO int_hr;

GRANT SELECT ON TABLE report_amendment_reason TO int_manager;

GRANT SELECT ON TABLE report_amendment_reason TO int_surveyor;

GRANT SELECT ON TABLE report_amendment_reason TO int_sysadmin;

GRANT SELECT ON TABLE report_amendment_reason TO int_training;

GRANT SELECT ON TABLE report_amendment_reason TO int_viewer;

GRANT SELECT ON TABLE report_document_requirement TO int_auditor;

GRANT SELECT ON TABLE report_document_requirement TO int_compliance;

GRANT SELECT ON TABLE report_document_requirement TO int_coordinator;

GRANT SELECT ON TABLE report_document_requirement TO int_finance;

GRANT SELECT ON TABLE report_document_requirement TO int_hr;

GRANT SELECT ON TABLE report_document_requirement TO int_manager;

GRANT SELECT ON TABLE report_document_requirement TO int_surveyor;

GRANT SELECT ON TABLE report_document_requirement TO int_sysadmin;

GRANT SELECT ON TABLE report_document_requirement TO int_training;

GRANT SELECT ON TABLE report_document_requirement TO int_viewer;

GRANT SELECT ON TABLE report_workflow_type TO int_auditor;

GRANT SELECT ON TABLE report_workflow_type TO int_compliance;

GRANT SELECT ON TABLE report_workflow_type TO int_coordinator;

GRANT SELECT ON TABLE report_workflow_type TO int_finance;

GRANT SELECT ON TABLE report_workflow_type TO int_hr;

GRANT SELECT ON TABLE report_workflow_type TO int_manager;

GRANT SELECT ON TABLE report_workflow_type TO int_surveyor;

GRANT SELECT ON TABLE report_workflow_type TO int_sysadmin;

GRANT SELECT ON TABLE report_workflow_type TO int_training;

GRANT SELECT ON TABLE report_workflow_type TO int_viewer;

GRANT SELECT ON TABLE routing_rule TO int_auditor;

GRANT SELECT ON TABLE routing_rule TO int_compliance;

GRANT SELECT ON TABLE routing_rule TO int_coordinator;

GRANT SELECT ON TABLE routing_rule TO int_finance;

GRANT SELECT ON TABLE routing_rule TO int_hr;

GRANT SELECT ON TABLE routing_rule TO int_manager;

GRANT SELECT ON TABLE routing_rule TO int_surveyor;

GRANT SELECT ON TABLE routing_rule TO int_sysadmin;

GRANT SELECT ON TABLE routing_rule TO int_training;

GRANT SELECT ON TABLE routing_rule TO int_viewer;

GRANT SELECT ON TABLE ship_status TO ext_user;

GRANT SELECT ON TABLE ship_status TO int_auditor;

GRANT SELECT ON TABLE ship_status TO int_compliance;

GRANT SELECT ON TABLE ship_status TO int_coordinator;

GRANT SELECT ON TABLE ship_status TO int_finance;

GRANT SELECT ON TABLE ship_status TO int_hr;

GRANT SELECT ON TABLE ship_status TO int_manager;

GRANT SELECT ON TABLE ship_status TO int_surveyor;

GRANT SELECT ON TABLE ship_status TO int_sysadmin;

GRANT SELECT ON TABLE ship_status TO int_training;

GRANT SELECT ON TABLE ship_status TO int_viewer;

GRANT SELECT ON TABLE space_type TO ext_user;

GRANT SELECT ON TABLE space_type TO int_auditor;

GRANT SELECT ON TABLE space_type TO int_compliance;

GRANT SELECT ON TABLE space_type TO int_coordinator;

GRANT SELECT ON TABLE space_type TO int_finance;

GRANT SELECT ON TABLE space_type TO int_hr;

GRANT SELECT ON TABLE space_type TO int_manager;

GRANT SELECT ON TABLE space_type TO int_surveyor;

GRANT SELECT ON TABLE space_type TO int_sysadmin;

GRANT SELECT ON TABLE space_type TO int_training;

GRANT SELECT ON TABLE space_type TO int_viewer;

GRANT SELECT ON TABLE survey_audit_catalog TO ext_user;

GRANT SELECT ON TABLE survey_audit_catalog TO int_auditor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_compliance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_catalog TO int_finance;

GRANT SELECT ON TABLE survey_audit_catalog TO int_hr;

GRANT SELECT ON TABLE survey_audit_catalog TO int_manager;

GRANT SELECT ON TABLE survey_audit_catalog TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_catalog TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_catalog TO int_training;

GRANT SELECT ON TABLE survey_audit_catalog TO int_viewer;

GRANT SELECT ON TABLE survey_audit_status TO ext_user;

GRANT SELECT ON TABLE survey_audit_status TO int_auditor;

GRANT SELECT ON TABLE survey_audit_status TO int_compliance;

GRANT SELECT ON TABLE survey_audit_status TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_status TO int_finance;

GRANT SELECT ON TABLE survey_audit_status TO int_hr;

GRANT SELECT ON TABLE survey_audit_status TO int_manager;

GRANT SELECT ON TABLE survey_audit_status TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_status TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_status TO int_training;

GRANT SELECT ON TABLE survey_audit_status TO int_viewer;

GRANT SELECT ON TABLE survey_audit_type TO ext_user;

GRANT SELECT ON TABLE survey_audit_type TO int_auditor;

GRANT SELECT ON TABLE survey_audit_type TO int_compliance;

GRANT SELECT ON TABLE survey_audit_type TO int_coordinator;

GRANT SELECT ON TABLE survey_audit_type TO int_finance;

GRANT SELECT ON TABLE survey_audit_type TO int_hr;

GRANT SELECT ON TABLE survey_audit_type TO int_manager;

GRANT SELECT ON TABLE survey_audit_type TO int_surveyor;

GRANT SELECT ON TABLE survey_audit_type TO int_sysadmin;

GRANT SELECT ON TABLE survey_audit_type TO int_training;

GRANT SELECT ON TABLE survey_audit_type TO int_viewer;

GRANT SELECT ON TABLE survey_documentation TO ext_user;

GRANT SELECT ON TABLE survey_documentation TO int_auditor;

GRANT SELECT ON TABLE survey_documentation TO int_compliance;

GRANT SELECT ON TABLE survey_documentation TO int_coordinator;

GRANT SELECT ON TABLE survey_documentation TO int_finance;

GRANT SELECT ON TABLE survey_documentation TO int_hr;

GRANT SELECT ON TABLE survey_documentation TO int_manager;

GRANT SELECT ON TABLE survey_documentation TO int_surveyor;

GRANT SELECT ON TABLE survey_documentation TO int_sysadmin;

GRANT SELECT ON TABLE survey_documentation TO int_training;

GRANT SELECT ON TABLE survey_documentation TO int_viewer;

GRANT SELECT ON TABLE survey_preparation TO ext_user;

GRANT SELECT ON TABLE survey_preparation TO int_auditor;

GRANT SELECT ON TABLE survey_preparation TO int_compliance;

GRANT SELECT ON TABLE survey_preparation TO int_coordinator;

GRANT SELECT ON TABLE survey_preparation TO int_finance;

GRANT SELECT ON TABLE survey_preparation TO int_hr;

GRANT SELECT ON TABLE survey_preparation TO int_manager;

GRANT SELECT ON TABLE survey_preparation TO int_surveyor;

GRANT SELECT ON TABLE survey_preparation TO int_sysadmin;

GRANT SELECT ON TABLE survey_preparation TO int_training;

GRANT SELECT ON TABLE survey_preparation TO int_viewer;

GRANT SELECT ON TABLE survey_preparation_section TO ext_user;

GRANT SELECT ON TABLE survey_preparation_section TO int_auditor;

GRANT SELECT ON TABLE survey_preparation_section TO int_compliance;

GRANT SELECT ON TABLE survey_preparation_section TO int_coordinator;

GRANT SELECT ON TABLE survey_preparation_section TO int_finance;

GRANT SELECT ON TABLE survey_preparation_section TO int_hr;

GRANT SELECT ON TABLE survey_preparation_section TO int_manager;

GRANT SELECT ON TABLE survey_preparation_section TO int_surveyor;

GRANT SELECT ON TABLE survey_preparation_section TO int_sysadmin;

GRANT SELECT ON TABLE survey_preparation_section TO int_training;

GRANT SELECT ON TABLE survey_preparation_section TO int_viewer;

GRANT SELECT ON TABLE vessel_type_iacs TO ext_user;

GRANT SELECT ON TABLE vessel_type_iacs TO int_auditor;

GRANT SELECT ON TABLE vessel_type_iacs TO int_compliance;

GRANT SELECT ON TABLE vessel_type_iacs TO int_coordinator;

GRANT SELECT ON TABLE vessel_type_iacs TO int_finance;

GRANT SELECT ON TABLE vessel_type_iacs TO int_hr;

GRANT SELECT ON TABLE vessel_type_iacs TO int_manager;

GRANT SELECT ON TABLE vessel_type_iacs TO int_surveyor;

GRANT SELECT ON TABLE vessel_type_iacs TO int_sysadmin;

GRANT SELECT ON TABLE vessel_type_iacs TO int_training;

GRANT SELECT ON TABLE vessel_type_iacs TO int_viewer;

GRANT SELECT ON TABLE vessel_type_mms TO ext_user;

GRANT SELECT ON TABLE vessel_type_mms TO int_auditor;

GRANT SELECT ON TABLE vessel_type_mms TO int_compliance;

GRANT SELECT ON TABLE vessel_type_mms TO int_coordinator;

GRANT SELECT ON TABLE vessel_type_mms TO int_finance;

GRANT SELECT ON TABLE vessel_type_mms TO int_hr;

GRANT SELECT ON TABLE vessel_type_mms TO int_manager;

GRANT SELECT ON TABLE vessel_type_mms TO int_surveyor;

GRANT SELECT ON TABLE vessel_type_mms TO int_sysadmin;

GRANT SELECT ON TABLE vessel_type_mms TO int_training;

GRANT SELECT ON TABLE vessel_type_mms TO int_viewer;

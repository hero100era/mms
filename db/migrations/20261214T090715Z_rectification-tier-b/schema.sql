-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

REVOKE EXECUTE ON FUNCTION assert_job_competence(p_job_id uuid, p_user_id uuid, p_assignment_role text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION ext_can_read_ship(p_ship_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_missing_competence_cells(p_job_id uuid, p_user_id uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION ext_can_read_ship(p_ship_id uuid) TO ext_user;

-- ===== schema: core  (pgschema 1.14.1) =====

set local search_path = core;

DROP VIEW IF EXISTS api.report_amendment_reasons;
ALTER TABLE report_amendment_reason DROP COLUMN allows_void;

-- ===== schema: party  (pgschema 1.14.1) =====

set local search_path = party;

ALTER TABLE organization
ADD COLUMN portal_visible_party_roles text[] DEFAULT ARRAY['registered_owner', 'bareboat_charterer', 'doc_company', 'ism_manager', 'isps_operator', 'commercial_operator', 'builder', 'agent', 'mlc_owner'] NOT NULL CONSTRAINT organization_portal_visible_party_roles_ck CHECK (portal_visible_party_roles <@ ARRAY['registered_owner'::text, 'bareboat_charterer'::text, 'doc_company'::text, 'ism_manager'::text, 'isps_operator'::text, 'commercial_operator'::text, 'builder'::text, 'agent'::text, 'mlc_owner'::text]);

-- ===== schema: iam  (pgschema 1.14.1) =====

set local search_path = iam;

CREATE TABLE IF NOT EXISTS privileged_change (
    id uuid DEFAULT uuidv7(),
    change_kind text NOT NULL,
    target_entity_type text NOT NULL,
    target_entity_id uuid,
    target_user_id uuid,
    payload jsonb DEFAULT '{}' NOT NULL,
    reason text NOT NULL,
    status text DEFAULT 'pending' NOT NULL,
    proposed_by uuid NOT NULL,
    proposed_at timestamptz DEFAULT now() NOT NULL,
    expires_at timestamptz DEFAULT (now() + '7 days'::interval) NOT NULL,
    decided_by uuid,
    decided_at timestamptz,
    decision_note text,
    executed_at timestamptz,
    execution_result jsonb,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT privileged_change_pkey PRIMARY KEY (id),
    CONSTRAINT privileged_change_kind_ck CHECK (change_kind IN ('role_grant'::text, 'role_revoke'::text, 'competence_bypass'::text, 'authority_rule_change'::text, 'break_glass_register'::text)),
    CONSTRAINT privileged_change_reason_ck CHECK (btrim(reason) <> ''::text),
    CONSTRAINT privileged_change_sod_approver_ck CHECK (decided_by IS NULL OR decided_by <> proposed_by),
    CONSTRAINT privileged_change_sod_approver_target_ck CHECK (decided_by IS NULL OR target_user_id IS NULL OR decided_by <> target_user_id),
    CONSTRAINT privileged_change_sod_proposer_target_ck CHECK (target_user_id IS NULL OR proposed_by <> target_user_id),
    CONSTRAINT privileged_change_status_ck CHECK (status IN ('pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text, 'expired'::text))
);

CREATE INDEX IF NOT EXISTS privileged_change_kind_ix ON privileged_change (change_kind, status);

CREATE INDEX IF NOT EXISTS privileged_change_status_ix ON privileged_change (status, proposed_at DESC);

CREATE INDEX IF NOT EXISTS privileged_change_target_user_ix ON privileged_change (target_user_id) WHERE (target_user_id IS NOT NULL);

ALTER TABLE privileged_change ENABLE ROW LEVEL SECURITY;

CREATE POLICY privileged_change_governance_read ON privileged_change FOR SELECT TO int_compliance, int_hr, int_manager, int_sysadmin USING (true);

ALTER TABLE privileged_change
ADD CONSTRAINT privileged_change_decided_by_fk FOREIGN KEY (decided_by) REFERENCES app_user (id);

ALTER TABLE privileged_change
ADD CONSTRAINT privileged_change_proposed_by_fk FOREIGN KEY (proposed_by) REFERENCES app_user (id);

ALTER TABLE privileged_change
ADD CONSTRAINT privileged_change_target_user_fk FOREIGN KEY (target_user_id) REFERENCES app_user (id);

CREATE OR REPLACE TRIGGER privileged_change_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON privileged_change
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER privileged_change_stamp
    BEFORE INSERT OR UPDATE ON privileged_change
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE privileged_change TO int_compliance;

GRANT SELECT ON TABLE privileged_change TO int_hr;

GRANT SELECT ON TABLE privileged_change TO int_manager;

GRANT SELECT ON TABLE privileged_change TO int_sysadmin;

-- ===== schema: fleet  (pgschema 1.14.1) =====

set local search_path = fleet;

ALTER POLICY certificate_ext_read ON certificate USING ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (private.ext_can_read_ship(certificate.ship_id)));

ALTER POLICY finding_comment_ext_read ON finding_comment USING ((is_private IS FALSE) AND ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (private.ext_can_read_ship(finding_comment.ship_id))));

ALTER POLICY ship_ext_read ON ship USING (private.ext_can_read_ship(ship.id));

ALTER POLICY ship_breakdown_ext_read ON ship_breakdown USING (private.ext_can_read_ship(ship_breakdown.ship_id));

ALTER POLICY ship_class_notation_ext_read ON ship_class_notation USING ((status = ANY (ARRAY['active', 'suspended', 'withdrawn'])) AND (private.ext_can_read_ship(ship_class_notation.ship_id)));

ALTER POLICY ship_class_notation_event_ext_read ON ship_class_notation_event USING ((event_type = ANY (ARRAY['assigned', 'suspended', 'reinstated', 'withdrawn', 'amended', 'superseded'])) AND (private.ext_can_read_ship(ship_class_notation_event.ship_id)));

ALTER POLICY survey_audit_ext_read ON survey_audit USING ((org_id = ANY (( SELECT private.my_org_ids() AS my_org_ids)::uuid[])) OR (private.ext_can_read_ship(survey_audit.ship_id)) OR (EXISTS ( SELECT 1 FROM certificate c WHERE (c.id = survey_audit.certificate_id))));

ALTER POLICY survey_cycle_ext_read ON survey_cycle USING (private.ext_can_read_ship(survey_cycle.ship_id));

ALTER POLICY survey_schedule_event_ext_read ON survey_schedule_event USING (private.ext_can_read_ship(survey_schedule_event.ship_id));

-- ===== schema: survey  (pgschema 1.14.1) =====

set local search_path = survey;

CREATE TABLE IF NOT EXISTS job_competence_bypass (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    user_id uuid NOT NULL,
    assignment_role text NOT NULL,
    missing_cells text[] NOT NULL,
    reason text NOT NULL,
    requested_by uuid NOT NULL,
    approved_by uuid NOT NULL,
    valid_until timestamptz NOT NULL,
    privileged_change_id uuid,
    revoked_at timestamptz,
    revoked_by uuid,
    revoke_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT job_competence_bypass_pk PRIMARY KEY (id),
    CONSTRAINT job_competence_bypass_cells_ck CHECK (cardinality(missing_cells) > 0),
    CONSTRAINT job_competence_bypass_reason_ck CHECK (btrim(reason) <> ''::text),
    CONSTRAINT job_competence_bypass_role_ck CHECK (assignment_role IN ('lead'::text, 'reviewer'::text)),
    CONSTRAINT job_competence_bypass_sod_ck CHECK (approved_by <> requested_by AND approved_by <> user_id AND requested_by <> user_id)
);

CREATE INDEX IF NOT EXISTS job_competence_bypass_lookup_ix ON job_competence_bypass (job_id, user_id, assignment_role) WHERE (revoked_at IS NULL);

ALTER TABLE job_competence_bypass ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_competence_bypass_staff_read ON job_competence_bypass FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_training, int_viewer USING (private.can_read_job(job_id));

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_approved_by_fk FOREIGN KEY (approved_by) REFERENCES iam.app_user (id);

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_job_fk FOREIGN KEY (job_id) REFERENCES job (id) ON DELETE RESTRICT;

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_pc_fk FOREIGN KEY (privileged_change_id) REFERENCES iam.privileged_change (id) ON DELETE SET NULL;

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_requested_by_fk FOREIGN KEY (requested_by) REFERENCES iam.app_user (id);

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE job_competence_bypass
ADD CONSTRAINT job_competence_bypass_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER job_competence_bypass_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON job_competence_bypass
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER job_competence_bypass_stamp
    BEFORE INSERT OR UPDATE ON job_competence_bypass
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE job_report ADD COLUMN last_review_decision text;

ALTER TABLE job_report ADD COLUMN last_review_comments text;

ALTER TABLE job_report DROP CONSTRAINT job_report_released_ck;

ALTER TABLE survey.job_report
ADD CONSTRAINT job_report_released_ck CHECK ((status IN ('released'::text, 'superseded'::text)) = (released_at IS NOT NULL)) NOT VALID;

ALTER TABLE survey.job_report VALIDATE CONSTRAINT job_report_released_ck;

ALTER TABLE job_report DROP CONSTRAINT job_report_status_ck;

ALTER TABLE survey.job_report
ADD CONSTRAINT job_report_status_ck CHECK (status IN ('draft'::text, 'onboard_approved'::text, 'countersign_pending'::text, 'under_review'::text, 'approved'::text, 'released'::text, 'superseded'::text)) NOT VALID;

ALTER TABLE survey.job_report VALIDATE CONSTRAINT job_report_status_ck;

ALTER TABLE job_report_event DROP CONSTRAINT job_report_event_type_ck;

ALTER TABLE survey.job_report_event
ADD CONSTRAINT job_report_event_type_ck CHECK (event_type IN ('created'::text, 'onboard_approved'::text, 'certificate_superseded'::text, 'submitted'::text, 'countersigned'::text, 'countersign_returned'::text, 'review_approved'::text, 'revision_requested'::text, 'rejected'::text, 'released'::text, 'amendment_opened'::text, 'superseded'::text)) NOT VALID;

ALTER TABLE survey.job_report_event VALIDATE CONSTRAINT job_report_event_type_ck;

GRANT SELECT ON TABLE job_competence_bypass TO int_auditor;

GRANT SELECT ON TABLE job_competence_bypass TO int_compliance;

GRANT SELECT ON TABLE job_competence_bypass TO int_coordinator;

GRANT SELECT ON TABLE job_competence_bypass TO int_finance;

GRANT SELECT ON TABLE job_competence_bypass TO int_hr;

GRANT SELECT ON TABLE job_competence_bypass TO int_manager;

GRANT SELECT ON TABLE job_competence_bypass TO int_surveyor;

GRANT SELECT ON TABLE job_competence_bypass TO int_sysadmin;

GRANT SELECT ON TABLE job_competence_bypass TO int_training;

GRANT SELECT ON TABLE job_competence_bypass TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION job_report_void(p_job_report_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION job_report_void(p_job_report_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION job_report_void(p_job_report_id uuid, p_expected_row_version integer, p_reason_code text, p_reason_text text) FROM int_manager;

DROP FUNCTION IF EXISTS job_report_void(uuid, integer, text, text);

CREATE OR REPLACE FUNCTION job_competence_bypass_revoke(
    p_bypass_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_b survey.job_competence_bypass;
begin
  if private.uid() is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if private.active_role() not in ('int_manager', 'int_compliance') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_b from survey.job_competence_bypass where id = p_bypass_id for update;
  if not found then
    raise exception 'competence_bypass_not_found' using errcode = 'P0002';
  end if;
  if not private.can_read_job(v_b.job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;
  if v_b.revoked_at is not null then
    raise exception 'competence_bypass_already_revoked' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason), null);

  update survey.job_competence_bypass
     set revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = btrim(p_reason),
         updated_by = private.uid()
   where id = p_bypass_id;

  perform private.emit_event(
    'survey.job.competence_bypass_revoked', 'success', 'job_competence_bypass', p_bypass_id,
    null, btrim(p_reason),
    jsonb_build_object('job_id', v_b.job_id, 'user_id', v_b.user_id, 'assignment_role', v_b.assignment_role)
  );

  return p_bypass_id;
end;
$$;

CREATE OR REPLACE FUNCTION organization_portal_visibility_set(
    p_org_id uuid,
    p_party_roles text[],
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.active_role();
  v_org party.organization;
  v_clean_roles text[];
  v_allowed text[] := array[
    'registered_owner', 'bareboat_charterer', 'doc_company', 'ism_manager',
    'isps_operator', 'commercial_operator', 'builder', 'agent', 'mlc_owner'
  ]::text[];
begin
  if private.uid() is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_org from party.organization where id = p_org_id for update;
  if not found then
    raise exception 'organization_not_found' using errcode = 'P0002';
  end if;

  if v_role = 'ext_user' then
    if not (p_org_id = any (private.my_admin_org_ids())) then
      raise exception 'org_admin_required' using errcode = '42501';
    end if;
  elsif v_role in ('int_manager', 'int_sysadmin') then
    if v_org.responsible_office_unit_id is not null then
      perform private.assert_in_scope(v_org.responsible_office_unit_id);
    end if;
  else
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select coalesce(array_agg(distinct r order by r), '{}'::text[])
    into v_clean_roles
    from unnest(coalesce(p_party_roles, '{}'::text[])) as r;

  if not (v_clean_roles <@ v_allowed) then
    raise exception 'invalid_party_role' using errcode = '22023';
  end if;

  perform private.set_change_context(btrim(p_reason), p_org_id);

  update party.organization
     set portal_visible_party_roles = v_clean_roles,
         updated_by = private.uid()
   where id = p_org_id;

  perform private.emit_event(
    'party.organization.portal_visibility_updated', 'success', 'organization', p_org_id,
    v_org.responsible_office_unit_id, btrim(p_reason),
    jsonb_build_object(
      'previous_roles', to_jsonb(v_org.portal_visible_party_roles),
      'portal_visible_party_roles', to_jsonb(v_clean_roles)
    )
  );

  return p_org_id;
end;
$$;

CREATE OR REPLACE FUNCTION privileged_change_approve(
    p_change_id uuid,
    p_expected_row_version integer,
    p_decision_note text
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_pc iam.privileged_change;
  v_changed int;
  v_result jsonb := '{}'::jsonb;
  v_bypass_id uuid;
  v_missing text[];
  v_valid_until timestamptz;
  v_role_assignment_id uuid;
  v_scope_type text;
  v_scope_unit_id uuid;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_decision_note is null or btrim(p_decision_note) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_pc from iam.privileged_change where id = p_change_id for update;
  if not found then
    raise exception 'privileged_change_not_found' using errcode = 'P0002';
  end if;
  if v_pc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_pc.status <> 'pending' then
    raise exception 'invalid_state_transition: privileged change is already %', v_pc.status using errcode = '22023';
  end if;
  if v_pc.expires_at <= now() then
    update iam.privileged_change
       set status = 'expired',
           updated_by = v_uid
     where id = p_change_id;
    raise exception 'privileged_change_expired' using errcode = '22023';
  end if;

  -- Strict four-eyes separation of duties
  if v_uid = v_pc.proposed_by then
    raise exception 'four_eyes_violation: proposer cannot approve own privileged change' using errcode = '42501';
  end if;
  if v_pc.target_user_id is not null and v_uid = v_pc.target_user_id then
    raise exception 'four_eyes_violation: target user cannot approve own privileged change' using errcode = '42501';
  end if;

  -- Role / authority check by change kind
  if v_pc.change_kind = 'competence_bypass' then
    if v_role not in ('int_manager', 'int_compliance') then
      raise exception 'insufficient_privilege: manager or compliance required to approve competence bypass' using errcode = '42501';
    end if;
    if not private.can_read_job(v_pc.target_entity_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  elsif v_pc.change_kind in ('role_grant', 'role_revoke', 'break_glass_register') then
    if v_role not in ('int_sysadmin', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif v_pc.change_kind = 'authority_rule_change' then
    if v_role not in ('int_compliance', 'int_manager') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(btrim(p_decision_note), null);

  -- Execute governed action atomically
  if v_pc.change_kind = 'competence_bypass' then
    v_missing := coalesce(
      array(select jsonb_array_elements_text(v_pc.payload->'missing_cells')),
      private.job_missing_competence_cells(v_pc.target_entity_id, v_pc.target_user_id)
    );
    if cardinality(v_missing) = 0 then
      v_missing := private.job_missing_competence_cells(v_pc.target_entity_id, v_pc.target_user_id);
    end if;
    if cardinality(v_missing) = 0 then
      raise exception 'competence_bypass_not_needed: user already meets required competence cells' using errcode = '22023';
    end if;
    v_valid_until := coalesce(
      nullif(v_pc.payload->>'valid_until', '')::timestamptz,
      now() + interval '30 days'
    );
    if v_valid_until <= now() then
      raise exception 'invalid_valid_until' using errcode = '22023';
    end if;

    insert into survey.job_competence_bypass (
      job_id, user_id, assignment_role, missing_cells, reason,
      requested_by, approved_by, valid_until, privileged_change_id,
      created_by, updated_by
    ) values (
      v_pc.target_entity_id,
      v_pc.target_user_id,
      v_pc.payload->>'assignment_role',
      v_missing,
      v_pc.reason || ' — Approved: ' || btrim(p_decision_note),
      v_pc.proposed_by,
      v_uid,
      v_valid_until,
      v_pc.id,
      v_uid,
      v_uid
    ) returning id into v_bypass_id;

    v_result := jsonb_build_object(
      'competence_bypass_id', v_bypass_id,
      'missing_cells', to_jsonb(v_missing),
      'valid_until', v_valid_until
    );
  elsif v_pc.change_kind = 'role_grant' then
    v_scope_type := coalesce(nullif(v_pc.payload->>'scope_type', ''), 'global');
    v_scope_unit_id := nullif(v_pc.payload->>'scope_unit_id', '')::uuid;
    insert into iam.role_assignment (
      user_id, db_role, scope_type, scope_unit_id, source,
      granted_by, grant_reason
    ) values (
      v_pc.target_user_id,
      v_pc.payload->>'db_role',
      v_scope_type,
      v_scope_unit_id,
      'manual',
      v_uid,
      v_pc.reason || ' — Approved: ' || btrim(p_decision_note)
    ) returning id into v_role_assignment_id;
    v_result := jsonb_build_object('role_assignment_id', v_role_assignment_id);
  elsif v_pc.change_kind = 'role_revoke' then
    update iam.role_assignment
       set revoked_at = now(),
           revoked_by = v_uid,
           revoke_reason = v_pc.reason || ' — Approved: ' || btrim(p_decision_note)
     where id = v_pc.target_entity_id
       and revoked_at is null;
    get diagnostics v_changed = row_count;
    if v_changed <> 1 then
      raise exception 'role_assignment_not_active' using errcode = '22023';
    end if;
    v_result := jsonb_build_object('revoked_role_assignment_id', v_pc.target_entity_id);
  else
    v_result := jsonb_build_object('acknowledged', true);
  end if;

  update iam.privileged_change
     set status = 'approved',
         decided_by = v_uid,
         decided_at = now(),
         decision_note = btrim(p_decision_note),
         executed_at = now(),
         execution_result = v_result,
         updated_by = v_uid
   where id = p_change_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'iam.privileged_change.approved', 'success', 'privileged_change', p_change_id,
    null, btrim(p_decision_note),
    jsonb_build_object(
      'change_kind', v_pc.change_kind,
      'proposed_by', v_pc.proposed_by,
      'decided_by', v_uid,
      'result', v_result
    )
  );

  return jsonb_build_object(
    'changeId', p_change_id,
    'status', 'approved',
    'result', v_result
  );
end;
$$;

CREATE OR REPLACE FUNCTION privileged_change_cancel(
    p_change_id uuid,
    p_expected_row_version integer,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_pc iam.privileged_change;
  v_changed int;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_pc from iam.privileged_change where id = p_change_id for update;
  if not found then
    raise exception 'privileged_change_not_found' using errcode = 'P0002';
  end if;
  if v_pc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_pc.status <> 'pending' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_uid <> v_pc.proposed_by then
    raise exception 'only_proposer_may_cancel' using errcode = '42501';
  end if;

  perform private.set_change_context(btrim(p_reason), null);

  update iam.privileged_change
     set status = 'cancelled',
         decision_note = btrim(p_reason),
         updated_by = v_uid
   where id = p_change_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'iam.privileged_change.cancelled', 'success', 'privileged_change', p_change_id,
    null, btrim(p_reason),
    jsonb_build_object('change_kind', v_pc.change_kind)
  );

  return p_change_id;
end;
$$;

CREATE OR REPLACE FUNCTION privileged_change_propose(
    p_change_kind text,
    p_target_entity_type text,
    p_target_entity_id uuid,
    p_target_user_id uuid,
    p_payload jsonb,
    p_reason text,
    p_expires_in_hours integer DEFAULT 168
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_role text := private.active_role();
  v_id uuid;
  v_hours int := coalesce(p_expires_in_hours, 168);
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;
  if p_change_kind not in ('role_grant', 'role_revoke', 'competence_bypass', 'authority_rule_change', 'break_glass_register') then
    raise exception 'invalid_privileged_change_kind' using errcode = '22023';
  end if;
  if p_target_entity_type is null or btrim(p_target_entity_type) = '' then
    raise exception 'target_entity_type_required' using errcode = '22023';
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'invalid_payload' using errcode = '22023';
  end if;
  if v_hours < 1 or v_hours > 720 then
    raise exception 'invalid_expiry_window' using errcode = '22023';
  end if;
  if p_target_user_id is not null and p_target_user_id = v_uid then
    raise exception 'cannot_propose_self_privileged_change' using errcode = '42501';
  end if;

  if p_change_kind = 'competence_bypass' then
    if v_role not in ('int_coordinator', 'int_manager', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
    if p_target_entity_id is null or p_target_user_id is null then
      raise exception 'job_and_user_required' using errcode = '22023';
    end if;
    if not private.can_read_job(p_target_entity_id) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
    if coalesce(p_payload->>'assignment_role', '') not in ('lead', 'reviewer') then
      raise exception 'invalid_assignment_role' using errcode = '22023';
    end if;
  elsif p_change_kind in ('role_grant', 'role_revoke', 'break_glass_register') then
    if v_role not in ('int_sysadmin', 'int_hr', 'int_compliance') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  elsif p_change_kind = 'authority_rule_change' then
    if v_role not in ('int_compliance', 'int_manager', 'int_sysadmin') then
      raise exception 'insufficient_privilege' using errcode = '42501';
    end if;
  end if;

  perform private.set_change_context(p_reason, null);

  insert into iam.privileged_change (
    change_kind, target_entity_type, target_entity_id, target_user_id,
    payload, reason, status, proposed_by, expires_at
  ) values (
    p_change_kind, btrim(p_target_entity_type), p_target_entity_id, p_target_user_id,
    p_payload, btrim(p_reason), 'pending', v_uid, now() + make_interval(hours => v_hours)
  ) returning id into v_id;

  perform private.emit_event(
    'iam.privileged_change.proposed', 'success', 'privileged_change', v_id,
    null, btrim(p_reason),
    jsonb_build_object(
      'change_kind', p_change_kind,
      'target_entity_type', btrim(p_target_entity_type),
      'target_entity_id', p_target_entity_id,
      'target_user_id', p_target_user_id
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION privileged_change_reject(
    p_change_id uuid,
    p_expected_row_version integer,
    p_decision_note text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_uid uuid := private.uid();
  v_pc iam.privileged_change;
  v_changed int;
begin
  if v_uid is null then
    raise exception 'unauthenticated' using errcode = '42501';
  end if;
  if p_decision_note is null or btrim(p_decision_note) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_pc from iam.privileged_change where id = p_change_id for update;
  if not found then
    raise exception 'privileged_change_not_found' using errcode = 'P0002';
  end if;
  if v_pc.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_pc.status <> 'pending' then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;
  if v_uid = v_pc.proposed_by then
    raise exception 'four_eyes_violation: proposer must cancel instead of reject' using errcode = '42501';
  end if;

  perform private.set_change_context(btrim(p_decision_note), null);

  update iam.privileged_change
     set status = 'rejected',
         decided_by = v_uid,
         decided_at = now(),
         decision_note = btrim(p_decision_note),
         updated_by = v_uid
   where id = p_change_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'iam.privileged_change.rejected', 'success', 'privileged_change', p_change_id,
    null, btrim(p_decision_note),
    jsonb_build_object('change_kind', v_pc.change_kind, 'proposed_by', v_pc.proposed_by)
  );

  return p_change_id;
end;
$$;

CREATE OR REPLACE VIEW job_competence_bypasses WITH (security_invoker=true) AS
 SELECT b.id,
    b.job_id,
    b.user_id,
    u.display_name AS user_name,
    b.assignment_role,
    b.missing_cells,
    b.reason,
    b.requested_by,
    req.display_name AS requested_by_name,
    b.approved_by,
    app.display_name AS approved_by_name,
    b.valid_until,
    b.privileged_change_id,
    b.revoked_at,
    b.revoked_by,
    b.revoke_reason,
    b.created_at
   FROM survey.job_competence_bypass b
     JOIN iam.app_user u ON u.id = b.user_id
     JOIN iam.app_user req ON req.id = b.requested_by
     JOIN iam.app_user app ON app.id = b.approved_by;

CREATE OR REPLACE VIEW privileged_changes WITH (security_invoker=true) AS
 SELECT pc.id,
    pc.change_kind,
    pc.target_entity_type,
    pc.target_entity_id,
    pc.target_user_id,
    tu.display_name AS target_user_name,
    pc.payload,
    pc.reason,
    pc.status,
    pc.proposed_by,
    pu.display_name AS proposed_by_name,
    pc.proposed_at,
    pc.expires_at,
    pc.decided_by,
    du.display_name AS decided_by_name,
    pc.decided_at,
    pc.decision_note,
    pc.executed_at,
    pc.execution_result,
    pc.row_version
   FROM iam.privileged_change pc
     LEFT JOIN iam.app_user tu ON tu.id = pc.target_user_id
     LEFT JOIN iam.app_user pu ON pu.id = pc.proposed_by
     LEFT JOIN iam.app_user du ON du.id = pc.decided_by;

REVOKE EXECUTE ON FUNCTION job_competence_bypass_revoke(p_bypass_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION organization_portal_visibility_set(p_org_id uuid, p_party_roles text[], p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION privileged_change_approve(p_change_id uuid, p_expected_row_version integer, p_decision_note text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION privileged_change_cancel(p_change_id uuid, p_expected_row_version integer, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION privileged_change_propose(p_change_kind text, p_target_entity_type text, p_target_entity_id uuid, p_target_user_id uuid, p_payload jsonb, p_reason text, p_expires_in_hours integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION privileged_change_reject(p_change_id uuid, p_expected_row_version integer, p_decision_note text) FROM PUBLIC;

DROP VIEW IF EXISTS organizations RESTRICT;

CREATE OR REPLACE VIEW organizations WITH (security_invoker=true) AS
 SELECT id,
    name,
    org_type,
    status,
    responsible_office_unit_id,
    private.org_unit_name(responsible_office_unit_id) AS responsible_office_unit_name,
    imo_company_number,
    primary_email,
    billing_email,
    primary_phone,
    emergency_phone_24h,
    website,
    registration_no,
    tax_id,
    portal_visible_party_roles,
    private.org_active_member_count(id) AS active_member_count,
    private.org_admin_user_id(id) AS org_admin_user_id,
    private.org_admin_name(id) AS org_admin_name,
    private.org_admin_email(id) AS org_admin_email
   FROM party.organization o;

DROP VIEW IF EXISTS report_amendment_reasons RESTRICT;

CREATE OR REPLACE VIEW report_amendment_reasons WITH (security_invoker=true) AS
 SELECT code,
    name,
    is_active
   FROM core.report_amendment_reason;

CREATE OR REPLACE FUNCTION job_assign(
    p_job_id uuid,
    p_expected_row_version integer,
    p_lead_user_id uuid,
    p_reviewer_user_id uuid,
    p_participant_ids uuid[] DEFAULT '{}'::uuid[],
    p_reason text DEFAULT 'Assigned lead and reviewer'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_req_created_by uuid;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
  v_pid uuid;
begin
  if p_lead_user_id is null or p_reviewer_user_id is null then
    raise exception 'lead_and_reviewer_required' using errcode = '22023';
  end if;
  if p_lead_user_id = p_reviewer_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_job.job_status not in ('draft', 'assigned') then
    raise exception 'invalid_state_transition: cannot assign job in % status', v_job.job_status using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  if not (
    v_job.office_unit_id = any (private.my_handling_offices())
    or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
  ) then
    perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
  end if;

  if v_job.job_type = 'pac' then
    perform private.assert_authority('pac.job.assign');
  else
    perform private.assert_authority('survey.job.assign');
  end if;

  -- Verify lead and reviewer are active internal users
  if not exists (select 1 from iam.app_user where id = p_lead_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_lead_user' using errcode = '22023';
  end if;
  if not exists (select 1 from iam.app_user where id = p_reviewer_user_id and kind = 'internal' and status = 'active') then
    raise exception 'invalid_reviewer_user' using errcode = '22023';
  end if;

  -- Check participant list does not overlap lead or reviewer
  if p_participant_ids is not null then
    if p_reviewer_user_id = any (p_participant_ids) then
      raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
    end if;
    if p_lead_user_id = any (p_participant_ids) then
      raise exception 'lead_cannot_be_participant' using errcode = '22023';
    end if;
  end if;

  -- Internally initiated request/job: creator cannot be designated reviewer
  if v_job.survey_request_id is not null then
    select sr.created_by into v_req_created_by
      from survey.survey_request sr
      join iam.app_user u on u.id = sr.created_by and u.kind = 'internal'
     where sr.id = v_job.survey_request_id;
    if v_req_created_by is not null and v_req_created_by = p_reviewer_user_id then
      raise exception 'creator_cannot_review' using errcode = '42501';
    end if;
  elsif v_job.created_by is not null and v_job.created_by = p_reviewer_user_id and v_job.job_type = 'manual_support' then
    raise exception 'creator_cannot_review' using errcode = '42501';
  end if;

  -- ADR-0029 §3.4 & ADR-0030: Enforce job-family, qualification, and senior-reviewer grade rules
  v_lead_grade := private.user_active_grade(p_lead_user_id);
  v_reviewer_grade := private.user_active_grade(p_reviewer_user_id);
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_lead_user_id, 'lead', v_lead_grade);
  perform private.assert_job_assignee_eligible(v_job.job_type, p_reviewer_user_id, 'reviewer', v_lead_grade);
  perform private.assert_job_competence(p_job_id, p_lead_user_id, 'lead');
  perform private.assert_job_competence(p_job_id, p_reviewer_user_id, 'reviewer');

  perform private.set_change_context(p_reason, v_job.org_id);

  -- Clear participants first so reviewer trigger never collides with stale participants
  delete from survey.job_participant where job_id = p_job_id;

  update survey.job
     set lead_user_id = p_lead_user_id,
         reviewer_user_id = p_reviewer_user_id,
         job_status = 'assigned',
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if p_participant_ids is not null then
    foreach v_pid in array p_participant_ids loop
      if v_pid is not null then
        insert into survey.job_participant (job_id, user_id, created_by)
        values (p_job_id, v_pid, private.uid())
        on conflict (job_id, user_id) do nothing;
      end if;
    end loop;
  end if;

  perform private.emit_event(
    'survey.job.assigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_type', v_job.job_type,
      'lead_user_id', p_lead_user_id,
      'reviewer_user_id', p_reviewer_user_id,
      'participant_ids', to_jsonb(coalesce(p_participant_ids, '{}'::uuid[]))
    )
  );

  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_certificate_line_withdraw_and_replace(
    p_certificate_line_id uuid,
    p_reason text,
    p_action_code text DEFAULT NULL,
    p_cert_code text DEFAULT NULL,
    p_validity_type text DEFAULT NULL,
    p_category text DEFAULT NULL,
    p_internal_category text DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_expiry_date date DEFAULT NULL,
    p_extended_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_old survey.certificate_line;
  v_job survey.job;
  v_report survey.job_report;
  v_auth_code text;
  v_new_id uuid;
  v_new_hash text;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_old from survey.certificate_line where id = p_certificate_line_id for update;
  if not found then
    raise exception 'certificate_line_not_found' using errcode = 'P0002';
  end if;
  if v_old.line_status <> 'active' then
    raise exception 'certificate_line_not_active: certificate line is already %', v_old.line_status using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_old.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select * into v_report
    from survey.job_report
   where job_id = v_job.id
     and status = 'onboard_approved'
   limit 1
   for update;
  if not found then
    raise exception 'invalid_state_transition: controlled certificate replacement requires the report to be in onboard_approved status; reviewers must return the report with comments first'
      using errcode = '22023';
  end if;

  if v_job.reviewer_user_id is not null and private.uid() = v_job.reviewer_user_id then
    raise exception 'reviewer_cannot_modify_report_content' using errcode = '42501';
  end if;

  v_auth_code := 'survey.report.prepare';
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);

  if not (
    private.uid() is not distinct from v_job.lead_user_id
    or private.uid() is not distinct from v_report.prepared_by
    or private.active_role() = 'int_manager'
    or exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid())
  ) then
    raise exception 'not_authorized_to_edit_report' using errcode = '42501';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.certificate_line
     set line_status = 'superseded',
         superseded_reason = p_reason,
         updated_by = private.uid()
   where id = v_old.id;

  insert into survey.certificate_line (
    job_id, ref_certificate_id, action_code, cert_code, validity_type,
    category, internal_category, issued_by_user_id, description,
    expiry_date, extended_date, line_status, supersedes_line_id, created_by, updated_by
  ) values (
    v_old.job_id,
    v_old.ref_certificate_id,
    coalesce(nullif(btrim(p_action_code), ''), v_old.action_code),
    coalesce(nullif(btrim(p_cert_code), ''), v_old.cert_code),
    coalesce(nullif(btrim(p_validity_type), ''), v_old.validity_type),
    coalesce(nullif(btrim(p_category), ''), v_old.category),
    coalesce(nullif(btrim(p_internal_category), ''), v_old.internal_category),
    private.uid(),
    coalesce(left(p_description, 120), v_old.description),
    coalesce(p_expiry_date, v_old.expiry_date),
    coalesce(p_extended_date, v_old.extended_date),
    'active',
    v_old.id,
    private.uid(),
    private.uid()
  ) returning id into v_new_id;

  -- Report is in onboard_approved; surveyor must re-submit for four-eyes review (ADR-0039 R-19).

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    v_report.id, 'certificate_superseded', v_report.status, v_report.status, p_reason,
    format('Superseded certificate #%s (%s) with replacement line %s', v_old.certificate_no, v_old.cert_code, v_new_id),
    private.uid()
  );

  perform private.emit_event(
    'survey.certificate.superseded', 'success', 'certificate_line', v_old.id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object(
      'job_id', v_job.id,
      'job_report_id', v_report.id,
      'old_certificate_line_id', v_old.id,
      'new_certificate_line_id', v_new_id
    )
  );

  return v_new_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_reassign_lead(
    p_job_id uuid,
    p_expected_row_version integer,
    p_new_lead_user_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  perform private.assert_authority('survey.job.assign');
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.reviewer_user_id is not null and p_new_lead_user_id = v_job.reviewer_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := private.user_active_grade(p_new_lead_user_id);
  v_reviewer_grade := case when v_job.reviewer_user_id is not null then private.user_active_grade(v_job.reviewer_user_id) else null end;
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_lead_user_id, 'lead', v_lead_grade);
  perform private.assert_job_competence(p_job_id, p_new_lead_user_id, 'lead');
  if v_job.reviewer_user_id is not null then
    perform private.assert_job_assignee_eligible(v_job.job_type, v_job.reviewer_user_id, 'reviewer', v_lead_grade);
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);
  delete from survey.job_participant where job_id = p_job_id and user_id = p_new_lead_user_id;

  update survey.job
     set lead_user_id = p_new_lead_user_id,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.lead_reassigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('previous_lead_user_id', v_job.lead_user_id, 'new_lead_user_id', p_new_lead_user_id)
  );
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_reassign_reviewer(
    p_job_id uuid,
    p_expected_row_version integer,
    p_new_reviewer_user_id uuid,
    p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_lead_grade int;
  v_reviewer_grade int;
  v_changed int;
begin
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;
  if v_job.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;
  if v_job.job_status in ('approved', 'completed', 'cancelled', 'rejected') then
    raise exception 'invalid_state_transition' using errcode = '22023';
  end if;

  perform private.assert_not_break_glass('survey.job.assign');
  perform private.assert_authority('survey.job.assign');
  if not private.can_read_job(p_job_id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if v_job.lead_user_id is not null and p_new_reviewer_user_id = v_job.lead_user_id then
    raise exception 'lead_cannot_be_reviewer' using errcode = '42501';
  end if;

  v_lead_grade := case when v_job.lead_user_id is not null then private.user_active_grade(v_job.lead_user_id) else null end;
  v_reviewer_grade := private.user_active_grade(p_new_reviewer_user_id);
  if v_lead_grade is not null and v_lead_grade <= 1 and coalesce(v_reviewer_grade, 0) < 3 then
    raise exception 'junior_lead_requires_senior_reviewer' using errcode = '42501';
  end if;
  perform private.assert_job_assignee_eligible(v_job.job_type, p_new_reviewer_user_id, 'reviewer', v_lead_grade);
  perform private.assert_job_competence(p_job_id, p_new_reviewer_user_id, 'reviewer');

  perform private.set_change_context(p_reason, v_job.org_id);

  update survey.job
     set reviewer_user_id = p_new_reviewer_user_id,
         updated_by = private.uid()
   where id = p_job_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  perform private.emit_event(
    'survey.job.reviewer_reassigned', 'success', 'survey_job', p_job_id, coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('previous_reviewer_user_id', v_job.reviewer_user_id, 'new_reviewer_user_id', p_new_reviewer_user_id)
  );
  return p_job_id;
end;
$$;

CREATE OR REPLACE FUNCTION job_report_detail(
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
  v_revisions jsonb;
  v_events jsonb;
  v_reviews jsonb;
  v_live_content jsonb;
  v_check jsonb;
begin
  if private.active_role() = 'ext_user' then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id;
  if not found then
    return null;
  end if;
  if not private.can_read_job(v_report.job_id) then
    return null;
  end if;

  select * into v_job from survey.job where id = v_report.job_id;
  select * into v_wf from core.report_workflow_type where code = v_report.workflow_type_code;
  if v_job.ship_id is not null then
    select * into v_ship from fleet.ship where id = v_job.ship_id;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', r.id,
    'revisionNo', r.revision_no,
    'status', r.status,
    'amendmentReasonCode', r.amendment_reason_code,
    'amendmentReasonText', r.amendment_reason_text,
    'submittedAt', r.submitted_at,
    'releasedAt', r.released_at,
    'contentSnapshot', r.content_snapshot
  ) order by r.revision_no desc), '[]'::jsonb)
    into v_revisions
    from survey.job_report r
   where r.job_id = v_report.job_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', e.id,
    'eventType', e.event_type,
    'fromStatus', e.from_status,
    'toStatus', e.to_status,
    'reason', e.reason,
    'notes', e.notes,
    'actorId', e.actor_id,
    'actorName', u.display_name,
    'occurredAt', e.occurred_at
  ) order by e.occurred_at desc), '[]'::jsonb)
    into v_events
    from survey.job_report_event e
    left join iam.app_user u on u.id = e.actor_id
   where e.job_report_id = p_job_report_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', rv.id,
    'roundNo', rv.round_no,
    'decision', rv.decision,
    'reason', rv.reason,
    'notes', rv.notes,
    'reviewerUserId', rv.reviewer_user_id,
    'reviewerName', u.display_name,
    'reviewedAt', rv.reviewed_at
  ) order by rv.round_no desc), '[]'::jsonb)
    into v_reviews
    from survey.job_review rv
    left join iam.app_user u on u.id = rv.reviewer_user_id
   where rv.job_report_id = p_job_report_id or (rv.job_report_id is null and rv.job_id = v_report.job_id);

  if v_report.status in ('released', 'superseded') and v_report.content_snapshot is not null then
    v_live_content := v_report.content_snapshot;
  else
    v_live_content := private.report_build_snapshot(v_report.job_id, p_job_report_id);
  end if;

  if v_report.status in ('draft', 'onboard_approved') then
    v_check := jsonb_build_object(
      'isComplete', jsonb_array_length(private.report_completeness_issues(p_job_report_id)) = 0,
      'countersignRequired', private.report_requires_countersign(p_job_report_id),
      'issues', private.report_completeness_issues(p_job_report_id)
    );
  else
    v_check := jsonb_build_object(
      'isComplete', true,
      'countersignRequired', v_report.countersign_required,
      'issues', '[]'::jsonb
    );
  end if;

  return jsonb_build_object(
    'report', jsonb_build_object(
      'id', v_report.id,
      'jobId', v_report.job_id,
      'revisionNo', v_report.revision_no,
      'workflowTypeCode', v_report.workflow_type_code,
      'workflowTypeName', v_wf.name,
      'countersignPolicy', v_wf.countersign_policy,
      'reviewPolicy', v_wf.review_policy,
      'releaseActionCode', v_wf.release_action_code,
      'submitDeadlineDays', v_wf.submit_deadline_days,
      'requiresOnboardApproval', v_wf.requires_onboard_approval,
      'status', v_report.status,
      'supersedesReportId', v_report.supersedes_report_id,
      'amendmentReasonCode', v_report.amendment_reason_code,
      'amendmentReasonText', v_report.amendment_reason_text,
      'preparedBy', v_report.prepared_by,
      'preparedByName', (select display_name from iam.app_user where id = v_report.prepared_by),
      'onboardApprovedBy', v_report.onboard_approved_by,
      'onboardApprovedByName', (select display_name from iam.app_user where id = v_report.onboard_approved_by),
      'onboardApprovedAt', v_report.onboard_approved_at,
      'onboardContentHash', v_report.onboard_content_hash,
      'hasOnboardSnapshot', (v_report.onboard_snapshot is not null),
      'submittedAt', v_report.submitted_at,
      'countersignRequired', v_report.countersign_required,
      'countersignedBy', v_report.countersigned_by,
      'countersignedByName', (select display_name from iam.app_user where id = v_report.countersigned_by),
      'countersignedAt', v_report.countersigned_at,
      'reviewedBy', v_report.reviewed_by,
      'reviewedByName', (select display_name from iam.app_user where id = v_report.reviewed_by),
      'reviewedAt', v_report.reviewed_at,
      'releasedBy', v_report.released_by,
      'releasedByName', (select display_name from iam.app_user where id = v_report.released_by),
      'releasedAt', v_report.released_at,
      'contentHash', v_report.content_hash,
      'reportDocumentId', v_report.report_document_id,
      'draftDocumentId', v_report.draft_document_id,
      'lastAttendanceDate', v_report.last_attendance_date,
      'rowVersion', v_report.row_version,
      'createdAt', v_report.created_at,
      'updatedAt', v_report.updated_at
    ),
    'job', jsonb_build_object(
      'id', v_job.id,
      'jobType', v_job.job_type,
      'jobStatus', v_job.job_status,
      'shipId', v_job.ship_id,
      'shipName', v_ship.name,
      'shipImoNumber', v_ship.imo_number,
      'leadUserId', v_job.lead_user_id,
      'leadUserName', (select display_name from iam.app_user where id = v_job.lead_user_id),
      'reviewerUserId', v_job.reviewer_user_id,
      'reviewerUserName', (select display_name from iam.app_user where id = v_job.reviewer_user_id),
      'location', v_job.location,
      'description', v_job.description,
      'rowVersion', v_job.row_version
    ),
    'content', v_live_content,
    'completeness', v_check,
    'revisions', v_revisions,
    'events', v_events,
    'reviews', v_reviews
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_report_review(
    p_job_report_id uuid,
    p_expected_row_version integer,
    p_decision text,
    p_reason text,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_report survey.job_report;
  v_job survey.job;
  v_auth_code text;
  v_current_hash text;
  v_round_no int;
  v_next_status text;
  v_event_type text;
  v_changed int;
begin
  if p_decision not in ('approve', 'request_revision', 'reject') then
    raise exception 'invalid_review_decision' using errcode = '22023';
  end if;
  if p_reason is null or btrim(p_reason) = '' then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_report from survey.job_report where id = p_job_report_id for update;
  if not found then
    raise exception 'job_report_not_found' using errcode = 'P0002';
  end if;
  if v_report.row_version <> p_expected_row_version then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  -- Allow release authority to return an approved report via request_revision or reject
  if v_report.status = 'approved' and p_decision in ('request_revision', 'reject') then
    null;
  elsif v_report.status <> 'under_review' then
    raise exception 'invalid_state_transition: report is not under review' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = v_report.job_id for update;
  if not private.can_read_job(v_job.id) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  v_auth_code := case when v_job.job_type = 'pac' then 'pac.job.review' else 'survey.job.review' end;
  perform private.assert_not_break_glass(v_auth_code);
  perform private.assert_authority(v_auth_code);

  if private.uid() = v_report.prepared_by or private.uid() = v_job.lead_user_id then
    raise exception 'lead_cannot_review_own_job' using errcode = '42501';
  end if;
  if exists (select 1 from survey.job_participant jp where jp.job_id = v_job.id and jp.user_id = private.uid()) then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;
  if v_report.status = 'under_review'
     and v_job.reviewer_user_id is not null
     and private.uid() <> v_job.reviewer_user_id
     and private.active_role() <> 'int_manager' then
    raise exception 'only_designated_reviewer_may_review' using errcode = '42501';
  end if;

  -- Verify frozen content hash matches on approval
  if p_decision = 'approve' then
    v_current_hash := private.report_content_hash(v_job.id);
    if v_report.content_hash is distinct from v_current_hash then
      raise exception 'report_content_hash_mismatch' using errcode = '40001';
    end if;
    v_next_status := 'approved';
    v_event_type := 'review_approved';
  elsif p_decision = 'request_revision' then
    v_next_status := case when v_report.onboard_approved_at is not null then 'onboard_approved' else 'draft' end;
    v_event_type := 'revision_requested';
  else
    -- OD-3: reject returns report to onboard_approved (if Stage 1 locked) or draft without cancelling the job
    v_next_status := case when v_report.onboard_approved_at is not null then 'onboard_approved' else 'draft' end;
    v_event_type := 'rejected';
  end if;

  perform private.set_change_context(p_reason, v_job.org_id);

  select coalesce(max(round_no), 0) + 1 into v_round_no
    from survey.job_review
   where job_id = v_job.id;

  insert into survey.job_review (
    job_id, job_report_id, round_no, reviewer_user_id, decision, reason, notes, created_by, updated_by
  ) values (
    v_job.id, p_job_report_id, v_round_no, private.uid(), p_decision, p_reason, p_notes, private.uid(), private.uid()
  );

  update survey.job_report
     set status = v_next_status,
         reviewed_by = private.uid(),
         reviewed_at = now(),
         last_review_decision = p_decision,
         last_review_comments = coalesce(nullif(btrim(p_notes), ''), p_reason),
         updated_by = private.uid()
   where id = p_job_report_id
     and row_version = p_expected_row_version;
  get diagnostics v_changed = row_count;
  if v_changed <> 1 then
    raise exception 'workflow_conflict' using errcode = '40001';
  end if;

  if v_report.revision_no = 1 then
    update survey.job
       set job_status = case when p_decision = 'approve' then 'approved'::core.task_status_enum else 'executing'::core.task_status_enum end,
           review_status = case when p_decision = 'approve' then 'approved' else 'revision_requested' end,
           reviewed_by = private.uid(),
           reviewed_at = now(),
           review_notes = p_notes,
           updated_by = private.uid()
     where id = v_job.id;
  end if;

  insert into survey.job_report_event (
    job_report_id, event_type, from_status, to_status, reason, notes, actor_id
  ) values (
    p_job_report_id, v_event_type, v_report.status, v_next_status, p_reason, p_notes, private.uid()
  );

  perform private.emit_event(
    'survey.report.' || v_event_type, 'success', 'job_report', p_job_report_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id), p_reason,
    jsonb_build_object('job_id', v_job.id, 'revision_no', v_report.revision_no, 'decision', p_decision, 'round_no', v_round_no)
  );

  return p_job_report_id;
end;
$$;

GRANT EXECUTE ON FUNCTION job_competence_bypass_revoke(p_bypass_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_competence_bypass_revoke(p_bypass_id uuid, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION organization_portal_visibility_set(p_org_id uuid, p_party_roles text[], p_reason text) TO ext_user;

GRANT EXECUTE ON FUNCTION organization_portal_visibility_set(p_org_id uuid, p_party_roles text[], p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION organization_portal_visibility_set(p_org_id uuid, p_party_roles text[], p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION privileged_change_approve(p_change_id uuid, p_expected_row_version integer, p_decision_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION privileged_change_approve(p_change_id uuid, p_expected_row_version integer, p_decision_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION privileged_change_approve(p_change_id uuid, p_expected_row_version integer, p_decision_note text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION privileged_change_cancel(p_change_id uuid, p_expected_row_version integer, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION privileged_change_cancel(p_change_id uuid, p_expected_row_version integer, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION privileged_change_cancel(p_change_id uuid, p_expected_row_version integer, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION privileged_change_cancel(p_change_id uuid, p_expected_row_version integer, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION privileged_change_cancel(p_change_id uuid, p_expected_row_version integer, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION privileged_change_propose(p_change_kind text, p_target_entity_type text, p_target_entity_id uuid, p_target_user_id uuid, p_payload jsonb, p_reason text, p_expires_in_hours integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION privileged_change_propose(p_change_kind text, p_target_entity_type text, p_target_entity_id uuid, p_target_user_id uuid, p_payload jsonb, p_reason text, p_expires_in_hours integer) TO int_coordinator;

GRANT EXECUTE ON FUNCTION privileged_change_propose(p_change_kind text, p_target_entity_type text, p_target_entity_id uuid, p_target_user_id uuid, p_payload jsonb, p_reason text, p_expires_in_hours integer) TO int_hr;

GRANT EXECUTE ON FUNCTION privileged_change_propose(p_change_kind text, p_target_entity_type text, p_target_entity_id uuid, p_target_user_id uuid, p_payload jsonb, p_reason text, p_expires_in_hours integer) TO int_manager;

GRANT EXECUTE ON FUNCTION privileged_change_propose(p_change_kind text, p_target_entity_type text, p_target_entity_id uuid, p_target_user_id uuid, p_payload jsonb, p_reason text, p_expires_in_hours integer) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION privileged_change_reject(p_change_id uuid, p_expected_row_version integer, p_decision_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION privileged_change_reject(p_change_id uuid, p_expected_row_version integer, p_decision_note text) TO int_manager;

GRANT EXECUTE ON FUNCTION privileged_change_reject(p_change_id uuid, p_expected_row_version integer, p_decision_note text) TO int_sysadmin;

GRANT SELECT ON TABLE job_competence_bypasses TO int_auditor;

GRANT SELECT ON TABLE job_competence_bypasses TO int_compliance;

GRANT SELECT ON TABLE job_competence_bypasses TO int_coordinator;

GRANT SELECT ON TABLE job_competence_bypasses TO int_finance;

GRANT SELECT ON TABLE job_competence_bypasses TO int_hr;

GRANT SELECT ON TABLE job_competence_bypasses TO int_manager;

GRANT SELECT ON TABLE job_competence_bypasses TO int_surveyor;

GRANT SELECT ON TABLE job_competence_bypasses TO int_sysadmin;

GRANT SELECT ON TABLE job_competence_bypasses TO int_training;

GRANT SELECT ON TABLE job_competence_bypasses TO int_viewer;

GRANT SELECT ON TABLE organizations TO ext_user;

GRANT SELECT ON TABLE organizations TO int_auditor;

GRANT SELECT ON TABLE organizations TO int_compliance;

GRANT SELECT ON TABLE organizations TO int_coordinator;

GRANT SELECT ON TABLE organizations TO int_finance;

GRANT SELECT ON TABLE organizations TO int_hr;

GRANT SELECT ON TABLE organizations TO int_manager;

GRANT SELECT ON TABLE organizations TO int_surveyor;

GRANT SELECT ON TABLE organizations TO int_sysadmin;

GRANT SELECT ON TABLE organizations TO int_training;

GRANT SELECT ON TABLE organizations TO int_viewer;

GRANT SELECT ON TABLE privileged_changes TO int_compliance;

GRANT SELECT ON TABLE privileged_changes TO int_hr;

GRANT SELECT ON TABLE privileged_changes TO int_manager;

GRANT SELECT ON TABLE privileged_changes TO int_sysadmin;

GRANT SELECT ON TABLE report_amendment_reasons TO int_auditor;

GRANT SELECT ON TABLE report_amendment_reasons TO int_compliance;

GRANT SELECT ON TABLE report_amendment_reasons TO int_coordinator;

GRANT SELECT ON TABLE report_amendment_reasons TO int_finance;

GRANT SELECT ON TABLE report_amendment_reasons TO int_hr;

GRANT SELECT ON TABLE report_amendment_reasons TO int_manager;

GRANT SELECT ON TABLE report_amendment_reasons TO int_surveyor;

GRANT SELECT ON TABLE report_amendment_reasons TO int_sysadmin;

GRANT SELECT ON TABLE report_amendment_reasons TO int_training;

GRANT SELECT ON TABLE report_amendment_reasons TO int_viewer;

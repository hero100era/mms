-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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
    perform private.emit_event(
      'authz.denied.insufficient_authority', 'denied', 'authority_rule', null, null, null,
      jsonb_build_object('action', p_action_code, 'role', private.active_role(), 'reason', 'no_position'));
    raise exception 'insufficient_authority' using errcode = '42501';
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
    perform private.emit_event(
      'authz.denied.insufficient_authority', 'denied', 'authority_rule', null,
      v_position.unit_id, null,
      jsonb_build_object(
        'action', p_action_code,
        'role', private.active_role(),
        'title', v_position.job_title_code,
        'grade', v_position.grade,
        'unit_type', v_position.unit_type,
        'amount', p_amount));
    raise exception 'insufficient_authority' using errcode = '42501';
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
      perform private.emit_event(
        'authz.denied.insufficient_authority', 'denied', 'authority_rule', v_rule.id,
        v_position.unit_id, null,
        jsonb_build_object(
          'action', p_action_code,
          'role', private.active_role(),
          'title', v_position.job_title_code,
          'grade', v_position.grade,
          'unit_type', v_position.unit_type,
          'reason', 'qualification_required'));
      raise exception 'insufficient_authority' using errcode = '42501';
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

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS training_course (
    id uuid DEFAULT uuidv7(),
    code text NOT NULL,
    title text NOT NULL,
    training_kind text NOT NULL,
    delivery_mode text DEFAULT 'classroom' NOT NULL,
    duration_hours numeric(6,2) DEFAULT 0 NOT NULL,
    passing_score numeric(5,2),
    validity_months integer,
    description text,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT training_course_pk PRIMARY KEY (id),
    CONSTRAINT training_course_code_uk UNIQUE (code),
    CONSTRAINT training_course_delivery_ck CHECK (delivery_mode IN ('classroom'::text, 'elearning'::text, 'external'::text, 'blended'::text)),
    CONSTRAINT training_course_hours_ck CHECK (duration_hours >= 0::numeric),
    CONSTRAINT training_course_kind_ck CHECK (training_kind IN ('theoretical'::text, 'refresher'::text, 'flag_briefing'::text, 'regulatory_update'::text)),
    CONSTRAINT training_course_passing_score_ck CHECK (passing_score IS NULL OR passing_score >= 0::numeric AND passing_score <= 100::numeric),
    CONSTRAINT training_course_validity_months_ck CHECK (validity_months IS NULL OR validity_months > 0)
);

CREATE INDEX IF NOT EXISTS training_course_kind_ix ON training_course (training_kind);

ALTER TABLE training_course ENABLE ROW LEVEL SECURITY;

CREATE POLICY training_course_read ON training_course FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS qualification_prerequisite (
    qualification_code text,
    course_id uuid,
    is_refresher boolean DEFAULT false NOT NULL,
    CONSTRAINT qualification_prerequisite_pk PRIMARY KEY (qualification_code, course_id),
    CONSTRAINT qualification_prerequisite_course_fk FOREIGN KEY (course_id) REFERENCES training_course (id) ON DELETE CASCADE,
    CONSTRAINT qualification_prerequisite_qual_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS qualification_prerequisite_course_ix ON qualification_prerequisite (course_id);

ALTER TABLE qualification_prerequisite ENABLE ROW LEVEL SECURITY;

CREATE POLICY qualification_prerequisite_read ON qualification_prerequisite FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS staff_training_record (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    course_id uuid NOT NULL,
    provider_name text NOT NULL,
    instructor_name text,
    completed_on date NOT NULL,
    valid_until date,
    duration_hours numeric(6,2) DEFAULT 0 NOT NULL,
    exam_score numeric(5,2),
    passed boolean DEFAULT true NOT NULL,
    certificate_ref text,
    notes text,
    status text DEFAULT 'submitted' NOT NULL,
    verified_by uuid,
    verified_at timestamptz,
    verify_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_training_record_pk PRIMARY KEY (id),
    CONSTRAINT staff_training_record_course_fk FOREIGN KEY (course_id) REFERENCES training_course (id),
    CONSTRAINT staff_training_record_dates_ck CHECK (valid_until IS NULL OR valid_until >= completed_on),
    CONSTRAINT staff_training_record_hours_ck CHECK (duration_hours >= 0::numeric),
    CONSTRAINT staff_training_record_provider_ck CHECK (length(TRIM(BOTH FROM provider_name)) >= 2),
    CONSTRAINT staff_training_record_score_ck CHECK (exam_score IS NULL OR exam_score >= 0::numeric AND exam_score <= 100::numeric),
    CONSTRAINT staff_training_record_status_ck CHECK (status IN ('submitted'::text, 'verified'::text, 'rejected'::text)),
    CONSTRAINT staff_training_record_verified_by_ck CHECK (verified_by IS NULL OR verified_by <> user_id),
    CONSTRAINT staff_training_record_verify_reason_ck CHECK (verify_reason IS NULL OR length(TRIM(BOTH FROM verify_reason)) >= 3),
    CONSTRAINT staff_training_record_verify_state_ck CHECK (status = 'submitted'::text AND verified_by IS NULL AND verified_at IS NULL AND verify_reason IS NULL OR (status IN ('verified'::text, 'rejected'::text)) AND verified_by IS NOT NULL AND verified_at IS NOT NULL AND verify_reason IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS staff_training_record_course_ix ON staff_training_record (course_id);

CREATE INDEX IF NOT EXISTS staff_training_record_status_ix ON staff_training_record (status);

CREATE INDEX IF NOT EXISTS staff_training_record_user_ix ON staff_training_record (user_id, completed_on DESC);

ALTER TABLE staff_training_record ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_training_record_admin_read ON staff_training_record FOR SELECT TO int_compliance, int_hr, int_sysadmin USING (true);

CREATE POLICY staff_training_record_report_read ON staff_training_record FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_training_record_self_read ON staff_training_record FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (user_id = private.uid());

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE staff_training_record
ADD CONSTRAINT staff_training_record_verified_by_fk FOREIGN KEY (verified_by) REFERENCES iam.app_user (id);

ALTER TABLE training_course
ADD CONSTRAINT training_course_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE training_course
ADD CONSTRAINT training_course_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER qualification_prerequisite_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON qualification_prerequisite
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_training_record_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_training_record
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_training_record_stamp
    BEFORE INSERT OR UPDATE ON staff_training_record
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER training_course_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON training_course
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER training_course_stamp
    BEFORE INSERT OR UPDATE ON training_course
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

ALTER TABLE qualification
ADD COLUMN category text DEFAULT 'role_signoff' NOT NULL CONSTRAINT qualification_category_ck CHECK (category IN ('role_signoff'::text, 'survey_scope'::text, 'vessel_type'::text, 'audit_scheme'::text, 'plan_approval'::text, 'flag_authorization'::text));

ALTER TABLE qualification
ADD COLUMN validity_months integer CONSTRAINT qualification_validity_months_ck CHECK (validity_months IS NULL OR validity_months > 0);

ALTER TABLE qualification
ADD COLUMN monitoring_interval_months integer CONSTRAINT qualification_monitoring_months_ck CHECK (monitoring_interval_months IS NULL OR monitoring_interval_months > 0);

ALTER TABLE qualification
ADD COLUMN min_practical_count integer DEFAULT 0 NOT NULL CONSTRAINT qualification_min_practical_ck CHECK (min_practical_count >= 0);

ALTER TABLE qualification ADD COLUMN is_statutory boolean DEFAULT false NOT NULL;

ALTER TABLE qualification ADD COLUMN active boolean DEFAULT true NOT NULL;



ALTER TABLE staff_qualification
ADD COLUMN status text DEFAULT 'active' NOT NULL CONSTRAINT staff_qualification_status_ck CHECK (status IN ('active'::text, 'suspended'::text, 'revoked'::text));

ALTER TABLE staff_qualification ADD COLUMN vessel_type_codes text[] DEFAULT '{}' NOT NULL;

ALTER TABLE staff_qualification ADD COLUMN flag_codes text[] DEFAULT '{}' NOT NULL;

ALTER TABLE staff_qualification ADD COLUMN suspended_at timestamptz;

ALTER TABLE staff_qualification
ADD COLUMN suspended_by uuid CONSTRAINT staff_qualification_suspended_by_fk REFERENCES iam.app_user (id);

ALTER TABLE staff_qualification
ADD COLUMN suspend_reason text CONSTRAINT staff_qualification_suspend_reason_ck CHECK (suspend_reason IS NULL OR length(TRIM(BOTH FROM suspend_reason)) >= 3);

ALTER TABLE qual.staff_qualification
ADD CONSTRAINT staff_qualification_suspended_by_ck CHECK (suspended_by IS NULL OR suspended_by <> user_id) NOT VALID;

ALTER TABLE qual.staff_qualification VALIDATE CONSTRAINT staff_qualification_suspended_by_ck;

ALTER TABLE qual.staff_qualification
ADD CONSTRAINT staff_qualification_suspension_ck CHECK ((suspended_at IS NULL) = (suspended_by IS NULL) AND (suspended_at IS NULL) = (suspend_reason IS NULL)) NOT VALID;

ALTER TABLE qual.staff_qualification VALIDATE CONSTRAINT staff_qualification_suspension_ck;



GRANT SELECT ON TABLE qualification_prerequisite TO int_auditor;

GRANT SELECT ON TABLE qualification_prerequisite TO int_compliance;

GRANT SELECT ON TABLE qualification_prerequisite TO int_coordinator;

GRANT SELECT ON TABLE qualification_prerequisite TO int_finance;

GRANT SELECT ON TABLE qualification_prerequisite TO int_hr;

GRANT SELECT ON TABLE qualification_prerequisite TO int_manager;

GRANT SELECT ON TABLE qualification_prerequisite TO int_surveyor;

GRANT SELECT ON TABLE qualification_prerequisite TO int_sysadmin;

GRANT SELECT ON TABLE qualification_prerequisite TO int_viewer;

GRANT SELECT ON TABLE staff_training_record TO int_auditor;

GRANT SELECT ON TABLE staff_training_record TO int_compliance;

GRANT SELECT ON TABLE staff_training_record TO int_coordinator;

GRANT SELECT ON TABLE staff_training_record TO int_finance;

GRANT SELECT ON TABLE staff_training_record TO int_hr;

GRANT SELECT ON TABLE staff_training_record TO int_manager;

GRANT SELECT ON TABLE staff_training_record TO int_surveyor;

GRANT SELECT ON TABLE staff_training_record TO int_sysadmin;

GRANT SELECT ON TABLE staff_training_record TO int_viewer;

GRANT SELECT ON TABLE training_course TO int_auditor;

GRANT SELECT ON TABLE training_course TO int_compliance;

GRANT SELECT ON TABLE training_course TO int_coordinator;

GRANT SELECT ON TABLE training_course TO int_finance;

GRANT SELECT ON TABLE training_course TO int_hr;

GRANT SELECT ON TABLE training_course TO int_manager;

GRANT SELECT ON TABLE training_course TO int_surveyor;

GRANT SELECT ON TABLE training_course TO int_sysadmin;

GRANT SELECT ON TABLE training_course TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) FROM int_hr;

DROP FUNCTION IF EXISTS staff_qualification_grant(uuid, text, timestamptz, timestamptz, text);

CREATE OR REPLACE FUNCTION staff_qualification_grant(
    p_user_id uuid,
    p_qualification_code text,
    p_valid_from timestamptz DEFAULT now(),
    p_valid_until timestamptz DEFAULT NULL,
    p_reason text DEFAULT NULL,
    p_vessel_type_codes text[] DEFAULT '{}',
    p_flag_codes text[] DEFAULT '{}'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_id uuid;
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_valid tstzrange;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id
     and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  v_valid := tstzrange(v_valid_from, p_valid_until);

  insert into qual.staff_qualification (
    user_id, qualification_code, status, valid, vessel_type_codes, flag_codes, granted_by, grant_reason
  ) values (
    p_user_id,
    p_qualification_code,
    'active',
    v_valid,
    coalesce(p_vessel_type_codes, '{}'::text[]),
    coalesce(p_flag_codes, '{}'::text[]),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.qualification.granted', 'success', 'staff_qualification', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', p_user_id,
      'qualification_code', p_qualification_code,
      'valid_from', v_valid_from,
      'valid_until', p_valid_until
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_reinstate(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.status <> 'suspended' or v_sq.revoked_at is not null then
    raise exception 'qualification_not_suspended' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_reinstate_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'active',
         suspended_at = null,
         suspended_by = null,
         suspend_reason = null
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.reinstated', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'reinstated_at', now()
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_suspend(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.revoked_at is not null or v_sq.status = 'revoked' then
    raise exception 'already_revoked' using errcode = '22023';
  end if;

  if v_sq.status = 'suspended' then
    raise exception 'already_suspended' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_suspend_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'suspended',
         suspended_at = now(),
         suspended_by = private.uid(),
         suspend_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.suspended', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'suspended_at', now()
    )
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_training_record_submit(
    p_user_id uuid,
    p_course_id uuid,
    p_provider_name text,
    p_instructor_name text DEFAULT NULL,
    p_completed_on date DEFAULT CURRENT_DATE,
    p_valid_until date DEFAULT NULL,
    p_duration_hours numeric DEFAULT 0,
    p_exam_score numeric DEFAULT NULL,
    p_passed boolean DEFAULT true,
    p_certificate_ref text DEFAULT NULL,
    p_notes text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_target_user uuid := coalesce(p_user_id, v_uid);
  v_target_unit uuid;
  v_course qual.training_course;
  v_valid_until date := p_valid_until;
  v_id uuid;
begin
  if v_role not in (
    'int_viewer', 'int_surveyor', 'int_auditor', 'int_coordinator',
    'int_manager', 'int_compliance', 'int_hr', 'int_finance', 'int_sysadmin'
  ) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_target_user <> v_uid then
    if v_role not in ('int_hr', 'int_compliance', 'int_manager') then
      raise exception 'insufficient_authority' using errcode = '42501';
    end if;
    if v_role = 'int_manager' and not (v_target_user in (select private.my_reports())) then
      raise exception 'out_of_scope' using errcode = '42501';
    end if;
  end if;

  if not exists (
    select 1 from iam.app_user u
     where u.id = v_target_user
       and u.kind = 'internal'
       and u.status <> 'deactivated'
  ) then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select * into v_course from qual.training_course where id = p_course_id and active is true;
  if not found then
    raise exception 'training_course_not_found' using errcode = 'P0002';
  end if;

  if p_provider_name is null or length(btrim(p_provider_name)) < 2 then
    raise exception 'provider_required' using errcode = '22023';
  end if;

  if v_valid_until is null and v_course.validity_months is not null then
    v_valid_until := (p_completed_on + make_interval(months => v_course.validity_months))::date;
  end if;

  if v_valid_until is not null and v_valid_until < p_completed_on then
    raise exception 'invalid_valid_until' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_target_user
     and sp.valid @> now()
   limit 1;

  perform private.set_change_context('Submitted theoretical training record for ' || v_course.code);

  insert into qual.staff_training_record (
    user_id, course_id, provider_name, instructor_name, completed_on, valid_until,
    duration_hours, exam_score, passed, certificate_ref, notes, status
  ) values (
    v_target_user, p_course_id, btrim(p_provider_name), nullif(btrim(p_instructor_name), ''),
    coalesce(p_completed_on, current_date), v_valid_until,
    coalesce(p_duration_hours, v_course.duration_hours), p_exam_score,
    coalesce(p_passed, true), nullif(btrim(p_certificate_ref), ''), nullif(btrim(p_notes), ''), 'submitted'
  ) returning id into v_id;

  perform private.emit_event(
    'qual.training_record.submitted', 'success', 'staff_training_record', v_id, v_target_unit,
    'Submitted training record for ' || v_course.code,
    jsonb_build_object('user_id', v_target_user, 'course_code', v_course.code, 'completed_on', p_completed_on)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION staff_training_record_verify(
    p_id uuid,
    p_decision text,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_rec qual.staff_training_record;
  v_target_unit uuid;
  v_event_code text;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_manager') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_decision not in ('verified', 'rejected') then
    raise exception 'invalid_decision' using errcode = '22023';
  end if;

  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_rec
    from qual.staff_training_record
   where id = p_id
     for update;

  if not found then
    raise exception 'training_record_not_found' using errcode = 'P0002';
  end if;

  if v_rec.status <> 'submitted' then
    raise exception 'training_record_already_decided' using errcode = '22023';
  end if;

  -- Four-eyes SoD: cannot verify or reject your own training record
  if v_rec.user_id = v_uid then
    raise exception 'cannot_verify_own_training' using errcode = '42501';
  end if;

  if v_role = 'int_manager' and not (v_rec.user_id in (select private.my_reports())) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_rec.user_id
     and sp.valid @> now()
   limit 1;

  if v_role in ('int_hr', 'int_compliance') and v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  end if;

  perform private.set_change_context(btrim(p_reason));

  update qual.staff_training_record
     set status = p_decision,
         verified_by = v_uid,
         verified_at = now(),
         verify_reason = btrim(p_reason)
   where id = p_id;

  v_event_code := case when p_decision = 'verified' then 'qual.training_record.verified' else 'qual.training_record.rejected' end;
  perform private.emit_event(
    v_event_code, 'success', 'staff_training_record', p_id, v_target_unit, btrim(p_reason),
    jsonb_build_object('user_id', v_rec.user_id, 'course_id', v_rec.course_id, 'decision', p_decision)
  );
end;
$$;

CREATE OR REPLACE FUNCTION training_course_upsert(
    p_code text,
    p_title text,
    p_training_kind text,
    p_delivery_mode text DEFAULT 'classroom',
    p_duration_hours numeric DEFAULT 0,
    p_passing_score numeric DEFAULT NULL,
    p_validity_months integer DEFAULT NULL,
    p_description text DEFAULT NULL,
    p_active boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_title text := btrim(coalesce(p_title, ''));
  v_id uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if length(v_code) < 2 or length(v_title) < 3 then
    raise exception 'invalid_training_course' using errcode = '22023';
  end if;

  if p_training_kind not in ('theoretical', 'refresher', 'flag_briefing', 'regulatory_update') then
    raise exception 'invalid_training_kind' using errcode = '22023';
  end if;

  if p_delivery_mode not in ('classroom', 'elearning', 'external', 'blended') then
    raise exception 'invalid_delivery_mode' using errcode = '22023';
  end if;

  perform private.set_change_context('Upsert training course ' || v_code);

  insert into qual.training_course (
    code, title, training_kind, delivery_mode, duration_hours, passing_score, validity_months, description, active
  ) values (
    v_code, v_title, p_training_kind, p_delivery_mode,
    coalesce(p_duration_hours, 0), p_passing_score, p_validity_months,
    nullif(btrim(p_description), ''), coalesce(p_active, true)
  )
  on conflict (code) do update
    set title = excluded.title,
        training_kind = excluded.training_kind,
        delivery_mode = excluded.delivery_mode,
        duration_hours = excluded.duration_hours,
        passing_score = excluded.passing_score,
        validity_months = excluded.validity_months,
        description = excluded.description,
        active = excluded.active
  returning id into v_id;

  perform private.emit_event(
    'qual.training_course.upserted', 'success', 'training_course', v_id, null, 'Upsert training course ' || v_code,
    jsonb_build_object('code', v_code, 'title', v_title, 'training_kind', p_training_kind)
  );

  return v_id;
end;
$$;

CREATE OR REPLACE VIEW staff_qualifications WITH (security_invoker=true) AS
 SELECT sq.id,
    sq.user_id,
    private.user_display_name(sq.user_id) AS user_name,
    sq.qualification_code,
    q.name AS qualification_name,
    q.category,
    q.job_family,
    q.is_statutory,
    sq.status,
    lower(sq.valid) AS valid_from,
    upper(sq.valid) AS valid_until,
    sq.status = 'active'::text AND sq.revoked_at IS NULL AND sq.valid @> now() AS is_currently_valid,
    sq.vessel_type_codes,
    sq.flag_codes,
    sq.granted_by,
    private.user_display_name(sq.granted_by) AS granted_by_name,
    sq.grant_reason,
    sq.suspended_at,
    sq.suspended_by,
    private.user_display_name(sq.suspended_by) AS suspended_by_name,
    sq.suspend_reason,
    sq.revoked_at,
    sq.revoked_by,
    private.user_display_name(sq.revoked_by) AS revoked_by_name,
    sq.revoke_reason,
    sq.created_at,
    sq.updated_at
   FROM qual.staff_qualification sq
     JOIN qual.qualification q ON q.code = sq.qualification_code;

CREATE OR REPLACE VIEW staff_training_records WITH (security_invoker=true) AS
 SELECT r.id,
    r.user_id,
    private.user_display_name(r.user_id) AS user_name,
    r.course_id,
    c.code AS course_code,
    c.title AS course_title,
    c.training_kind,
    c.delivery_mode,
    r.provider_name,
    r.instructor_name,
    r.completed_on,
    r.valid_until,
    r.duration_hours,
    r.exam_score,
    r.passed,
    r.certificate_ref,
    r.notes,
    r.status,
    r.verified_by,
    private.user_display_name(r.verified_by) AS verified_by_name,
    r.verified_at,
    r.verify_reason,
    r.created_at,
    r.updated_at
   FROM qual.staff_training_record r
     JOIN qual.training_course c ON c.id = r.course_id;

CREATE OR REPLACE VIEW training_courses WITH (security_invoker=true) AS
 SELECT c.id,
    c.code,
    c.title,
    c.training_kind,
    c.delivery_mode,
    c.duration_hours,
    c.passing_score,
    c.validity_months,
    c.description,
    c.active,
    COALESCE(array_agg(qp.qualification_code ORDER BY qp.qualification_code) FILTER (WHERE qp.qualification_code IS NOT NULL), '{}'::text[]) AS prerequisite_for,
    c.created_at,
    c.updated_at
   FROM qual.training_course c
     LEFT JOIN qual.qualification_prerequisite qp ON qp.course_id = c.id
  GROUP BY c.id, c.code, c.title, c.training_kind, c.delivery_mode, c.duration_hours, c.passing_score, c.validity_months, c.description, c.active, c.created_at, c.updated_at;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[]) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_reinstate(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_suspend(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_training_record_verify(p_id uuid, p_decision text, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean) FROM PUBLIC;

DROP VIEW IF EXISTS qualifications RESTRICT;

CREATE OR REPLACE VIEW qualifications WITH (security_invoker=true) AS
 SELECT q.code,
    q.name,
    COALESCE(array_agg(qa.action_code ORDER BY qa.action_code) FILTER (WHERE qa.action_code IS NOT NULL), '{}'::text[]) AS action_codes,
    q.job_family,
    q.category,
    q.validity_months,
    q.monitoring_interval_months,
    q.min_practical_count,
    q.is_statutory,
    q.active,
    q.description,
    q.created_at,
    q.updated_at
   FROM qual.qualification q
     LEFT JOIN qual.qualification_action qa ON qa.qualification_code = q.code
  GROUP BY q.code, q.name, q.job_family, q.category, q.validity_months, q.monitoring_interval_months, q.min_practical_count, q.is_statutory, q.active, q.description, q.created_at, q.updated_at;

CREATE OR REPLACE FUNCTION my_qualifications()
RETURNS TABLE(qualification_code text, name text, action_codes text[], valid_from timestamptz, valid_until timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  select q.code,
         q.name,
         coalesce(
           array_agg(qa.action_code order by qa.action_code) filter (where qa.action_code is not null),
           '{}'::text[]
         ),
         lower(sq.valid),
         upper(sq.valid)
    from qual.staff_qualification sq
    join qual.qualification q on q.code = sq.qualification_code
    left join qual.qualification_action qa on qa.qualification_code = q.code
   where sq.user_id = private.uid()
     and sq.valid @> now()
     and sq.revoked_at is null
     and sq.status = 'active'
   group by q.code, q.name, sq.valid
   order by q.code;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_revoke(
    p_id uuid,
    p_reason text
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_sq record;
  v_role text := private.caller_role();
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  select * into v_sq
    from qual.staff_qualification
   where id = p_id
     for update;

  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if v_sq.revoked_at is not null then
    raise exception 'already_revoked' using errcode = '22023';
  end if;

  if v_sq.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_sq.user_id
     and sp.valid @> now()
   limit 1;
  if v_target_unit is not null then
    perform private.assert_in_scope(v_target_unit);
  elsif not coalesce((select s.is_global from private.my_scope() s), false) then
    raise exception 'out_of_scope' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  perform private.set_change_context(trim(p_reason));

  update qual.staff_qualification
     set status = 'revoked',
         revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = trim(p_reason),
         valid = case
           when isempty(valid) or lower(valid) >= now() then 'empty'::tstzrange
           else tstzrange(lower(valid), now(), '[)')
         end
   where id = p_id;

  perform private.emit_event(
    'qual.qualification.revoked', 'success', 'staff_qualification', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object(
      'user_id', v_sq.user_id,
      'qualification_code', v_sq.qualification_code,
      'revoked_at', now()
    )
  );
end;
$$;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[]) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[]) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_qualification_reinstate(p_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_qualification_reinstate(p_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_qualification_suspend(p_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_qualification_suspend(p_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_auditor;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_finance;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_manager;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_training_record_submit(p_user_id uuid, p_course_id uuid, p_provider_name text, p_instructor_name text, p_completed_on date, p_valid_until date, p_duration_hours numeric, p_exam_score numeric, p_passed boolean, p_certificate_ref text, p_notes text) TO int_viewer;

GRANT EXECUTE ON FUNCTION staff_training_record_verify(p_id uuid, p_decision text, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_training_record_verify(p_id uuid, p_decision text, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_training_record_verify(p_id uuid, p_decision text, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION training_course_upsert(p_code text, p_title text, p_training_kind text, p_delivery_mode text, p_duration_hours numeric, p_passing_score numeric, p_validity_months integer, p_description text, p_active boolean) TO int_hr;

GRANT SELECT ON TABLE qualifications TO int_auditor;

GRANT SELECT ON TABLE qualifications TO int_compliance;

GRANT SELECT ON TABLE qualifications TO int_coordinator;

GRANT SELECT ON TABLE qualifications TO int_finance;

GRANT SELECT ON TABLE qualifications TO int_hr;

GRANT SELECT ON TABLE qualifications TO int_manager;

GRANT SELECT ON TABLE qualifications TO int_surveyor;

GRANT SELECT ON TABLE qualifications TO int_sysadmin;

GRANT SELECT ON TABLE qualifications TO int_viewer;

GRANT SELECT ON TABLE staff_qualifications TO int_auditor;

GRANT SELECT ON TABLE staff_qualifications TO int_compliance;

GRANT SELECT ON TABLE staff_qualifications TO int_coordinator;

GRANT SELECT ON TABLE staff_qualifications TO int_finance;

GRANT SELECT ON TABLE staff_qualifications TO int_hr;

GRANT SELECT ON TABLE staff_qualifications TO int_manager;

GRANT SELECT ON TABLE staff_qualifications TO int_surveyor;

GRANT SELECT ON TABLE staff_qualifications TO int_sysadmin;

GRANT SELECT ON TABLE staff_qualifications TO int_viewer;

GRANT SELECT ON TABLE staff_training_records TO int_auditor;

GRANT SELECT ON TABLE staff_training_records TO int_compliance;

GRANT SELECT ON TABLE staff_training_records TO int_coordinator;

GRANT SELECT ON TABLE staff_training_records TO int_finance;

GRANT SELECT ON TABLE staff_training_records TO int_hr;

GRANT SELECT ON TABLE staff_training_records TO int_manager;

GRANT SELECT ON TABLE staff_training_records TO int_surveyor;

GRANT SELECT ON TABLE staff_training_records TO int_sysadmin;

GRANT SELECT ON TABLE staff_training_records TO int_viewer;

GRANT SELECT ON TABLE training_courses TO int_auditor;

GRANT SELECT ON TABLE training_courses TO int_compliance;

GRANT SELECT ON TABLE training_courses TO int_coordinator;

GRANT SELECT ON TABLE training_courses TO int_finance;

GRANT SELECT ON TABLE training_courses TO int_hr;

GRANT SELECT ON TABLE training_courses TO int_manager;

GRANT SELECT ON TABLE training_courses TO int_surveyor;

GRANT SELECT ON TABLE training_courses TO int_sysadmin;

GRANT SELECT ON TABLE training_courses TO int_viewer;

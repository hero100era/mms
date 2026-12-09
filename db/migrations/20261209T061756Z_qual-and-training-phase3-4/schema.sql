-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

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

REVOKE EXECUTE ON FUNCTION user_has_flag_authorization(p_user_id uuid, p_flag_code text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION user_has_overdue_monitoring(p_user_id uuid) FROM PUBLIC;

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

-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS activity_monitoring_record (
    id uuid DEFAULT uuidv7(),
    monitored_user_id uuid NOT NULL,
    monitor_user_id uuid NOT NULL,
    job_id uuid,
    qualification_code text,
    monitoring_date date NOT NULL,
    monitoring_kind text DEFAULT 'field_survey' NOT NULL,
    outcome text NOT NULL,
    next_monitoring_due date NOT NULL,
    findings_summary text NOT NULL,
    corrective_action text,
    report_document_id uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT activity_monitoring_pk PRIMARY KEY (id),
    CONSTRAINT activity_monitoring_due_ck CHECK (next_monitoring_due >= monitoring_date),
    CONSTRAINT activity_monitoring_findings_ck CHECK (length(TRIM(BOTH FROM findings_summary)) >= 5),
    CONSTRAINT activity_monitoring_four_eyes_ck CHECK (monitor_user_id <> monitored_user_id),
    CONSTRAINT activity_monitoring_kind_ck CHECK (monitoring_kind IN ('field_survey'::text, 'audit_witness'::text, 'plan_approval_review'::text, 'office_review'::text)),
    CONSTRAINT activity_monitoring_outcome_ck CHECK (outcome IN ('satisfactory'::text, 'satisfactory_with_observations'::text, 'unsatisfactory'::text))
);

CREATE INDEX IF NOT EXISTS activity_monitoring_due_ix ON activity_monitoring_record (next_monitoring_due);

CREATE INDEX IF NOT EXISTS activity_monitoring_job_ix ON activity_monitoring_record (job_id);

CREATE INDEX IF NOT EXISTS activity_monitoring_monitored_ix ON activity_monitoring_record (monitored_user_id, monitoring_date DESC);

ALTER TABLE activity_monitoring_record ENABLE ROW LEVEL SECURITY;

CREATE POLICY activity_monitoring_admin_read ON activity_monitoring_record FOR SELECT TO int_compliance, int_hr, int_sysadmin USING (true);

CREATE POLICY activity_monitoring_report_read ON activity_monitoring_record FOR SELECT TO int_manager USING (monitored_user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY activity_monitoring_self_read ON activity_monitoring_record FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING ((monitored_user_id = private.uid()) OR (monitor_user_id = private.uid()));

CREATE TABLE IF NOT EXISTS flag_authorization (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    flag_code text NOT NULL,
    scope_codes text[] DEFAULT '{}' NOT NULL,
    status text DEFAULT 'active' NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    granted_by uuid NOT NULL,
    grant_reason text NOT NULL,
    revoked_at timestamptz,
    revoked_by uuid,
    revoke_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT flag_authorization_pk PRIMARY KEY (id),
    CONSTRAINT flag_authorization_flag_ck CHECK (flag_code ~ '^[A-Z]{2,3}$'::text),
    CONSTRAINT flag_authorization_grant_reason_ck CHECK (length(TRIM(BOTH FROM grant_reason)) >= 3),
    CONSTRAINT flag_authorization_granted_by_ck CHECK (granted_by <> user_id),
    CONSTRAINT flag_authorization_revocation_ck CHECK ((revoked_at IS NULL) = (revoked_by IS NULL) AND (revoked_at IS NULL) = (revoke_reason IS NULL)),
    CONSTRAINT flag_authorization_revoke_reason_ck CHECK (revoke_reason IS NULL OR length(TRIM(BOTH FROM revoke_reason)) >= 3),
    CONSTRAINT flag_authorization_revoked_by_ck CHECK (revoked_by IS NULL OR revoked_by <> user_id),
    CONSTRAINT flag_authorization_status_ck CHECK (status IN ('active'::text, 'suspended'::text, 'revoked'::text)),
    CONSTRAINT flag_authorization_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT flag_authorization_ex EXCLUDE USING gist (user_id WITH =, flag_code WITH =, valid WITH &&) WHERE (revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS flag_authorization_flag_ix ON flag_authorization (flag_code);

CREATE INDEX IF NOT EXISTS flag_authorization_status_ix ON flag_authorization (status);

CREATE INDEX IF NOT EXISTS flag_authorization_user_ix ON flag_authorization (user_id);

ALTER TABLE flag_authorization ENABLE ROW LEVEL SECURITY;

CREATE POLICY flag_authorization_admin_read ON flag_authorization FOR SELECT TO int_compliance, int_hr, int_sysadmin USING (true);

CREATE POLICY flag_authorization_report_read ON flag_authorization FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY flag_authorization_self_read ON flag_authorization FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (user_id = private.uid());

CREATE TABLE IF NOT EXISTS practical_training_log (
    id uuid DEFAULT uuidv7(),
    job_id uuid NOT NULL,
    survey_line_id uuid,
    qualification_code text NOT NULL,
    trainee_user_id uuid NOT NULL,
    mentor_user_id uuid NOT NULL,
    activity_date date NOT NULL,
    vessel_type_code text,
    role_performed text DEFAULT 'assisted' NOT NULL,
    competency_rating text DEFAULT 'satisfactory' NOT NULL,
    remarks text,
    signed_off_at timestamptz,
    signed_off_by uuid,
    created_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_at timestamptz DEFAULT now() NOT NULL,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT practical_training_log_pk PRIMARY KEY (id),
    CONSTRAINT practical_training_log_four_eyes_ck CHECK (mentor_user_id <> trainee_user_id),
    CONSTRAINT practical_training_log_rating_ck CHECK (competency_rating IN ('satisfactory'::text, 'needs_improvement'::text, 'unsatisfactory'::text)),
    CONSTRAINT practical_training_log_role_ck CHECK (role_performed IN ('observed'::text, 'assisted'::text, 'led_under_supervision'::text)),
    CONSTRAINT practical_training_log_signed_four_eyes_ck CHECK (signed_off_by IS NULL OR signed_off_by <> trainee_user_id),
    CONSTRAINT practical_training_log_signed_state_ck CHECK ((signed_off_at IS NULL) = (signed_off_by IS NULL))
);

CREATE INDEX IF NOT EXISTS practical_training_log_job_ix ON practical_training_log (job_id);

CREATE INDEX IF NOT EXISTS practical_training_log_qual_ix ON practical_training_log (qualification_code);

CREATE INDEX IF NOT EXISTS practical_training_log_trainee_ix ON practical_training_log (trainee_user_id, activity_date DESC);

ALTER TABLE practical_training_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY practical_training_log_admin_read ON practical_training_log FOR SELECT TO int_compliance, int_hr, int_sysadmin USING (true);

CREATE POLICY practical_training_log_report_read ON practical_training_log FOR SELECT TO int_manager USING (trainee_user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY practical_training_log_self_read ON practical_training_log FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING ((trainee_user_id = private.uid()) OR (mentor_user_id = private.uid()));

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_doc_fk FOREIGN KEY (report_document_id) REFERENCES core.document (id) ON DELETE SET NULL;

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE SET NULL;

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_monitor_fk FOREIGN KEY (monitor_user_id) REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_monitored_fk FOREIGN KEY (monitored_user_id) REFERENCES iam.app_user (id);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_qual_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code);

ALTER TABLE activity_monitoring_record
ADD CONSTRAINT activity_monitoring_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE flag_authorization
ADD CONSTRAINT flag_authorization_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_job_fk FOREIGN KEY (job_id) REFERENCES survey.job (id) ON DELETE CASCADE;

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_mentor_fk FOREIGN KEY (mentor_user_id) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_qual_fk FOREIGN KEY (qualification_code) REFERENCES qualification (code);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_signed_by_fk FOREIGN KEY (signed_off_by) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_survey_line_fk FOREIGN KEY (survey_line_id) REFERENCES survey.survey_line (id) ON DELETE SET NULL;

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_trainee_fk FOREIGN KEY (trainee_user_id) REFERENCES iam.app_user (id);

ALTER TABLE practical_training_log
ADD CONSTRAINT practical_training_log_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER activity_monitoring_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON activity_monitoring_record
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER activity_monitoring_stamp
    BEFORE INSERT OR UPDATE ON activity_monitoring_record
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER flag_authorization_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON flag_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER flag_authorization_stamp
    BEFORE INSERT OR UPDATE ON flag_authorization
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER practical_training_log_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON practical_training_log
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER practical_training_log_stamp
    BEFORE INSERT OR UPDATE ON practical_training_log
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

GRANT SELECT ON TABLE activity_monitoring_record TO int_auditor;

GRANT SELECT ON TABLE activity_monitoring_record TO int_compliance;

GRANT SELECT ON TABLE activity_monitoring_record TO int_coordinator;

GRANT SELECT ON TABLE activity_monitoring_record TO int_finance;

GRANT SELECT ON TABLE activity_monitoring_record TO int_hr;

GRANT SELECT ON TABLE activity_monitoring_record TO int_manager;

GRANT SELECT ON TABLE activity_monitoring_record TO int_surveyor;

GRANT SELECT ON TABLE activity_monitoring_record TO int_sysadmin;

GRANT SELECT ON TABLE activity_monitoring_record TO int_viewer;

GRANT SELECT ON TABLE flag_authorization TO int_auditor;

GRANT SELECT ON TABLE flag_authorization TO int_compliance;

GRANT SELECT ON TABLE flag_authorization TO int_coordinator;

GRANT SELECT ON TABLE flag_authorization TO int_finance;

GRANT SELECT ON TABLE flag_authorization TO int_hr;

GRANT SELECT ON TABLE flag_authorization TO int_manager;

GRANT SELECT ON TABLE flag_authorization TO int_surveyor;

GRANT SELECT ON TABLE flag_authorization TO int_sysadmin;

GRANT SELECT ON TABLE flag_authorization TO int_viewer;

GRANT SELECT ON TABLE practical_training_log TO int_auditor;

GRANT SELECT ON TABLE practical_training_log TO int_compliance;

GRANT SELECT ON TABLE practical_training_log TO int_coordinator;

GRANT SELECT ON TABLE practical_training_log TO int_finance;

GRANT SELECT ON TABLE practical_training_log TO int_hr;

GRANT SELECT ON TABLE practical_training_log TO int_manager;

GRANT SELECT ON TABLE practical_training_log TO int_surveyor;

GRANT SELECT ON TABLE practical_training_log TO int_sysadmin;

GRANT SELECT ON TABLE practical_training_log TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[]) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[]) FROM int_compliance;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[]) FROM int_hr;

DROP FUNCTION IF EXISTS staff_qualification_grant(uuid, text, timestamptz, timestamptz, text, text[], text[]);

CREATE OR REPLACE FUNCTION activity_monitoring_record_create(
    p_monitored_user_id uuid,
    p_monitoring_date date,
    p_monitoring_kind text,
    p_outcome text,
    p_next_monitoring_due date,
    p_findings_summary text,
    p_job_id uuid DEFAULT NULL,
    p_qualification_code text DEFAULT NULL,
    p_corrective_action text DEFAULT NULL,
    p_report_document_id uuid DEFAULT NULL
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
  v_id uuid;
  v_unit uuid;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_uid = p_monitored_user_id then
    raise exception 'cannot_monitor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_monitored_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  if p_findings_summary is null or length(trim(p_findings_summary)) < 5 then
    raise exception 'findings_summary_required' using errcode = '22023';
  end if;

  if p_next_monitoring_due < p_monitoring_date then
    raise exception 'invalid_next_monitoring_due' using errcode = '22023';
  end if;

  select sp.unit_id into v_unit
    from iam.staff_position sp
   where sp.user_id = p_monitored_user_id and sp.valid @> now()
   limit 1;

  perform private.set_change_context(trim(p_findings_summary));

  insert into qual.activity_monitoring_record (
    monitored_user_id, monitor_user_id, job_id, qualification_code,
    monitoring_date, monitoring_kind, outcome, next_monitoring_due,
    findings_summary, corrective_action, report_document_id
  ) values (
    p_monitored_user_id,
    v_uid,
    p_job_id,
    nullif(trim(coalesce(p_qualification_code, '')), ''),
    p_monitoring_date,
    coalesce(p_monitoring_kind, 'field_survey'),
    p_outcome,
    p_next_monitoring_due,
    trim(p_findings_summary),
    nullif(trim(coalesce(p_corrective_action, '')), ''),
    p_report_document_id
  ) returning id into v_id;

  perform private.emit_event(
    'qual.monitoring.recorded', 'success', 'activity_monitoring_record', v_id, v_unit,
    trim(p_findings_summary),
    jsonb_build_object(
      'monitored_user_id', p_monitored_user_id,
      'outcome', p_outcome,
      'next_monitoring_due', p_next_monitoring_due,
      'job_id', p_job_id
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_authorization_grant(
    p_user_id uuid,
    p_flag_code text,
    p_scope_codes text[] DEFAULT '{}',
    p_valid_from timestamptz DEFAULT now(),
    p_valid_until timestamptz DEFAULT NULL,
    p_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_flag text := upper(trim(coalesce(p_flag_code, '')));
  v_valid_from timestamptz := coalesce(p_valid_from, now());
  v_target_unit uuid;
  v_id uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.grant');

  if p_user_id = private.uid() then
    raise exception 'cannot_grant_self' using errcode = '42501';
  end if;

  if v_flag !~ '^[A-Z]{2,3}$' then
    raise exception 'invalid_flag_code' using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_valid_until is not null and p_valid_until <= v_valid_from then
    raise exception 'invalid_valid_range' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = p_user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  insert into qual.flag_authorization (
    user_id, flag_code, scope_codes, status, valid, granted_by, grant_reason
  ) values (
    p_user_id,
    v_flag,
    coalesce(p_scope_codes, '{}'::text[]),
    'active',
    tstzrange(v_valid_from, p_valid_until),
    private.uid(),
    trim(p_reason)
  ) returning id into v_id;

  perform private.emit_event(
    'qual.flag.granted', 'success', 'flag_authorization', v_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', p_user_id, 'flag_code', v_flag, 'scope_codes', coalesce(p_scope_codes, '{}'::text[]))
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION flag_authorization_revoke(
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
  v_role text := private.caller_role();
  v_row qual.flag_authorization;
  v_target_unit uuid;
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  perform private.assert_authority('qual.revoke');

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_row from qual.flag_authorization where id = p_id for update;
  if not found then
    raise exception 'flag_authorization_not_found' using errcode = 'P0002';
  end if;

  if v_row.user_id = private.uid() then
    raise exception 'cannot_revoke_self' using errcode = '42501';
  end if;

  if v_row.revoked_at is not null then
    raise exception 'flag_authorization_already_revoked' using errcode = '22023';
  end if;

  select sp.unit_id into v_target_unit
    from iam.staff_position sp
   where sp.user_id = v_row.user_id and sp.valid @> now()
   limit 1;
  perform private.assert_in_scope(v_target_unit);

  perform private.set_change_context(trim(p_reason));

  update qual.flag_authorization
     set status = 'revoked',
         revoked_at = now(),
         revoked_by = private.uid(),
         revoke_reason = trim(p_reason)
   where id = p_id;

  perform private.emit_event(
    'qual.flag.revoked', 'success', 'flag_authorization', p_id, v_target_unit, trim(p_reason),
    jsonb_build_object('user_id', v_row.user_id, 'flag_code', v_row.flag_code)
  );
end;
$$;

CREATE OR REPLACE FUNCTION job_participant_set(
    p_job_id uuid,
    p_user_id uuid,
    p_is_trainee boolean DEFAULT false,
    p_is_monitor boolean DEFAULT false,
    p_reason text DEFAULT 'Participant updated'
)
RETURNS uuid
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_id uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  select * into v_job from survey.job where id = p_job_id for update;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if v_role <> 'int_compliance' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(coalesce(v_job.handling_unit_id, v_job.office_unit_id));
    end if;
  end if;

  if not exists (select 1 from iam.app_user where id = p_user_id and kind = 'internal' and status = 'active') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  if p_user_id = v_job.reviewer_user_id then
    raise exception 'reviewer_cannot_be_participant' using errcode = '42501';
  end if;

  if coalesce(p_is_monitor, false) and p_user_id = v_job.lead_user_id then
    raise exception 'lead_cannot_monitor_self' using errcode = '42501';
  end if;

  perform private.set_change_context(trim(p_reason), v_job.org_id);

  insert into survey.job_participant (job_id, user_id, is_trainee, is_monitor)
  values (p_job_id, p_user_id, coalesce(p_is_trainee, false), coalesce(p_is_monitor, false))
  on conflict (job_id, user_id) do update
    set is_trainee = excluded.is_trainee,
        is_monitor = excluded.is_monitor
  returning id into v_id;

  perform private.emit_event(
    'survey.job.participant_set', 'success', 'survey_job', p_job_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    trim(p_reason),
    jsonb_build_object(
      'participant_id', v_id,
      'user_id', p_user_id,
      'is_trainee', coalesce(p_is_trainee, false),
      'is_monitor', coalesce(p_is_monitor, false)
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_record(
    p_job_id uuid,
    p_qualification_code text,
    p_trainee_user_id uuid,
    p_mentor_user_id uuid,
    p_activity_date date,
    p_role_performed text DEFAULT 'assisted',
    p_competency_rating text DEFAULT 'satisfactory',
    p_remarks text DEFAULT NULL,
    p_survey_line_id uuid DEFAULT NULL,
    p_sign_off boolean DEFAULT false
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
  v_job survey.job;
  v_vessel_type text;
  v_id uuid;
  v_sign boolean := coalesce(p_sign_off, false);
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_coordinator', 'int_manager', 'int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_job from survey.job where id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from qual.qualification where code = p_qualification_code) then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  if p_trainee_user_id = p_mentor_user_id then
    raise exception 'cannot_mentor_self' using errcode = '42501';
  end if;

  if not exists (select 1 from iam.app_user where id = p_trainee_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'trainee_not_found' using errcode = 'P0002';
  end if;

  if not exists (select 1 from iam.app_user where id = p_mentor_user_id and kind = 'internal' and status <> 'deactivated') then
    raise exception 'mentor_not_found' using errcode = 'P0002';
  end if;

  if v_sign then
    if v_uid = p_trainee_user_id then
      raise exception 'cannot_sign_off_own_training' using errcode = '42501';
    end if;
    if v_uid <> p_mentor_user_id and v_role not in ('int_manager', 'int_hr', 'int_compliance') then
      raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
    end if;
  end if;

  if v_job.ship_id is not null then
    select s.type_iacs into v_vessel_type from fleet.ship s where s.id = v_job.ship_id;
  end if;

  perform private.set_change_context('Practical training activity logged');

  insert into qual.practical_training_log (
    job_id, survey_line_id, qualification_code, trainee_user_id, mentor_user_id,
    activity_date, vessel_type_code, role_performed, competency_rating, remarks,
    signed_off_at, signed_off_by
  ) values (
    p_job_id,
    p_survey_line_id,
    p_qualification_code,
    p_trainee_user_id,
    p_mentor_user_id,
    coalesce(p_activity_date, current_date),
    v_vessel_type,
    coalesce(p_role_performed, 'assisted'),
    coalesce(p_competency_rating, 'satisfactory'),
    nullif(trim(coalesce(p_remarks, '')), ''),
    case when v_sign then now() else null end,
    case when v_sign then v_uid else null end
  ) returning id into v_id;

  perform private.emit_event(
    case when v_sign then 'qual.practical.signed_off' else 'qual.practical.logged' end,
    'success',
    'practical_training_log',
    v_id,
    coalesce(v_job.handling_unit_id, v_job.office_unit_id),
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training logged'),
    jsonb_build_object(
      'job_id', p_job_id,
      'trainee_user_id', p_trainee_user_id,
      'mentor_user_id', p_mentor_user_id,
      'qualification_code', p_qualification_code,
      'signed_off', v_sign
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE FUNCTION practical_training_log_sign_off(
    p_id uuid,
    p_competency_rating text DEFAULT 'satisfactory',
    p_remarks text DEFAULT NULL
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
  v_row qual.practical_training_log;
  v_unit uuid;
begin
  if v_role not in ('int_surveyor', 'int_auditor', 'int_manager', 'int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_row from qual.practical_training_log where id = p_id for update;
  if not found then
    raise exception 'practical_training_log_not_found' using errcode = 'P0002';
  end if;

  if v_row.signed_off_at is not null then
    raise exception 'practical_training_already_signed' using errcode = '22023';
  end if;

  if v_uid = v_row.trainee_user_id then
    raise exception 'cannot_sign_off_own_training' using errcode = '42501';
  end if;

  if v_uid <> v_row.mentor_user_id and v_role not in ('int_manager', 'int_hr', 'int_compliance') then
    raise exception 'only_mentor_or_manager_can_sign_off' using errcode = '42501';
  end if;

  select coalesce(j.handling_unit_id, j.office_unit_id) into v_unit from survey.job j where j.id = v_row.job_id;

  perform private.set_change_context(coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'));

  update qual.practical_training_log
     set competency_rating = coalesce(p_competency_rating, v_row.competency_rating),
         remarks = coalesce(nullif(trim(coalesce(p_remarks, '')), ''), v_row.remarks),
         signed_off_at = now(),
         signed_off_by = v_uid
   where id = p_id;

  perform private.emit_event(
    'qual.practical.signed_off', 'success', 'practical_training_log', p_id, v_unit,
    coalesce(nullif(trim(coalesce(p_remarks, '')), ''), 'Practical training signed off'),
    jsonb_build_object('trainee_user_id', v_row.trainee_user_id, 'qualification_code', v_row.qualification_code)
  );
end;
$$;

CREATE OR REPLACE FUNCTION qual_expiry_reminder_enqueue(
    p_within_days integer DEFAULT 60
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_days integer := greatest(1, least(coalesce(p_within_days, 60), 365));
  v_expiring_quals jsonb;
  v_expiring_flags jsonb;
  v_due_monitoring jsonb;
  v_count integer := 0;
  v_outbox_id uuid := null;
  v_recipients text[];
begin
  if v_role not in ('int_hr', 'int_compliance') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', sq.user_id,
    'user_name', private.user_display_name(sq.user_id),
    'qualification_code', sq.qualification_code,
    'valid_until', upper(sq.valid)
  ) order by upper(sq.valid)), '[]'::jsonb)
  into v_expiring_quals
  from qual.staff_qualification sq
  where sq.status = 'active'
    and sq.revoked_at is null
    and upper(sq.valid) is not null
    and upper(sq.valid) <= now() + make_interval(days => v_days);

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', fa.user_id,
    'user_name', private.user_display_name(fa.user_id),
    'flag_code', fa.flag_code,
    'valid_until', upper(fa.valid)
  ) order by upper(fa.valid)), '[]'::jsonb)
  into v_expiring_flags
  from qual.flag_authorization fa
  where fa.status = 'active'
    and fa.revoked_at is null
    and upper(fa.valid) is not null
    and upper(fa.valid) <= now() + make_interval(days => v_days);

  with latest_mon as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id,
      mr.outcome,
      mr.next_monitoring_due
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', lm.monitored_user_id,
    'user_name', private.user_display_name(lm.monitored_user_id),
    'outcome', lm.outcome,
    'next_monitoring_due', lm.next_monitoring_due
  ) order by lm.next_monitoring_due), '[]'::jsonb)
  into v_due_monitoring
  from latest_mon lm
  where lm.outcome = 'unsatisfactory'
     or lm.next_monitoring_due <= current_date + v_days;

  v_count := jsonb_array_length(v_expiring_quals)
           + jsonb_array_length(v_expiring_flags)
           + jsonb_array_length(v_due_monitoring);

  if v_count > 0 then
    select coalesce(array_agg(distinct u.email order by u.email), '{}'::text[])
      into v_recipients
      from iam.role_assignment ra
      join iam.app_user u on u.id = ra.user_id
     where ra.db_role in ('int_hr', 'int_compliance')
       and ra.revoked_at is null
       and ra.valid @> now()
       and u.status = 'active'
       and u.email is not null;

    insert into core.outbox (kind, payload, enqueued_by)
    values (
      'qual_expiry_reminder',
      jsonb_build_object(
        'within_days', v_days,
        'recipients', to_jsonb(v_recipients),
        'expiring_qualifications', v_expiring_quals,
        'expiring_flags', v_expiring_flags,
        'due_monitoring', v_due_monitoring,
        'total_items', v_count
      ),
      private.uid()
    ) returning id into v_outbox_id;

    perform private.emit_event(
      'qual.expiry_reminder.enqueued', 'success', 'outbox', v_outbox_id, null,
      format('Enqueued qualification & monitoring reminder (%s items within %s days)', v_count, v_days),
      jsonb_build_object('total_items', v_count, 'within_days', v_days)
    );
  end if;

  return jsonb_build_object(
    'enqueued', (v_outbox_id is not null),
    'outbox_id', v_outbox_id,
    'within_days', v_days,
    'total_items', v_count,
    'expiring_qualifications_count', jsonb_array_length(v_expiring_quals),
    'expiring_flags_count', jsonb_array_length(v_expiring_flags),
    'due_monitoring_count', jsonb_array_length(v_due_monitoring)
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_competency_dossier(
    p_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_staff jsonb;
  v_quals jsonb;
  v_flags jsonb;
  v_training jsonb;
  v_practical jsonb;
  v_monitoring jsonb;
begin
  if v_uid <> p_user_id
     and v_role not in ('int_hr', 'int_compliance', 'int_sysadmin')
     and not (v_role = 'int_manager' and p_user_id in (select private.my_reports())) then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', u.id,
    'display_name', u.display_name,
    'email', u.email,
    'status', u.status,
    'job_title', jt.label_en,
    'job_family', sp.job_family,
    'grade', jt.grade,
    'unit_code', ou.code,
    'unit_name', ou.name
  )
  into v_staff
  from iam.app_user u
  left join lateral (
    select sp1.job_title_code, sp1.job_family, sp1.unit_id
      from iam.staff_position sp1
     where sp1.user_id = u.id and sp1.valid @> now()
     order by lower(sp1.valid) desc
     limit 1
  ) sp on true
  left join iam.job_title jt on jt.code = sp.job_title_code
  left join core.org_unit ou on ou.id = sp.unit_id
  where u.id = p_user_id and u.kind = 'internal';

  if v_staff is null then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', sq.id,
    'qualification_code', sq.qualification_code,
    'qualification_name', q.name,
    'category', q.category,
    'status', sq.status,
    'valid_from', lower(sq.valid),
    'valid_until', upper(sq.valid),
    'vessel_type_codes', sq.vessel_type_codes,
    'flag_codes', sq.flag_codes,
    'granted_by_name', private.user_display_name(sq.granted_by),
    'grant_reason', sq.grant_reason,
    'is_currently_active', (sq.status = 'active' and sq.revoked_at is null and sq.valid @> now())
  ) order by sq.created_at desc), '[]'::jsonb)
  into v_quals
  from qual.staff_qualification sq
  join qual.qualification q on q.code = sq.qualification_code
  where sq.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', fa.id,
    'flag_code', fa.flag_code,
    'scope_codes', fa.scope_codes,
    'status', fa.status,
    'valid_from', lower(fa.valid),
    'valid_until', upper(fa.valid),
    'granted_by_name', private.user_display_name(fa.granted_by),
    'grant_reason', fa.grant_reason,
    'is_currently_active', (fa.status = 'active' and fa.revoked_at is null and fa.valid @> now())
  ) order by fa.flag_code, fa.created_at desc), '[]'::jsonb)
  into v_flags
  from qual.flag_authorization fa
  where fa.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', tr.id,
    'course_code', tc.code,
    'course_title', tc.title,
    'training_kind', tc.training_kind,
    'provider_name', tr.provider_name,
    'completed_on', tr.completed_on,
    'valid_until', tr.valid_until,
    'duration_hours', tr.duration_hours,
    'exam_score', tr.exam_score,
    'passed', tr.passed,
    'status', tr.status,
    'verified_by_name', case when tr.verified_by is not null then private.user_display_name(tr.verified_by) else null end,
    'verified_at', tr.verified_at
  ) order by tr.completed_on desc), '[]'::jsonb)
  into v_training
  from qual.staff_training_record tr
  join qual.training_course tc on tc.id = tr.course_id
  where tr.user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', ptl.id,
    'job_description', j.description,
    'qualification_code', ptl.qualification_code,
    'qualification_name', q.name,
    'activity_date', ptl.activity_date,
    'vessel_type_code', ptl.vessel_type_code,
    'role_performed', ptl.role_performed,
    'competency_rating', ptl.competency_rating,
    'mentor_name', private.user_display_name(ptl.mentor_user_id),
    'signed_off_at', ptl.signed_off_at,
    'signed_off_by_name', case when ptl.signed_off_by is not null then private.user_display_name(ptl.signed_off_by) else null end,
    'remarks', ptl.remarks
  ) order by ptl.activity_date desc), '[]'::jsonb)
  into v_practical
  from qual.practical_training_log ptl
  join qual.qualification q on q.code = ptl.qualification_code
  join survey.job j on j.id = ptl.job_id
  where ptl.trainee_user_id = p_user_id;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', mr.id,
    'job_description', j.description,
    'qualification_code', mr.qualification_code,
    'monitoring_date', mr.monitoring_date,
    'monitoring_kind', mr.monitoring_kind,
    'outcome', mr.outcome,
    'next_monitoring_due', mr.next_monitoring_due,
    'monitor_name', private.user_display_name(mr.monitor_user_id),
    'findings_summary', mr.findings_summary,
    'corrective_action', mr.corrective_action
  ) order by mr.monitoring_date desc), '[]'::jsonb)
  into v_monitoring
  from qual.activity_monitoring_record mr
  left join survey.job j on j.id = mr.job_id
  where mr.monitored_user_id = p_user_id;

  return jsonb_build_object(
    'generated_at', now(),
    'staff', v_staff,
    'qualifications', v_quals,
    'flagAuthorizations', v_flags,
    'trainingRecords', v_training,
    'practicalLogs', v_practical,
    'monitoringRecords', v_monitoring
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_readiness(
    p_user_id uuid,
    p_qualification_code text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_qual qual.qualification;
  v_courses jsonb;
  v_missing_courses int := 0;
  v_signed_practical int := 0;
  v_mon_status text := 'none';
  v_mon_due date := null;
  v_practical_ok boolean := true;
  v_mon_ok boolean := true;
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_manager', 'int_sysadmin') and v_uid <> p_user_id then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  select * into v_qual from qual.qualification where code = p_qualification_code;
  if not found then
    raise exception 'qualification_not_found' using errcode = 'P0002';
  end if;

  with req as (
    select
      qp.course_id,
      tc.code,
      tc.title,
      qp.is_refresher,
      (
        select jsonb_build_object('completed_on', tr.completed_on, 'valid_until', tr.valid_until)
          from qual.staff_training_record tr
         where tr.user_id = p_user_id
           and tr.course_id = qp.course_id
           and tr.status = 'verified'
           and tr.passed = true
           and (tr.valid_until is null or tr.valid_until >= current_date)
         order by tr.completed_on desc
         limit 1
      ) as matched
    from qual.qualification_prerequisite qp
    join qual.training_course tc on tc.id = qp.course_id
    where qp.qualification_code = p_qualification_code
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'course_id', r.course_id,
      'code', r.code,
      'title', r.title,
      'is_refresher', r.is_refresher,
      'satisfied', (r.matched is not null),
      'completed_on', r.matched->>'completed_on',
      'valid_until', r.matched->>'valid_until'
    ) order by r.code), '[]'::jsonb),
    coalesce(count(*) filter (where r.matched is null), 0)::int
  into v_courses, v_missing_courses
  from req r;

  select count(*)::int
    into v_signed_practical
    from qual.practical_training_log ptl
   where ptl.trainee_user_id = p_user_id
     and ptl.qualification_code = p_qualification_code
     and ptl.signed_off_at is not null
     and ptl.competency_rating = 'satisfactory';

  select
    case
      when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
      when mr.next_monitoring_due < current_date then 'overdue'
      when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
      else 'current'
    end,
    mr.next_monitoring_due
  into v_mon_status, v_mon_due
  from qual.activity_monitoring_record mr
  where mr.monitored_user_id = p_user_id
  order by mr.monitoring_date desc, mr.created_at desc
  limit 1;

  v_mon_status := coalesce(v_mon_status, 'none');
  v_practical_ok := (v_signed_practical >= coalesce(v_qual.min_practical_count, 0));
  v_mon_ok := (v_mon_status not in ('overdue', 'unsatisfactory'));

  return jsonb_build_object(
    'user_id', p_user_id,
    'qualification_code', v_qual.code,
    'qualification_name', v_qual.name,
    'ready', (v_missing_courses = 0 and v_practical_ok and v_mon_ok),
    'required_courses', v_courses,
    'missing_courses_count', v_missing_courses,
    'min_practical_count', coalesce(v_qual.min_practical_count, 0),
    'signed_practical_count', v_signed_practical,
    'practical_satisfied', v_practical_ok,
    'monitoring_status', v_mon_status,
    'next_monitoring_due', v_mon_due
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_qualification_grant(
    p_user_id uuid,
    p_qualification_code text,
    p_valid_from timestamptz DEFAULT now(),
    p_valid_until timestamptz DEFAULT NULL,
    p_reason text DEFAULT NULL,
    p_vessel_type_codes text[] DEFAULT '{}',
    p_flag_codes text[] DEFAULT '{}',
    p_enforce_prerequisites boolean DEFAULT false,
    p_override_reason text DEFAULT NULL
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
  v_readiness jsonb;
  v_override_used boolean := false;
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

  if coalesce(p_enforce_prerequisites, false) then
    v_readiness := api.staff_qualification_readiness(p_user_id, p_qualification_code);
    if not coalesce((v_readiness->>'ready')::boolean, false) then
      if p_override_reason is not null and length(trim(p_override_reason)) >= 5 then
        if v_role <> 'int_compliance' then
          raise exception 'override_requires_compliance' using errcode = '42501';
        end if;
        v_override_used := true;
      else
        raise exception 'prerequisites_not_met' using errcode = '42501';
      end if;
    end if;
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
      'valid_until', p_valid_until,
      'prerequisite_override', v_override_used,
      'override_reason', case when v_override_used then trim(p_override_reason) else null end
    )
  );

  return v_id;
end;
$$;

CREATE OR REPLACE VIEW activity_monitoring_records WITH (security_invoker=true) AS
 SELECT mr.id,
    mr.monitored_user_id,
    private.user_display_name(mr.monitored_user_id) AS monitored_user_name,
    mr.monitor_user_id,
    private.user_display_name(mr.monitor_user_id) AS monitor_user_name,
    mr.job_id,
    j.description AS job_description,
    mr.qualification_code,
    q.name AS qualification_name,
    mr.monitoring_date,
    mr.monitoring_kind,
    mr.outcome,
    mr.next_monitoring_due,
    mr.findings_summary,
    mr.corrective_action,
    mr.report_document_id,
    mr.created_at
   FROM qual.activity_monitoring_record mr
     LEFT JOIN survey.job j ON j.id = mr.job_id
     LEFT JOIN qual.qualification q ON q.code = mr.qualification_code;

CREATE OR REPLACE VIEW flag_authorizations WITH (security_invoker=true) AS
 SELECT id,
    user_id,
    private.user_display_name(user_id) AS user_name,
    flag_code,
    scope_codes,
    status,
    lower(valid) AS valid_from,
    upper(valid) AS valid_until,
    granted_by,
    private.user_display_name(granted_by) AS granted_by_name,
    grant_reason,
    revoked_at,
    revoked_by,
    revoke_reason,
    status = 'active'::text AND revoked_at IS NULL AND valid @> now() AS is_currently_active,
    created_at
   FROM qual.flag_authorization fa;

CREATE OR REPLACE VIEW practical_training_logs WITH (security_invoker=true) AS
 SELECT ptl.id,
    ptl.job_id,
    j.description AS job_description,
    j.job_type,
    ptl.survey_line_id,
    ptl.qualification_code,
    q.name AS qualification_name,
    ptl.trainee_user_id,
    private.user_display_name(ptl.trainee_user_id) AS trainee_name,
    ptl.mentor_user_id,
    private.user_display_name(ptl.mentor_user_id) AS mentor_name,
    ptl.activity_date,
    ptl.vessel_type_code,
    ptl.role_performed,
    ptl.competency_rating,
    ptl.remarks,
    ptl.signed_off_at,
    ptl.signed_off_by,
        CASE
            WHEN ptl.signed_off_by IS NOT NULL THEN private.user_display_name(ptl.signed_off_by)
            ELSE NULL::text
        END AS signed_off_by_name,
    ptl.created_at
   FROM qual.practical_training_log ptl
     JOIN qual.qualification q ON q.code = ptl.qualification_code
     JOIN survey.job j ON j.id = ptl.job_id;

REVOKE EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION flag_authorization_revoke(p_id uuid, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION job_participant_set(p_job_id uuid, p_user_id uuid, p_is_trainee boolean, p_is_monitor boolean, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION practical_training_log_sign_off(p_id uuid, p_competency_rating text, p_remarks text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION qual_expiry_reminder_enqueue(p_within_days integer) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[], p_enforce_prerequisites boolean, p_override_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) FROM PUBLIC;

DROP FUNCTION IF EXISTS job_assignable_staff(uuid);

CREATE OR REPLACE FUNCTION job_assignable_staff(
    p_job_id uuid
)
RETURNS TABLE(id uuid, display_name text, unit_id uuid, unit_code text, unit_name text, job_title_code text, job_title_label text, job_family text, grade integer, scope_tier text, can_lead boolean, can_review boolean, has_countersign_qual boolean, has_release_qual boolean, qualifications text[], monitoring_status text, next_monitoring_due date, flag_codes text[])
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_job survey.job;
  v_role text := private.active_role();
  v_target_unit uuid;
  v_parent_unit uuid;
  v_req_created_by uuid;
begin
  if v_role not in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor', 'int_sysadmin') then
    raise exception 'insufficient_privilege' using errcode = '42501';
  end if;

  select * into v_job from survey.job j where j.id = p_job_id;
  if not found then
    raise exception 'job_not_found' using errcode = 'P0002';
  end if;

  v_target_unit := coalesce(v_job.handling_unit_id, v_job.office_unit_id);
  if v_role <> 'int_sysadmin' then
    if not (
      v_job.office_unit_id = any (private.my_handling_offices())
      or (v_job.handling_unit_id is not null and v_job.handling_unit_id = any (private.my_handling_offices()))
    ) then
      perform private.assert_in_scope(v_target_unit);
    end if;
  end if;

  select u.parent_id into v_parent_unit from core.org_unit u where u.id = v_target_unit;

  if v_job.survey_request_id is not null then
    select sr.created_by into v_req_created_by
      from survey.survey_request sr
      join iam.app_user u on u.id = sr.created_by and u.kind = 'internal'
     where sr.id = v_job.survey_request_id;
  elsif v_job.job_type = 'manual_support' then
    v_req_created_by := v_job.created_by;
  end if;

  return query
  with active_pos as (
    select distinct on (sp.user_id)
      sp.user_id,
      sp.unit_id,
      ou.code as unit_code,
      ou.name as unit_name,
      ou.parent_id as unit_parent_id,
      sp.job_title_code,
      jt.label_en as job_title_label,
      sp.job_family,
      jt.grade
    from iam.staff_position sp
    join iam.job_title jt on jt.code = sp.job_title_code
    join core.org_unit ou on ou.id = sp.unit_id
    where sp.valid @> now()
    order by sp.user_id, jt.grade desc, sp.unit_id
  ),
  active_roles as (
    select
      ra.user_id,
      coalesce(bool_or(ra.db_role = 'int_surveyor'), false) as has_surveyor_role,
      coalesce(bool_or(ra.db_role = 'int_auditor'), false) as has_auditor_role,
      coalesce(bool_or(ra.db_role in ('int_coordinator', 'int_manager', 'int_surveyor', 'int_auditor')), false) as has_ops_role
    from iam.role_assignment ra
    where ra.valid @> now()
      and ra.revoked_at is null
    group by ra.user_id
  ),
  active_quals as (
    select
      sq.user_id,
      array_agg(distinct sq.qualification_code order by sq.qualification_code) as qual_codes,
      coalesce(bool_or(qa.action_code = 'survey.report.release'), false) as has_survey_release,
      coalesce(bool_or(qa.action_code = 'survey.report.countersign'), false) as has_survey_countersign,
      coalesce(bool_or(qa.action_code = 'audit_trail.report.release'), false) as has_audit_release,
      coalesce(bool_or(qa.action_code = 'plan.drawing.approve'), false) as has_plan_approve
    from qual.staff_qualification sq
    left join qual.qualification_action qa on qa.qualification_code = sq.qualification_code
    where sq.revoked_at is null
      and sq.status = 'active'
      and sq.valid @> now()
    group by sq.user_id
  ),
  active_flags as (
    select
      u_flags.user_id,
      array_agg(distinct u_flags.flag_code order by u_flags.flag_code) as flag_codes
    from (
      select fa.user_id, fa.flag_code
        from qual.flag_authorization fa
       where fa.status = 'active' and fa.revoked_at is null and fa.valid @> now()
      union all
      select sq.user_id, unnest(sq.flag_codes) as flag_code
        from qual.staff_qualification sq
       where sq.status = 'active' and sq.revoked_at is null and sq.valid @> now()
    ) u_flags
    group by u_flags.user_id
  ),
  latest_monitoring as (
    select distinct on (mr.monitored_user_id)
      mr.monitored_user_id as user_id,
      mr.outcome,
      mr.next_monitoring_due,
      case
        when mr.outcome = 'unsatisfactory' then 'unsatisfactory'
        when mr.next_monitoring_due < current_date then 'overdue'
        when mr.next_monitoring_due <= current_date + 60 then 'due_soon'
        else 'current'
      end as monitoring_status
    from qual.activity_monitoring_record mr
    order by mr.monitored_user_id, mr.monitoring_date desc, mr.created_at desc
  ),
  evaluated as (
    select
      u.id,
      u.display_name,
      ap.unit_id,
      ap.unit_code,
      ap.unit_name,
      ap.job_title_code,
      ap.job_title_label,
      ap.job_family,
      ap.grade,
      case
        when ap.unit_id = v_target_unit then 'station'
        when v_parent_unit is not null and (ap.unit_parent_id = v_parent_unit or ap.unit_id = v_parent_unit) then 'region'
        else 'other'
      end as scope_tier,
      case
        when v_job.job_type in ('survey', 'newbuilding', 'audit', 'pac')
             and coalesce(lm.monitoring_status, 'none') in ('overdue', 'unsatisfactory') then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (
            coalesce(ap.grade, 2) <= 1
            or coalesce(aq.has_survey_release, false)
            or coalesce(aq.has_survey_countersign, false)
          )
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and (coalesce(ap.grade, 2) <= 1 or coalesce(aq.has_plan_approve, false))
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_lead,
      case
        when v_req_created_by is not null and u.id = v_req_created_by then false
        when v_job.job_type in ('survey', 'newbuilding') then
          (coalesce(ap.job_family, '') = 'survey' or coalesce(ar.has_surveyor_role, false))
          and (coalesce(aq.has_survey_countersign, false) or coalesce(aq.has_survey_release, false))
        when v_job.job_type = 'audit' then
          (coalesce(ap.job_family, '') = 'audit' or coalesce(ar.has_auditor_role, false))
          and coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then
          (coalesce(ap.job_family, '') in ('plan', 'mts', 'survey') or coalesce(ar.has_surveyor_role, false))
          and coalesce(aq.has_plan_approve, false)
        when v_job.job_type = 'mc_testing' then
          (coalesce(ap.job_family, '') in ('survey', 'mts', 'plan') or coalesce(ar.has_surveyor_role, false))
        when v_job.job_type = 'manual_support' then
          (coalesce(ap.job_family, '') in ('office_admin', 'survey', 'audit', 'management', 'mts', 'plan') or coalesce(ar.has_ops_role, false))
        else false
      end as can_review,
      coalesce(aq.has_survey_countersign, false) as has_countersign_qual,
      case
        when v_job.job_type = 'audit' then coalesce(aq.has_audit_release, false)
        when v_job.job_type = 'pac' then coalesce(aq.has_plan_approve, false)
        else coalesce(aq.has_survey_release, false)
      end as has_release_qual,
      coalesce(aq.qual_codes, '{}'::text[]) as qualifications,
      coalesce(lm.monitoring_status, 'none') as monitoring_status,
      lm.next_monitoring_due,
      coalesce(af.flag_codes, '{}'::text[]) as flag_codes
    from iam.app_user u
    left join active_pos ap on ap.user_id = u.id
    left join active_roles ar on ar.user_id = u.id
    left join active_quals aq on aq.user_id = u.id
    left join active_flags af on af.user_id = u.id
    left join latest_monitoring lm on lm.user_id = u.id
    where u.kind = 'internal'
      and u.status = 'active'
  )
  select
    e.id,
    e.display_name,
    e.unit_id,
    e.unit_code,
    e.unit_name,
    e.job_title_code,
    e.job_title_label,
    e.job_family,
    e.grade,
    e.scope_tier,
    e.can_lead,
    e.can_review,
    e.has_countersign_qual,
    e.has_release_qual,
    e.qualifications,
    e.monitoring_status,
    e.next_monitoring_due,
    e.flag_codes
  from evaluated e
  where e.can_lead or e.can_review
  order by
    case e.scope_tier when 'station' then 1 when 'region' then 2 else 3 end asc,
    coalesce(e.grade, -1) desc,
    e.display_name asc;
end;
$$;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION activity_monitoring_record_create(p_monitored_user_id uuid, p_monitoring_date date, p_monitoring_kind text, p_outcome text, p_next_monitoring_due date, p_findings_summary text, p_job_id uuid, p_qualification_code text, p_corrective_action text, p_report_document_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_authorization_grant(p_user_id uuid, p_flag_code text, p_scope_codes text[], p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION flag_authorization_revoke(p_id uuid, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION flag_authorization_revoke(p_id uuid, p_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION job_participant_set(p_job_id uuid, p_user_id uuid, p_is_trainee boolean, p_is_monitor boolean, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION job_participant_set(p_job_id uuid, p_user_id uuid, p_is_trainee boolean, p_is_monitor boolean, p_reason text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION job_participant_set(p_job_id uuid, p_user_id uuid, p_is_trainee boolean, p_is_monitor boolean, p_reason text) TO int_manager;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO int_auditor;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO int_compliance;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO int_coordinator;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO int_hr;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO int_manager;

GRANT EXECUTE ON FUNCTION practical_training_log_record(p_job_id uuid, p_qualification_code text, p_trainee_user_id uuid, p_mentor_user_id uuid, p_activity_date date, p_role_performed text, p_competency_rating text, p_remarks text, p_survey_line_id uuid, p_sign_off boolean) TO int_surveyor;

GRANT EXECUTE ON FUNCTION practical_training_log_sign_off(p_id uuid, p_competency_rating text, p_remarks text) TO int_auditor;

GRANT EXECUTE ON FUNCTION practical_training_log_sign_off(p_id uuid, p_competency_rating text, p_remarks text) TO int_compliance;

GRANT EXECUTE ON FUNCTION practical_training_log_sign_off(p_id uuid, p_competency_rating text, p_remarks text) TO int_hr;

GRANT EXECUTE ON FUNCTION practical_training_log_sign_off(p_id uuid, p_competency_rating text, p_remarks text) TO int_manager;

GRANT EXECUTE ON FUNCTION practical_training_log_sign_off(p_id uuid, p_competency_rating text, p_remarks text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION qual_expiry_reminder_enqueue(p_within_days integer) TO int_compliance;

GRANT EXECUTE ON FUNCTION qual_expiry_reminder_enqueue(p_within_days integer) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_competency_dossier(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[], p_enforce_prerequisites boolean, p_override_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_qualification_grant(p_user_id uuid, p_qualification_code text, p_valid_from timestamp with time zone, p_valid_until timestamp with time zone, p_reason text, p_vessel_type_codes text[], p_flag_codes text[], p_enforce_prerequisites boolean, p_override_reason text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_auditor;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_coordinator;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_finance;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_manager;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_surveyor;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_qualification_readiness(p_user_id uuid, p_qualification_code text) TO int_viewer;

GRANT SELECT ON TABLE activity_monitoring_records TO int_auditor;

GRANT SELECT ON TABLE activity_monitoring_records TO int_compliance;

GRANT SELECT ON TABLE activity_monitoring_records TO int_coordinator;

GRANT SELECT ON TABLE activity_monitoring_records TO int_finance;

GRANT SELECT ON TABLE activity_monitoring_records TO int_hr;

GRANT SELECT ON TABLE activity_monitoring_records TO int_manager;

GRANT SELECT ON TABLE activity_monitoring_records TO int_surveyor;

GRANT SELECT ON TABLE activity_monitoring_records TO int_sysadmin;

GRANT SELECT ON TABLE activity_monitoring_records TO int_viewer;

GRANT SELECT ON TABLE flag_authorizations TO int_auditor;

GRANT SELECT ON TABLE flag_authorizations TO int_compliance;

GRANT SELECT ON TABLE flag_authorizations TO int_coordinator;

GRANT SELECT ON TABLE flag_authorizations TO int_finance;

GRANT SELECT ON TABLE flag_authorizations TO int_hr;

GRANT SELECT ON TABLE flag_authorizations TO int_manager;

GRANT SELECT ON TABLE flag_authorizations TO int_surveyor;

GRANT SELECT ON TABLE flag_authorizations TO int_sysadmin;

GRANT SELECT ON TABLE flag_authorizations TO int_viewer;

GRANT SELECT ON TABLE practical_training_logs TO int_auditor;

GRANT SELECT ON TABLE practical_training_logs TO int_compliance;

GRANT SELECT ON TABLE practical_training_logs TO int_coordinator;

GRANT SELECT ON TABLE practical_training_logs TO int_finance;

GRANT SELECT ON TABLE practical_training_logs TO int_hr;

GRANT SELECT ON TABLE practical_training_logs TO int_manager;

GRANT SELECT ON TABLE practical_training_logs TO int_surveyor;

GRANT SELECT ON TABLE practical_training_logs TO int_sysadmin;

GRANT SELECT ON TABLE practical_training_logs TO int_viewer;

REVOKE ALL ON FUNCTION job_assignable_staff(p_job_id uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION job_assignable_staff(p_job_id uuid) TO int_auditor;
GRANT EXECUTE ON FUNCTION job_assignable_staff(p_job_id uuid) TO int_coordinator;
GRANT EXECUTE ON FUNCTION job_assignable_staff(p_job_id uuid) TO int_manager;
GRANT EXECUTE ON FUNCTION job_assignable_staff(p_job_id uuid) TO int_surveyor;
GRANT EXECUTE ON FUNCTION job_assignable_staff(p_job_id uuid) TO int_sysadmin;

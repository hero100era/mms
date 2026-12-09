-- ===== schema: qual  (pgschema 1.14.1) =====

set local search_path = qual;

CREATE TABLE IF NOT EXISTS matrix_column (
    section text,
    code text,
    group_label text,
    label text NOT NULL,
    survey_audit_type_codes text[] DEFAULT '{}' NOT NULL,
    sort_order integer DEFAULT 100 NOT NULL,
    CONSTRAINT matrix_column_pk PRIMARY KEY (section, code),
    CONSTRAINT matrix_column_code_ck CHECK (code ~ '^[A-Z0-9][A-Z0-9_-]{0,31}$'::text),
    CONSTRAINT matrix_column_label_ck CHECK (length(TRIM(BOTH FROM label)) >= 1),
    CONSTRAINT matrix_column_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text))
);

CREATE INDEX IF NOT EXISTS matrix_column_section_ix ON matrix_column (section, sort_order, code);

ALTER TABLE matrix_column ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_column_read ON matrix_column FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS matrix_row (
    code text,
    section text NOT NULL,
    label text NOT NULL,
    description text,
    sort_order integer DEFAULT 100 NOT NULL,
    vessel_type_iacs_codes text[] DEFAULT '{}' NOT NULL,
    vessel_type_mms_codes text[] DEFAULT '{}' NOT NULL,
    certificate_type_code text,
    survey_catalog_codes text[] DEFAULT '{}' NOT NULL,
    reverification_months integer,
    active boolean DEFAULT true NOT NULL,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT matrix_row_pk PRIMARY KEY (code),
    CONSTRAINT matrix_row_code_ck CHECK (code ~ '^[A-Z0-9][A-Z0-9_-]{0,31}$'::text),
    CONSTRAINT matrix_row_label_ck CHECK (length(TRIM(BOTH FROM label)) >= 1),
    CONSTRAINT matrix_row_reverification_ck CHECK (reverification_months IS NULL OR reverification_months > 0),
    CONSTRAINT matrix_row_section_ck CHECK (section IN ('class'::text, 'class_module'::text, 'statutory'::text))
);

CREATE INDEX IF NOT EXISTS matrix_row_cert_ix ON matrix_row (certificate_type_code) WHERE (certificate_type_code IS NOT NULL);

CREATE INDEX IF NOT EXISTS matrix_row_section_ix ON matrix_row (section, sort_order, code);

ALTER TABLE matrix_row ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_row_read ON matrix_row FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS matrix_cell_rule (
    row_code text,
    section text NOT NULL,
    col_code text,
    is_applicable boolean DEFAULT true NOT NULL,
    min_practical_count integer DEFAULT 0 NOT NULL,
    note text,
    CONSTRAINT matrix_cell_rule_pk PRIMARY KEY (row_code, col_code),
    CONSTRAINT matrix_cell_rule_col_fk FOREIGN KEY (section, col_code) REFERENCES matrix_column (section, code) ON DELETE CASCADE,
    CONSTRAINT matrix_cell_rule_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code) ON DELETE CASCADE,
    CONSTRAINT matrix_cell_rule_practical_ck CHECK (min_practical_count >= 0)
);

CREATE INDEX IF NOT EXISTS matrix_cell_rule_section_ix ON matrix_cell_rule (section, row_code, col_code);

ALTER TABLE matrix_cell_rule ENABLE ROW LEVEL SECURITY;

CREATE POLICY matrix_cell_rule_read ON matrix_cell_rule FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (true);

CREATE TABLE IF NOT EXISTS staff_matrix_entry (
    id uuid DEFAULT uuidv7(),
    user_id uuid NOT NULL,
    row_code text NOT NULL,
    col_code text NOT NULL,
    level text NOT NULL,
    status text DEFAULT 'active' NOT NULL,
    valid tstzrange DEFAULT tstzrange(now(), NULL) NOT NULL,
    basis_type text DEFAULT 'training_and_practical' NOT NULL,
    evidence_note text,
    granted_by uuid NOT NULL,
    grant_reason text NOT NULL,
    revoked_at timestamptz,
    revoked_by uuid,
    revoke_reason text,
    created_at timestamptz DEFAULT now() NOT NULL,
    updated_at timestamptz DEFAULT now() NOT NULL,
    created_by uuid,
    updated_by uuid,
    row_version integer DEFAULT 1 NOT NULL,
    CONSTRAINT staff_matrix_entry_pk PRIMARY KEY (id),
    CONSTRAINT staff_matrix_entry_row_fk FOREIGN KEY (row_code) REFERENCES matrix_row (code),
    CONSTRAINT staff_matrix_entry_basis_ck CHECK (basis_type IN ('training_and_practical'::text, 'grandfathered'::text, 'prior_ro_transfer'::text, 'compliance_override'::text)),
    CONSTRAINT staff_matrix_entry_grant_reason_ck CHECK (length(TRIM(BOTH FROM grant_reason)) >= 3),
    CONSTRAINT staff_matrix_entry_granted_by_ck CHECK (granted_by <> user_id),
    CONSTRAINT staff_matrix_entry_level_ck CHECK (level IN ('T'::text, 'Q'::text, 'L'::text)),
    CONSTRAINT staff_matrix_entry_revocation_ck CHECK ((revoked_at IS NULL) = (revoked_by IS NULL) AND (revoked_at IS NULL) = (revoke_reason IS NULL)),
    CONSTRAINT staff_matrix_entry_revoke_reason_ck CHECK (revoke_reason IS NULL OR length(TRIM(BOTH FROM revoke_reason)) >= 3),
    CONSTRAINT staff_matrix_entry_revoked_by_ck CHECK (revoked_by IS NULL OR revoked_by <> user_id),
    CONSTRAINT staff_matrix_entry_status_ck CHECK (status IN ('active'::text, 'suspended'::text, 'revoked'::text)),
    CONSTRAINT staff_matrix_entry_valid_bounds_ck CHECK (isempty(valid) OR lower_inc(valid) AND NOT upper_inc(valid)),
    CONSTRAINT staff_matrix_entry_ex EXCLUDE USING gist (user_id WITH =, row_code WITH =, col_code WITH =, valid WITH &&) WHERE (revoked_at IS NULL)
);

CREATE INDEX IF NOT EXISTS staff_matrix_entry_cell_ix ON staff_matrix_entry (row_code, col_code);

CREATE INDEX IF NOT EXISTS staff_matrix_entry_user_ix ON staff_matrix_entry (user_id, status);

ALTER TABLE staff_matrix_entry ENABLE ROW LEVEL SECURITY;

CREATE POLICY staff_matrix_entry_admin_read ON staff_matrix_entry FOR SELECT TO int_compliance, int_hr, int_sysadmin USING (true);

CREATE POLICY staff_matrix_entry_report_read ON staff_matrix_entry FOR SELECT TO int_manager USING (user_id IN ( SELECT private.my_reports() AS my_reports));

CREATE POLICY staff_matrix_entry_self_read ON staff_matrix_entry FOR SELECT TO int_auditor, int_compliance, int_coordinator, int_finance, int_hr, int_manager, int_surveyor, int_sysadmin, int_viewer USING (user_id = private.uid());

CREATE OR REPLACE FUNCTION staff_matrix_entry_validate_cell()
RETURNS trigger
LANGUAGE plpgsql
VOLATILE
SET search_path = ''
AS $$
declare
  v_row_section text;
  v_is_applicable boolean;
begin
  select r.section into v_row_section
    from qual.matrix_row r
   where r.code = new.row_code;

  if not found then
    raise exception 'matrix_row_not_found: %', new.row_code using errcode = 'P0002';
  end if;

  if not exists (
    select 1 from qual.matrix_column c
     where c.section = v_row_section and c.code = new.col_code
  ) then
    raise exception 'matrix_column_not_found: %:%', v_row_section, new.col_code using errcode = '22023';
  end if;

  select cr.is_applicable into v_is_applicable
    from qual.matrix_cell_rule cr
   where cr.row_code = new.row_code and cr.col_code = new.col_code;

  if found and not v_is_applicable then
    raise exception 'matrix_cell_not_applicable: %:%', new.row_code, new.col_code using errcode = '22023';
  end if;

  return new;
end;
$$;

ALTER TABLE matrix_row
ADD CONSTRAINT matrix_row_cert_fk FOREIGN KEY (certificate_type_code) REFERENCES core.certificate_type (code);

ALTER TABLE matrix_row
ADD CONSTRAINT matrix_row_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE matrix_row
ADD CONSTRAINT matrix_row_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_created_by_fk FOREIGN KEY (created_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_granted_by_fk FOREIGN KEY (granted_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_revoked_by_fk FOREIGN KEY (revoked_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_updated_by_fk FOREIGN KEY (updated_by) REFERENCES iam.app_user (id);

ALTER TABLE staff_matrix_entry
ADD CONSTRAINT staff_matrix_entry_user_fk FOREIGN KEY (user_id) REFERENCES iam.app_user (id);

CREATE OR REPLACE TRIGGER matrix_row_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON matrix_row
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER matrix_row_stamp
    BEFORE INSERT OR UPDATE ON matrix_row
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_matrix_entry_audit_capture
    AFTER INSERT OR UPDATE OR DELETE ON staff_matrix_entry
    FOR EACH ROW
    EXECUTE FUNCTION private.audit_capture();

CREATE OR REPLACE TRIGGER staff_matrix_entry_stamp
    BEFORE INSERT OR UPDATE ON staff_matrix_entry
    FOR EACH ROW
    EXECUTE FUNCTION private.stamp();

CREATE OR REPLACE TRIGGER staff_matrix_entry_validate_cell_tg
    BEFORE INSERT OR UPDATE OF row_code, col_code ON staff_matrix_entry
    FOR EACH ROW
    EXECUTE FUNCTION staff_matrix_entry_validate_cell();

ALTER TABLE practical_training_log
ADD COLUMN matrix_row_code text CONSTRAINT practical_training_log_matrix_row_fk REFERENCES matrix_row (code);

ALTER TABLE practical_training_log ADD COLUMN matrix_col_code text;

GRANT SELECT ON TABLE matrix_cell_rule TO int_auditor;

GRANT SELECT ON TABLE matrix_cell_rule TO int_compliance;

GRANT SELECT ON TABLE matrix_cell_rule TO int_coordinator;

GRANT SELECT ON TABLE matrix_cell_rule TO int_finance;

GRANT SELECT ON TABLE matrix_cell_rule TO int_hr;

GRANT SELECT ON TABLE matrix_cell_rule TO int_manager;

GRANT SELECT ON TABLE matrix_cell_rule TO int_surveyor;

GRANT SELECT ON TABLE matrix_cell_rule TO int_sysadmin;

GRANT SELECT ON TABLE matrix_cell_rule TO int_viewer;

GRANT SELECT ON TABLE matrix_column TO int_auditor;

GRANT SELECT ON TABLE matrix_column TO int_compliance;

GRANT SELECT ON TABLE matrix_column TO int_coordinator;

GRANT SELECT ON TABLE matrix_column TO int_finance;

GRANT SELECT ON TABLE matrix_column TO int_hr;

GRANT SELECT ON TABLE matrix_column TO int_manager;

GRANT SELECT ON TABLE matrix_column TO int_surveyor;

GRANT SELECT ON TABLE matrix_column TO int_sysadmin;

GRANT SELECT ON TABLE matrix_column TO int_viewer;

GRANT SELECT ON TABLE matrix_row TO int_auditor;

GRANT SELECT ON TABLE matrix_row TO int_compliance;

GRANT SELECT ON TABLE matrix_row TO int_coordinator;

GRANT SELECT ON TABLE matrix_row TO int_finance;

GRANT SELECT ON TABLE matrix_row TO int_hr;

GRANT SELECT ON TABLE matrix_row TO int_manager;

GRANT SELECT ON TABLE matrix_row TO int_surveyor;

GRANT SELECT ON TABLE matrix_row TO int_sysadmin;

GRANT SELECT ON TABLE matrix_row TO int_viewer;

GRANT SELECT ON TABLE staff_matrix_entry TO int_auditor;

GRANT SELECT ON TABLE staff_matrix_entry TO int_compliance;

GRANT SELECT ON TABLE staff_matrix_entry TO int_coordinator;

GRANT SELECT ON TABLE staff_matrix_entry TO int_finance;

GRANT SELECT ON TABLE staff_matrix_entry TO int_hr;

GRANT SELECT ON TABLE staff_matrix_entry TO int_manager;

GRANT SELECT ON TABLE staff_matrix_entry TO int_surveyor;

GRANT SELECT ON TABLE staff_matrix_entry TO int_sysadmin;

GRANT SELECT ON TABLE staff_matrix_entry TO int_viewer;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

CREATE OR REPLACE FUNCTION qual_matrix_row_upsert(
    p_code text,
    p_section text,
    p_label text,
    p_description text DEFAULT NULL,
    p_sort_order integer DEFAULT 100,
    p_vessel_type_iacs_codes text[] DEFAULT '{}',
    p_vessel_type_mms_codes text[] DEFAULT '{}',
    p_certificate_type_code text DEFAULT NULL,
    p_survey_catalog_codes text[] DEFAULT '{}',
    p_reverification_months integer DEFAULT NULL,
    p_active boolean DEFAULT true,
    p_reason text DEFAULT 'Matrix row updated'
)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_code text := upper(trim(coalesce(p_code, '')));
begin
  if v_role not in ('int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_code = '' or p_label is null or length(trim(p_label)) < 1 then
    raise exception 'invalid_matrix_row' using errcode = '22023';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  insert into qual.matrix_row (
    code, section, label, description, sort_order,
    vessel_type_iacs_codes, vessel_type_mms_codes,
    certificate_type_code, survey_catalog_codes,
    reverification_months, active
  ) values (
    v_code, p_section, trim(p_label), nullif(trim(coalesce(p_description, '')), ''),
    coalesce(p_sort_order, 100),
    coalesce(p_vessel_type_iacs_codes, '{}'),
    coalesce(p_vessel_type_mms_codes, '{}'),
    nullif(trim(coalesce(p_certificate_type_code, '')), ''),
    coalesce(p_survey_catalog_codes, '{}'),
    p_reverification_months,
    coalesce(p_active, true)
  )
  on conflict (code) do update set
    label = excluded.label,
    description = excluded.description,
    sort_order = excluded.sort_order,
    vessel_type_iacs_codes = excluded.vessel_type_iacs_codes,
    vessel_type_mms_codes = excluded.vessel_type_mms_codes,
    certificate_type_code = excluded.certificate_type_code,
    survey_catalog_codes = excluded.survey_catalog_codes,
    reverification_months = excluded.reverification_months,
    active = excluded.active;

  -- Ensure default applicable cell rules exist for all columns of this section
  insert into qual.matrix_cell_rule (row_code, section, col_code, is_applicable, min_practical_count)
  select v_code, c.section, c.code, true, 0
    from qual.matrix_column c
   where c.section = p_section
  on conflict (row_code, col_code) do nothing;

  perform private.emit_event(
    'qual.matrix_row.upserted', 'success', 'matrix_row', null, null,
    trim(p_reason),
    jsonb_build_object('code', v_code, 'section', p_section, 'label', trim(p_label))
  );

  return v_code;
end;
$$;

CREATE OR REPLACE FUNCTION staff_matrix_get(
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
    'status', u.status
  )
  into v_staff
  from iam.app_user u
  where u.id = p_user_id and u.kind = 'internal';

  if v_staff is null then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  return jsonb_build_object(
    'staff', v_staff,
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', r.code,
        'section', r.section,
        'label', r.label,
        'description', r.description,
        'sort_order', r.sort_order,
        'vessel_type_iacs_codes', r.vessel_type_iacs_codes,
        'vessel_type_mms_codes', r.vessel_type_mms_codes,
        'certificate_type_code', r.certificate_type_code,
        'survey_catalog_codes', r.survey_catalog_codes,
        'reverification_months', r.reverification_months,
        'active', r.active
      ) order by r.section, r.sort_order, r.code)
      from qual.matrix_row r
      where r.active
    ), '[]'::jsonb),
    'columns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'section', c.section,
        'code', c.code,
        'group_label', c.group_label,
        'label', c.label,
        'sort_order', c.sort_order
      ) order by c.section, c.sort_order, c.code)
      from qual.matrix_column c
    ), '[]'::jsonb),
    'cellRules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', cr.row_code,
        'section', cr.section,
        'col_code', cr.col_code,
        'is_applicable', cr.is_applicable,
        'min_practical_count', cr.min_practical_count,
        'note', cr.note
      ))
      from qual.matrix_cell_rule cr
    ), '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'row_code', e.row_code,
        'col_code', e.col_code,
        'level', e.level,
        'status', e.status,
        'valid_from', lower(e.valid),
        'valid_until', upper(e.valid),
        'basis_type', e.basis_type,
        'evidence_note', e.evidence_note,
        'granted_by_name', private.user_display_name(e.granted_by),
        'grant_reason', e.grant_reason
      ) order by e.row_code, e.col_code)
      from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
    ), '[]'::jsonb),
    'practicalCounts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', pc.matrix_row_code,
        'col_code', pc.matrix_col_code,
        'signed_off_count', pc.signed_off_count
      ))
      from (
        select ptl.matrix_row_code, ptl.matrix_col_code, count(*)::int as signed_off_count
        from qual.practical_training_log ptl
        where ptl.trainee_user_id = p_user_id
          and ptl.matrix_row_code is not null
          and ptl.signed_off_at is not null
        group by ptl.matrix_row_code, ptl.matrix_col_code
      ) pc
    ), '[]'::jsonb)
  );
end;
$$;

CREATE OR REPLACE FUNCTION staff_matrix_save(
    p_user_id uuid,
    p_changes jsonb,
    p_reason text,
    p_basis_type text DEFAULT 'training_and_practical',
    p_evidence_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_role text := private.caller_role();
  v_uid uuid := private.uid();
  v_item jsonb;
  v_row_code text;
  v_col_code text;
  v_level text;
  v_valid_until timestamptz;
  v_updated integer := 0;
  v_revoked integer := 0;
  v_changed_keys text[] := '{}'::text[];
begin
  if v_role not in ('int_hr', 'int_compliance', 'int_sysadmin') then
    raise exception 'insufficient_authority' using errcode = '42501';
  end if;

  if v_uid = p_user_id then
    raise exception 'four_eyes_violation: cannot modify own qualification matrix' using errcode = '42501';
  end if;

  if p_reason is null or length(trim(p_reason)) < 3 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if p_basis_type not in ('training_and_practical', 'grandfathered', 'prior_ro_transfer', 'compliance_override') then
    raise exception 'invalid_basis_type' using errcode = '22023';
  end if;

  if p_changes is null or jsonb_typeof(p_changes) <> 'array' then
    raise exception 'changes_must_be_array' using errcode = '22023';
  end if;

  if not exists (select 1 from iam.app_user u where u.id = p_user_id and u.kind = 'internal') then
    raise exception 'user_not_found' using errcode = 'P0002';
  end if;

  for v_item in select value from jsonb_array_elements(p_changes) loop
    v_row_code := upper(trim(coalesce(v_item ->> 'row_code', '')));
    v_col_code := upper(trim(coalesce(v_item ->> 'col_code', '')));
    v_level := nullif(upper(trim(coalesce(v_item ->> 'level', ''))), '');
    v_valid_until := case
      when nullif(trim(coalesce(v_item ->> 'valid_until', '')), '') is not null
        then (v_item ->> 'valid_until')::timestamptz
      else null
    end;

    if v_row_code = '' or v_col_code = '' then
      raise exception 'invalid_matrix_cell' using errcode = '22023';
    end if;

    if v_level is not null and v_level not in ('T', 'Q', 'L') then
      raise exception 'invalid_matrix_level: %', v_level using errcode = '22023';
    end if;

    -- Close any currently active entry for this cell
    update qual.staff_matrix_entry e
       set status = 'revoked',
           valid = tstzrange(lower(e.valid), now(), '[)'),
           revoked_at = now(),
           revoked_by = v_uid,
           revoke_reason = trim(p_reason)
     where e.user_id = p_user_id
       and e.row_code = v_row_code
       and e.col_code = v_col_code
       and e.revoked_at is null
       and e.valid @> now();

    if v_level is null then
      if found then
        v_revoked := v_revoked + 1;
        v_changed_keys := array_append(v_changed_keys, v_row_code || ':' || v_col_code || '=CLEAR');
      end if;
    else
      insert into qual.staff_matrix_entry (
        user_id, row_code, col_code, level, status, valid,
        basis_type, evidence_note, granted_by, grant_reason
      ) values (
        p_user_id, v_row_code, v_col_code, v_level, 'active',
        tstzrange(now(), v_valid_until, '[)'),
        p_basis_type, nullif(trim(coalesce(p_evidence_note, '')), ''),
        v_uid, trim(p_reason)
      );
      v_updated := v_updated + 1;
      v_changed_keys := array_append(v_changed_keys, v_row_code || ':' || v_col_code || '=' || v_level);
    end if;
  end loop;

  if v_updated > 0 or v_revoked > 0 then
    perform private.emit_event(
      'qual.matrix.updated', 'success', 'app_user', p_user_id, null,
      trim(p_reason),
      jsonb_build_object(
        'updated_count', v_updated,
        'revoked_count', v_revoked,
        'basis_type', p_basis_type,
        'cells', to_jsonb(v_changed_keys)
      )
    );
  end if;

  return jsonb_build_object(
    'updated_count', v_updated,
    'revoked_count', v_revoked
  );
end;
$$;

CREATE OR REPLACE VIEW qual_matrix_cell_rules WITH (security_invoker=true) AS
 SELECT row_code,
    section,
    col_code,
    is_applicable,
    min_practical_count,
    note
   FROM qual.matrix_cell_rule cr
  ORDER BY section, row_code, col_code;

CREATE OR REPLACE VIEW qual_matrix_columns WITH (security_invoker=true) AS
 SELECT section,
    code,
    group_label,
    label,
    survey_audit_type_codes,
    sort_order
   FROM qual.matrix_column c
  ORDER BY section, sort_order, code;

CREATE OR REPLACE VIEW qual_matrix_rows WITH (security_invoker=true) AS
 SELECT code,
    section,
    label,
    description,
    sort_order,
    vessel_type_iacs_codes,
    vessel_type_mms_codes,
    certificate_type_code,
    survey_catalog_codes,
    reverification_months,
    active
   FROM qual.matrix_row r
  ORDER BY section, sort_order, code;

REVOKE EXECUTE ON FUNCTION qual_matrix_row_upsert(p_code text, p_section text, p_label text, p_description text, p_sort_order integer, p_vessel_type_iacs_codes text[], p_vessel_type_mms_codes text[], p_certificate_type_code text, p_survey_catalog_codes text[], p_reverification_months integer, p_active boolean, p_reason text) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) FROM PUBLIC;

REVOKE EXECUTE ON FUNCTION staff_matrix_save(p_user_id uuid, p_changes jsonb, p_reason text, p_basis_type text, p_evidence_note text) FROM PUBLIC;

DROP FUNCTION IF EXISTS job_assignable_staff(uuid);

CREATE OR REPLACE FUNCTION job_assignable_staff(
    p_job_id uuid
)
RETURNS TABLE(id uuid, display_name text, unit_id uuid, unit_code text, unit_name text, job_title_code text, job_title_label text, job_family text, grade integer, scope_tier text, can_lead boolean, can_review boolean, has_countersign_qual boolean, has_release_qual boolean, qualifications text[], monitoring_status text, next_monitoring_due date, flag_codes text[], matrix_match_status text, matrix_matched_cells text[], matrix_missing_cells text[])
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
  job_catalog_items as (
    select distinct
      cat.code as catalog_code,
      cat.certificate_type_code,
      cat.survey_audit_type_code,
      cat.is_statutory
    from (
      select sl.survey_catalog_id
        from survey.survey_line sl
       where sl.job_id = v_job.id and sl.survey_catalog_id is not null
      union
      select sri.survey_catalog_id
        from survey.survey_request_item sri
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sri.survey_catalog_id is not null
      union
      select sa.survey_catalog_id
        from survey.survey_request_item sri
        join fleet.survey_audit sa on sa.id = sri.survey_audit_id
       where v_job.survey_request_id is not null
         and sri.survey_request_id = v_job.survey_request_id
         and sa.survey_catalog_id is not null
    ) ids
    join core.survey_audit_catalog cat on cat.id = ids.survey_catalog_id
  ),
  job_ship as (
    select s.type_iacs, s.type_mms
      from fleet.ship s
     where s.id = v_job.ship_id
  ),
  job_required_cells as (
    -- Statutory cells from job survey lines / request items
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'statutory'
     and r.active
     and r.certificate_type_code = jci.certificate_type_code
    join qual.matrix_column c
      on c.section = 'statutory'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    join qual.matrix_cell_rule cr
      on cr.row_code = r.code and cr.col_code = c.code and cr.is_applicable
    union
    -- Class Specific Modules from job survey lines / request items
    select distinct
      r.code as row_code,
      'MODULE'::text as col_code,
      (r.code || ':MODULE') as cell_key
    from job_catalog_items jci
    join qual.matrix_row r
      on r.section = 'class_module'
     and r.active
     and (
       jci.catalog_code = any (r.survey_catalog_codes)
       or (r.certificate_type_code is not null and r.certificate_type_code = jci.certificate_type_code)
     )
    union
    -- Class Fleet In Service cells from ship type + CL survey lines
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join job_catalog_items jci
      on jci.certificate_type_code = 'CL'
     and jci.survey_audit_type_code in ('A', 'In', 'R')
    join qual.matrix_column c
      on c.section = 'class'
     and jci.survey_audit_type_code = any (c.survey_audit_type_codes)
    union
    -- Newbuilding jobs require New Building Hull/Machinery for the ship's vessel group
    select distinct
      r.code as row_code,
      c.code as col_code,
      (r.code || ':' || c.code) as cell_key
    from job_ship js
    join qual.matrix_row r
      on v_job.job_type = 'newbuilding'
     and r.section = 'class'
     and r.active
     and (js.type_mms = any (r.vessel_type_mms_codes) or js.type_iacs = any (r.vessel_type_iacs_codes))
    join qual.matrix_column c
      on c.section = 'class'
     and c.code in ('NB_HULL', 'NB_MACHINERY')
  ),
  req_summary as (
    select
      count(*)::int as req_count,
      coalesce(array_agg(distinct cell_key order by cell_key), '{}'::text[]) as req_cells
    from job_required_cells
  ),
  staff_matrix_eval as (
    select
      e.user_id,
      coalesce(array_agg(distinct jrc.cell_key order by jrc.cell_key), '{}'::text[]) as matched_cells
    from job_required_cells jrc
    join qual.staff_matrix_entry e
      on e.row_code = jrc.row_code
     and e.col_code = jrc.col_code
     and e.status = 'active'
     and e.revoked_at is null
     and e.valid @> now()
     and e.level in ('Q', 'L')
    group by e.user_id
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
      coalesce(af.flag_codes, '{}'::text[]) as flag_codes,
      case
        when rs.req_count = 0 then 'not_applicable'
        when coalesce(cardinality(sme.matched_cells), 0) = rs.req_count then 'matched'
        when coalesce(cardinality(sme.matched_cells), 0) > 0 then 'partial'
        else 'missing'
      end as matrix_match_status,
      coalesce(sme.matched_cells, '{}'::text[]) as matrix_matched_cells,
      coalesce((
        select array_agg(rc order by rc)
          from unnest(rs.req_cells) as rc
         where not (rc = any (coalesce(sme.matched_cells, '{}'::text[])))
      ), '{}'::text[]) as matrix_missing_cells
    from iam.app_user u
    cross join req_summary rs
    left join active_pos ap on ap.user_id = u.id
    left join active_roles ar on ar.user_id = u.id
    left join active_quals aq on aq.user_id = u.id
    left join active_flags af on af.user_id = u.id
    left join latest_monitoring lm on lm.user_id = u.id
    left join staff_matrix_eval sme on sme.user_id = u.id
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
    e.flag_codes,
    e.matrix_match_status,
    e.matrix_matched_cells,
    e.matrix_missing_cells
  from evaluated e
  where e.can_lead or e.can_review
  order by
    case e.scope_tier when 'station' then 1 when 'region' then 2 else 3 end asc,
    coalesce(e.grade, -1) desc,
    e.display_name asc;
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
  v_expiring_matrix jsonb;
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

  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', e.user_id,
    'user_name', private.user_display_name(e.user_id),
    'row_code', e.row_code,
    'col_code', e.col_code,
    'level', e.level,
    'valid_until', upper(e.valid)
  ) order by upper(e.valid)), '[]'::jsonb)
  into v_expiring_matrix
  from qual.staff_matrix_entry e
  where e.status = 'active'
    and e.revoked_at is null
    and upper(e.valid) is not null
    and not upper_inf(e.valid)
    and upper(e.valid) <= now() + make_interval(days => v_days);

  v_count := jsonb_array_length(v_expiring_quals)
           + jsonb_array_length(v_expiring_flags)
           + jsonb_array_length(v_expiring_matrix)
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
        'expiring_matrix_entries', v_expiring_matrix,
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
    'expiring_matrix_count', jsonb_array_length(v_expiring_matrix),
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
  v_matrix jsonb;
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

  v_matrix := jsonb_build_object(
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', r.code,
        'section', r.section,
        'label', r.label,
        'description', r.description,
        'sort_order', r.sort_order,
        'certificate_type_code', r.certificate_type_code,
        'reverification_months', r.reverification_months
      ) order by r.section, r.sort_order, r.code)
      from qual.matrix_row r
      where r.active
    ), '[]'::jsonb),
    'columns', coalesce((
      select jsonb_agg(jsonb_build_object(
        'section', c.section,
        'code', c.code,
        'group_label', c.group_label,
        'label', c.label,
        'sort_order', c.sort_order
      ) order by c.section, c.sort_order, c.code)
      from qual.matrix_column c
    ), '[]'::jsonb),
    'cellRules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'row_code', cr.row_code,
        'section', cr.section,
        'col_code', cr.col_code,
        'is_applicable', cr.is_applicable,
        'min_practical_count', cr.min_practical_count,
        'note', cr.note
      ))
      from qual.matrix_cell_rule cr
    ), '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'row_code', e.row_code,
        'col_code', e.col_code,
        'level', e.level,
        'status', e.status,
        'valid_from', lower(e.valid),
        'valid_until', upper(e.valid),
        'basis_type', e.basis_type,
        'evidence_note', e.evidence_note,
        'granted_by_name', private.user_display_name(e.granted_by),
        'grant_reason', e.grant_reason
      ) order by e.row_code, e.col_code)
      from qual.staff_matrix_entry e
      where e.user_id = p_user_id
        and e.status = 'active'
        and e.revoked_at is null
        and e.valid @> now()
    ), '[]'::jsonb)
  );

  return jsonb_build_object(
    'generated_at', now(),
    'staff', v_staff,
    'qualifications', v_quals,
    'flagAuthorizations', v_flags,
    'trainingRecords', v_training,
    'practicalLogs', v_practical,
    'monitoringRecords', v_monitoring,
    'matrix', v_matrix
  );
end;
$$;

GRANT EXECUTE ON FUNCTION qual_matrix_row_upsert(p_code text, p_section text, p_label text, p_description text, p_sort_order integer, p_vessel_type_iacs_codes text[], p_vessel_type_mms_codes text[], p_certificate_type_code text, p_survey_catalog_codes text[], p_reverification_months integer, p_active boolean, p_reason text) TO int_compliance;

GRANT EXECUTE ON FUNCTION qual_matrix_row_upsert(p_code text, p_section text, p_label text, p_description text, p_sort_order integer, p_vessel_type_iacs_codes text[], p_vessel_type_mms_codes text[], p_certificate_type_code text, p_survey_catalog_codes text[], p_reverification_months integer, p_active boolean, p_reason text) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_auditor;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_coordinator;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_finance;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_manager;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_surveyor;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_sysadmin;

GRANT EXECUTE ON FUNCTION staff_matrix_get(p_user_id uuid) TO int_viewer;

GRANT EXECUTE ON FUNCTION staff_matrix_save(p_user_id uuid, p_changes jsonb, p_reason text, p_basis_type text, p_evidence_note text) TO int_compliance;

GRANT EXECUTE ON FUNCTION staff_matrix_save(p_user_id uuid, p_changes jsonb, p_reason text, p_basis_type text, p_evidence_note text) TO int_hr;

GRANT EXECUTE ON FUNCTION staff_matrix_save(p_user_id uuid, p_changes jsonb, p_reason text, p_basis_type text, p_evidence_note text) TO int_sysadmin;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_auditor;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_compliance;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_coordinator;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_finance;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_hr;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_manager;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_surveyor;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_sysadmin;

GRANT SELECT ON TABLE qual_matrix_cell_rules TO int_viewer;

GRANT SELECT ON TABLE qual_matrix_columns TO int_auditor;

GRANT SELECT ON TABLE qual_matrix_columns TO int_compliance;

GRANT SELECT ON TABLE qual_matrix_columns TO int_coordinator;

GRANT SELECT ON TABLE qual_matrix_columns TO int_finance;

GRANT SELECT ON TABLE qual_matrix_columns TO int_hr;

GRANT SELECT ON TABLE qual_matrix_columns TO int_manager;

GRANT SELECT ON TABLE qual_matrix_columns TO int_surveyor;

GRANT SELECT ON TABLE qual_matrix_columns TO int_sysadmin;

GRANT SELECT ON TABLE qual_matrix_columns TO int_viewer;

GRANT SELECT ON TABLE qual_matrix_rows TO int_auditor;

GRANT SELECT ON TABLE qual_matrix_rows TO int_compliance;

GRANT SELECT ON TABLE qual_matrix_rows TO int_coordinator;

GRANT SELECT ON TABLE qual_matrix_rows TO int_finance;

GRANT SELECT ON TABLE qual_matrix_rows TO int_hr;

GRANT SELECT ON TABLE qual_matrix_rows TO int_manager;

GRANT SELECT ON TABLE qual_matrix_rows TO int_surveyor;

GRANT SELECT ON TABLE qual_matrix_rows TO int_sysadmin;

GRANT SELECT ON TABLE qual_matrix_rows TO int_viewer;

REVOKE ALL ON FUNCTION api.job_assignable_staff(p_job_id uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_auditor;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_coordinator;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_manager;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_surveyor;
GRANT EXECUTE ON FUNCTION api.job_assignable_staff(p_job_id uuid) TO int_sysadmin;
